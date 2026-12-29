# ViuTV-Status.ps1 - IT Lead, 16 Dec 2026
# Read-only status writer for a registered ViuTV StreamFab batch. Run by scheduled task "ViuTV status" every 4 min
# (only while a batch is registered). Writes C:\Users\Angus Hui\Scripts\ViuTV-Batch\ViuTV-batch-status.json and mirrors it to
# \\HuiNAS\Backup\TMP\ViuTV-batch-status.json by UNC (Mac mini /private/tmp/viutv-backup-mnt/TMP) for the Mac mini ViuTV watcher.
# 29 Dec 2026 (Angus 8:41 AM PT "Yes, fix both"): UNC first, U:\TMP only as fallback; if neither works, log an ERROR and exit 3
# (before, a missing U: was logged as nas=False and the script still exited 0, so clears never reached the NAS).
# Sources (read-only, opened shared): StreamFab.log (status transitions, slot_checkAndStart url+id, sig_downloadFinished with
# success/error text/out path), taskdata\DRM MPD (queue: id, title, url), Output\DRM MPD and NAS DRM MPD file lists.
param([switch]$Force)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Dir    = 'C:\Users\Angus Hui\Scripts\ViuTV-Batch'
$Reg    = Join-Path $Dir 'batch.json'
$Local  = Join-Path $Dir 'ViuTV-batch-status.json'
$NasUnc = '\\HuiNAS\Backup\TMP\ViuTV-batch-status.json'   # 29 Dec 2026: primary mirror, by UNC (U: can drop off)
$Nas    = 'U:\TMP\ViuTV-batch-status.json'                  # fallback only, if the UNC write fails
$LogF   = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
$QueueF = Join-Path $env:APPDATA 'StreamFab\StreamFab\taskdata\DRM MPD'
$OutDirs = @('C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\DRM MPD', 'Y:\HKTV\DRM MPD')

function Read-Shared([string]$p) {
  $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite, Delete')
  try { $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); return $sr.ReadToEnd() } finally { $fs.Close() }
}
function Write-Json($obj, [string]$p) {
  $tmp = "$p.tmp"
  [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
  [IO.File]::Move($tmp, $p, $true)
}
function Iso($d) { if ($d) { ([datetimeoffset]$d).ToString('yyyy-MM-ddTHH:mm:sszzz') } else { $null } }

if (-not (Test-Path -LiteralPath $Reg)) { "no batch registered"; exit 0 }
$B = Get-Content -LiteralPath $Reg -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $B.active -and -not $Force) { exit 0 }

$start = [datetimeoffset]::Parse([string]$B.startedAt).LocalDateTime.AddMinutes(-3)
$sfRunning = [bool](Get-Process -Name 'StreamFab*' -ErrorAction SilentlyContinue)

# --- queue: id -> title, url
$queue = @{}
try {
  foreach ($ln in ((Read-Shared $QueueF) -split "\r?\n")) {
    if (-not $ln.Trim()) { continue }
    try { $o = $ln | ConvertFrom-Json; if ($o.strID) { $queue[[string]$o.strID] = [pscustomobject]@{ title = [string]$o.strTitle; url = [string]$o.strPlayUrl } } } catch {}
  }
} catch {}

# --- log
$tasks = [ordered]@{}   # id -> info
function T([string]$id) {
  if (-not $tasks.Contains($id)) { $tasks[$id] = [pscustomobject]@{ id = $id; url = ''; title = ''; outPath = ''; state = 'queued'; reason = ''; lastAt = $null; finishedAt = $null } }
  return $tasks[$id]
}
$lastActivity = $null; $logOk = $true; $logErr = ''
try {
  $text = Read-Shared $LogF
  foreach ($ln in ($text -split "\r?\n")) {
    if ($ln -notmatch '^(\d{4}):(\d{2}):(\d{2})-(\d{2}):(\d{2}):(\d{2})') { continue }
    $t = Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3] -Hour $Matches[4] -Minute $Matches[5] -Second $Matches[6]
    if ($t -lt $start) { continue }
    if ($ln -match 'AdServiceDispatcher') { continue }
    if ($ln -match 'status transition|slot_checkAndStart|sig_downloadFinished|download\.progress|segment\.|Download UI Error|YTDL-QUEUE') {
      if (-not $lastActivity -or $t -gt $lastActivity) { $lastActivity = $t }
    }
    if ($ln -match 'slot_checkAndStart begin url: "([^"]+)" id: "([0-9a-f]+)"') {
      $x = T $Matches[2]; $x.url = $Matches[1]; $x.lastAt = $t
      if ($x.state -in @('queued','waiting')) { $x.state = 'analyzing' }
      continue
    }
    if ($ln -match 'status transition .*task_id= "([0-9a-f]+)".*to_name= (\w+)') {
      $x = T $Matches[1]; $to = $Matches[2]; $x.lastAt = $t
      $terminal = $x.state -in @('done','failed')
      if ($to -eq 'finished') { $x.state = 'done'; $x.finishedAt = $t }
      elseif ($to -eq 'download_failed') { $x.state = 'failed'; $x.finishedAt = $t }
      elseif ($to -in @('downloading','converting','remuxing','analyzing','merging','decrypting')) {
        if ($terminal -and $x.finishedAt -and $t -gt $x.finishedAt.AddSeconds(2)) { $x.state = 'downloading'; $x.reason = '' }   # retry after a failure
        elseif (-not $terminal) { $x.state = 'downloading' }
      }
      elseif ($to -in @('waiting','ready','paused','queued')) { if (-not $terminal -and $x.state -ne 'downloading') { $x.state = 'waiting' } }
      continue
    }
    if ($ln -match 'sig_downloadFinished: success :(\d).*strID :([0-9a-f]+), nErrorCode :(-?\d+), strErrorTextForTaskQueue :(.*?), strOutPath :(.*)"\s*$') {
      $ok = $Matches[1]; $x = T $Matches[2]; $code = $Matches[3]; $err = $Matches[4].Trim(); $x.outPath = $Matches[5].Trim()
      $x.lastAt = $t; $x.finishedAt = $t
      if ($ok -eq '1') { $x.state = 'done'; $x.reason = '' }
      else { $x.state = 'failed'; $x.reason = "$err (code $code)" }
      continue
    }
  }
} catch { $logOk = $false; $logErr = $_.Exception.Message }

