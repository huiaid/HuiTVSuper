# HKTV-Updater.ps1 - IT Lead, 11 Dec 2026 (Angus 9:34 AM PT: whenever the StreamFab Updater dialog appears, click "Skip this version", never Update Now or Cancel).
# Finds the updater window (process StreamUpdate, or any visible window titled LiveUpdate), presses ONLY the "Skip this version" button
# (UI Automation first, Windows OCR + mouse click as fallback). Never presses Update Now, Cancel or the X. If the button cannot be found it logs that and leaves the dialog alone.
# Prints the number of dialogs dismissed. Called by HKTV-Batch.ps1 (each tick + after StreamFab launch) and HKTV-Popups.ps1. -Probe = find and report only, no click.
param([string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log',[switch]$Probe)
$ErrorActionPreference='SilentlyContinue'
function L($m){ Add-Content -Path $LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;using System.Text;using System.Collections.Generic;using System.Runtime.InteropServices;
public class HKUMin{ [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h); }
public class HKU{
 public struct RECT{public int L,T,R,B;}
 public delegate bool EP(IntPtr h,IntPtr l);
 [DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
 [DllImport("user32.dll")]static extern bool EnumWindows(EP e,IntPtr l);
 [DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
 [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out RECT r);
 [DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")]public static extern void mouse_event(int f,int x,int y,int d,IntPtr e);
 public class Win{public IntPtr H;public string Title;public uint Pid;public RECT R;}
 public static List<Win> All(){var l=new List<Win>();EnumWindows((h,x)=>{if(IsWindowVisible(h)){var t=new StringBuilder(256);GetWindowText(h,t,256);uint p;GetWindowThreadProcessId(h,out p);RECT r;GetWindowRect(h,out r);l.Add(new Win{H=h,Title=t.ToString(),Pid=p,R=r});}return true;},IntPtr.Zero);return l;}
 public static void Click(int x,int y){SetCursorPos(x-30,y-15);System.Threading.Thread.Sleep(80);SetCursorPos(x,y);mouse_event(1,1,0,0,IntPtr.Zero);mouse_event(1,-1,0,0,IntPtr.Zero);System.Threading.Thread.Sleep(250);mouse_event(2,0,0,0,IntPtr.Zero);System.Threading.Thread.Sleep(70);mouse_event(4,0,0,0,IntPtr.Zero);}
}
'@
[HKU]::SetProcessDPIAware() | Out-Null
$skipRx='(?i)^\s*skip\s+this\s+version\s*$'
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
$suPids=@(Get-Process StreamUpdate -EA SilentlyContinue | ForEach-Object { $_.Id })
$dlgs=@([HKU]::All() | Where-Object { ($suPids -contains [int]$_.Pid) -or $_.Title -eq 'LiveUpdate' } | Where-Object { ($_.R.R-$_.R.L) -gt 50 -and ($_.R.B-$_.R.T) -gt 50 })
$done=0
foreach($w in $dlgs){
  $updH=[IntPtr]$w.H   # 26 Dec 2026: $w gets overwritten later because $W (dialog width) is the same variable
  $pn=try{ (Get-Process -Id $w.Pid -ErrorAction Stop).ProcessName }catch{ '?' }
  if($pn -notin 'StreamUpdate','StreamFab64'){ continue }   # a window titled LiveUpdate must belong to the StreamFab updater
  $how=$null
  # 1) UI Automation: the button named "Skip this version" only
  try{ $ae=[System.Windows.Automation.AutomationElement]::FromHandle($w.H)
    if($ae){ $btn=$null
      foreach($b in $ae.FindAll([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button)))){ if($b.Current.Name -match $skipRx){ $btn=$b; break } }
      if($btn){ if($Probe){ L "UPDATER probe: found 'Skip this version' by UIA in $pn '$($w.Title)'"; $done++; continue }
        try{ $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); $how='UIA invoke' }catch{
          $rc=$btn.Current.BoundingRectangle; if($rc.Width -gt 0){ [HKU]::SetForegroundWindow($w.H) | Out-Null; Start-Sleep -Milliseconds 300; [HKU]::Click([int]($rc.X+$rc.Width/2),[int]($rc.Y+$rc.Height/2)); $how='UIA rect click' } } } } }catch{}
  # 2) fallback: Windows OCR of the dialog, click the text "Skip this version" only
  # 26 Dec 2026: do not bring a minimized LiveUpdate back to the foreground just to OCR it; that stole focus from StreamFab.
  if(-not $how -and -not [HKUMin]::IsIconic($updH)){
    try{ [HKU]::SetForegroundWindow($w.H) | Out-Null; Start-Sleep -Milliseconds 400
      $W=$w.R.R-$w.R.L; $Hh=$w.R.B-$w.R.T; $png=Join-Path $env:TEMP 'hktv-updater-now.png'
      $bmp=New-Object System.Drawing.Bitmap $W,$Hh; $g=[System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($w.R.L,$w.R.T,0,0,$bmp.Size); $bmp.Save($png); $g.Dispose(); $bmp.Dispose()
      $env:HKTV_OCR_PATH=$png
      $ps51=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
      $raw=& $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ocrScript))) 2>$null
      Remove-Item $png -Force -ErrorAction SilentlyContinue
      foreach($ln in $raw){ $p=("$ln" -split "\t",5); if($p.Count -eq 5 -and $p[4] -match '(?i)skip\s+this\s+version'){
          if($Probe){ L "UPDATER probe: found 'Skip this version' by OCR in $pn '$($w.Title)'"; $done++; $how='probe'; break }
          [HKU]::Click($w.R.L+[int](([int]$p[0]+[int]$p[2])/2),$w.R.T+[int](([int]$p[1]+[int]$p[3])/2)); $how='OCR click'; break } }
    }catch{} }
  # 26 Dec 2026: this LiveUpdate build (7.0.6.2 -> 7.0.6.4) has only Update Now and Cancel. It kept taking the foreground and
  # the subtitle tick in the download dialog failed (offered 1, ticked 0). Without pressing Update Now, Cancel or X, minimize it
  # with its own minimize button (UI Automation InvokePattern only, no mouse) so StreamFab keeps focus. Never Update Now / Cancel.
  if(-not $how -and -not $Probe){
    try{
      $wh=[HKUMin]::IsIconic($updH)
      if($wh){ $how='already minimized' } else {
        $ae2=[System.Windows.Automation.AutomationElement]::FromHandle($updH); $mb=$null
        if($ae2){ foreach($b in $ae2.FindAll([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button)))){ if($b.Current.AutomationId -like '*pushButton_min'){ $mb=$b; break } } }
        if($mb){ $mb.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); Start-Sleep -Milliseconds 800; if([HKUMin]::IsIconic($updH)){ $how='minimized' } }
      }
    }catch{ L "UPDATER minimize error: $($_.Exception.Message)" }
    if($how -eq 'minimized'){ L "UPDATER dialog present ($pn '$($w.Title)') with no 'Skip this version' button: minimized it with its minimize button (never Update Now / Cancel)" }
    elseif($how -eq 'already minimized'){ }
  }
  if($how -eq 'probe'){ continue }
  if($how -and $how -notin 'minimized','already minimized'){ $done++; L "UPDATER dialog: clicked 'Skip this version' ($how) in $pn '$($w.Title)' (Angus rule 11 Dec 2026: never Update Now / Cancel)"; Start-Sleep -Milliseconds 800 }
  elseif($how -in 'minimized','already minimized'){ }   # already logged, or silent when it was already minimized
  else { L "UPDATER dialog present ($pn '$($w.Title)') but the 'Skip this version' button was not found; left alone (never Update Now / Cancel)" }
}
Write-Output $done
