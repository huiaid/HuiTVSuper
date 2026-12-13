# HKTV-Overlay.ps1 - IT Lead, 10 Dec 2026. Closes full-page ad overlays (e.g. Samsonite box with a cyan 開啟 button,
# closed only by the tiny 關閉 label above the box's top-right corner) and other close/X overlays in StreamFab's browser.
# Order: UIA (incl. the page's accessibility tree) -> Windows OCR (Windows PowerShell 5.1, as FlyVPN-Control does) ->
# pixel fallback for 關閉: the OCR engine on this laptop only has English, so it cannot read 關閉. The fallback looks for a
# close-sized mark on the dark backdrop just above the top-right corner of a large light ad box.
# NEVER clicks 開啟 / anything that is not a close control.
# Returns $true if no overlay is (still) present, $false if an overlay is still blocking. -Probe only reports, no clicks.
param([int]$Ep=0,[string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log',[string]$ShotPath='',[int]$Tries=4,[switch]$Probe)
$ErrorActionPreference='Continue'
function L($m){ Add-Content -Path $LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Drawing
Add-Type @"
using System;using System.Runtime.InteropServices;
public class OV{
[DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);
[DllImport("user32.dll")]public static extern void mouse_event(uint f,int x,int y,uint d,UIntPtr e);
[StructLayout(LayoutKind.Sequential)]public struct R{public int L,T,Rt,B;}
[DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out R r);
public static void Click(int x,int y){SetCursorPos(x,y);System.Threading.Thread.Sleep(150);mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);}
}
"@ -ErrorAction SilentlyContinue
[OV]::SetProcessDPIAware() | Out-Null
$CLOSE=[string][char]0x95DC+[string][char]0x9589
$CLOSE_S=[string][char]0x5173+[string][char]0x95ED
$OPEN=[string][char]0x958B+[string][char]0x555F
$CloseNames=@($CLOSE,$CLOSE_S,'Close','close','CLOSE',[string][char]0x00D7,[string][char]0x2715,[string][char]0x2716,'X')
$sf=Get-Process StreamFab64 -ErrorAction SilentlyContinue | ? { $_.MainWindowHandle -ne 0 } | select -First 1
if(-not $sf){ return $true }
$R=[System.Windows.Automation.AutomationElement]::RootElement
$w=$R.FindFirst([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty,$sf.Id)))
if(-not $w){ return $true }

function UiaFind {
  $all=@($w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)); $res=@{close=@();open=$false;dismiss=$null}
  foreach($e in $all){ try{ $n=$e.Current.Name; $id=$e.Current.AutomationId }catch{ continue }
    if($id -eq 'dismiss-button'){ $res.dismiss=$e }
    if(-not $n){ continue }
    $t=$n.Trim()
    if($t -eq $OPEN){ $res.open=$true }
    if($t.Contains($OPEN)){ continue }
    $isClose = ($CloseNames -contains $t) -or ($t.Length -le 8 -and ($t.Contains($CLOSE) -or $t.Contains($CLOSE_S))) -or ($t -match '^(?i)close( ad| dialog)?$')
    if($isClose){ $r=$e.Current.BoundingRectangle; $ct=$e.Current.ControlType.ProgrammaticName
      if($id -match 'titlebar_btn_'){ continue }   # StreamFab window Close/Max/Min: clicking Close opens "When closing the main interface"
    if($r.Width -gt 0 -and $r.Width -lt 200 -and $r.Height -lt 120 -and -not $e.Current.IsOffscreen -and $ct -notmatch 'TitleBar'){ $res.close += [pscustomobject]@{el=$e;name=$t;x=[int]($r.X+$r.Width/2);y=[int]($r.Y+$r.Height/2)} } } }
  $res }
function Shot([string]$path){ $r=New-Object OV+R; [OV]::GetWindowRect($sf.MainWindowHandle,[ref]$r)|Out-Null; $wd=$r.Rt-$r.L; $ht=$r.B-$r.T
  if($wd -lt 100){ return $null }; $b=New-Object Drawing.Bitmap $wd,$ht; $g=[Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($r.L,$r.T,0,0,$b.Size); $g.Dispose(); $b.Save($path); [pscustomobject]@{bmp=$b;L=$r.L;T=$r.T} }
$OcrScript=@'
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
$T = [char]9
foreach ($l in $r.Lines) {
  $x1 = ($l.Words | ForEach-Object { $_.BoundingRect.X } | Measure-Object -Minimum).Minimum
  $y1 = ($l.Words | ForEach-Object { $_.BoundingRect.Y } | Measure-Object -Minimum).Minimum
  $x2 = ($l.Words | ForEach-Object { $_.BoundingRect.X + $_.BoundingRect.Width } | Measure-Object -Maximum).Maximum
  $y2 = ($l.Words | ForEach-Object { $_.BoundingRect.Y + $_.BoundingRect.Height } | Measure-Object -Maximum).Maximum
  ([int]$x1).ToString() + $T + ([int]$y1) + $T + ([int]$x2) + $T + ([int]$y2) + $T + $l.Text
}
$s.Dispose()
'@
function Ocr([string]$png){ $env:HKTV_OCR_PATH=$png; $enc=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($OcrScript))
  $raw=& "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $enc 2>$null
  @($raw | % { $p="$_" -split "\t",5; if($p.Count -eq 5){ [pscustomobject]@{X1=[int]$p[0];Y1=[int]$p[1];X2=[int]$p[2];Y2=[int]$p[3];Text=$p[4].Trim()} } }) }

