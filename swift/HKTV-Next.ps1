# HKTV-Next.ps1 - IT Lead, 10 Dec 2026. Starts one myTV SUPER episode in StreamFab (MPD download).
param([string]$ShowUrl,[string]$Title,[int]$Ep,[string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Watch.log',[string]$ShotPath='',[string]$OverlayShotPath='', [switch]$LoginTest, [switch]$FindOnly)
$ErrorActionPreference='Continue'
$Log=$LogPath
function L($m){ Add-Content -Path $Log -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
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
$SFLog='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
$Tmp='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Temp\outputTemp\DRM MPD'
$start=Get-Date
$bid='StreamMainWnd.widget_Main.widgetLeft.widgetNavigate.scrollArea.qt_scrollarea_viewport.scrollAreaWidgetContents.widgetTop.pushButtonBrower'; $w0=Get-Date; while(((Get-Date)-$w0).TotalSeconds -lt 120){ $sf=Get-Process -Id $sf.Id -ErrorAction SilentlyContinue; if(-not $sf){ L "ep $Ep : StreamFab exited while starting"; exit 2 }; if($sf.MainWindowHandle -ne 0 -and (ById $bid)){ break }; $lic=ById 'StreamMainWnd.FabDialogExClass.content.widgetBody.widget.widget_license.widgetBottom.pushButtonStart'; if($lic){ L "ep $Ep : License Info dialog at startup, clicking Start StreamFab"; try{ Inv $lic }catch{}; Start-Sleep 5; $sf=Get-Process StreamFab64 -ErrorAction SilentlyContinue | select -First 1; continue }; if($sf.MainWindowHandle -eq 0 -and ((Get-Date)-$w0).TotalSeconds -gt 15 -and -not $relaunched){ L "ep $Ep : StreamFab running tray-only (no main window), restarting it"; Stop-Process -Id $sf.Id -Force; Start-Sleep 5; $sf=Start-Process 'C:\Program Files\StreamFab\StreamFab\StreamFab64.exe' -PassThru; $relaunched=$true; $w0=Get-Date }; Start-Sleep 3 }; if(-not (ById $bid)){ L "ep $Ep : StreamFab main window not ready after 120s"; exit 4 }  # IT Lead 10 Dec 2026: wait for a freshly started StreamFab
# 1 home tab + show page
Inv (ById 'StreamMainWnd.widget_Main.widgetLeft.widgetNavigate.scrollArea.qt_scrollarea_viewport.scrollAreaWidgetContents.widgetTop.pushButtonBrower'); Start-Sleep 2
if(-not (Front)){ L "ep $Ep : could not bring StreamFab to front"; exit 3 }
$e=ById 'StreamMainWnd.widget_Main.widgetRight.stackedWidget.pageBrower.tabWidget.browserChromeHost.StreamNavigateBar.widgetEdit.lineEdit'
$e.SetFocus(); $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($ShowUrl); Start-Sleep -Milliseconds 300
[System.Windows.Forms.SendKeys]::SendWait('{ENTER}'); Start-Sleep 12
$w=$R.FindFirst([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty,$sf.Id)))
$ad=ById 'dismiss-button'; if($ad){ try{Inv $ad}catch{} }
if(-not $OverlayShotPath){ $OverlayShotPath = Join-Path (Split-Path $LogPath) ('overlay-ep'+$Ep+'.png') }
$ov = & "$PSScriptRoot\HKTV-Overlay.ps1" -Ep $Ep -LogPath $LogPath -ShotPath $OverlayShotPath | select -Last 1
if($ov -eq $false){ L "ep $Ep : ad overlay still blocking (show page)"; exit 7 }
# 1b login (Angus 10 Dec 2026): redo of ep 1 runs the login test (sign out, sign in with HKTV-myTVSUPER, pick Yau Pung); other episodes only re-login if signed out
if($LoginTest){ $didLogin=$true;
  & "$PSScriptRoot\HKTV-Login.ps1" -LoginTest -Ep $Ep -LogPath $LogPath | Out-Null; $lc=$LASTEXITCODE
  if($lc -ne 0){ L "ep $Ep : login test failed (exit $lc)"; exit 9 }
} else {
  $det = & "$PSScriptRoot\HKTV-Login.ps1" -DetectOnly -Ep $Ep -LogPath $LogPath | select -Last 1
  if("$det" -eq 'DETECT: signed-out'){ L "ep $Ep : myTV SUPER signed out, trying re-login"
    $didLogin=$true
    & "$PSScriptRoot\HKTV-Login.ps1" -Relogin -Ep $Ep -LogPath $LogPath | Out-Null; $lc=$LASTEXITCODE
    if($lc -ne 0){ L "ep $Ep : re-login failed (exit $lc)"; exit 9 } }
}
# 1c after any sign-in (10 Dec 2026 20:31 PT: after the Yau Pung pick myTV SUPER lands on /tc/home/, so the episode list was not found: "list not ready" x8, code 4).
# Re-open the show URL, wait for the page, dismiss the ad overlay. The list loop below also re-opens the show page and scrolls when the list is still missing.
$addrEl=ById 'StreamMainWnd.widget_Main.widgetRight.stackedWidget.pageBrower.tabWidget.browserChromeHost.StreamNavigateBar.widgetEdit.lineEdit'
function CurUrl { try{ return [string]$addrEl.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value }catch{ return '' } }
function OpenShow { Pop 'open-show'; EnsureFront 'open-show' | Out-Null; $addrEl.SetFocus(); $addrEl.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($ShowUrl); Start-Sleep -Milliseconds 300; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}'); Start-Sleep 12
  $ad=ById 'dismiss-button'; if($ad){ try{Inv $ad}catch{} }
  $script:ov = & "$PSScriptRoot\HKTV-Overlay.ps1" -Ep $Ep -LogPath $LogPath -ShotPath $OverlayShotPath | select -Last 1 }
$u=CurUrl
if($didLogin -or ($u -and $u -notmatch '/programme/')){ L "ep $Ep : page after login step is '$u'; re-opening the show page"; OpenShow; if($ov -eq $false){ L "ep $Ep : ad overlay still blocking (show page, after login)"; exit 7 }; Start-Sleep 3 }
# 2 expand list and open the episode
$hc=New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Hyperlink)
$pat=$(if($Title){'^'+[regex]::Escape($Title)}else{'^.*'})+' 第 '+$Ep+' 集 '
$mc=New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty,'觀看更多集數')
$link=$null
# IT Lead 14 Dec 2026 (Angus OK 6:04 PM PT): long shows (e.g. 歡樂今宵, ~492 eps) have a 集數 range dropdown ("492-393集", groups of ~100, newest first). If the dropdown exists and its current range does not contain this episode, pick the range that does, then search the list as before. Shows without the dropdown are untouched (SelectRange returns 'none').
# -FindOnly: locate the episode link, log its name and exit 0 WITHOUT opening it (nothing is added to StreamFab's download queue).
function RangeOf([string]$s){ if($s -match '(\d+)\s*[-~\u2013\u2014]\s*(\d+)'){ $a=[int]$Matches[1]; $b=[int]$Matches[2]; return @([Math]::Min($a,$b),[Math]::Max($a,$b)) }; return $null }
# 14 Dec 2026 (inspected in StreamFab 7.0.6.2): on myTV SUPER the 集數 dropdown is a Button named '492-393集 492-393集' (patterns ExpandCollapse + ScrollItem); expanded, it shows a List of ListItems ('392-292集' ...) with Invoke + SelectionItem. A real <select> would be a ComboBox, so both are accepted.
$cbc=New-Object System.Windows.Automation.OrCondition((New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::ComboBox)),(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button)))
function FindRangeCombo { try{ foreach($c in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants,$cbc)){ $v=''; try{ $v=[string]$c.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value }catch{}; $nm=''; try{ $nm=[string]$c.Current.Name }catch{}
    foreach($s in @($v,$nm)){ if($s -and $s -match '^\s*\d+\s*[-~\u2013\u2014]\s*\d+\s*\u96c6'){ return @{ el=$c; val=$s } } } } }catch{ L "ep $Ep : range dropdown search error: $($_.Exception.Message)" }; return $null }
