# HKTV-Move.ps1 - IT Lead, 10 Dec 2026
# Moves finished StreamFab myTV SUPER downloads from SWIFT's local disk to the NAS
# when the NAS is reachable (home). When travelling the NAS isn't reachable, so it does nothing.
# Angus 11 Dec 2026 1:46 PM PT: finished files go into a show subfolder, DRM MPD\<show title>\.
# The show title comes from the batch status.json (episode titles / show titles). No title found -> DRM MPD root as before.
$Src  = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\DRM MPD'
$Dst  = '\\HuiNAS\Movies\HKTV\DRM MPD'
$Log  = 'C:\Users\Angus Hui\Scripts\HKTV-Move.log'
$StatF = 'C:\Users\Angus Hui\Scripts\HKTV-Batch\status.json'
$MinIdleMinutes = 1   # Angus 10 Dec 2026 10:22 PM: 1 min (was 10)
$Skip = @('.part','.tmp','.temp','.download','.crdownload')

function Write-Log($m) { Add-Content -Path $Log -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) }

# Folder name from a show title: drop Windows-illegal characters, trim spaces and trailing dots/spaces.
function Get-SafeFolderName([string]$t) {
  if ([string]::IsNullOrWhiteSpace($t)) { return $null }
  $n = ($t -replace '[\\/:*?"<>|\x00-\x1F]', '')
  $n = $n.Trim().TrimEnd('.', ' ').Trim()
  if ([string]::IsNullOrWhiteSpace($n)) { return $null }
  if ($n -in @('.', '..')) { return $null }
  return $n
}

# Shows known from the current batch: title + time window [from, to] during which its episodes were downloaded.
function Get-ShowWindows {
  $out = @()
  try {
    if (-not (Test-Path -LiteralPath $StatF)) { return $out }
    $S = Get-Content -LiteralPath $StatF -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($S.dryRun) { return $out }
    $created = $null; if ($S.createdAt) { $created = [datetimeoffset]::Parse([string]$S.createdAt).LocalDateTime }
    $shows = @()
    if ($S.shows) { $shows = @($S.shows) } else { $shows = @([pscustomobject]@{ index = 1; title = $S.title; episodes = $S.episodes }) }
    foreach ($sh in $shows) {
      $eps = @($sh.episodes)
      $title = [string]$sh.title
      if (-not $title) { $title = [string](@($eps | Where-Object { $_.title } | Select-Object -First 1).title) }
      if (-not $title) { continue }
      $starts = @($eps | Where-Object { $_.startedAt } | ForEach-Object { [datetimeoffset]::Parse([string]$_.startedAt).LocalDateTime } | Sort-Object)
      $from = $null
      if ($starts.Count) { $from = $starts[0].AddMinutes(-2) } elseif ($shows.Count -eq 1) { $from = $created }
      # end: start of the next show's first episode (multi-show list), else open
      $to = $null
      $later = @($shows | Where-Object { [int]$_.index -gt [int]$sh.index } | ForEach-Object { @($_.episodes) } | Where-Object { $_.startedAt } | ForEach-Object { [datetimeoffset]::Parse([string]$_.startedAt).LocalDateTime } | Sort-Object)
      if ($later.Count) { $to = $later[0].AddMinutes(-2) }
      $out += [pscustomobject]@{ title = $title; from = $from; to = $to; eps = $eps }
    }
  } catch { Write-Log "show lookup failed, using root: $($_.Exception.Message)" }
  return $out
}

