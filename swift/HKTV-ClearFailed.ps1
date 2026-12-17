# HKTV-ClearFailed.ps1 - IT Lead, 13 Dec 2026 (Angus 12 Dec 2026 11:13 PM PT: at the start of each new StreamFab batch, delete leftover failed entries from StreamFab's Downloads list).
# Drives the StreamFab 7.0.6.x window on the Angus-SWIFT laptop by UI (Windows OCR to read each row's status, mouse click on that row's trash icon, UI Automation to press "Delete" in the "Delete Task" dialog).
# It touches ONLY the Downloading tab (entries that are not finished). A row is removed only when its status text is "Ready to Download" or contains Fail/Error. Rows that look active (percent, Downloading, Analyzing, Merging, speed...) are skipped.
# The dialog's Pause and Cancel buttons are never pressed. Downloaded video files are never touched (the dialog has no delete-files option; the Downloaded tab is not touched).
# StreamFab must already be running (HKTV-Batch.ps1 launches it). -ListOnly = read and report, change nothing.
# Output: one JSON line  {"ok":..,"before":N,"cleared":N,"after":N,"listed":[..],"skipped":[..],"msg":".."}   (before/after = Total shown on the group headers)
# 13 Dec 2026 listclean (Angus 7:02 PM PT): (1) the Downloading clear now maximises the StreamFab window first, reads status texts by their words
# (not only a fixed x band), looks again before trying to expand, logs the OCR text when rows cannot be read, and never removes a failed/Ready row
# whose title is an episode of the batch running now (titles from -ProtectTitlesFile; row titles from StreamFab's taskdata, read-only).
# (2) New -DownloadedList / -ClearDownloaded [-DryRun]: hands over to HKTV-DownloadedList.ps1 (Downloaded tab = history of finished downloads).
# Rollback: HKTV-ClearFailed.ps1.bak-20261213-listclean.
param([switch]$DownloadedList,[switch]$ClearDownloaded,[switch]$DryRun,[string]$ProtectTitlesFile,[string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log',[switch]$ListOnly,[int]$MaxDelete=40)
$ErrorActionPreference='Stop'
function L($m){ Add-Content -Path $LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),"clearfailed: $m") -Encoding utf8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;using System.Text;using System.Runtime.InteropServices;
public class CFW{
 public delegate bool EP(IntPtr h,IntPtr l);
 [DllImport("user32.dll")]static extern bool EnumWindows(EP e,IntPtr l);
 [DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
 [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
 public static IntPtr Find(uint pid){IntPtr best=IntPtr.Zero;int ba=0;EnumWindows((h,x)=>{if(IsWindowVisible(h)){uint p;GetWindowThreadProcessId(h,out p);if(p==pid){var t=new StringBuilder(256);GetWindowText(h,t,256);RECT r;GetWindowRect(h,out r);int a=(r.R-r.L)*(r.B-r.T);if(t.ToString()=="StreamFab"&&a>ba){ba=a;best=h;}}}return true;},IntPtr.Zero);return best;}
 public struct RECT{public int L,T,R,B;}
 [DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out RECT r);
 [DllImport("user32.dll")]public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint f);
 [DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);
 [DllImport("user32.dll")]public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")]public static extern bool IsZoomed(IntPtr h);
 [DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")]public static extern void mouse_event(int f,int x,int y,int d,IntPtr e);
 public static void Move(int x,int y){SetCursorPos(x-25,y-10);System.Threading.Thread.Sleep(120);SetCursorPos(x,y);System.Threading.Thread.Sleep(500);}
 public static void Click(int x,int y){Move(x,y);mouse_event(2,0,0,0,IntPtr.Zero);System.Threading.Thread.Sleep(70);mouse_event(4,0,0,0,IntPtr.Zero);System.Threading.Thread.Sleep(300);}
}
'@
[CFW]::SetProcessDPIAware() | Out-Null
$ocrScript=@'
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -like 'IAsyncOperation*' })[0]
function Await($op, [Type]$t) { $task = $asTask.MakeGenericMethod($t).Invoke($null, @($op)); $task.Wait(); $task.Result }
$f = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($env:HKTV_OCR_PATH)) ([Windows.Storage.StorageFile])
$s = Await ($f.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$d = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($s)) ([Windows.Graphics.Imaging.BitmapDecoder])
$b = Await ($d.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
$e = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
$r = Await ($e.RecognizeAsync($b)) ([Windows.Media.Ocr.OcrResult])
foreach ($l in $r.Lines) {
  $x1 = ($l.Words | ForEach-Object { $_.BoundingRect.X } | Measure-Object -Minimum).Minimum
  $y1 = ($l.Words | ForEach-Object { $_.BoundingRect.Y } | Measure-Object -Minimum).Minimum
  $x2 = ($l.Words | ForEach-Object { $_.BoundingRect.X + $_.BoundingRect.Width } | Measure-Object -Maximum).Maximum
  $y2 = ($l.Words | ForEach-Object { $_.BoundingRect.Y + $_.BoundingRect.Height } | Measure-Object -Maximum).Maximum
  ([int]$x1).ToString() + [char]9 + ([int]$y1) + [char]9 + ([int]$x2) + [char]9 + ([int]$y2) + [char]9 + $l.Text
}
$s.Dispose()
'@
$ps51=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$png=Join-Path $env:TEMP 'hktv-clearfailed.png'
$res=[ordered]@{ok=$false;before=$null;cleared=0;after=$null;listed=@();skipped=@();msg=''}
function Done{ try{ Remove-Item $png -Force -EA SilentlyContinue }catch{}; ($res | ConvertTo-Json -Compress -Depth 4); exit 0 }
function SFProc{ Get-Process StreamFab64 -EA SilentlyContinue | ? { $_.MainWindowHandle -ne 0 } | select -First 1 }
function Ui($procId){ $root=[System.Windows.Automation.AutomationElement]::RootElement
  $c=New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$procId)
  $root.FindAll([System.Windows.Automation.TreeScope]::Children,$c) }
