# ViuTV-Runner.ps1 - IT Lead, 16 Dec 2026 (Angus 1:17 PM PT: ViuTV one episode at a time, fresh MPD key right before each download).
# Sequences a ViuTV batch on the Angus-SWIFT laptop by itself through scheduled task "ViuTV runner" (every 2 min, one tick per run).
# Each tick: heartbeat -> if the current episode is downloading, check StreamFab.log (read-only) for finished/failed ->
# when it ended (or start failed), start the NEXT episode only: open its page, pick the episode if needed, wait for the orange MPD button,
# Download Now with highest resolution + every audio + every subtitle, confirm it started. Never queues several episodes.
# Does NOT quit StreamFab, change VPN or volume, or file anything (wrap-up is done by the bot after the watcher's DONE).
#   Start:  pwsh -File ViuTV-Runner.ps1 -Start -Name "<batch>" -Initiator "IT Lead" -ListFile <file> [-Dest <folder>]
#           list file: one episode per line:  <label> | <url> | <match regex> | <episode number to pick on the page, optional>
#   Tick:   ViuTV-Runner.ps1 -Tick     Status: -Status     Stop: -Stop
#           29 Dec 2026: -Start also registers the batch for the Mac mini watcher (ViuTV-Batch-Register.ps1), unless a matching active registration exists.
param([switch]$Start, [switch]$Tick, [switch]$Status, [switch]$Stop, [switch]$SignIn, [switch]$ClearFailed, [switch]$DryRun, [string]$Name = '', [string]$Initiator = 'IT Lead', [string]$ListFile = '', [string]$Dest = '')
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Continue'
$Dir    = 'C:\Users\Angus Hui\Scripts\ViuTV-Runner'
$StateF = Join-Path $Dir 'state.json'
$Log    = Join-Path $Dir 'runner.log'
$LockF  = Join-Path $Dir 'tick.lock'
$SFLog  = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
$Task   = 'ViuTV runner'
$MaxTries = 2
New-Item -ItemType Directory -Force -Path $Dir | Out-Null
function L($m) { Add-Content -Path $Log -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding utf8 }
function Iso($d) { ([datetimeoffset]$d).ToString('yyyy-MM-ddTHH:mm:sszzz') }
function Load-State { if (Test-Path -LiteralPath $StateF) { Get-Content -LiteralPath $StateF -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null } }
function Save-State($s) { $tmp = "$StateF.tmp"; [IO.File]::WriteAllText($tmp, ($s | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false))); Move-Item -LiteralPath $tmp -Destination $StateF -Force }
function Read-Shared([string]$p) { $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite, Delete'); try { (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd() } finally { $fs.Close() } }

# ---- 29 Dec 2026 autoreg (Angus 8:41 AM PT "Yes, fix both"): -Start registers the batch for the Mac mini ViuTV watcher itself ----
# Before this, registration was a separate ViuTV-Batch-Register.ps1 step; when it was skipped (daily pickup, 29 Dec ep 11) the
# "ViuTV status" task exited silently and the watcher never saw the batch. Now -Start registers through ViuTV-Batch-Register.ps1
# with the batch name, initiator, dest, start time and item labels/regexes it already has, unless a matching active registration
# (same batch name, registered no earlier than 10 min before this start) already exists. A failure is a WARNING only; the download goes on.
# The registration is NOT cleared at end of batch (runnerState FINISHED) or by -Stop, so the watcher can still read DONE;
# wrap-up clears it with ViuTV-Batch-Register.ps1 -Clear as before.
function Register-WatcherBatch($st) {
  $regScript = 'C:\Users\Angus Hui\Scripts\ViuTV-Batch-Register.ps1'
  $regFile = 'C:\Users\Angus Hui\Scripts\ViuTV-Batch\batch.json'
  try {
    $bName = [string]$st.name
    if (-not $bName) { throw 'batch has no -Name' }
    $stStart = [datetimeoffset]::Parse([string]$st.startedAt).LocalDateTime
    if (Test-Path -LiteralPath $regFile) {
      $ex = Get-Content -LiteralPath $regFile -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($ex.active -and ([string]$ex.batch -eq $bName)) {
        $regAt = $null
        try { $regAt = [datetimeoffset]::Parse([string]$ex.registeredAt).LocalDateTime } catch {}
        if ($regAt -and $regAt -ge $stStart.AddMinutes(-10)) {
          Enable-ScheduledTask -TaskName 'ViuTV status' -ErrorAction SilentlyContinue | Out-Null
          L "watcher registration: matching active registration already exists ('$bName', batchId $($ex.batchId), registered $($ex.registeredAt)); kept"
          return
        }
        L "watcher registration: active registration '$bName' (batchId $($ex.batchId)) is from an earlier run; registering again"
      }
    }
    $specs = @()
    foreach ($it in @($st.items)) {
      $lab = ([string]$it.label).Trim(); $rx = ([string]$it.match).Trim()
      if (-not $lab) { continue }
      if ($rx) { $specs += "$lab=$rx" } else { $specs += $lab }
    }
    if (-not $specs.Count) { throw 'no items to register' }
    $bInit = if ([string]$st.initiator) { [string]$st.initiator } else { 'IT Lead' }
    $startedTxt = $stStart.ToString('yyyy-MM-dd HH:mm:ss')
    $bDest = [string]$st.dest
    if (@($specs | Where-Object { $_.Contains(',') }).Count -gt 0) {
      # ViuTV-Batch-Register.ps1 splits -Items on commas, so a regex containing a comma is written in the same batch.json format directly
      $list = @()
      foreach ($it in @($st.items)) {
        $lab = ([string]$it.label).Trim(); $m = ([string]$it.match).Trim()
        if (-not $lab) { continue }
        if (-not $m) {
          if ($lab -match '^https?://') { $m = [regex]::Escape($lab) }
          elseif ($lab -match '(\d+)\s*$') { $n = [int]$Matches[1]; $m = "(第0*${n}集|EP\.?0*$n([^0-9]|$)|e0*$n([^0-9]|$))" }
          else { $m = [regex]::Escape($lab) }
        }
        $list += [ordered]@{ label = $lab; match = $m }
      }
      $b = [ordered]@{ batchId = (Get-Date -Format 'yyyyMMdd-HHmmss'); batch = $bName; initiator = $bInit; startedAt = ([datetimeoffset]$stStart).ToString('yyyy-MM-ddTHH:mm:sszzz'); registeredAt = ([datetimeoffset](Get-Date)).ToString('yyyy-MM-ddTHH:mm:sszzz'); dest = $bDest; active = $true; items = $list }
      [IO.File]::WriteAllText($regFile, ($b | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
      Enable-ScheduledTask -TaskName 'ViuTV status' -ErrorAction SilentlyContinue | Out-Null
      $out = & pwsh -NoProfile -File 'C:\Users\Angus Hui\Scripts\ViuTV-Status.ps1' -Force 2>&1
      $rc = $LASTEXITCODE
      $how = 'direct batch.json (item regex contains a comma)'
    } else {
      $joined = $specs -join ','
      $out = & pwsh -NoProfile -File $regScript -Name $bName -Initiator $bInit -Items $joined -Dest $bDest -StartedAt $startedTxt 2>&1
      $rc = $LASTEXITCODE
      $how = 'ViuTV-Batch-Register.ps1'
    }
    $txt = (@($out) | ForEach-Object { "$_" }) -join ' | '
    $after = $null
    if (Test-Path -LiteralPath $regFile) { $after = Get-Content -LiteralPath $regFile -Raw -Encoding UTF8 | ConvertFrom-Json }
    if (-not $after -or -not $after.active -or ([string]$after.batch -ne $bName)) { throw "registration not active afterwards (exit $rc): $txt" }
    L "watcher registration: registered '$bName' batchId $($after.batchId) items $(@($after.items).Count) via ${how}: $txt"
    if ($rc -ne 0) {
      $msg = "WARNING: watcher status write after registration returned exit $rc (NAS mirror?): $txt"
      L $msg; Write-Output $msg
    }
  } catch {
    $msg = "WARNING: watcher registration failed for '$([string]$st.name)': $($_.Exception.Message); download continues, but the Mac mini watcher may not see this batch"
    L $msg; Write-Output $msg
  }
}

if ($Status) { $s = Load-State; if ($s) { $s | ConvertTo-Json -Depth 6 } else { 'no runner state' }; Get-Content -LiteralPath $Log -Tail 15 -Encoding UTF8 -ErrorAction SilentlyContinue; exit 0 }
if ($Stop) { $s = Load-State; if ($s) { $s.runnerState = 'STOPPED'; $s.heartbeat = Iso (Get-Date); Save-State $s }; Disable-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue | Out-Null; L 'runner stopped'; 'stopped'; exit 0 }
if ($Start) {
  if (-not $ListFile -or -not (Test-Path -LiteralPath $ListFile)) { 'need -ListFile'; exit 2 }
  $items = @()
  foreach ($ln in (Get-Content -LiteralPath $ListFile -Encoding UTF8)) {
    if (-not $ln.Trim() -or $ln.Trim().StartsWith('#')) { continue }
    $p = $ln -split ';;' | ForEach-Object { $_.Trim() }   # fields separated by ;; (regex matches may contain |)
    $items += [pscustomobject]@{ label = $p[0]; url = $p[1]; match = $p[2]; pickEp = $(if ($p.Count -gt 3 -and $p[3] -match '^\d+$') { [int]$p[3] } else { 0 }); state = 'pending'; tries = 0; startedAt = $null; endedAt = $null; reason = '' }
  }
  $s = [pscustomobject]@{ name = $Name; initiator = $Initiator; dest = $Dest; runnerState = 'RUNNING'; startedAt = Iso (Get-Date); heartbeat = Iso (Get-Date); current = $null; items = $items }
  Save-State $s
  L "START batch '$Name' initiator $Initiator items $($items.Count): $(($items | ForEach-Object { $_.label }) -join ', ')"
  Register-WatcherBatch $s   # 29 Dec 2026 autoreg: register for the watcher before the first tick
  Enable-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue | Out-Null
  Start-ScheduledTask -TaskName $Task
  "runner started: $($items.Count) items"
  exit 0
}
# ---- 16 Dec 2026 clearfix (Angus ~7:51 PM PT: "Can the script take care of it like MyTVSuper scripts" / "delete the fail or leftover download from list") ----
# The leftover failed / "Ready to Download" rows in StreamFab's Downloads > Downloading list are removed by HKTV-ClearFailed.ps1 (same as myTV SUPER):
# once on the first tick of a batch, before the first episode is started, and once when all items have ended (runnerState FINISHED), before wrap-up quits StreamFab.
# Wrap-up can also run it by hand before quitting StreamFab:  pwsh -File ViuTV-Runner.ps1 -ClearFailed [-DryRun]   (-DryRun = list only)
# Rows of this batch's episodes that are not done yet are protected. A failure is only a WARNING in runner.log; the batch carries on.
# Only failed / leftover rows are removed; the Downloaded history and video files are never touched.
# 17 Dec 2026 retryfix: -ExceptLabel = the episode being retried after a failure; its own failed row may be removed (other unfinished episodes stay protected).
function Clear-Leftovers([switch]$Dry, [string]$When = '', [string]$ExceptLabel = '') {
  try {
    if (-not (Get-Process StreamFab64 -ErrorAction SilentlyContinue)) { L "WARNING: clear leftover entries ($When): StreamFab is not running; skipped"; return $null }
    $st = Load-State; $pf = Join-Path $Dir 'protect-titles.txt'
    $prot = @(); if ($st) { $prot = @($st.items | Where-Object { $_.state -ne 'done' -and (-not $ExceptLabel -or [string]$_.label -ne $ExceptLabel) } | ForEach-Object { [string]$_.label }) }
    [IO.File]::WriteAllLines($pf, [string[]]$prot, (New-Object Text.UTF8Encoding($true)))
    $a = @('-NoProfile', '-File', 'C:\Users\Angus Hui\Scripts\HKTV-ClearFailed.ps1', '-LogPath', $Log, '-ProtectTitlesFile', $pf); if ($Dry) { $a += '-DryRun' }
    $o = @(& pwsh @a) | Where-Object { "$_".Trim().StartsWith('{') } | Select-Object -Last 1
    if (-not $o) { L "WARNING: clear leftover entries ($When) gave no result; batch continues"; return $null }
    $j = $o | ConvertFrom-Json
    if ($j.ok) { L "cleared leftover Downloads entries ($When)$(if($Dry){' (dry run, list only)'}): before=$($j.before) cleared=$($j.cleared) after=$($j.after) listed=[$(@($j.listed) -join '; ')] skipped=[$(@($j.skipped) -join '; ')] protected=[$(@($j.protected) -join '; ')]" }
    else { L "WARNING: clear leftover entries ($When) did not finish ($($j.msg)): before=$($j.before) cleared=$($j.cleared) after=$($j.after); batch continues" }
    return $o
  } catch { L "WARNING: clear leftover entries ($When) error: $($_.Exception.Message); batch continues"; return $null }
}

if ($ClearFailed) { $o = Clear-Leftovers -Dry:$DryRun -When 'manual'; if ($o) { $o } else { 'no result (see runner.log)' }; exit 0 }   # 16 Dec 2026 clearfix
if (-not $Tick -and -not $SignIn) { 'use -Start, -Tick, -Status, -SignIn, -ClearFailed or -Stop'; exit 2 }

# ---------------- tick ----------------
$S = Load-State
if (-not $SignIn -and (-not $S -or $S.runnerState -ne 'RUNNING')) { exit 0 }
# single instance
try { $lock = [IO.File]::Open($LockF, 'OpenOrCreate', 'ReadWrite', 'None') } catch { exit 0 }
try {
if ($S) { $S.heartbeat = Iso (Get-Date); Save-State $S }
if ($S) { $items = @($S.items) } else { $items = @() }
if ($Tick -and $S -and -not $S.leftoverClearedStart) { $S | Add-Member -NotePropertyName leftoverClearedStart -NotePropertyValue $true -Force; Save-State $S; Clear-Leftovers -When 'batch start' | Out-Null }   # 16 Dec 2026 clearfix: once per batch, before the first episode

function Log-Lines-Since([datetime]$since) {
  $out = @()
  try { foreach ($ln in ((Read-Shared $SFLog) -split "\r?\n")) {
    if ($ln -notmatch '^(\d{4}):(\d{2}):(\d{2})-(\d{2}):(\d{2}):(\d{2})') { continue }
    $t = Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3] -Hour $Matches[4] -Minute $Matches[5] -Second $Matches[6]
    if ($t -ge $since) { $out += [pscustomobject]@{ t = $t; l = $ln } } } } catch {}
  return $out
}
# result of the current item: 'done' / 'failed' / 'active'
function Item-Result($it) {
  $since = [datetimeoffset]::Parse([string]$it.startedAt).LocalDateTime.AddSeconds(-5)
  $res = 'active'; $reason = ''; $tid = $null
  foreach ($e in (Log-Lines-Since $since)) {
    $ln = $e.l
    if ($ln -match 'slot_checkAndStart begin url: "([^"]+)" id: "([0-9a-f]+)"') { if ($Matches[1] -match [string]$it.match -or -not $tid) { if ($Matches[1] -match [string]$it.match) { $tid = $Matches[2] } } ; continue }
    if ($ln -match 'sig_downloadFinished: success :(\d).*strID :([0-9a-f]+), nErrorCode :(-?\d+), strErrorTextForTaskQueue :(.*?), strOutPath :(.*)"\s*$') {
      $ok = $Matches[1]; $id = $Matches[2]; $code = $Matches[3]; $err = $Matches[4].Trim(); $path = $Matches[5]
      if (($tid -and $id -eq $tid) -or ($path -match [string]$it.match)) { if ($ok -eq '1') { $res = 'done'; $reason = '' } else { $res = 'failed'; $reason = "$err (code $code)" } }
    }
  }
  return @{ res = $res; reason = $reason }
}

# ---- 17 Dec 2026 retryfix (bug seen 17 Dec 07:07 PT, 悠長假期 ep 3, code 422) ----
# Next-Item resets the item's startedAt before Start-Item runs, so Start-Item's own log check (Item-Result, which only reads
# lines after startedAt) could not see the failure: the old start was still "seen" since the batch start and the result looked
# 'active', so it logged "already in StreamFab (started earlier); not starting again" and the episode stayed 'downloading' forever.
# Now the failure is recorded on the item (retryAfterFail) BEFORE startedAt is reset, and a retry after a failure:
#   - is skipped as "already started" only if THIS retry attempt already started a task (since its own startedAt),
#   - clears the failed row first (existing clear logic; the Downloaded history and video files are never touched),
#   - then reopens the episode page for a fresh MPD key and starts it again.
# The retry count is unchanged ($MaxTries); if the retry also fails the item is marked failed, so the watcher alerts.
function Flag($it, [string]$n) { return ($null -ne $it -and $null -ne $it.PSObject.Properties[$n] -and [bool]$it.$n) }
function Started-Since([datetime]$since, $it) {
  foreach ($e in (Log-Lines-Since $since)) { if ($e.l -match 'slot_checkAndStart begin url: "([^"]+)"' -and $Matches[1] -match [string]$it.match) { return $true } }
  return $false
}
# what Start-Item should do about an earlier start: 'done' / 'active' (already started, do not start again) / 'start' (go ahead)
function Dup-Decision($it, $S) {
  $prev = Item-Result $it
  if ($prev.res -eq 'done') { return 'done' }
  if (Flag $it 'retryAfterFail') {
    $tsince = [datetimeoffset]::Parse([string]$it.startedAt).LocalDateTime.AddSeconds(-5)
    if ((Started-Since $tsince $it) -and $prev.res -eq 'active') { return 'active' }
    return 'start'
  }
  $bsince = [datetimeoffset]::Parse([string]$S.startedAt).LocalDateTime.AddSeconds(-5)
  if ((Started-Since $bsince $it) -and $prev.res -eq 'active') { return 'active' }
  return 'start'
}

# ---- UI helpers (same approach as the myTV SUPER starter; HKTV-Next.ps1 itself is not called) ----
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
Add-Type @"
using System;using System.Text;using System.Runtime.InteropServices;
public class HK{
[DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")]public static extern void keybd_event(byte v,byte s,uint f,UIntPtr e);
[DllImport("user32.dll")]public static extern void mouse_event(uint f,int x,int y,uint d,UIntPtr e);
[DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);
[DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
[DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);
[DllImport("user32.dll")]public static extern bool IsIconic(IntPtr h);
public delegate bool EP(IntPtr h,IntPtr l);
[DllImport("user32.dll")]static extern bool EnumWindows(EP e,IntPtr l);
[DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")]static extern int GetClassName(IntPtr h,StringBuilder s,int n);
public static int HideToasters(){int k=0;EnumWindows((h,l)=>{var c=new StringBuilder(256);GetClassName(h,c,256);if(c.ToString()=="GeniumToaster"&&IsWindowVisible(h)){ShowWindow(h,0);k++;}return true;},IntPtr.Zero);return k;}
public static void Click(int x,int y){SetCursorPos(x,y);System.Threading.Thread.Sleep(150);mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);}
}
"@
[HK]::SetProcessDPIAware() | Out-Null
$sf=Get-Process StreamFab64 -ErrorAction SilentlyContinue | select -First 1
if(-not $sf){ L "ep $Ep : StreamFab not running"; exit 2 }
$R=[System.Windows.Automation.AutomationElement]::RootElement
function ById($id){ $R.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id))) }
function Inv($e){ $e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }
function FG{ $p=0; [HK]::GetWindowThreadProcessId([HK]::GetForegroundWindow(),[ref]$p)|Out-Null; $p }
function Pop([string]$why=''){ try{ & pwsh -NoProfile -File 'C:\Users\Angus Hui\Scripts\HKTV-Popups.ps1' -Ep $Ep -Why $why | Out-Null }catch{} }
# IT Lead 12 Dec 2026 (Angus 6:35 PM PT): Front now restores a minimized StreamFab, retries up to 3 times and checks it really is in front; EnsureFront runs it before each option click / menu open when something else (e.g. a Chrome Remote Desktop window) holds the foreground.
function MainH{ $p=Get-Process -Id $sf.Id -ErrorAction SilentlyContinue; if($p -and $p.MainWindowHandle -ne 0){ $p.MainWindowHandle } else { $sf.MainWindowHandle } }
function Front{ Pop 'front'; $ok=$false; for($f=0;$f -lt 3 -and -not $ok;$f++){ $h=MainH; if([HK]::IsIconic($h)){ [HK]::ShowWindow($h,9)|Out-Null; Start-Sleep -Milliseconds 500 }; [HK]::keybd_event(0x12,0,0,[UIntPtr]::Zero); [HK]::SetForegroundWindow($h)|Out-Null; [HK]::keybd_event(0x12,0,2,[UIntPtr]::Zero); Start-Sleep -Milliseconds 700; $ok=((FG) -eq $sf.Id) }; $ok }
function EnsureFront([string]$why){ $h=MainH; if(([HK]::IsIconic($h)) -or ((FG) -ne $sf.Id)){ $fp=FG; $r=Front; L "ep $Ep : StreamFab was not in front before $why (foreground pid $fp), brought it back: $(if($r){'ok'}else{'FAILED'})"; return $r }; return $true }
$DNid='StreamMainWnd.FabDialogExClass.content.widgetBody.widget.content.widget_bottom.widget_btn.widget_submissionButtons.pushButton_downloadNow'

$Ep = 0
function Updater { try { & pwsh -NoProfile -File 'C:\Users\Angus Hui\Scripts\HKTV-Updater.ps1' -LogPath $Log | Out-Null } catch {} }
function CurUrl { $a = ById 'StreamMainWnd.widget_Main.widgetRight.stackedWidget.pageBrower.tabWidget.browserChromeHost.StreamNavigateBar.widgetEdit.lineEdit'; try { return [string]$a.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } catch { return '' } }
function OpenUrl([string]$u) {
  Updater
  $home_ = ById 'StreamMainWnd.widget_Main.widgetLeft.widgetNavigate.scrollArea.qt_scrollarea_viewport.scrollAreaWidgetContents.widgetTop.pushButtonBrower'
  if ($home_) { try { Inv $home_ } catch {} ; Start-Sleep 3 }
  Front | Out-Null
  $a = ById 'StreamMainWnd.widget_Main.widgetRight.stackedWidget.pageBrower.tabWidget.browserChromeHost.StreamNavigateBar.widgetEdit.lineEdit'
  if (-not $a) { L 'address bar not found'; return $false }
  $a.SetFocus(); $a.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($u); Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
  return $true
}
function PickEpisode([int]$n) {
  # show page lists episodes as hyperlinks "播放中 46:03 第2集 ..." / "1:00:06 第1集 ..."; click the one for episode n unless it is already playing
  $hc = New-Object System.Windows.Automation.PropertyCondition($UA::ControlTypeProperty, [System.Windows.Automation.ControlType]::Hyperlink)
  for ($try = 1; $try -le 6; $try++) {
    $cur = $null; $want = $null
    foreach ($h in $R.FindAll([System.Windows.Automation.TreeScope]::Descendants, $hc)) { $nm = [string]$h.Current.Name
      if ($nm -match ('第\s*' + $n + '\s*集')) { if ($nm -match '播放中') { $cur = $h } elseif (-not $want) { $want = $h } } }
    if ($cur) { L "episode $n is already the one playing on the page"; return $true }
    if ($want) { L "opening episode $n from the episode list: '$([string]$want.Current.Name)'"; try { Inv $want } catch { $r = $want.Current.BoundingRectangle; [HK]::Click([int]($r.X + $r.Width/2), [int]($r.Y + $r.Height/2)) }; Start-Sleep 12; return $true }
    $tab = $R.FindFirst([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition($UA::NameProperty, '集數')))
    if ($tab) { try { Inv $tab } catch { ClickEl $tab } }
    Start-Sleep 5
  }
  L "episode $n not found on the page"; return $false
}
function FindMpd { $m = $R.FindFirst([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition($UA::ClassNameProperty, 'M3U8AnalyzeButton'))); if ($m -and ($m.Current.IsOffscreen -or $m.Current.BoundingRectangle.Width -le 0)) { $m = $null }; return $m }


$UA=[System.Windows.Automation.AutomationElement]
function ClickEl($e){ Pop 'click'; EnsureFront 'click' | Out-Null; $r=$e.Current.BoundingRectangle; [HK]::Click([int]($r.X+$r.Width/2),[int]($r.Y+$r.Height/2)) }  # top-level copy: sign-in runs before Start-Item defines its own ClickEl
# ---- viu.tv sign-in (Angus 16 Dec 2026 1:58 PM PT: sign-in automation like myTV SUPER; replaces "never sign in to viu.tv") ----
# Flow seen 16 Dec 2026 in StreamFab: header top-right Text "登入" inside a clickable Group (Invoke) -> modal "登入 ViuTV" with buttons
# 連結 Facebook 帳戶 / 使用 Apple 登入 / 電郵登入 / 以電郵登記 -> 電郵登入 -> Edit "email" (請輸入電郵地址), Edit "password" (請輸入密碼), Button 登入, Button 忘記密碼.
# Credential: Windows Credential Manager generic credential HKTV-ViuTV (saved by Angus with Save-ViuTV-Cred.ps1). Password never printed or logged.
Add-Type @'
using System;using System.Runtime.InteropServices;
public class VCRD{
[StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] public struct CREDENTIAL{public int Flags;public int Type;public string TargetName;public string Comment;public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;public int CredentialBlobSize;public IntPtr CredentialBlob;public int Persist;public int AttributeCount;public IntPtr Attributes;public string TargetAlias;public string UserName;}
[DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool CredRead(string target,int type,int flags,out IntPtr cred);
[DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
}
'@
function ViuCredExists { $p=[IntPtr]::Zero; $ok=[VCRD]::CredRead('HKTV-ViuTV',1,0,[ref]$p); if($ok){ [VCRD]::CredFree($p) }; return $ok }
function VEls { $sf2=Get-Process StreamFab64 -ErrorAction SilentlyContinue | Select-Object -First 1; if(-not $sf2){ return @() }; $w=$R.FindFirst([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition($UA::ProcessIdProperty,$sf2.Id))); if(-not $w){ return @() }; return @($w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)) }
function VVis($e){ try{ $b=$e.Current.BoundingRectangle; return (-not $e.Current.IsOffscreen) -and $b.Width -gt 0 -and $b.Height -gt 0 }catch{ return $false } }
function VFind([string]$pattern,[string]$type=''){ foreach($e in (VEls)){ if(-not (VVis $e)){ continue }; $n=$e.Current.Name; if(-not $n){ continue }; if($type -and $e.Current.ControlType.ProgrammaticName -ne "ControlType.$type"){ continue }; if($n.Trim() -match $pattern){ return $e } }; return $null }
function VFindAid([string]$aid,[string]$type='Edit'){ foreach($e in (VEls)){ if((VVis $e) -and $e.Current.AutomationId -eq $aid -and $e.Current.ControlType.ProgrammaticName -eq "ControlType.$type"){ return $e } }; return $null }
function VInvoke($e){ try{ $e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); return $true }catch{ try{ ClickEl $e; return $true }catch{ return $false } } }
function VChallenge { $hit=@(VEls | Where-Object { (VVis $_) -and $_.Current.Name -and $_.Current.Name -match '驗證碼|驗証碼|一次性|verification code|one-time|OTP|captcha|CAPTCHA|滑塊|安全驗證|輸入驗證|短訊|SMS|電郵驗證|驗證電郵|Passkey|通行密鑰|雙重|兩步|reCAPTCHA|robot' } | ForEach-Object { $_.Current.Name.Trim() }); if($hit.Count){ return ($hit | Select-Object -First 3) -join ' / ' }; return $null }
function VLocked { return [bool](VFind '登入以解鎖此集') }
# signed out = header shows 登入 (and no sign-in modal open). Signed in = header 登入 gone.
function VSignedOut { $t=VFind '^登入$' 'Text'; return [bool]$t }
function VCloseModal { $x=VFind '^(Close|關閉|close)$' 'Button'; if($x){ VInvoke $x | Out-Null; Start-Sleep 2 } else { try{ [System.Windows.Forms.SendKeys]::SendWait('{ESC}') }catch{} } }

# Returns: 'signed-in' | 'credential missing' | 'challenge: ...' | 'unknown: ...' | 'failed: ...'
function Sign-InViuTV {
  if (-not (VLocked) -and -not (VSignedOut)) { L 'sign-in: viu.tv already signed in'; return 'signed-in' }
  if (-not (ViuCredExists)) { L 'sign-in: credential missing (HKTV-ViuTV not in Windows Credential Manager)'; return 'credential missing' }
  $c=VChallenge; if($c){ return "challenge: $c" }
  Front | Out-Null
  if (-not (VFindAid 'email') -and -not (VFind '^電郵登入$' 'Button')) {
    $t=VFind '^登入$' 'Text'; if(-not $t){ $t=VFind '^(登記 / 登入|登記/登入|登記 ／ 登入)$' }
    if(-not $t){ return 'unknown: header 登入 not found' }
    $par=[System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($t)
    if(-not (VInvoke $par)){ return 'unknown: could not open the 登入 dialog' }
    $b=$null; for($k=0;$k -lt 10 -and -not $b;$k++){ Start-Sleep 1; $b=VFind '^電郵登入$' 'Button' }
    if(-not $b){ $c=VChallenge; if($c){ return "challenge: $c" }; return 'unknown: 電郵登入 button not found in the 登入 ViuTV dialog' }
  }
  if (-not (VFindAid 'email')) { $b=VFind '^電郵登入$' 'Button'; if(-not (VInvoke $b)){ return 'unknown: could not click 電郵登入' } }
  $uEd=$null; $pEd=$null
  for($k=0;$k -lt 10 -and -not ($uEd -and $pEd);$k++){ Start-Sleep 1; $uEd=VFindAid 'email'; $pEd=VFindAid 'password' }
  if(-not ($uEd -and $pEd)){ $c=VChallenge; if($c){ return "challenge: $c" }; return 'unknown: email/password fields not found' }
  $c=VChallenge; if($c){ return "challenge: $c" }
  # read credential (same way as HKTV-Login.ps1)
  $p=[IntPtr]::Zero
  if(-not [VCRD]::CredRead('HKTV-ViuTV',1,0,[ref]$p)){ return 'credential missing' }
  $user=$null; $pw=$null; $bytes=$null
  try{
    $cr=[Runtime.InteropServices.Marshal]::PtrToStructure($p,[type][VCRD+CREDENTIAL])
    $user=$cr.UserName
    $bytes=New-Object byte[] $cr.CredentialBlobSize; [Runtime.InteropServices.Marshal]::Copy($cr.CredentialBlob,$bytes,0,$bytes.Length)
    $pw=[Text.Encoding]::Unicode.GetString($bytes)
  } finally { if($bytes){ [Array]::Clear($bytes,0,$bytes.Length) }; [VCRD]::CredFree($p) }
  if(-not $user -or -not $pw){ $pw=$null; return 'credential missing' }
  # 16 Dec 2026 2:26 PM PT fix: the password ended up visible in the email field. Cause: fields were filled with mouse clicks + SendKeys and focus was never checked.
  # Now: set each field directly by UI Automation ValuePattern (no focus needed); fallback types only after confirming that field has keyboard focus.
  function VVal($e){ try{ return [string]$e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value }catch{ return $null } }
  function VClearBoth { foreach($e in @($uEd,$pEd)){ try{ $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('') }catch{} } }
  function VFill($e,[string]$text,[string]$aid){
    try{ $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($text); Start-Sleep -Milliseconds 500; if($aid -eq 'password' -or (VVal $e) -ceq $text){ return $true } }catch{}
    # fallback: focus, confirm focus is on this field, then type
    try{ $e.SetFocus() }catch{ ClickEl $e }
    Start-Sleep -Milliseconds 600
    $fe=$UA::FocusedElement
    if(-not $fe -or $fe.Current.AutomationId -ne $aid){ return $false }
    $esc=-join ($text.ToCharArray() | ForEach-Object { if('+^%~(){}[]'.Contains([string]$_)){ '{'+$_+'}' } else { [string]$_ } })
    [System.Windows.Forms.SendKeys]::SendWait('^a'); [System.Windows.Forms.SendKeys]::SendWait($esc); $esc=$null
    Start-Sleep -Milliseconds 400
    return $true
  }
  if(-not $user.Contains('@')){ $pw=$null; $user=$null; return 'failed: saved user name is not an email address; nothing typed' }
  $okU=$false; $okP=$false
  try{
    VClearBoth
    $okU = VFill $uEd $user 'email'
    if($okU){ $okP = VFill $pEd $pw 'password' }
  } finally { $pw=$null; $user=$null; [GC]::Collect() }
  if(-not $okU){ VClearBoth; L 'sign-in: could not fill the email field safely; fields cleared, nothing submitted'; return 'failed: could not fill the email field safely (fields cleared)' }
  if(-not $okP){ VClearBoth; L 'sign-in: could not fill the password field safely; fields cleared, nothing submitted'; return 'failed: could not fill the password field safely (fields cleared)' }
  # verify before submit: email field holds an email address, password field is not empty. Values are never printed or logged.
  $ev = VVal $uEd; $pv = VVal $pEd
  $emailOK = ($null -ne $ev) -and $ev.Contains('@')
  $pwOK = ($null -eq $pv) -or ($pv.Length -gt 0)
  L "sign-in: pre-submit check email field contains @: $emailOK; password field non-empty: $pwOK"
  $ev=$null; $pv=$null
  if(-not $emailOK -or -not $pwOK){ VClearBoth; return 'failed: pre-submit check failed (email field lacks @ or password empty); fields cleared, nothing submitted' }
  L 'sign-in: credential entered (user and password not logged)'
  Start-Sleep 1
  $sub=$null; foreach($x in (VEls)){ if((VVis $x) -and $x.Current.ControlType.ProgrammaticName -eq 'ControlType.Button' -and $x.Current.Name.Trim() -eq '登入'){ $sub=$x; break } }
  if(-not $sub){ return 'unknown: 登入 submit button not found' }
  if(-not $sub.Current.IsEnabled){ return 'failed: 登入 button disabled (fields not accepted)' }
  VInvoke $sub | Out-Null
  $t0=Get-Date
  while(((Get-Date)-$t0).TotalSeconds -lt 40){ Start-Sleep 2
    $c=VChallenge; if($c){ return "challenge: $c" }
    if(-not (VFindAid 'email') -and -not (VSignedOut)){ Start-Sleep 3; L 'sign-in: viu.tv signed in'; return 'signed-in' }
    $err=VFind '錯誤|不正確|無效|incorrect|invalid|未註冊|失敗'
    if($err){ return "failed: site says '$($err.Current.Name.Trim())'" }
  }
  return 'unknown: no signed-in state 40 s after submit'
}
function Stop-Runner([string]$why) { $S.runnerState = 'NEEDS_HELP'; $S | Add-Member -NotePropertyName stopReason -NotePropertyValue $why -Force; $S.heartbeat = Iso (Get-Date); Save-State $S; L "RUNNER STOPPED (NEEDS_HELP): $why"; Disable-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue | Out-Null }


# -SignIn: run the sign-in once by hand (top level). Prints the result.
if ($SignIn) {
  $Ep = 0
  if (-not (ViuCredExists)) { L 'SignIn: credential missing (HKTV-ViuTV not saved yet)'; 'credential missing'; exit 3 }
  $res = Sign-InViuTV
  L "SignIn result: $res"; $res
  if ($res -eq 'signed-in') { exit 0 } else { exit 4 }
}

# returns 'started' or a failure reason
function DlgRoot { $R.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition($UA::ClassNameProperty,'DRMDownLoaderTryOutDialog'))) }
function DlgCtl($sfx){ $d=DlgRoot; if(-not $d){ return $null }; foreach($x in $d.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){ if($x.Current.AutomationId.EndsWith('.'+$sfx)){ return $x } }; return $null }
function CtlVal($e){ try{ return [string]$e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value }catch{ return '' } }
function ClickEl($e){ Pop 'click'; EnsureFront 'click' | Out-Null; $r=$e.Current.BoundingRectangle; [HK]::Click([int]($r.X+$r.Width/2),[int]($r.Y+$r.Height/2)) }
function PopupItems { $res=@(); foreach($p in $R.FindAll([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition($UA::ClassNameProperty,'QComboBoxPrivateContainer')))){ foreach($i in $p.FindAll([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition($UA::ControlTypeProperty,[System.Windows.Automation.ControlType]::ListItem)))){ $b=$i.Current.BoundingRectangle; if($b.Width -gt 0 -and $b.Height -gt 0 -and -not $i.Current.IsOffscreen){ $res+=$i } } }; return $res }
function OpenCombo($cb){ for($t=0;$t -lt 3;$t++){ ClickEl $cb; for($w=0;$w -lt 8;$w++){ Start-Sleep -Milliseconds 400; $it=@(PopupItems); if($it.Count -gt 0){ return $it } } }; return @() }
function CloseCombo { $e=DlgCtl 'labelDownloadSettings'; if($e){ ClickEl $e }; Start-Sleep -Milliseconds 600 }
function TogState($i){ try{ return [string]$i.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState }catch{ return 'n/a' } }
function TickAll($sfx,$what){
  $cb=DlgCtl $sfx; if(-not $cb){ L "ep $Ep : $what combo not found"; return $null }
  $items=@(OpenCombo $cb); if($items.Count -eq 0){ L "ep $Ep : $what list did not open"; return $null }
  $n=0; $on=0
  foreach($i in $items){ $st=TogState $i; if($st -eq 'n/a'){ continue }; $n++
    for($k=0;$k -lt 3 -and $st -ne 'On';$k++){ ClickEl $i; Start-Sleep -Milliseconds 700; $st=TogState $i }
    if($st -eq 'On'){ $on++ } }
  CloseCombo
  $cb=DlgCtl $sfx; $v=CtlVal $cb
  return @{ offered=$n; ticked=$on; value=$v } }
function CancelDlg { $c=DlgCtl 'pushButton_Cancel'; if($c){ try{ $c.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ ClickEl $c } } }

function Start-Item($it) {
  $sf = Get-Process StreamFab64 -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $sf) { return 'StreamFab not running' }
  Set-Variable -Name sf -Value $sf -Scope Script
  $script:startClick = Get-Date
  # never start the same episode twice: if StreamFab already has this episode active or finished since the batch start, do not queue it again
  # (17 Dec 2026 retryfix: decision moved to Dup-Decision, which treats a retry after a recorded failure differently)
  $dup = Dup-Decision $it $S
  if ($dup -eq 'done') { L "$($it.label) : already downloaded earlier; not starting again"; return 'already-done' }
  if ($dup -eq 'active') { L "$($it.label) : already in StreamFab (started earlier); not starting again"; return 'already-active' }
  if (Flag $it 'retryAfterFail') {
    $fr = ''; if ($it.PSObject.Properties['failReason']) { $fr = [string]$it.failReason }
    L "$($it.label) : retry after a failed attempt ($fr); clearing the failed row, then reopening the episode for a fresh key"
    Clear-Leftovers -When "before retry of $($it.label)" -ExceptLabel ([string]$it.label) | Out-Null
  }
  # leftover download dialog from an interrupted start? cancel it first
  if (DlgRoot) { L "$($it.label) : closing a leftover download dialog"; CancelDlg; Start-Sleep 2 }
  if (-not (OpenUrl ([string]$it.url))) { return 'could not open the page' }
  Start-Sleep 15
  if ([int]$it.pickEp -gt 0) { Start-Sleep 25; if (-not (PickEpisode ([int]$it.pickEp))) { return "episode $($it.pickEp) not found on the page" } }
  # signed out? members-only episodes show 登入以解鎖此集 and no MPD button -> sign in with the saved viu.tv login
  Start-Sleep 3
  if ((VLocked) -or (VSignedOut)) {
    L "$($it.label) : viu.tv signed out (lock=$(VLocked), header 登入=$(VSignedOut)); trying sign-in"
    $sr = Sign-InViuTV
    if ($sr -ne 'signed-in') { return "SIGNIN $sr" }
    if (-not (OpenUrl ([string]$it.url))) { return 'could not open the page' }
    Start-Sleep 15
    if ([int]$it.pickEp -gt 0) { Start-Sleep 25; if (-not (PickEpisode ([int]$it.pickEp))) { return "episode $($it.pickEp) not found on the page" } }
    if (VLocked) { return 'SIGNIN failed: lock still shown after sign-in' }
  }
  # wait for the orange MPD button (fresh key), up to ~3 min
  $mpd = $null; $w0 = Get-Date
  while (-not $mpd -and ((Get-Date) - $w0).TotalSeconds -lt 180) { Start-Sleep 5; $mpd = FindMpd; $S.heartbeat = Iso (Get-Date); Save-State $S }
  if (-not $mpd) { return 'MPD button did not appear' }
  L "$($it.label) : MPD button found after $([int]((Get-Date) - $w0).TotalSeconds)s"
  $opened = $false
  for ($j = 0; $j -lt 4 -and -not $opened; $j++) {
    [HK]::HideToasters() | Out-Null; Updater; Front | Out-Null
    $mpd = FindMpd; if (-not $mpd) { Start-Sleep 5; continue }
    $mr = $mpd.Current.BoundingRectangle; [HK]::Click([int]($mr.X + $mr.Width/2), [int]($mr.Y + $mr.Height/2))
    for ($q = 0; $q -lt 10 -and -not $opened; $q++) { Start-Sleep 2; if (ById $DNid) { $opened = $true } }
  }
  if (-not $opened) { return 'download dialog did not open' }
  Start-Sleep 2


  # 16 Dec 2026 2:45 PM PT fix: dialog helpers used to be defined further down INSIDE Start-Item, so on the first
  # (and only) call DlgCtl did not exist yet; the resolution step failed and nothing was logged. Helpers are now top level.
  $optOK=$true; $sumRes=''; $sumAud=''; $sumSub=''
  # resolution: highest height, then highest bitrate
  $rc=DlgCtl 'comboBox_Resolution'
  if(-not $rc){ L "$($it.label) : resolution combo not found"; $optOK=$false } else {
    $rl=@(OpenCombo $rc); $best=$null; $bh=-1; $bb=-1
    foreach($i in $rl){ if($i.Current.Name -match '(\d+)x(\d+)\s*-\s*(\d+)\s*kbps'){ $h=[int]$Matches[2]; $kb=[int]$Matches[3]; if($h -gt $bh -or ($h -eq $bh -and $kb -gt $bb)){ $bh=$h; $bb=$kb; $best=$i } } }
    if(-not $best){ L "$($it.label) : no parsable resolution entries ($($rl.Count) items)"; $optOK=$false; CloseCombo } else {
      $bt=$best.Current.Name; ClickEl $best; Start-Sleep -Milliseconds 900
      if(@(PopupItems).Count -gt 0){ CloseCombo }
      $sumRes=CtlVal (DlgCtl 'comboBox_Resolution'); L "$($it.label) : resolution offered $($rl.Count) entries, wanted '$bt', combo now '$sumRes'"
      if($sumRes -ne $bt){ $optOK=$false } } }
  $a = TickAll 'comboBox_Audio' 'audio'
  if (-not $a) { $optOK = $false } else { $sumAud = $a.value; L "$($it.label) : audio offered $($a.offered), ticked $($a.ticked), combo '$($a.value)'"; $cnt = @($a.value -split ',' | Where-Object { $_.Trim() }).Count; if ($a.offered -lt 1 -or $a.ticked -ne $a.offered -or $cnt -ne $a.offered) { $optOK = $false } }
  $s = TickAll 'comboBox_Subtitle' 'subtitle'   # 16 Dec 2026 fix: no longer accepts 'None' when the list did not open; that left subtitles None
  if (-not $s) { $optOK = $false } else { $sumSub = $s.value; L "$($it.label) : subtitle tracks offered $($s.offered), ticked $($s.ticked), combo '$($s.value)'"; if ($s.offered -gt 0) { $cnt = @($s.value -split ',' | Where-Object { $_.Trim() -and $_.Trim() -ne 'None' }).Count; if ($s.ticked -ne $s.offered -or $cnt -ne $s.offered) { $optOK = $false } } }
  if (-not $optOK) { L "$($it.label) : OPTIONS NOT VERIFIED (res '$sumRes' audio '$sumAud' sub '$sumSub'); cancelling dialog, not downloading"; CancelDlg; Start-Sleep 2; return 'options not verified' }
  L "$($it.label) : options verified: res '$sumRes' | audio '$sumAud' | subtitle '$sumSub'"
  $clickAt = Get-Date
  Inv (ById $DNid)
  # confirm start: a new task for this item appears in the log (analyzing/downloading) or it fails fast
  for ($k = 0; $k -lt 24; $k++) {
    Start-Sleep 5
    foreach ($e in (Log-Lines-Since $clickAt.AddSeconds(-2))) {
      if ($e.l -match 'slot_checkAndStart begin url: "([^"]+)"') { L "$($it.label) : download started ($($Matches[1]))"; $it.startedAt = Iso $clickAt; return 'started' }
      if ($e.l -match 'status transition .*to_name= (analyzing|downloading|waiting)') { L "$($it.label) : download task active"; $it.startedAt = Iso $clickAt; return 'started' }
    }
  }
  $it.startedAt = Iso $clickAt
  return 'started-unconfirmed'
}