function Find-ShowTitle($f, $shows) {
  $name = $f.Name
  # 1) the file name contains a known show title (longest match wins)
  $m = @($shows | Where-Object { $name.IndexOf($_.title, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | Sort-Object { $_.title.Length } -Descending)
  if ($m.Count) { return $m[0].title }
  # 2) episode number + time window of the show
  if ($name -match '^第(\d+)集') {
    $ep = [int]$Matches[1]
    $w = @($shows | Where-Object { $_.from -and $f.LastWriteTime -ge $_.from -and (-not $_.to -or $f.LastWriteTime -lt $_.to) -and (@($_.eps | Where-Object { [int]$_.ep -eq $ep }).Count -gt 0) })
    if ($w.Count -eq 1) { return $w[0].title }
  }
  return $null
}

if (-not (Test-Path $Src)) { exit 0 }
if (-not (Test-Connection -ComputerName 192.168.1.88 -Count 1 -Quiet)) { exit 0 }
if (-not (Test-Path '\\HuiNAS\Movies\HKTV')) { exit 0 }
if (-not (Test-Path $Dst)) { New-Item -ItemType Directory -Path $Dst -Force | Out-Null; Write-Log "Created $Dst" }

# Don't touch anything while StreamFab is still writing: skip files changed in the last N minutes.
$cutoff = (Get-Date).AddMinutes(-$MinIdleMinutes)
# IT Lead 10 Dec 2026: once StreamFab has quit nothing is still writing, so move right away (30 s grace).
if (-not (Get-Process StreamFab64 -ErrorAction SilentlyContinue)) { $cutoff = (Get-Date).AddSeconds(-30) }
$files = Get-ChildItem -Path $Src -Recurse -File -ErrorAction SilentlyContinue |
  Where-Object { $_.LastWriteTime -lt $cutoff -and ($Skip -notcontains $_.Extension.ToLower()) }

$shows = @()
if (@($files).Count) { $shows = @(Get-ShowWindows) }

# NAS-offline pending manifest (Angus 13 Dec 2026 6:41 PM PT): files of batches that were saved locally while the NAS was offline are HELD here.
# HKTV-Batch.ps1 -FilePending (task 'HKTV file pending') checks TVSeries first, then copies/verifies/files them. Held = a manifest entry with status downloading/pending/held-duplicate/warning:
# its title is in the file name, or its recorded relative name matches. No manifest (or unreadable) = old behaviour, nothing held.
$holdTitles = @(); $holdNames = @()
try {
  $pm = 'C:\Users\Angus Hui\Scripts\HKTV-Batch\pending-filing.json'
  if (Test-Path -LiteralPath $pm) {
    $pj = Get-Content -LiteralPath $pm -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($pe in @($pj.entries)) {
      if ($pe.status -in 'downloading','pending','held-duplicate','warning') {
        if ($pe.title) { $holdTitles += [string]$pe.title }
        foreach ($pf in @($pe.localFiles)) { if ($pf.rel) { $holdNames += [string]$pf.rel } }
      }
    }
  }
} catch { Write-Log "pending manifest read failed (nothing held): $($_.Exception.Message)" }

foreach ($f in $files) {
  $rel = $f.FullName.Substring($Src.Length).TrimStart('\')
  if (($holdNames -contains $rel) -or (@($holdTitles | Where-Object { $f.Name.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count -gt 0)) { continue }
  $destRoot = $Dst
  $folder = $null
  try { $folder = Get-SafeFolderName (Find-ShowTitle $f $shows) } catch { $folder = $null }
  if ($folder) { $destRoot = Join-Path $Dst $folder }
  $target = Join-Path $destRoot $rel
  $tdir = Split-Path $target -Parent
  try {
    if (-not (Test-Path -LiteralPath $tdir)) { New-Item -ItemType Directory -Path $tdir -Force | Out-Null; if ($folder) { Write-Log "Created $tdir" } }
    if ((Test-Path -LiteralPath $target) -and ((Get-Item -LiteralPath $target).Length -eq $f.Length)) {
      # already on the NAS (an earlier local delete failed): don't copy again, just retry the local delete
      try { Remove-Item -LiteralPath $f.FullName -ErrorAction Stop; Write-Log "Removed local copy already on NAS: $rel" } catch { }
      continue
    }
    if (Test-Path $target) {
      # never overwrite: add -1, -2 ...
      $base = [IO.Path]::GetFileNameWithoutExtension($target); $ext = [IO.Path]::GetExtension($target); $n = 1
      do { $target = Join-Path $tdir ("{0}-{1}{2}" -f $base, $n, $ext); $n++ } while (Test-Path $target)
    }
    Copy-Item -LiteralPath $f.FullName -Destination $target -ErrorAction Stop
    if ((Get-Item -LiteralPath $target).Length -eq $f.Length) {
      Remove-Item -LiteralPath $f.FullName -ErrorAction Stop
      Write-Log "Moved $rel -> $target"
    } else {
      Remove-Item -LiteralPath $target -ErrorAction SilentlyContinue
      Write-Log "SIZE MISMATCH, kept local: $rel"
    }
  } catch { Write-Log "ERROR $rel : $($_.Exception.Message)" }
}

# Tidy empty local subfolders StreamFab left behind (keeps the DRM MPD folder itself).
Get-ChildItem -Path $Src -Recurse -Directory -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending |
  Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force) } | ForEach-Object { Remove-Item -LiteralPath $_.FullName -ErrorAction SilentlyContinue }