$script:rangeTries=0; $script:rangeLogged=$false
# returns 'none' (no dropdown), 'ok' (current range already has the episode), 'changed' (selected another range), 'failed'
function SelectRange {
  $cb=FindRangeCombo; if(-not $cb){ return 'none' }
  $cur=RangeOf $cb.val
  if($cur -and $Ep -ge $cur[0] -and $Ep -le $cur[1]){ if(-not $script:rangeLogged){ L "ep $Ep : range dropdown is on '$($cb.val)', which contains episode $Ep"; $script:rangeLogged=$true }; return 'ok' }
  if($script:rangeTries -ge 4){ return 'failed' }
  $script:rangeTries++
  L "ep $Ep : range dropdown found, now '$($cb.val)', need the range containing episode $Ep (try $($script:rangeTries))"
  Pop 'range'; EnsureFront 'range-dropdown' | Out-Null
  $el=$cb.el; $ex=$false
  try{ $el.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView(); Start-Sleep -Milliseconds 800 }catch{}
  try{ $el.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand(); $ex=$true }catch{ try{ $rc=$el.Current.BoundingRectangle; [HK]::Click([int]($rc.X+$rc.Width/2),[int]($rc.Y+$rc.Height/2)); $ex=$true }catch{} }
  Start-Sleep -Milliseconds 1500
  $oc=New-Object System.Windows.Automation.OrCondition((New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::ListItem)),(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::MenuItem)))
  $opt=$null; $seen=@()
  foreach($win in $R.FindAll([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty,$sf.Id)))){
    foreach($x in $win.FindAll([System.Windows.Automation.TreeScope]::Descendants,$oc)){ $n=[string]$x.Current.Name; if($n -match '^\s*\d+\s*[-~\u2013\u2014]\s*\d+\s*\u96c6'){ $seen+=$n; $rg=RangeOf $n; if(-not $opt -and $rg -and $Ep -ge $rg[0] -and $Ep -le $rg[1]){ $opt=$x; $optName=$n } } } }
  L "ep $Ep : range dropdown opened=$ex, options seen: $($seen -join ' | ')"
  if(-not $opt){ L "ep $Ep : no range option contains episode $Ep"; try{ [System.Windows.Forms.SendKeys]::SendWait('{ESC}') }catch{}; return 'failed' }
  $did=$false
  try{ $opt.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select(); $did=$true }catch{}
  if(-not $did){ try{ Inv $opt; $did=$true }catch{} }
  if(-not $did){ try{ $rc=$opt.Current.BoundingRectangle; [HK]::Click([int]($rc.X+$rc.Width/2),[int]($rc.Y+$rc.Height/2)); $did=$true }catch{} }
  Start-Sleep 3
  try{ $el.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse() }catch{}
  Start-Sleep 2
  $cb2=FindRangeCombo; $nv=$(if($cb2){ $cb2.val }else{ '?' }); $r2=RangeOf $nv
  $okr=($r2 -and $Ep -ge $r2[0] -and $Ep -le $r2[1])
  L "ep $Ep : selected range option '$optName' (select ok=$did); dropdown now '$nv' -> $(if($okr){'OK'}else{'NOT CONFIRMED'})"
  if($okr){ $script:rangeLogged=$true; Start-Sleep 4; return 'changed' } else { return 'failed' }
}
for($try=1;$try -le 8 -and -not $link;$try++){
  foreach($h in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants,$hc)){ if($h.Current.Name -match $pat){$link=$h;break} }
  if($link){break}
  $rs=SelectRange; if($rs -eq 'changed'){ continue }
  $m=$w.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$mc)
  if($m){
    $tw=[System.Windows.Automation.TreeWalker]::ControlViewWalker; $done=$false
    foreach($t in @(($tw.GetParent($m)),$m,($tw.GetParent($tw.GetParent($m))))){ if(-not $done -and $t){ try{ Inv $t; $done=$true }catch{} } }
    if(-not $done){ try{ $r=$m.Current.BoundingRectangle; [HK]::SetCursorPos([int]($r.X+$r.Width/2),[int]($r.Y+$r.Height/2)); [HK]::mouse_event(2,0,0,0,[UIntPtr]::Zero); [HK]::mouse_event(4,0,0,0,[UIntPtr]::Zero) }catch{} }
    L "ep $Ep : expand try $try (invoke=$done)"
  } else { L "ep $Ep : list not ready, try $try (page '$(CurUrl)')"; if($try -eq 2 -or $try -eq 5){ L "ep $Ep : re-opening the show page"; OpenShow } elseif($try -ge 3){ [HK]::SetCursorPos(1900,1200); for($s=0;$s -lt 3;$s++){ [HK]::mouse_event(0x0800,0,0,[uint32]4294967176,[UIntPtr]::Zero); Start-Sleep -Milliseconds 300 }; L "ep $Ep : scrolled down to look for the episode list" } }
  Start-Sleep 4
}
if(-not $link){ L "ep $Ep : episode link not found"; exit 4 }
if($FindOnly){ $fc=FindRangeCombo; $fn=[string]$link.Current.Name; L "ep $Ep : FIND-ONLY: found episode link '$fn' (range dropdown: $(if($fc){ $fc.val }else{ 'none' })); not opened, nothing downloaded"; Write-Output "FOUND: $fn | range: $(if($fc){ $fc.val }else{ 'none' })"; exit 0 }
Inv $link; $start=Get-Date; Start-Sleep 10
$ad=ById 'dismiss-button'; if($ad){ try{Inv $ad}catch{} }
$ov = & "$PSScriptRoot\HKTV-Overlay.ps1" -Ep $Ep -LogPath $LogPath -ShotPath $OverlayShotPath | select -Last 1
if($ov -eq $false){ L "ep $Ep : ad overlay still blocking (episode page)"; exit 7 }
# 3 wait for StreamFab to read the stream
$ok=$false
for($i=0;$i -lt 24;$i++){ Start-Sleep 5; $l=Get-Content $SFLog -Tail 200 -Encoding UTF8 | Select-String 'Status_request_metadata_done' | select -Last 1
  if($l){ $ts=[datetime]::ParseExact($l.Line.Substring(0,19),'yyyy:MM:dd-HH:mm:ss',$null); if($ts -gt $start){$ok=$true;break} } }
