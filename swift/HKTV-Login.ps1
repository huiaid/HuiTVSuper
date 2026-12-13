# HKTV-Login.ps1 - IT Lead, 10 Dec 2026 (v2, 8:30 PM PT). myTV SUPER sign-in helper for StreamFab's built-in browser on Angus-SWIFT.
# Site layout (seen 10 Dec 2026): header top-right is a Hyperlink (class Memberzone_btn_profile) named 訪客 when signed out, "Yau Pung" when signed in.
#   Signed out: click 訪客 -> menu item Hyperlink "登入 | 訂購" -> modal with two Edit fields (客戶號碼 / TVB會員賬戶電郵, 賬戶密碼 / 登入密碼) and a 登入 button (disabled until both are filled).
# Modes: -DetectOnly (read-only) | -LoginTest (sign out, sign in, pick Yau Pung) | -Relogin (only if signed out).
# Credential: Windows Credential Manager generic credential HKTV-myTVSUPER via CredRead. The password is never printed or logged; the user name is not logged either.
# Any OTP / captcha / SMS / email code / security prompt / unexpected screen: screenshot, "LOGIN TEST FAILED: <step>", exit 9, no retry.
param([switch]$DetectOnly,[switch]$LoginTest,[switch]$Relogin,[int]$Ep=1,[string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log',[string]$ShotDir='C:\Users\Angus Hui\Scripts\HKTV-Batch')
$ErrorActionPreference='Continue'
function L($m){ Add-Content -Path $LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
Add-Type @'
using System;using System.Runtime.InteropServices;
public class HKL{
[DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);
[DllImport("user32.dll")]public static extern void mouse_event(uint f,int x,int y,uint d,UIntPtr e);
[DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);
[DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")]public static extern void keybd_event(byte v,byte s,uint f,UIntPtr e);
public static void Click(int x,int y){SetCursorPos(x,y);System.Threading.Thread.Sleep(150);mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);}
public static void Front(IntPtr h){keybd_event(0x12,0,0,UIntPtr.Zero);SetForegroundWindow(h);keybd_event(0x12,0,2,UIntPtr.Zero);}
}
public class CRD{
[StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] public struct CREDENTIAL{public int Flags;public int Type;public string TargetName;public string Comment;public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;public int CredentialBlobSize;public IntPtr CredentialBlob;public int Persist;public int AttributeCount;public IntPtr Attributes;public string TargetAlias;public string UserName;}
[DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool CredRead(string target,int type,int flags,out IntPtr cred);
[DllImport("advapi32.dll")] public static extern void CredFree(IntPtr p);
}
'@
[HKL]::SetProcessDPIAware() | Out-Null
$R=[System.Windows.Automation.AutomationElement]::RootElement
$Prof='Yau Pung'
$UA=[System.Windows.Automation.AutomationElement]

function Shot($tag){ try{ $p=Join-Path $ShotDir ("login-$tag-ep$Ep-"+(Get-Date -Format 'HHmmss')+'.png'); $b=New-Object Drawing.Bitmap 3840,2400; $g=[Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0,0,0,0,$b.Size); $b.Save($p); $g.Dispose(); $b.Dispose(); return $p }catch{ return '' } }
function Fail($step,$why){ $p=Shot 'failed'; L "LOGIN TEST FAILED: $step ($why) screenshot=$p"; Write-Output "LOGIN TEST FAILED: $step"; exit 9 }
function SFProc { Get-Process StreamFab64 -ErrorAction SilentlyContinue | select -First 1 }
function MainWin { $sf=SFProc; if(-not $sf){ return $null }; $R.FindFirst([System.Windows.Automation.TreeScope]::Children,(New-Object System.Windows.Automation.PropertyCondition($UA::ProcessIdProperty,$sf.Id))) }
function AllEls { $w=MainWin; if(-not $w){ return @() }; $o=@($w); $o+=@($w.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)); return $o }
function Vis($e){ try{ $b=$e.Current.BoundingRectangle; return (-not $e.Current.IsOffscreen) -and $b.Width -gt 0 -and $b.Height -gt 0 -and $b.Width -lt 100000 }catch{ return $false } }
function Names { @(AllEls | ? { (Vis $_) -and $_.Current.Name } | % { $_.Current.Name.Trim() }) }
function CT($e){ $e.Current.ControlType.ProgrammaticName.Replace('ControlType.','') }
function FindName([string]$pattern,[string]$type=''){ foreach($e in (AllEls)){ if(-not (Vis $e)){ continue }; $n=$e.Current.Name; if(-not $n){ continue }; if($type -and (CT $e) -ne $type){ continue }; if($n.Trim() -match $pattern){ return $e } }; return $null }
function ClickEl($e){ $b=$e.Current.BoundingRectangle; [HKL]::Click([int]($b.X+$b.Width/2),[int]($b.Y+$b.Height/2)) }
function InvokeOrClick($e){ try{ $e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }catch{ ClickEl $e } }
function HeaderEl { foreach($e in (AllEls)){ if((Vis $e) -and (CT $e) -eq 'Hyperlink' -and $e.Current.ClassName -like '*Memberzone_btn_profile*'){ return $e } }; return $null }
function FormEdits { @(AllEls | ? { (Vis $_) -and (CT $_) -eq 'Edit' -and $_.Current.ClassName -like '*MuiFilledInput-input*' }) }
function Challenge {
  $ns=Names
  $hit=@($ns | ? { $_ -match '驗證碼|驗証碼|一次性|verification code|one-time|OTP|captcha|CAPTCHA|滑塊|安全驗證|輸入驗證|短訊|SMS|電郵驗證|Passkey|通行密鑰|雙重|兩步' })
  if($hit.Count){ return ($hit | select -First 3) -join ' / ' }; return $null }
function PickerItem { foreach($e in (AllEls)){ if((Vis $e) -and (CT $e) -eq 'ListItem' -and $e.Current.ClassName -notlike '*add_new*' -and $e.Current.Name -like ('*'+$Prof)){ return $e } }; return $null }
function State {
  if(FindName '^選擇使用者$'){ return 'profile-picker' }
  $h=HeaderEl
  if($h){ $n=$h.Current.Name.Trim(); if($n -eq '訪客'){ return 'signed-out' }; if($n -like "*$Prof*"){ return 'signed-in' }; if($n){ return 'signed-in-other' } }
  if((FormEdits).Count -ge 2){ return 'login-form' }
  $ns=Names; if(@($ns | ? { $_ -match '首頁|節目表|觀看更多集數' }).Count -eq 0){ return 'no-page' }
  return 'unknown' }
function WaitState([int]$sec=30){ $t0=Get-Date; $s='no-page'; while(((Get-Date)-$t0).TotalSeconds -lt $sec){ $s=State; if($s -in 'signed-out','signed-in','signed-in-other','login-form','profile-picker'){ return $s }; Start-Sleep 2 }; return $s }
function Prepare {
  $sf=SFProc; if(-not $sf){ Fail 'prepare' 'StreamFab is not running' }
  [HKL]::ShowWindow($sf.MainWindowHandle,3) | Out-Null; Start-Sleep 1; [HKL]::Front($sf.MainWindowHandle); Start-Sleep 2 }

if($DetectOnly){ $st=WaitState 20; L "login detect: $st"; Write-Output $(if($st -eq 'signed-in'){'DETECT: signed-in'}elseif($st -eq 'signed-out'){'DETECT: signed-out'}else{"DETECT: $st"}); if($st -eq 'signed-in'){ exit 0 } elseif($st -eq 'signed-out'){ exit 1 } else { exit 2 } }

function OpenLoginForm {
  if((FormEdits).Count -ge 2){ return }
  $h=HeaderEl; if(-not $h){ Fail 'open login form' 'header 訪客 button not found' }
  InvokeOrClick $h; Start-Sleep 2
  $c=Challenge; if($c){ Fail 'open login form' "challenge on screen: $c" }
  $li=$null; for($k=0;$k -lt 6 -and -not $li;$k++){ $li=FindName '^登入' 'Hyperlink'; if(-not $li){ Start-Sleep 1 } }
  if(-not $li){ Fail 'open login form' 'menu item 登入 | 訂購 not found' }
  InvokeOrClick $li
  $ed=@(); for($k=0;$k -lt 15 -and $ed.Count -lt 2;$k++){ Start-Sleep 1; $ed=@(FormEdits) }
  if($ed.Count -lt 2){ Fail 'find login form' "found $($ed.Count) input field(s)" } }

function DoLogin {
  $c=Challenge; if($c){ Fail 'before sign-in' "challenge on screen: $c" }
  OpenLoginForm
  $ed=@(FormEdits)
  $uEd=$ed | ? { $_.Current.Name -match '客戶號碼|電郵' } | select -First 1; if(-not $uEd){ $uEd=$ed[0] }
  $pEd=$ed | ? { $_.Current.Name -match '密碼' } | select -First 1; if(-not $pEd){ $pEd=$ed[1] }
  $p=[IntPtr]::Zero
  if(-not [CRD]::CredRead('HKTV-myTVSUPER',1,0,[ref]$p)){ Fail 'read credential' 'HKTV-myTVSUPER not found in Windows Credential Manager' }
  $user=$null; $pw=$null; $bytes=$null
  try{
    $cr=[Runtime.InteropServices.Marshal]::PtrToStructure($p,[type][CRD+CREDENTIAL])
    $user=$cr.UserName
    $bytes=New-Object byte[] $cr.CredentialBlobSize; [Runtime.InteropServices.Marshal]::Copy($cr.CredentialBlob,$bytes,0,$bytes.Length)
    $pw=[Text.Encoding]::Unicode.GetString($bytes)
  } finally { if($bytes){ [Array]::Clear($bytes,0,$bytes.Length) }; [CRD]::CredFree($p) }
  if(-not $user -or -not $pw){ $pw=$null; Fail 'read credential' 'credential has empty user or password' }
  try{
    ClickEl $uEd; Start-Sleep -Milliseconds 600
    $fe=$UA::FocusedElement; if($fe.Current.AutomationId -ne $uEd.Current.AutomationId){ $pw=$null; Fail 'focus user field' 'user field did not take focus' }
    $escU=-join ($user.ToCharArray() | % { if('+^%~(){}[]'.Contains([string]$_)){ '{'+$_+'}' } else { [string]$_ } })
    [System.Windows.Forms.SendKeys]::SendWait($escU); $escU=$null
    Start-Sleep -Milliseconds 600
    ClickEl $pEd; Start-Sleep -Milliseconds 600
    $fe=$UA::FocusedElement; if($fe.Current.AutomationId -ne $pEd.Current.AutomationId){ $pw=$null; Fail 'focus password field' 'password field did not take focus; nothing typed' }
    $escP=-join ($pw.ToCharArray() | % { if('+^%~(){}[]'.Contains([string]$_)){ '{'+$_+'}' } else { [string]$_ } })
    [System.Windows.Forms.SendKeys]::SendWait($escP); $escP=$null
  } finally { $pw=$null; $user=$null; [GC]::Collect() }
  L "login: credential entered (user and password not logged)"
  Start-Sleep 2
  $sub=$null; for($k=0;$k -lt 8 -and -not $sub;$k++){ $x=FindName '^登入$' 'Button'; if($x -and $x.Current.IsEnabled){ $sub=$x } else { Start-Sleep 1 } }
  if(-not $sub){ Fail 'submit' '登入 button stayed disabled (fields not accepted)' }
  InvokeOrClick $sub
  # wait for the result: signed in, or something unexpected
  $t0=Get-Date; $res=''
  while(((Get-Date)-$t0).TotalSeconds -lt 40){ Start-Sleep 2
    $c=Challenge; if($c){ Fail 'after sign-in submit' "challenge on screen: $c" }
    $s=State
    if($s -in 'signed-in','signed-in-other','profile-picker'){ $res=$s; break }
    if($s -eq 'signed-out' -and (FormEdits).Count -eq 0 -and ((Get-Date)-$t0).TotalSeconds -gt 12){ $res='signed-out-after-submit'; break } }
  if(-not $res){ $names=@(Names | ? { $_ -match '錯誤|失敗|不正確|無效|invalid|incorrect|error|請輸入|稍後' } | select -First 3) -join ' / '; Fail 'after sign-in submit' "no signed-in state after 40 s; screen text: $names" }
  if($res -eq 'signed-out-after-submit'){ Fail 'after sign-in submit' 'form closed but header still shows 訪客' }
}

function PickProfile {
  Start-Sleep 3
  $c=Challenge; if($c){ Fail 'pick profile' "challenge on screen: $c" }
  $s=State
  if($s -eq 'signed-in'){ L "login: header shows $Prof"; return }
  if($s -eq 'profile-picker'){
    $it=PickerItem; if(-not $it){ Fail 'pick profile' "profile picker shown but no '$Prof' tile" }
    $btn=$it.FindFirst([System.Windows.Automation.TreeScope]::Descendants,(New-Object System.Windows.Automation.PropertyCondition($UA::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button)))
    if($btn){ InvokeOrClick $btn } else { InvokeOrClick $it }
    L "login: picked profile '$Prof' on the 選擇使用者 screen"; Start-Sleep 6
    $s=WaitState 25
    if($s -eq 'profile-picker'){ Fail 'pick profile' 'picker still showing after clicking the tile' }
    return }
  # header shows another name or a profile picker is on screen: click a visible element named Yau Pung (not the header itself)
  $e=FindName ('^'+[regex]::Escape($Prof)+'$')
  if($e){ InvokeOrClick $e; Start-Sleep 5; L "login: clicked profile '$Prof'" }
  else { $h=HeaderEl; if($h){ InvokeOrClick $h; Start-Sleep 2; $e=FindName ('^'+[regex]::Escape($Prof)+'$'); if($e){ InvokeOrClick $e; Start-Sleep 5; L "login: picked '$Prof' from the profile menu" } } }
  $s=WaitState 15
  if($s -ne 'signed-in'){ Fail 'pick profile' "header state is $s, '$Prof' not selected" } }

function ConfirmSignedIn([int]$sec=30){ $t0=Get-Date; while(((Get-Date)-$t0).TotalSeconds -lt $sec){ if((State) -eq 'signed-in'){ return $true }; Start-Sleep 2 }; return ((State) -eq 'signed-in') }
function SignOut {
  $h=HeaderEl; if(-not $h){ Fail 'sign out' 'header profile button not found' }
  InvokeOrClick $h; Start-Sleep 3
  $so=$null; for($k=0;$k -lt 4 -and -not $so;$k++){ $so=FindName '^(登出|登出帳戶|Logout|Log out|Log Out|Sign out|Sign Out)$' 'Hyperlink'; if(-not $so){ $so=FindName '^(登出|登出帳戶|Logout|Log out|Sign out)$' }; if(-not $so){ Start-Sleep 2 } }
  if(-not $so){ Fail 'sign out' 'no 登出 item in the account menu' }
  InvokeOrClick $so; Start-Sleep 4
  $cf=FindName '^(確定|確認|Confirm|OK|Yes)$' 'Button'; if($cf){ InvokeOrClick $cf; Start-Sleep 4 }
  $s=WaitState 30; L "LOGIN TEST: after sign-out state=$s"
  if($s -eq 'signed-in' -or $s -eq 'signed-in-other'){ Fail 'sign out' 'still signed in after sign-out' } }

if($LoginTest){
  L "LOGIN TEST: start (ep $Ep redo)"
  Prepare
  $st=WaitState 30
  if($st -in 'signed-in','signed-in-other'){ SignOut }
  elseif($st -in 'signed-out','login-form','profile-picker'){ L "LOGIN TEST: already signed out" }
  else { Fail 'sign out' "page state is $st after waiting 30 s" }
  if($st -ne 'profile-picker'){ DoLogin }; PickProfile
  if(ConfirmSignedIn 30){ $p=Shot 'ok'; L "LOGIN TEST OK (signed in as $Prof) screenshot=$p"; Write-Output 'LOGIN TEST OK'; exit 0 }
  Fail 'confirm signed in' "state=$(State)"
}
if($Relogin){
  Prepare
  $st=WaitState 30
  if($st -eq 'signed-in'){ L "login: signed in already as $Prof"; exit 0 }
  if($st -notin 'signed-out','login-form','signed-in-other','profile-picker'){ L "login: state $st, not acting"; exit 2 }
  if($st -in 'signed-out','login-form'){ DoLogin }
  PickProfile
  if(ConfirmSignedIn 30){ $p=Shot 'ok'; L "LOGIN TEST OK (re-login, signed in as $Prof) screenshot=$p"; Write-Output 'LOGIN TEST OK'; exit 0 }
  Fail 'confirm signed in' "state=$(State)"
}
Write-Output 'nothing to do (use -DetectOnly, -LoginTest or -Relogin)'; exit 0