function FindById($procId,[string]$suffix){   # first descendant whose AutomationId ends with $suffix and is on screen
  foreach($w in (Ui $procId)){ foreach($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){ $id=$e.Current.AutomationId; if($id -and $id.EndsWith($suffix) -and -not $e.Current.IsOffscreen -and $e.Current.BoundingRectangle.Width -gt 0){ return $e } } }
  return $null }
function ClickEl($e){ $r=$e.Current.BoundingRectangle; [CFW]::Click([int]($r.X+$r.Width/2),[int]($r.Y+$r.Height/2)) }
function Shoot($p){ $h=[CFW]::Find([uint32]$p.Id); if($h -eq [IntPtr]::Zero){ $h=$p.MainWindowHandle }; $rc=New-Object CFW+RECT; [CFW]::GetWindowRect($h,[ref]$rc) | Out-Null
  $ww=$rc.R-$rc.L; $hh=$rc.B-$rc.T; if($ww -lt 300 -or $hh -lt 300){ return $null }
  $bmp=New-Object System.Drawing.Bitmap $ww,$hh; $g=[System.Drawing.Graphics]::FromImage($bmp); $dc=$g.GetHdc(); [CFW]::PrintWindow($h,$dc,2) | Out-Null; $g.ReleaseHdc($dc); $g.Dispose(); $bmp.Save($png); $bmp.Dispose()
  return @{L=$rc.L;T=$rc.T;W=$ww;H=$hh} }
function Ocr{ $env:HKTV_OCR_PATH=$png
  $raw=& $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ocrScript))) 2>$null
  $o=@(); foreach($ln in $raw){ $q=("$ln" -split "\t",5); if($q.Count -eq 5){ $o+=[pscustomobject]@{x1=[int]$q[0];y1=[int]$q[1];x2=[int]$q[2];y2=[int]$q[3];t=$q[4].Trim();yc=([int]$q[1]+[int]$q[3])/2} } }
  return $o }
$delRx='(?i)^(ready\s*to\s*download|.*fail.*|.*error.*)$'
$protect=@(); if($ProtectTitlesFile -and (Test-Path -LiteralPath $ProtectTitlesFile)){ $protect=@(Get-Content -LiteralPath $ProtectTitlesFile -Encoding utf8 | ? { $_.Trim() } | % { $_.Trim() }) }
function TaskTitles{   # titles of the Downloading-list entries in list order, from StreamFab's taskdata file (read-only)
  $out=@(); try{ $raw=[IO.File]::ReadAllText('C:\Users\Angus Hui\AppData\Roaming\StreamFab\StreamFab\taskdata\DRM MPD'); foreach($m in [regex]::Matches($raw,'"strTitle":"((?:[^"\\]|\\.)*)"')){ $out+=$m.Groups[1].Value } }catch{}
  return $out }