if(-not $ok){ L "ep $Ep : stream info never loaded" }
Start-Sleep 3
# 4 open the download dialog
for($j=0;$j -lt 4 -and -not (ById $DNid);$j++){ [HK]::HideToasters()|Out-Null; Front|Out-Null; $mpd=$null; for($q=0;$q -lt 20 -and -not $mpd;$q++){ $mpd=$R.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ClassNameProperty,'M3U8AnalyzeButton'))); if($mpd -and ($mpd.Current.IsOffscreen -or $mpd.Current.BoundingRectangle.Width -le 0)){ $mpd=$null }; if(-not $mpd){ Start-Sleep 3 } }
  if($mpd){ Pop 'mpd-click'; EnsureFront 'mpd-click' | Out-Null; $mr=$mpd.Current.BoundingRectangle; $mx=[int]($mr.X+$mr.Width/2); $my=[int]($mr.Y+$mr.Height/2); L "ep $Ep : MPD button at $mx,$my (try $($j+1))"; [HK]::Click($mx,$my) } else { L "ep $Ep : MPD button not found" }
  Start-Sleep 8 }
if(-not (ById $DNid)){ L "ep $Ep : download dialog did not open"; exit 5 }
# 5 options (rewritten 10 Dec 2026 evening): top resolution, EVERY audio, EVERY subtitle. Controls found by UIA id suffix inside the dialog (no screen coordinates). Verified by re-reading the combo values before Download Now.
$UA=[System.Windows.Automation.AutomationElement]
function DlgRoot { $R.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition($UA::ClassNameProperty,'DRMDownLoaderTryOutDialog'))) }
function DlgCtl($sfx){ $d=DlgRoot; if(-not $d){ return $null }; foreach($x in $d.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){ if($x.Current.AutomationId.EndsWith('.'+$sfx)){ return $x } }; return $null }
function CtlVal($e){ try{ return [string]$e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value }catch{ return '' } }
function ClickEl($e){ $popOpen=$false; try{ foreach($pw in $R.FindAll([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ClassNameProperty,'QComboBoxPrivateContainer')))){ $pb=$pw.Current.BoundingRectangle; if($pb.Width -gt 0 -and $pb.Height -gt 0 -and -not $pw.Current.IsOffscreen){ $popOpen=$true } } }catch{}; if(-not $popOpen){ Pop 'click'; EnsureFront 'click' | Out-Null }; $r=$e.Current.BoundingRectangle; [HK]::Click([int]($r.X+$r.Width/2),[int]($r.Y+$r.Height/2)) }   # 26 Dec 2026: while a combo drop-down is open, skip the popup check (its updater check makes LiveUpdate the foreground) and do not re-activate StreamFab, which closes the drop-down before the click; subtitle ticks were lost that way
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
    if($st -ne 'On'){ try{ $tp=$i.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern); $tp.Toggle(); Start-Sleep -Milliseconds 700; $st=TogState $i; if($st -eq 'On'){ L "ep $Ep : $what track '$($i.Current.Name)' ticked with UI Automation Toggle (mouse click did not tick it)" } }catch{ L "ep $Ep : $what Toggle fallback error: $($_.Exception.Message)" } }   # 26 Dec 2026 subtitle fix
    if($st -eq 'On'){ $on++ } }
  CloseCombo
  $cb=DlgCtl $sfx; $v=CtlVal $cb
  return @{ offered=$n; ticked=$on; value=$v } }