function Next-Item {
  $nx = @($items | Where-Object { $_.state -eq 'pending' -or ($_.state -eq 'retry') }) | Select-Object -First 1
  if (-not $nx) {
    $S.runnerState = 'FINISHED'; $S.current = $null; $S.heartbeat = Iso (Get-Date); Save-State $S
    L ("ALL ITEMS ENDED: " + (($items | ForEach-Object { "$($_.label)=$($_.state)" }) -join ', '))
    Save-State $S; Clear-Leftovers -When 'all items ended' | Out-Null   # 16 Dec 2026 clearfix: wrap-up clear before StreamFab is quit
    Disable-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue | Out-Null
    return
  }
  $nx.tries = [int]$nx.tries + 1
  $nx.state = 'starting'; $nx.startedAt = Iso (Get-Date); $S.current = $nx.label; Save-State $S
  L "$($nx.label) : starting (try $($nx.tries)) $($nx.url)"
  $r = Start-Item $nx
  if ($r -like 'SIGNIN *') { $why = $r.Substring(7); if ($why -eq 'credential missing') { $why = 'credential missing (HKTV-ViuTV not saved; Angus runs Save-ViuTV-Cred.ps1)' }
    $nx.state = 'retry'; $nx.tries = [int]$nx.tries - 1; Stop-Runner "sign-in problem on $($nx.label): $why"; return }
  if ($r -eq 'already-done') { $nx.state = 'done'; $nx.endedAt = Iso (Get-Date); $nx | Add-Member -NotePropertyName retryAfterFail -NotePropertyValue $false -Force; L "$($nx.label) : DONE (already downloaded)" }
  elseif ($r -eq 'already-active') { $nx | Add-Member -NotePropertyName retryAfterFail -NotePropertyValue $false -Force; $nx.state = 'downloading'; $nx.startedAt = Iso (Get-Date); L "$($nx.label) : downloading (already started earlier)" }
  elseif ($r -eq 'started' -or $r -eq 'started-unconfirmed') { $nx | Add-Member -NotePropertyName retryAfterFail -NotePropertyValue $false -Force; $nx.state = 'downloading'; L "$($nx.label) : $r" }
  else {
    L "$($nx.label) : start failed: $r"
    if ([int]$nx.tries -lt $MaxTries) { $nx.state = 'retry' } else { $nx.state = 'failed'; $nx.reason = "start failed: $r"; $nx.endedAt = Iso (Get-Date) }
  }
  $S.heartbeat = Iso (Get-Date); Save-State $S
}