function EpKey([string]$t){ if($t -match '第\s*(\d+)\s*集\s*-?\s*(.+?)\s*-\s*myTV'){ return ('ep'+$matches[1]+'|'+$matches[2].Trim()) }; return $null }
function LabelKey([string]$l){   # 16 Dec 2026 clearfix: ViuTV batch labels, e.g. "Chill Club 294" or "悠長假期 ep 2" -> show + episode
  if($l -match '^(.+?)\s+(?:[Ee][Pp]\.?\s*)?(\d+)\s*$'){ return @{show=(NormT $matches[1]); ep=[int]$matches[2]} }
  return @{show=(NormT $l); ep=$null} }
function LabelMatch([string]$title,[string]$label){
  $lk=LabelKey $label; if(-not $lk.show -or $lk.show.Length -lt 2){ return $false }
  if(-not (NormT $title).Contains($lk.show)){ return $false }
  if($null -ne $lk.ep){ $m=[regex]::Match($title,'第\s*0*(\d+)\s*[集話话]'); if($m.Success -and [int]$m.Groups[1].Value -ne $lk.ep){ return $false } }
  return $true }
function IsProtected([string]$title){ if(-not $title -or -not $protect.Count){ return $false }; $k=EpKey $title; foreach($pl in $protect){ if(LabelMatch $title $pl){ return $true } }; foreach($pp in $protect){ if($k -and (EpKey $pp) -eq $k){ return $true }; if($title.Trim() -eq $pp){ return $true } }; return $false }
$statusRx='(?i)(ready\s*to\s*download|downloading|fail|error|paused|waiting|queued|analy|merg|convert|stopped)'
# ---- 16 Dec 2026 clearfix (IT Lead, Angus ~7:51 PM PT): the trash click used fixed offsets (x = window right - 61, y = status text + 38).
# On the 3840x2400 screen the row's trash icon sits ~150 px left of the window's right edge and at the row's vertical centre, below the
# status text, and the icons only show while the mouse is over the row. Fix: find the row with UI Automation (tree items of the
# Downloading list), hover the row's right side at its vertical centre, find the icons by pixels, click the RIGHTMOST icon (trash; the
# play/start icon is to its left), and check the Delete Task dialog names the same title before pressing Delete. Same for the group chevron.
function TreeRows{   # tree items of the Downloading list, top to bottom: the first is the group header, the rest are entry rows
  $p=SFProc; if(-not $p){ return @() }
  $tv=$null
  foreach($w in (Ui $p.Id)){ foreach($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){ if("$($e.Current.AutomationId)".EndsWith('treeview_task_queue')){ $tv=$e; break } }; if($tv){ break } }
  if(-not $tv){ return @() }
  $out=@()
  foreach($e in $tv.FindAll([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.Condition]::TrueCondition)){ $r=$e.Current.BoundingRectangle; if($r.Width -gt 0 -and $r.Height -gt 0){ $out+=[pscustomobject]@{top=[int]$r.Y;bottom=[int]($r.Y+$r.Height);left=[int]$r.X;right=[int]($r.X+$r.Width);h=[int]$r.Height} } }
  return @($out | sort top) }
function RowFor($S,$yc){ $sy=[int]$S.win.T+[int]$yc; $rows=@(TreeRows); if($rows.Count -lt 2){ return $null }
  $hit=@($rows | select -Skip 1 | ? { $sy -ge $_.top -and $sy -lt $_.bottom }) | select -First 1; return $hit }