function CancelDlg { $c=DlgCtl 'pushButton_Cancel'; if($c){ try{ $c.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ ClickEl $c } } }
$optOK=$true; $sumRes=''; $sumAud=''; $sumSub=''
# resolution: highest height, then highest bitrate
$rc=DlgCtl 'comboBox_Resolution'
if(-not $rc){ L "ep $Ep : resolution combo not found"; $optOK=$false } else {
  $items=@(OpenCombo $rc); $best=$null; $bh=-1; $bb=-1
  foreach($i in $items){ if($i.Current.Name -match '(\d+)x(\d+)\s*-\s*(\d+)\s*kbps'){ $h=[int]$Matches[2]; $kb=[int]$Matches[3]; if($h -gt $bh -or ($h -eq $bh -and $kb -gt $bb)){ $bh=$h; $bb=$kb; $best=$i } } }
  if(-not $best){ L "ep $Ep : no parsable resolution entries ($($items.Count) items)"; $optOK=$false; CloseCombo } else {
    $bt=$best.Current.Name; ClickEl $best; Start-Sleep -Milliseconds 900
    if(@(PopupItems).Count -gt 0){ CloseCombo }
    $sumRes=CtlVal (DlgCtl 'comboBox_Resolution'); L "ep $Ep : resolution offered $($items.Count) entries, wanted '$bt', combo now '$sumRes'"
    if($sumRes -ne $bt){ $optOK=$false } } }