function PixelClose($bmp,[int]$MinY=0){
  $W=$bmp.Width; $H=$bmp.Height
  $rect=New-Object Drawing.Rectangle 0,0,$W,$H
  $bd=$bmp.LockBits($rect,[Drawing.Imaging.ImageLockMode]::ReadOnly,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $stride=$bd.Stride; $buf=New-Object byte[] ($stride*$H); [Runtime.InteropServices.Marshal]::Copy($bd.Scan0,$buf,0,$buf.Length); $bmp.UnlockBits($bd)
  $step=4; $gw=[int][math]::Ceiling($W/$step); $gh=[int][math]::Ceiling($H/$step)
  $light=New-Object 'bool[,]' $gw,$gh
  for($gx=0;$gx -lt $gw;$gx++){ for($gy=0;$gy -lt $gh;$gy++){ $o=$gy*$step*$stride+$gx*$step*4; $light[$gx,$gy]=($buf[$o] -gt 200 -and $buf[$o+1] -gt 200 -and $buf[$o+2] -gt 200) } }
  $best=$null
  for($gy=[int]($gh*0.1);$gy -lt $gh;$gy+=3){ $run=0; $sx=0
    for($gx=0;$gx -le $gw;$gx++){ $v=($gx -lt $gw) -and $light[$gx,$gy]
      if($v){ if($run -eq 0){$sx=$gx}; $run++ }
      elseif($run -gt 0){ if($run*$step -gt $W*0.25){ $mid=[int](($sx+$gx)/2)
          $top=$gy; while($top -gt 1 -and $light[$mid,($top-1)]){$top--}
          $bot=$gy; while($bot -lt $gh-2 -and $light[$mid,($bot+1)]){$bot++}
          $bw=$run*$step; $bh=($bot-$top+1)*$step
          if($bh -gt $H*0.25 -and (-not $best -or $bw*$bh -gt $best.area)){ $best=[pscustomobject]@{x1=$sx*$step;x2=$gx*$step;y1=$top*$step;y2=($bot+1)*$step;area=$bw*$bh} } }
        $run=0 } } }
  if(-not $best){ return $null }
  $dark=$true
  if($best.y1 -gt 20){ $o=[int]($best.y1-15)*$stride+[int]($best.x2-10)*4; if(-not ($buf[$o] -lt 110 -and $buf[$o+1] -lt 110 -and $buf[$o+2] -lt 110)){ $dark=$false } }
  if($best.x1 -gt 20){ $o=[int]($best.y1+20)*$stride+[int]($best.x1-15)*4; if(-not ($buf[$o] -lt 110 -and $buf[$o+1] -lt 110 -and $buf[$o+2] -lt 110)){ $dark=$false } }
  if(-not $dark){ return $null }
  $bx2=[math]::Min($W-1,$best.x2+10); $bx1=[math]::Max(0,$best.x2-140); $by2=[math]::Max(0,$best.y1-2); $by1=[math]::Max(0,$best.y1-70)
  $xs=@(); $ys=@()
  for($y=$by1;$y -lt $by2;$y++){ for($x=$bx1;$x -lt $bx2;$x++){ $o=$y*$stride+$x*4; if($buf[$o] -gt 170 -and $buf[$o+1] -gt 170 -and $buf[$o+2] -gt 170){ $xs+=$x; $ys+=$y } } }
  if($xs.Count -lt 8 -or $xs.Count -gt 1500){ return $null }
  $mx=[int]((($xs|measure -Min).Minimum+($xs|measure -Max).Maximum)/2); $my=[int]((($ys|measure -Min).Minimum+($ys|measure -Max).Maximum)/2)
  # 11 Dec 2026: ignore close marks in the top edge / StreamFab title-bar band (a y=0 hit at 953,0 kept condor83 ep 1 blocked)
  if($my -le [math]::Max(40,$MinY)){ return $null }
  [pscustomobject]@{x=$mx;y=$my;box=$best;bright=$xs.Count} }

$tmp="$env:TEMP\hktv-overlay-ep$Ep.png"
function Look { $u=UiaFind; $s=Shot $tmp; $r=@{u=$u;s=$s;ocr=$null;px=$null;present=($u.open -or $u.close.Count -gt 0 -or [bool]$u.dismiss)}
  if($s){ $lines=Ocr $tmp
    $tb=$w.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'StreamMainWnd.wgt_title.titlebar_btn_close'))); $tbTop=0; if($tb){ $tbr=$tb.Current.BoundingRectangle; if($tbr.Height -gt 0){ $tbTop=[int]($tbr.Y+$tbr.Height-$s.T) } }
    $r.ocr=$lines | ? { $_.Y2 -gt $tbTop } | ? { (($_.Text -replace '\s','') -match ('^('+$CLOSE+'|'+$CLOSE_S+')$')) -or (($_.Text -replace '\s','') -match '^(?i:close|x)$') } | select -First 1
    if($lines | ? { $_.Text.Contains($OPEN) }){ $r.present=$true }
    if($r.ocr){ $r.present=$true }
    if(-not $r.ocr -and $u.close.Count -eq 0){ $r.px=PixelClose $s.bmp $tbTop }
    if($r.px){ $r.present=$true } }
  $r }