function LoadBmp{ $b=[System.Drawing.Bitmap]::FromFile($png); return $b }
function IconClusters($bmp,[int]$x1,[int]$x2,[int]$y1,[int]$y2){   # groups of dark (icon) pixels by x, left to right
  $cols=@{}
  for($y=[math]::Max(0,$y1); $y -le [math]::Min($bmp.Height-1,$y2); $y+=2){ for($x=[math]::Max(0,$x1); $x -le [math]::Min($bmp.Width-1,$x2); $x++){ $c=$bmp.GetPixel($x,$y); if($c.R -lt 195 -and $c.G -lt 195 -and $c.B -lt 195){ $cols[$x]=1 } } }
  $xs=@($cols.Keys | % { [int]$_ } | sort); $cl=@(); if(-not $xs.Count){ return @() }
  $st=$xs[0]; $pv=$xs[0]
  for($i=1;$i -lt $xs.Count;$i++){ $x=$xs[$i]; if($x -gt $pv+14){ $cl+=[pscustomobject]@{a=$st;b=$pv;c=[int](($st+$pv)/2)}; $st=$x }; $pv=$x }
  $cl+=[pscustomobject]@{a=$st;b=$pv;c=[int](($st+$pv)/2)}
  return @($cl | ? { ($_.b-$_.a) -ge 6 }) }
function Hover($x,$y){ [CFW]::Move([int]$x,[int]$y) }
function FindRowTrash($S,$row){   # hover the row, then locate its trash icon; returns @{x;y} in screen coords or $null
  $cy=[int](($row.top+$row.bottom)/2); if($cy -gt $S.win.T+$S.win.H-12){ $cy=[int](($row.top+$S.win.T+$S.win.H-12)/2) }
  $hx=[int]($row.right-($row.right-$row.left)*0.045)
  Hover $hx $cy; Start-Sleep -Milliseconds 700
  $S2=State; $bmp=LoadBmp
  try{
    $band=[int]($row.h*0.42)
    $cl=@(IconClusters $bmp ([int]($row.right-($row.right-$row.left)*0.16)-$S2.win.L) ([int]($row.right-8-$S2.win.L)) ([int]($cy-$band-$S2.win.T)) ([int]($cy+$band-$S2.win.T)))
    if(-not $cl.Count){ L "no icons found on the hovered row (row right $($row.right), centre y $cy)"; return $null }
    $t=$cl[-1]
    L ("hovered row y $($row.top)-$($row.bottom): icon clusters at x " + (($cl | % { $_.c + $S2.win.L }) -join ',') + "; trash = rightmost")
    return @{x=[int]($t.c+$S2.win.L);y=$cy}
  } finally { $bmp.Dispose() } }
function FindHeaderChevron($S){   # rightmost icon on the group header row = expand/collapse chevron (never the header trash, which is left of it)
  $rows=@(TreeRows); if(-not $rows.Count){ return $null }
  $hd=$rows[0]; $cy=[int](($hd.top+$hd.bottom)/2)
  Hover ([int]($hd.left+($hd.right-$hd.left)*0.5)) $cy; Start-Sleep -Milliseconds 400
  $S2=State; $bmp=LoadBmp
  try{ $cl=@(IconClusters $bmp ([int]($hd.right-($hd.right-$hd.left)*0.16)-$S2.win.L) ([int]($hd.right-8-$S2.win.L)) ([int]($hd.top+4-$S2.win.T)) ([int]($hd.bottom-4-$S2.win.T)))
    if(-not $cl.Count){ return $null }; return @{x=[int]($cl[-1].c+$S2.win.L);y=$cy} } finally { $bmp.Dispose() } }
function DialogTitle($procId){ $t=$null
  foreach($w in (Ui $procId)){ foreach($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){ $id="$($e.Current.AutomationId)"; if($id.EndsWith('labelDeleteTip') -and -not $e.Current.IsOffscreen){ $t=$e.Current.Name } } }
  return $t }
function DialogFileBox($procId){   # any checkbox in the dialog that talks about deleting files: make sure it is unchecked
  foreach($w in (Ui $procId)){ foreach($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){
    if($e.Current.ControlType.ProgrammaticName -eq 'ControlType.CheckBox' -and "$($e.Current.Name)" -match '(?i)file|檔案|文件' -and "$($e.Current.AutomationId)" -notmatch 'pushButton'){
      try{ $tp=$e.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern); if($tp.Current.ToggleState -ne 'Off'){ $tp.Toggle(); L "unchecked dialog option '$($e.Current.Name)'" } }catch{} } } } }