$cur = @($items | Where-Object { $_.state -eq 'downloading' }) | Select-Object -First 1
if ($cur) {
  $rr = Item-Result $cur
  if ($rr.res -eq 'done') { $cur.state = 'done'; $cur.endedAt = Iso (Get-Date); L "$($cur.label) : DONE"; Save-State $S; Next-Item }
  elseif ($rr.res -eq 'failed') {
    L "$($cur.label) : FAILED: $($rr.reason)"
    if ([int]$cur.tries -lt $MaxTries) { $cur | Add-Member -NotePropertyName retryAfterFail -NotePropertyValue $true -Force; $cur | Add-Member -NotePropertyName failReason -NotePropertyValue ([string]$rr.reason) -Force; $cur.state = 'retry'; Save-State $S; Next-Item }   # 17 Dec 2026 retryfix: failure recorded before Next-Item resets startedAt   # one retry with a fresh key, later (after the others) would reorder; retry now
    else { $cur.state = 'failed'; $cur.reason = $rr.reason; $cur.endedAt = Iso (Get-Date); Save-State $S; Next-Item }
  }
  else {
    $mins = ((Get-Date) - [datetimeoffset]::Parse([string]$cur.startedAt).LocalDateTime).TotalMinutes
    if ($mins -gt 150) { $cur.state = 'failed'; $cur.reason = 'no finish after 150 min'; $cur.endedAt = Iso (Get-Date); L "$($cur.label) : giving up after 150 min"; Save-State $S; Next-Item }
  }
} else {
  $starting = @($items | Where-Object { $_.state -eq 'starting' })
  # 16 Dec 2026 fix: the tick lock means no other tick is running, so a 'starting' item here belongs to a tick that ended
  # without finishing the start. Resume it on this tick instead of waiting 15 min.
  foreach ($st in $starting) {
    $age = ((Get-Date) - [datetimeoffset]::Parse([string]$st.startedAt).LocalDateTime).TotalMinutes
    L "$($st.label) : start did not finish in the previous tick (state starting for $([int]$age) min); resuming"
    if ([int]$st.tries -lt $MaxTries) { $st.state = 'retry' } else { $st.state = 'failed'; $st.reason = 'start interrupted'; $st.endedAt = Iso (Get-Date) }
  }
  $starting = @()
  foreach ($st in $starting) { if (((Get-Date) - [datetimeoffset]::Parse([string]$st.startedAt).LocalDateTime).TotalMinutes -gt 15) { L "$($st.label) : start was interrupted"; if ([int]$st.tries -lt $MaxTries) { $st.state = 'retry' } else { $st.state = 'failed'; $st.reason = 'start interrupted' }; $starting = @() } }
  if (-not $starting.Count) { Next-Item }
}
if ($S) { $S.heartbeat = Iso (Get-Date); Save-State $S }
} finally { if ($lock) { $lock.Close() } }
