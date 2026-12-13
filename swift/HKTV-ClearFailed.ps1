# HKTV-ClearFailed.ps1 - IT Lead, 13 Dec 2026 (Angus 12 Dec 2026 11:13 PM PT: at the start of each new StreamFab batch, delete leftover failed entries from StreamFab's Downloads list).
# Drives the StreamFab 7.0.6.x window on the Angus-SWIFT laptop by UI (Windows OCR to read each row's status, mouse click on that row's trash icon, UI Automation to press "Delete" in the "Delete Task" dialog).
# It touches ONLY the Downloading tab (entries that are not finished). A row is removed only when its status text is "Ready to Download" or contains Fail/Error. Rows that look active (percent, Downloading, Analyzing, Merging, speed...) are skipped.
# The dialog's Pause and Cancel buttons are never pressed. Downloaded video files are never touched (the dialog has no delete-files option; the Downloaded tab is not touched).
# StreamFab must already be running (HKTV-Batch.ps1 launches it). -ListOnly = read and report, change nothing.
# Output: one JSON line  {"ok":..,"before":N,"cleared":N,"after":N,"listed":[..],"skipped":[..],"msg":".."}   (before/after = Total shown on the group headers)
param([string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log',[switch]$ListOnly,[int]$MaxDelete=40)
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
function State{   # returns win rect, total from group headers, status rows (x ~ 735..800 below the header band), whether any group header was seen
  $p=SFProc; if(-not $p){ throw 'StreamFab window not found' }
  $win=Shoot $p; if(-not $win){ throw 'StreamFab window too small / minimized' }
  $lines=Ocr
  $txt=($lines | % { $_.t }) -join ' '
  $tot=0; $hdr=@(); foreach($m in [regex]::Matches($txt,'(?i)Total:?\s*(\d+)')){ $tot+=[int]$m.Groups[1].Value }
  foreach($l in $lines){ if($l.t -match '(?i)^Total'){ $hdr+=$l } }
  $rows=@($lines | ? { $_.x1 -ge 700 -and $_.x1 -le 790 -and $_.y1 -ge 235 -and $_.t -notmatch '(?i)^(Total|Finished|Failed)' -and $_.t.Length -ge 3 })
  return @{win=$win;total=$tot;hdr=$hdr;rows=$rows;lines=$lines;p=$p} }
try{
  $p=SFProc; if(-not $p){ $res.msg='StreamFab is not running'; Done }
  # make sure the window is visible and in front (never change anything else)
  if([CFW]::IsIconic($p.MainWindowHandle)){ [CFW]::ShowWindow($p.MainWindowHandle,9) | Out-Null; Start-Sleep -Milliseconds 600 }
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
    if($S.rows.Count -eq 0){   # group(s) collapsed: expand the first header (chevron at the right end of the header row)
      if($expandTries -ge 3 -or $S.hdr.Count -eq 0){ $res.skipped+="could not read any rows (total=$($S.total))"; break }
      $expandTries++; $h=$S.hdr[0]; [CFW]::Click($S.win.L+963,$S.win.T+[int]$h.yc); Start-Sleep -Seconds 1; continue }
    $listed=@($S.rows | % { $_.t }); $res.listed=$listed
    $target=@($S.rows | ? { $_.t -match $delRx } | sort y1 | select -First 1)
    $res.skipped=@($S.rows | ? { $_.t -notmatch $delRx } | % { $_.t })
    if(-not $target -or $target.Count -eq 0){ break }
    if($ListOnly){ $res.cleared=0; break }
    if($res.cleared -ge $MaxDelete){ $res.skipped+="stopped at MaxDelete=$MaxDelete"; break }
    $before=$S.total; $nrows=$S.rows.Count
    $ty=$S.win.T+[int]$target[0].yc+38; $tx=$S.win.L+963
    [CFW]::Click($tx,$ty)
    $dlg=$null; for($i=0;$i -lt 10 -and -not $dlg;$i++){ Start-Sleep -Milliseconds 500; $dlg=FindById $p.Id 'buttonDelete' }
    if(-not $dlg){ $fails++; L "no Delete Task dialog after clicking the trash icon (try $fails)"; if($fails -ge 2){ $res.msg='trash icon click did not open the Delete Task dialog'; break }; continue }
    try{ $dlg.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ ClickEl $dlg }
    Start-Sleep -Seconds 2
    $S2=State
    if($S2.total -lt $before -or $S2.rows.Count -lt $nrows){ $res.cleared++; $fails=0; L "removed one entry (status '$($target[0].t)'); total now $($S2.total)" }
    else { $fails++; if($fails -ge 2){ $res.msg='entry count did not drop after Delete'; break } } }
  $S=State; $res.after=$S.total
  if(-not $res.msg){ $res.ok=$true }
}catch{ $res.msg=$_.Exception.Message }
Done