foreach ($id in @($tasks.Keys)) { if ($queue.ContainsKey($id)) { $tasks[$id].title = $queue[$id].title; if (-not $tasks[$id].url) { $tasks[$id].url = $queue[$id].url } } }
foreach ($id in $queue.Keys) { if (-not $tasks.Contains($id)) { $x = T $id; $x.title = $queue[$id].title; $x.url = $queue[$id].url; $x.state = 'not_seen' } }   # queue entries with no log activity since the batch start (e.g. old failed rows) are not 'waiting'

$files = @()
foreach ($d in $OutDirs) { if (Test-Path -LiteralPath $d) { $files += @(Get-ChildItem -LiteralPath $d -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.mp4','.mkv' }) } }
$destFiles = @()
if ($B.dest -and (Test-Path -LiteralPath ([string]$B.dest))) { $destFiles = @(Get-ChildItem -LiteralPath ([string]$B.dest) -File -ErrorAction SilentlyContinue) }

$items = @()
foreach ($it in @($B.items)) {
  $rx = [string]$it.match
  $cands = @($tasks.Values | Where-Object { ("$($_.outPath) | $($_.title) | $($_.url)") -match $rx })
  $c = $cands | Sort-Object { if ($_.lastAt) { $_.lastAt } else { [datetime]::MinValue } } | Select-Object -Last 1
  $state = 'not_seen'; $reason = ''; $tid = $null; $fin = $null; $path = ''
  if ($c) { $state = $c.state; $reason = $c.reason; $tid = $c.id; $fin = $c.finishedAt; $path = $c.outPath }
  $f = $null
  if ($path) { $leaf = Split-Path -Leaf ($path -replace '/', '\'); $f = $files | Where-Object { $_.Name -eq $leaf } | Select-Object -First 1 }
  if (-not $f) { $f = $files | Where-Object { $_.Name -match $rx } | Select-Object -First 1 }
  $df = $null
  if ([string]$it.label -match '(\d+)\s*$') { $n = [int]$Matches[1]; $df = $destFiles | Where-Object { $_.Name -match "EP\.?0*$n([^0-9]|$)" -and $_.LastWriteTime -ge $start } | Select-Object -First 1 }
  if ($state -in @('not_seen','queued','waiting')) {
    $ff = if ($f -and $f.LastWriteTime -ge $start) { $f } elseif ($df) { $df } else { $null }
    if ($ff) { $state = 'done'; $reason = 'output file present' }
  }
  if ($state -eq 'analyzing') { $state = 'downloading' }
  $items += [ordered]@{
    label = [string]$it.label; state = $state; reason = $reason; taskId = $tid
    title = if ($c) { $c.title } else { '' }; url = if ($c) { $c.url } else { '' }
    finishedAt = Iso $fin
    file = if ($f) { $f.FullName } elseif ($df) { $df.FullName } else { $null }
    fileBytes = if ($f) { $f.Length } elseif ($df) { $df.Length } else { $null }
  }
}
# one-at-a-time runner (16 Dec 2026): merge runner results for items StreamFab has not shown, and report the runner heartbeat
$RunF = 'C:\Users\Angus Hui\Scripts\ViuTV-Runner\state.json'
$runner = $null
if (Test-Path -LiteralPath $RunF) {
  try {
    $RS = Get-Content -LiteralPath $RunF -Raw -Encoding UTF8 | ConvertFrom-Json
    $rsStart = [datetimeoffset]::Parse([string]$RS.startedAt).LocalDateTime
    if ($rsStart -ge $start.AddMinutes(-10)) {
      $runner = [ordered]@{ state = [string]$RS.runnerState; heartbeat = [string]$RS.heartbeat; current = [string]$RS.current; startedAt = [string]$RS.startedAt }
      foreach ($ri in @($RS.items)) {
        $si = $items | Where-Object { $_.label -eq [string]$ri.label } | Select-Object -First 1
        if (-not $si) { continue }
        if ($si.state -in @('not_seen','waiting','queued')) {
          if ([string]$ri.state -eq 'failed') { $si.state = 'failed'; $si.reason = [string]$ri.reason }
          elseif ([string]$ri.state -in @('starting','downloading')) { $si.state = 'downloading' }
        }
        if ($si -is [System.Collections.IDictionary]) { $si["runnerState"] = [string]$ri.state } else { $si | Add-Member -NotePropertyName runnerState -NotePropertyValue ([string]$ri.state) -Force }
      }
    }
  } catch {}
}
$done = @($items | Where-Object { $_.state -eq 'done' }).Count
$failed = @($items | Where-Object { $_.state -eq 'failed' }).Count
$remaining = $items.Count - $done - $failed
$inprog = @($items | Where-Object { $_.state -eq 'downloading' }).Count
$batchState = if (-not $B.active) { 'CLEARED' } elseif ($remaining -eq 0) { 'DONE' } else { 'RUNNING' }
$logInfo = Get-Item -LiteralPath $LogF -ErrorAction SilentlyContinue
$tmpRoot = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Temp\outputTemp\DRM MPD'
$tmpNewest = $null
if ($inprog -gt 0 -and (Test-Path -LiteralPath $tmpRoot)) {
  $nf = Get-ChildItem -LiteralPath $tmpRoot -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
  if ($nf) { $tmpNewest = $nf.LastWriteTime }
}
if ($tmpNewest -and (-not $lastActivity -or $tmpNewest -gt $lastActivity)) { $lastActivity = $tmpNewest }

$S = [ordered]@{
  schema = 'viutv-batch-status/1'
  batchId = $B.batchId; batch = $B.batch; initiator = $B.initiator; active = [bool]$B.active
  startedAt = $B.startedAt; dest = $B.dest
  updatedAt = Iso (Get-Date)
  state = $batchState
  streamfabRunning = $sfRunning
  lastLogActivity = Iso $lastActivity
  logModified = if ($logInfo) { Iso $logInfo.LastWriteTime } else { $null }
  logReadable = $logOk; logError = $logErr
  counts = [ordered]@{ total = $items.Count; done = $done; failed = $failed; remaining = $remaining; downloading = $inprog }
  items = $items
  host = $env:COMPUTERNAME
  runner = $runner
}
Write-Json $S $Local
# 29 Dec 2026: mirror by UNC first, U: only as fallback; loud failure (exit 3) if neither works.
$nasOk = $false; $nasVia = ''; $nasErrs = @()
try { Write-Json $S $NasUnc; $nasOk = $true; $nasVia = 'UNC' } catch { $nasErrs += "UNC $($NasUnc): $($_.Exception.Message)" }
if (-not $nasOk) {
  try {
    if (-not (Test-Path -LiteralPath 'U:\TMP')) { throw 'U:\TMP is not available' }
    Write-Json $S $Nas; $nasOk = $true; $nasVia = 'U:'
  } catch { $nasErrs += "fallback $($Nas): $($_.Exception.Message)" }
}
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$line = "{0}  {1} state={2} done={3} failed={4} remaining={5} sf={6} nas={7}" -f $stamp, $B.batch, $batchState, $done, $failed, $remaining, $sfRunning, $nasOk
if ($nasOk) { $line += " via=$nasVia" }
if ($nasErrs.Count) { $line += " (" + ($nasErrs -join '; ') + ")" }
Add-Content -LiteralPath (Join-Path $Dir 'status.log') -Encoding UTF8 -Value $line
Get-Content -LiteralPath $Local -Raw -Encoding UTF8
if (-not $nasOk) {
  $msg = "ERROR: ViuTV status could not write the NAS mirror ($($nasErrs -join '; ')); the Mac mini watcher will not see batch '$($B.batch)' state $batchState"
  Add-Content -LiteralPath (Join-Path $Dir 'status.log') -Encoding UTF8 -Value "$stamp  $msg"
  [Console]::Error.WriteLine($msg)
  exit 3
}
if ($nasVia -ne 'UNC') { [Console]::Error.WriteLine("WARNING: NAS mirror written through fallback U: ($($nasErrs -join '; '))") }
exit 0
