# HKTV-Popups.ps1 - IT Lead, 10 Dec 2026 (Angus 8:21 PM PT: "close any unwanted popup in the script").
# Closes or dismisses stray windows that steal focus during the StreamFab batch. Called by HKTV-Next.ps1 before the bring-to-front step and before each click step.
# Only ever closes: WM_CLOSE to a window, or a UIA press on a close / X / Not now / Later / Skip / 關閉 button. Never accept, install, update, restart, 開啟, sign in, buy or allow.
# Never touches: StreamFab's main window or the dialogs the script needs (DRM MPD Downloader, License dialog, close-confirmation), FlyVPN, this batch's own pwsh/conhost windows,
# the Grok Bot / Cursor app, UAC / security / credential / login / OTP prompts, the taskbar and desktop. Every window closed is logged to runner.log.
# Large normal windows that someone is using in the foreground (browser, Explorer, Office...) are NOT closed; they are logged once as "left alone".
param([string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log',[int]$Ep=0,[string]$Why='')
$ErrorActionPreference='SilentlyContinue'
function L($m){ Add-Content -Path $LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type -TypeDefinition @'
using System;using System.Text;using System.Collections.Generic;using System.Runtime.InteropServices;
public class HKP{
 public struct RECT{public int L,T,R,B;}
 public delegate bool EP(IntPtr h,IntPtr l);
 [DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
 [DllImport("user32.dll")]static extern bool EnumWindows(EP e,IntPtr l);
 [DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")]public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern int GetClassName(IntPtr h,StringBuilder s,int n);
 [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
 [DllImport("user32.dll")]static extern bool GetWindowRect(IntPtr h,out RECT r);
 [DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32.dll")]public static extern IntPtr GetWindow(IntPtr h,uint c);
 [DllImport("dwmapi.dll")]static extern int DwmGetWindowAttribute(IntPtr h,int a,out int v,int n);
 public class Win{public IntPtr H;public string Title,Cls;public uint Pid;public int W,Ht;public bool Cloaked;}
 public static Win Info(IntPtr h){var t=new StringBuilder(512);var c=new StringBuilder(256);GetWindowText(h,t,512);GetClassName(h,c,256);uint p;GetWindowThreadProcessId(h,out p);RECT r;GetWindowRect(h,out r);int cl=0;DwmGetWindowAttribute(h,14,out cl,4);
  return new Win{H=h,Title=t.ToString(),Cls=c.ToString(),Pid=p,W=r.R-r.L,Ht=r.B-r.T,Cloaked=cl!=0};}
 public static List<Win> All(){var l=new List<Win>();EnumWindows((h,x)=>{if(IsWindowVisible(h)&&!IsIconic(h)){var w=Info(h);if(!w.Cloaked)l.Add(w);}return true;},IntPtr.Zero);return l;}
}
'@
[HKP]::SetProcessDPIAware() | Out-Null
$ctx="ep $Ep"; if($Why){ $ctx+=" [$Why]" }
$me=$PID
$sfPids=@(Get-Process StreamFab64 -EA SilentlyContinue | % { $_.Id }); $sfMain=@(Get-Process StreamFab64 -EA SilentlyContinue | % { $_.MainWindowHandle.ToInt64() })
$screenArea=3840*2400
# processes never closed (batch's own, VPN, the assistant app, shell, security)
$protectProc='^(StreamFab64|FlyVPN.*|pwsh|powershell|powershell_ise|conhost|WindowsTerminal|OpenConsole|cmd|consent|LogonUI|CredentialUIBroker|CredentialEnrollmentManager|SecurityHealth.*|LockApp|winlogon|dwm|csrss|fontdrvhost|taskmgr|TextInputHost|SearchHost|StartMenuExperienceHost|Grok.*|cursor.*|Cursor.*|electron|Code|Claude.*)$'
# stray-popup processes that are always safe to close (updaters, promo / notification helpers)
$killProc='^(PickerHost|MusNotification|MusNotificationUx|MoNotificationUx|MoUsoCoreWorker|UpdateNotificationMgr|OneDrive|OneDriveStandaloneUpdater|AdobeNotificationClient|AcroTray|AdobeCollabSync|Dropbox|GoogleUpdate|MicrosoftEdgeUpdate|msedgewebview2|GameBar|XboxPcAppFT|PhoneExperienceHost|YourPhone|Widgets|WidgetService|ms-teams|Teams|Spotify|Zoom|Skype|ExpressVPN.*)$'
$secTitle='Windows Security|User Account Control|Credential|credential|Password|password|密碼|Passkey|passkey|PIN|Windows Hello|BitLocker|verification|驗證|OTP|Sign in|sign in|登入|Task Manager|Security'
$safeBtn='^(✕|X|x|×|Close|close|關閉|关闭|Not now|Not Now|No thanks|No, thanks|Later|Maybe later|Remind me later|Skip|Dismiss|稍後|以後再說|不用了|跳過|略過|取消提醒)$'
$sfKeepClass='^(StreamMainWnd|DRMDownLoaderTryOutDialog|LicenseInfoOptionsDlg|CFabDialogClass|FabDialogExClass|QComboBoxPrivateContainer|Qt.*PopupSaveBits.*|.*Cef.*|Chrome_.*|Intermediate D3D Window|MSCTFIME UI|IME|CicMarshalWndClass|GDI\+ Hook Window Class|tooltips_class32)$'
$closed=0
try{ $n=& pwsh -NoProfile -File (Join-Path (Split-Path $PSCommandPath) 'HKTV-Updater.ps1') -LogPath $LogPath; if([int]("$n".Trim()) -gt 0){ $closed+=[int]("$n".Trim()) } }catch{}   # Angus 11 Dec 2026: Skip this version
function PName($pid2){ try{ (Get-Process -Id $pid2 -ErrorAction Stop).ProcessName }catch{ '?' } }
# IT Lead 12 Dec 2026 (Angus 6:35 PM PT): misfits ep 9 failed because this script closed Chrome Remote Desktop viewer windows (remoting_desktop, class #32770) and stole focus.
# Never close or touch a window owned by a Chrome Remote Desktop process: decided by the owning process (name, or exe under "Chrome Remote Desktop"), not by title.
$remoteProc='^(remoting_.*|chromoting.*|remote_assistance_host.*)$'
$remoteCache=@{}
function IsRemotePath([string]$p){ [bool]($p -and $p -match 'Chrome Remote Desktop') }
function IsRemoteProc([string]$pn,[int]$procId){ if($pn -match $remoteProc){ return $true }; if($remoteCache.ContainsKey($procId)){ return $remoteCache[$procId] }; $r=$false; try{ $r=(IsRemotePath ((Get-Process -Id $procId -ErrorAction Stop).Path)) }catch{}; $remoteCache[$procId]=$r; return $r }
function CloseWin($w,$pn,$why){ [HKP]::PostMessage($w.H,0x10,[IntPtr]::Zero,[IntPtr]::Zero) | Out-Null; L "popup closed ($why): $pn '$($w.Title)' class=$($w.Cls) $ctx"; $script:closed++ }
$fg=[HKP]::GetForegroundWindow()
$wins=[HKP]::All()
foreach($w in $wins){
  if($w.Pid -eq $me){ continue }
  $pn=PName $w.Pid
  if(IsRemoteProc $pn ([int]$w.Pid)){ L "remoting window seen and ignored: $pn '$($w.Title)' class=$($w.Cls) $ctx"; continue }   # Chrome Remote Desktop: never close, never touch
  if($pn -eq 'StreamUpdate' -or $w.Title -eq 'LiveUpdate'){ continue }   # updater dialog: only HKTV-Updater.ps1 handles it (Skip this version), never close it here
  if($pn -match $protectProc){ if($pn -ne 'StreamFab64'){ continue } }
  if($w.Cls -match '^(Shell_TrayWnd|Shell_SecondaryTrayWnd|Progman|WorkerW|NotifyIconOverflowWindow|TaskListThumbnailWnd|XamlExplorerHostIslandWindow)$'){ continue }
  if($w.Title -match $secTitle -or $w.Cls -match 'Credential|Consent'){ continue }
  if($w.W -le 0 -or $w.Ht -le 0){ continue }
  if($pn -eq 'StreamFab64'){
    # StreamFab's own extra windows (promo, update, survey): only if not main/needed, and only by a safe close button or WM_CLOSE for a titled promo/ad window
    if($w.Cls -match $sfKeepClass){ continue }
    # never the main window or anything big (the main window holds the myTV SUPER page, the DRM MPD Downloader and the License / close dialogs inside it)
    if($sfMain -contains $w.H.ToInt64()){ continue }
    if(($w.W*$w.Ht) -ge (0.40*$screenArea)){ continue }
    $ae=$null; try{ $ae=[System.Windows.Automation.AutomationElement]::FromHandle($w.H) }catch{}
    $btn=$null; $needed=$false
    if($ae){ if($ae.Current.ClassName -match $sfKeepClass){ continue } }
    if($ae){ foreach($b in $ae.FindAll([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button)))){ if($b.Current.Name -match $safeBtn -and -not $b.Current.IsOffscreen){ $btn=$b; break } } }
    if($ae){ foreach($b in $ae.FindAll([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button)))){ if($b.Current.Name -match 'Download|Cancel|Start|Analy|Confirm|Quit|Exit|OK|Yes|No$|下載|取消|確定|退出' -or $b.Current.AutomationId -match 'pushButton_(Cancel|Download|OK)'){ $needed=$true; break } } }
    if($needed){ continue }
    if($btn){ try{ $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); L "popup dismissed (button '$($btn.Current.Name)'): StreamFab64 '$($w.Title)' class=$($w.Cls) $ctx"; $closed++ }catch{} }
    elseif($w.Title -match 'promo|Promo|Offer|offer|Discount|Sale|Black Friday|Upgrade|upgrade|Survey|Rate|Feedback|Newsletter|Update|優惠|促銷'){ CloseWin $w $pn 'StreamFab promo' }
    continue }
  if($pn -match $killProc){ CloseWin $w $pn 'known updater/promo'; continue }
  if($w.Cls -match 'Toast|toast' -or ($pn -eq 'ShellExperienceHost' -and $w.Title -match 'notification|Notification')){ CloseWin $w $pn 'toast'; continue }
  if($w.H -eq $fg){
    $isDialog=($w.Cls -eq '#32770')
    $small=(($w.W*$w.Ht) -lt (0.45*$screenArea))
    if($isDialog -or ($small -and $w.Title)){ CloseWin $w $pn 'foreground popup' }
    else { L "foreground window left alone (large normal window): $pn '$($w.Title)' class=$($w.Cls) $ctx" } } }
if($closed -gt 0){ Start-Sleep -Milliseconds 800 }
# IT Lead 11 Dec 2026: condor83 ep 1 failed 3x with code 7 because a QCef.exe "#32770" dialog "Initialization error 1" (OK button)
# sat over StreamFab, and StreamFab's window was left small (restored, ~1256x749), so the page showed a cramped mobile layout.
# 1) press OK on a QCef "Initialization error" dialog (never anything else); 2) maximize StreamFab's main window if it is not maximized.
try{
  Add-Type -TypeDefinition @'
using System;using System.Runtime.InteropServices;
public class HKPI{
 [DllImport("user32.dll")]public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32.dll")]public static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")]public static extern bool IsZoomed(IntPtr h);
 [DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);
}
'@ -ErrorAction SilentlyContinue
  foreach($qw in [HKP]::All()){
    if($qw.Cls -ne '#32770'){ continue }
    $qpn=PName $qw.Pid; if($qpn -ne 'QCef'){ continue }
    $qae=$null; try{ $qae=[System.Windows.Automation.AutomationElement]::FromHandle($qw.H) }catch{}
    if(-not $qae){ continue }
    $isInit=$false; $okBtn=$null
    foreach($d in $qae.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){
      if($d.Current.Name -match '^Initialization error'){ $isInit=$true }
      if($d.Current.Name -eq 'OK' -and -not $okBtn){ $okBtn=$d } }
    if($isInit -and $okBtn -and $okBtn.Current.NativeWindowHandle -ne 0){
      [HKPI]::SendMessage([IntPtr]$okBtn.Current.NativeWindowHandle,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero) | Out-Null; Start-Sleep -Milliseconds 800
      L "popup dismissed (OK): QCef '$($qw.Title)' dialog '$($qw.Title)' Initialization error $ctx"; $closed++ }
  }
  foreach($mh in $sfMain){ if($mh -ne 0){ $hp=[IntPtr]$mh; if([HKPI]::IsWindow($hp) -and -not [HKPI]::IsZoomed($hp)){ [HKPI]::ShowWindow($hp,3) | Out-Null; Start-Sleep -Milliseconds 800; L "StreamFab main window was not maximized: maximized it $ctx" } } }
}catch{ L "init-error/maximize step failed: $($_.Exception.Message) $ctx" }
Write-Output $closed