$a=TickAll 'comboBox_Audio' 'audio'
if(-not $a){ $optOK=$false } else { $sumAud=$a.value; L "ep $Ep : audio offered $($a.offered), ticked $($a.ticked), combo '$($a.value)'"; $cnt=@($a.value -split ',' | ? { $_.Trim() }).Count; if($a.offered -lt 1 -or $a.ticked -ne $a.offered -or $cnt -ne $a.offered){ $optOK=$false } }
$s=TickAll 'comboBox_Subtitle' 'subtitle'; if(-not $s){ $sc=DlgCtl 'comboBox_Subtitle'; $sv=$null; if($sc){ $sv=CtlVal $sc }; if($sc -and ($sv -eq 'None' -or -not $sv)){ CloseCombo; $s=@{ offered=0; ticked=0; value='None' } } }  # IT Lead 10 Dec 2026: show with no subtitle tracks (combo None, list does not open)
if(-not $s){ $optOK=$false } else { $sumSub=$s.value; L "ep $Ep : subtitle tracks offered $($s.offered), ticked $($s.ticked), combo '$($s.value)'"; if($s.offered -gt 0){ $cnt=@($s.value -split ',' | ? { $_.Trim() -and $_.Trim() -ne 'None' }).Count; if($s.ticked -ne $s.offered -or $cnt -ne $s.offered){ $optOK=$false } } else { L "ep $Ep : no subtitle tracks offered by the site" } }
$d=DlgRoot; if(-not $ShotPath){ $ShotPath="C:\Users\Angus Hui\Scripts\HKTV-dlg-ep$Ep.png" }
if($d){ $dr=$d.Current.BoundingRectangle; $sx=[Math]::Max(0,[int]$dr.X); $sy=[Math]::Max(0,[int]$dr.Y); $sw=[Math]::Min([int]$dr.Width,3840-$sx); $sh=[Math]::Min([int]$dr.Height,2400-$sy); if($sw -gt 0 -and $sh -gt 0){ $b=New-Object Drawing.Bitmap $sw,$sh; $g=[Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($sx,$sy,0,0,$b.Size); $b.Save($ShotPath); $g.Dispose(); $b.Dispose() } }
if(-not $optOK){ L "ep $Ep : OPTIONS NOT VERIFIED (res '$sumRes' audio '$sumAud' sub '$sumSub'); cancelling dialog, NOT downloading"; CancelDlg; Start-Sleep 2; exit 8 }
L "ep $Ep : options verified before Download Now: res '$sumRes' | audio '$sumAud' | subtitle '$sumSub'"
Inv (ById $DNid)
Start-Sleep 15
$sflog='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
try{ $tail=Get-Content $sflog -Tail 400 -ErrorAction Stop; $la=($tail | ? { $_ -match 'selected audio' } | select -Last 1); $ls=($tail | ? { $_ -match 'selected subtitle' } | select -Last 1)
  $na=([regex]::Matches([string]$la,'trackid')).Count; $ns=([regex]::Matches([string]$ls,'langcode|languagecode|trackid|"id"')).Count
  L "ep $Ep : StreamFab log shows audio tracks selected: $na ; subtitle entries selected: $ns" }catch{ L "ep $Ep : could not read StreamFab log: $($_.Exception.Message)" }
$new=Get-ChildItem $Tmp -Directory -ErrorAction SilentlyContinue | ? { $_.CreationTime -gt $start }
if($new){ L "ep $Ep : download started"; exit 0 } else { L "ep $Ep : no temp folder after Download Now"; exit 6 }