function CancelDialog($procId){ $c=FindById $procId 'buttonCancel'; if($c){ try{ $c.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ ClickEl $c }; Start-Sleep 1 } }
function NormT([string]$s){ if(-not $s){ return '' }; return (($s -replace '\s','') -replace '[|｜]','').ToLower() }

function State{   # returns win rect, total from group headers, status rows (x ~ 735..800 below the header band), whether any group header was seen
  $p=SFProc; if(-not $p){ throw 'StreamFab window not found' }
  $win=Shoot $p; if(-not $win){ throw 'StreamFab window too small / minimized' }
  $lines=Ocr
  $txt=($lines | % { $_.t }) -join ' '
  $tot=0; $hdr=@(); foreach($m in [regex]::Matches($txt,'(?i)Total:?\s*(\d+)')){ $tot+=[int]$m.Groups[1].Value }
  foreach($l in $lines){ if($l.t -match '(?i)^Total'){ $hdr+=$l } }
  $rows=@($lines | ? { $_.x1 -ge 640 -and $_.y1 -ge 235 -and $_.t -match $statusRx -and $_.t -notmatch '(?i)^(failed|finished|total)\s*:' })   # 16 Dec 2026 clearfix: the group header counter "Failed: 0" is not a row
  $titles=@($lines | ? { $_.y1 -ge 235 -and $_.x1 -ge 380 -and $_.x1 -lt 720 -and $_.t -match '\S' -and $_.t -notmatch $statusRx })
  return @{win=$win;total=$tot;hdr=$hdr;rows=$rows;titles=$titles;lines=$lines;p=$p} }