function CloseDlgCancel {
  # StreamFab "When closing the main interface" dialog: press Cancel (never OK: "Exit the program" may be selected). Returns $true if the dialog was present.
  $lbl=$w.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'StreamMainWnd.CFabDialogClass.content.widgetBody.widget_middleContent.widgetCloseContent.label')))
  if(-not $lbl -or $lbl.Current.IsOffscreen){ return $false }
  $btn=$w.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'StreamMainWnd.CFabDialogClass.content.widgetBody.widget_middleContent.wgt_bottom.btn_cancel')))
  if($btn){ try{ $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); L "ep $Ep : 'When closing the main interface' dialog: clicked Cancel" }catch{ L "ep $Ep : close dialog Cancel invoke failed: $($_.Exception.Message)" } }
  else { L "ep $Ep : close dialog seen but Cancel button not found" }
  Start-Sleep 2; return $true }
for($cd=1;$cd -le 2;$cd++){ if(-not (CloseDlgCancel)){ break } }
for($try=1;$try -le $Tries;$try++){
  $k=Look; if($k.s){ $k.s.bmp.Dispose() }
  if($Probe){ L "PROBE ep $Ep : uiaClose=$($k.u.close.Count) uiaOpen=$($k.u.open) dismiss=$([bool]$k.u.dismiss) ocrClose=$([bool]$k.ocr) pixel=$(if($k.px){"$($k.px.x),$($k.px.y)"}else{'no'})"; Remove-Item $tmp -ErrorAction SilentlyContinue; return [pscustomobject]$k }
  if(-not $k.present){ if($try -gt 1){ L "ep $Ep : overlay closed" }; Remove-Item $tmp -ErrorAction SilentlyContinue; return $true }
  if(CloseDlgCancel){ continue }
  $did=$false; $u=$k.u
  if($u.dismiss){ try{ $u.dismiss.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); $did=$true; L "ep $Ep : overlay try $try : invoked dismiss-button" }catch{} }
  if(-not $did -and $u.close.Count){ $c=$u.close[0]; try{ $c.el.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ [OV]::Click($c.x,$c.y) }; $did=$true; L "ep $Ep : overlay try $try : UIA close '$($c.name)'" }
  if(-not $did -and $k.ocr -and $k.s){ [OV]::Click([int]($k.s.L+($k.ocr.X1+$k.ocr.X2)/2),[int]($k.s.T+($k.ocr.Y1+$k.ocr.Y2)/2)); $did=$true; L "ep $Ep : overlay try $try : OCR close '$($k.ocr.Text)'" }
  if(-not $did -and $k.px -and $k.s){ [OV]::Click([int]($k.s.L+$k.px.x),[int]($k.s.T+$k.px.y)); $did=$true; L "ep $Ep : overlay try $try : pixel close mark at $($k.px.x),$($k.px.y)" }
  if(-not $did){ L "ep $Ep : overlay try $try : overlay seen but no close control found" }
  Start-Sleep 3
}
$k=Look; if($k.s){ $k.s.bmp.Dispose() }
if($k.present){ L "ep $Ep : overlay STILL blocking after $Tries tries"; if($ShotPath){ Copy-Item $tmp $ShotPath -Force -ErrorAction SilentlyContinue }; Remove-Item $tmp -ErrorAction SilentlyContinue; return $false }
Remove-Item $tmp -ErrorAction SilentlyContinue
L "ep $Ep : overlay closed"; return $true