if($DownloadedList -or $ClearDownloaded){ $a=@(); if($DownloadedList){$a+='-ListOnly'}; if($DryRun){$a+='-DryRun'}; if($ProtectTitlesFile){$a+='-ProtectTitlesFile'; $a+=$ProtectTitlesFile}; $a+='-LogPath'; $a+=$LogPath; & pwsh -NoProfile -File "$PSScriptRoot\HKTV-DownloadedList.ps1" @a; exit $LASTEXITCODE }
try{
  $p=SFProc; if(-not $p){ $res.msg='StreamFab is not running'; Done }
  # make sure the window is visible and in front (never change anything else)
  if([CFW]::IsIconic($p.MainWindowHandle)){ [CFW]::ShowWindow($p.MainWindowHandle,9) | Out-Null; Start-Sleep -Milliseconds 600 }
  if(-not [CFW]::IsZoomed($p.MainWindowHandle)){ [CFW]::ShowWindow($p.MainWindowHandle,3) | Out-Null; Start-Sleep -Milliseconds 800; L 'StreamFab window was not maximized: maximized it (clear)' }
  [CFW]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; Start-Sleep -Milliseconds 500
  # open Downloads > Downloading tab (only if not already shown)
  if(-not (FindById $p.Id 'pageDownloads')){ $e=FindById $p.Id 'pushButtonDownloads'; if(-not $e){ throw 'Downloads button not found' }; ClickEl $e; Start-Sleep -Seconds 2 }
  if(-not (FindById $p.Id 'pageDownloading')){ $e=FindById $p.Id 'buttonDownloading'; if($e){ ClickEl $e; Start-Sleep -Seconds 2 } }
  if(-not (FindById $p.Id 'pageDownloading')){ throw 'Downloading tab not visible' }
  $S=State
  $res.before=$S.total
  $expandTries=0; $fails=0
  while($true){
    $S=State
    if($S.total -eq 0 -and $S.rows.Count -eq 0){ break }   # list empty
    if($S.rows.Count -eq 0 -and $expandTries -lt 2){ $expandTries++; Start-Sleep -Seconds 2; continue }   # rows may not be drawn yet: look again first
    if($S.rows.Count -eq 0){   # group(s) collapsed: expand the first header (chevron at the right end of the header row)
      if($expandTries -ge 5 -or $S.hdr.Count -eq 0){ $res.skipped+="could not read any rows (total=$($S.total); header seen=$($S.hdr.Count); OCR: " + ((($S.lines | ? { $_.y1 -ge 170 }) | % { $_.t }) -join ' / ') + ")"; $res.msg='could not read the Downloading rows'; break }
      $expandTries++; $h=$S.hdr[0]; $cv=FindHeaderChevron $S; if($cv){ L "expanding the group: chevron at $($cv.x),$($cv.y)"; [CFW]::Click($cv.x,$cv.y) } else { L "chevron not found by pixels; old fixed spot"; [CFW]::Click($S.win.L+$S.win.W-61,$S.win.T+[int]$h.yc) }; Start-Sleep -Seconds 1; continue }
    $listed=@($S.rows | % { $_.t }); $res.listed=$listed
    $target=@($S.rows | ? { $_.t -match $delRx } | sort y1 | select -First 1)
    $res.skipped=@($S.rows | ? { $_.t -notmatch $delRx } | % { $_.t })
    if($protect.Count){   # never remove an entry that belongs to the batch running now
      $sorted=@($S.rows | sort y1); $tt=@(TaskTitles); $keep=@()
      foreach($tg in @($sorted | ? { $_.t -match $delRx })){
        $idx=[array]::IndexOf($sorted,$tg); $ti=$null
        if($tt.Count -eq $sorted.Count -and $idx -ge 0){ $ti=$tt[$idx] } else { $ti=(@($S.titles | ? { [math]::Abs($_.yc - $tg.yc) -lt 25 }) | select -First 1).t }
        if(-not $ti -or (IsProtected $ti)){ $keep+=$tg; $res.skipped+="protected (current batch): $ti" } }
      if($keep.Count){ $target=@($S.rows | ? { $_.t -match $delRx -and ($keep -notcontains $_) } | sort y1 | select -First 1) } }
    if(-not $target -or $target.Count -eq 0){ break }
    if($ListOnly -or $DryRun){ $res.cleared=0; break }
    if($res.cleared -ge $MaxDelete){ $res.skipped+="stopped at MaxDelete=$MaxDelete"; break }
    $before=$S.total; $nrows=$S.rows.Count
    $row=RowFor $S $target[0].yc
    if(-not $row){ $fails++; L "could not find the UI Automation row for status '$($target[0].t)' (try $fails)"; if($fails -ge 2){ $res.msg='could not find the list row for the leftover entry'; break }; continue }
    $sortedT=@($S.rows | sort y1); $ttT=@(TaskTitles); $ixT=[array]::IndexOf($sortedT,$target[0]); $wantT=$null
    if($ttT.Count -eq $sortedT.Count -and $ixT -ge 0){ $wantT=$ttT[$ixT] }
    $tp=FindRowTrash $S $row
    if(-not $tp){ $fails++; L "trash icon not found on the row (try $fails)"; if($fails -ge 2){ $res.msg='trash icon not found on the leftover row'; break }; continue }
    [CFW]::Click($tp.x,$tp.y)
    $dlg=$null; for($i=0;$i -lt 10 -and -not $dlg;$i++){ Start-Sleep -Milliseconds 500; $dlg=FindById $p.Id 'buttonDelete' }
    if(-not $dlg){ $fails++; L "no Delete Task dialog after clicking the trash icon at $($tp.x),$($tp.y) (try $fails)"; if($fails -ge 2){ $res.msg='trash icon click did not open the Delete Task dialog'; break }; continue }
    $dt=DialogTitle $p.Id
    if($wantT -and $dt -and (NormT $dt) -ne (NormT $wantT)){ L "Delete Task dialog is for '$dt' but the leftover row is '$wantT': cancelled, nothing deleted"; CancelDialog $p.Id; $res.msg="Delete Task dialog title mismatch ('$dt' vs '$wantT')"; break }
    DialogFileBox $p.Id
    try{ $dlg.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ ClickEl $dlg }
    Start-Sleep -Seconds 2
    $S2=State
    if($S2.total -lt $before -or $S2.rows.Count -lt $nrows){ $res.cleared++; $fails=0; L "removed one entry (status '$($target[0].t)'); total now $($S2.total)" }
    else { $fails++; if($fails -ge 2){ $res.msg='entry count did not drop after Delete'; break } } }
  $S=State; $res.after=$S.total
  if(-not $res.msg){ $res.ok=$true }
}catch{ $res.msg=$_.Exception.Message }
Done
