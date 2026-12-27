<#
 FlyVPN-Control.ps1 v5  -  HKTV helper for Angus-SWIFT (IT Lead, 10 Dec 2026)
 Usage:  -Action Connect | Disconnect | Status | Diagnose
 Connect/Disconnect/Diagnose need admin (run via the "HKTV VPN ..." scheduled tasks). Status works without admin.
 v2: FlyVPN's sciter UI exposes no UI Automation children, even elevated, so the window is read with Windows'
     built-in OCR and clicked by window-relative position.
 v3: before EVERY click: hide Norton toasters, make FlyVPN topmost + foreground, confirm it is foreground and is
     the window under the pointer; real mouse move + hover + slower press; after Connect, OCR confirms the status
     changed (re-click once, then double-click the row); fixed #160 search; failures record who was in front.
     v4: fixed hit-test string split (regex bug that made every click look blocked); hit-test is now advisory when FlyVPN is foreground.
     If the public IP is already Hong Kong without the VPN (laptop is in HK), Connect does nothing.
 Output: C:\ProgramData\HKTV\FlyVPN-Control.log  and  C:\ProgramData\HKTV\vpn-status.json
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidateSet('Connect','Disconnect','Status','Diagnose')][string]$Action,
  [string]$SelfTest,      # 'OcrList' : OCR + parse an existing screenshot (-ImagePath), no clicks, no admin
  [string]$ImagePath
)
$ErrorActionPreference = 'Continue'
$Base       = 'C:\ProgramData\HKTV'
$LogFile    = Join-Path $Base 'FlyVPN-Control.log'
$StatusFile = Join-Path $Base 'vpn-status.json'
$StateFile  = Join-Path $Base 'vpn-state.json'
$DiagDir    = Join-Path $Base 'diag'
$WorkDir    = Join-Path $DiagDir 'work'
$FlyExe     = 'C:\Program Files (x86)\FlyVPN\FlyVPN.exe'
$PS51       = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$FallbackServer = '160'
$MaxAttempts = 6
# Window-relative layout (fractions of the FlyVPN main window; measured 10 Dec 2026 on 2087x1525 px window)
$L_Connect  = @(0.8716, 0.9161)   # Connect / Disconnect button
$L_Refresh  = @(0.8927, 0.1284)   # re-measure latency icon
$L_Search   = @(0.4454, 0.0564)   # search box
$L_ListLeft = 0.33                # server list starts right of this
$L_Status   = @(0.33, 0.88, 0.75, 0.98)   # status text area (x1,y1,x2,y2) - "Disconnected"/"Connected"

function Write-Log([string]$m) {
  $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Action, $m
  try { Add-Content -Path $LogFile -Value $line -Encoding utf8 -ErrorAction Stop } catch {}
  [Console]::Out.WriteLine($line)      # never into the pipeline (v1 bug: log lines polluted return values)
}
function Test-Admin {
  ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Get-State { try { Get-Content $StateFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null } }
function Save-State($o) { try { $o | ConvertTo-Json -Compress | Set-Content -Path $StateFile -Encoding utf8 -NoNewline -ErrorAction Stop } catch {} }
function Save-Status([System.Collections.IDictionary]$o) {
  $o['time'] = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
  $o['action'] = $Action
  $json = [pscustomobject]$o | ConvertTo-Json -Compress
  try {
    $tmp = "$StatusFile.tmp"
    Set-Content -Path $tmp -Value $json -Encoding utf8 -NoNewline -ErrorAction Stop
    Move-Item -Path $tmp -Destination $StatusFile -Force -ErrorAction Stop
  } catch { Write-Log ('status file not writable (' + $_.Exception.Message + ')') }
  [Console]::Out.WriteLine($json)
}

# ---------- network checks (no admin needed) ----------
function Get-TapUp {
  # FlyVPN uses a TAP-Windows V9 adapter (ComponentID tap0901); excludes OpenVPN Connect and VPN Unlimited.
  @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.ComponentID -eq 'tap0901' -and $_.Status -eq 'Up' })
}
function Get-Geo {
  $tries = @(
    @{ u = 'https://ipinfo.io/json'; f = { param($r) if ($r.ip) { [pscustomobject]@{ ip = $r.ip; cc = $r.country; country = $r.country; org = $r.org; src = 'ipinfo.io' } } } },
    @{ u = 'http://ip-api.com/json/?fields=status,country,countryCode,isp,query'; f = { param($r) if ($r.query) { [pscustomobject]@{ ip = $r.query; cc = $r.countryCode; country = $r.country; org = $r.isp; src = 'ip-api.com' } } } },
    @{ u = 'https://ipapi.co/json/'; f = { param($r) if ($r.ip) { [pscustomobject]@{ ip = $r.ip; cc = $r.country_code; country = $r.country_name; org = $r.org; src = 'ipapi.co' } } } }
  )
  foreach ($t in $tries) {
    try {
      $r = Invoke-RestMethod -Uri $t.u -TimeoutSec 8 -Headers @{ 'Cache-Control' = 'no-cache' } -ErrorAction Stop
      $g = & $t.f $r
      if ($g -and $g.cc) { return $g }
    } catch {}
  }
  return $null
}
function Get-NetSnapshot {
  $tap = Get-TapUp
  $geo = Get-Geo
  $st = Get-State
  [ordered]@{
    connected   = [bool]($tap.Count -gt 0)
    hongKong    = [bool]($geo -and $geo.cc -eq 'HK')
    tapAdapter  = if ($tap.Count) { $tap[0].Name } else { $null }
    server      = if ($tap.Count -and $st) { $st.server } else { $null }
    ping        = if ($tap.Count -and $st) { $st.ping } else { $null }
    ip          = if ($geo) { $geo.ip } else { $null }
    countryCode = if ($geo) { $geo.cc } else { $null }
    country     = if ($geo) { $geo.country } else { $null }
    org         = if ($geo) { $geo.org } else { $null }
    geoSource   = if ($geo) { $geo.src } else { 'unreachable' }
  }
}

# ---------- OCR (built-in Windows.Media.Ocr via Windows PowerShell 5.1; nothing installed) ----------
$OcrScript = @'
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
function Get-Ocr([string]$png) {
  $env:HKTV_OCR_PATH = $png
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($OcrScript))
  $raw = & $PS51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $enc 2>$null
  @($raw | ForEach-Object {
      $p = "$_" -split "\t", 5
      if ($p.Count -eq 5) { [pscustomobject]@{ X1 = [int]$p[0]; Y1 = [int]$p[1]; X2 = [int]$p[2]; Y2 = [int]$p[3]; Text = $p[4].Trim(); CY = ([int]$p[1] + [int]$p[3]) / 2 } }
    })
}
# Pure parser: OCR lines of a main-window screenshot (W x H px) -> server rows
function ConvertFrom-OcrList($lines, [int]$W, [int]$H) {
  $listX = $W * $L_ListLeft
  $titles = @($lines | Where-Object { $_.X1 -gt $listX -and $_.Text -match '(?i)hong\s*kong\s*[#\W]?\s*(\d{1,4})\b' })
  @(foreach ($t in $titles) {
      [void]($t.Text -match '(?i)hong\s*kong\s*[#\W]?\s*(\d{1,4})\b'); $num = $Matches[1]
      $same = @($lines | Where-Object { $_.X1 -gt $listX -and [math]::Abs($_.CY - $t.CY) -le 22 })
      $rowText = ($same | Sort-Object X1 | ForEach-Object Text) -join ' | '
      $ping = $null; if ($rowText -match '(\d{1,5})\s*m\s*s\b') { $ping = [int]$Matches[1] }
      [pscustomobject]@{ Server = $num; Ping = $ping; Residential = [bool]($rowText -match '(?i)resid'); Testing = [bool]($rowText -match '(?i)test')
        ClickX = [int](($t.X1 + $t.X2) / 2); ClickY = [int]$t.CY; Text = $rowText }
    })
}
function Select-Candidates($rows) {
  # 26 Dec 2026: residential servers can be listed with no latency (#154, #164). Try those before the #160 fallback,
  # then other visible Hong Kong servers, instead of stopping after one failed fallback search.
  $res = @($rows | Where-Object { $_.Residential -and $null -ne $_.Ping } | Sort-Object Ping)
  $seen = @{}; $list = [Collections.Generic.List[object]]::new()
  foreach ($r in $res) { if (-not $seen[$r.Server]) { $seen[$r.Server] = 1; $list.Add($r) } }
  foreach ($r in @($rows | Where-Object { $_.Residential -and $null -eq $_.Ping })) {
    if (-not $seen[$r.Server]) { $seen[$r.Server] = 1; $list.Add($r) }
  }
  if (-not $seen[$FallbackServer]) { $list.Add([pscustomobject]@{ Server = $FallbackServer; Ping = $null; Residential = $true; Fallback = $true }) }
  foreach ($r in @($rows | Where-Object { -not $_.Residential -and $null -ne $_.Ping } | Sort-Object Ping)) {
    if (-not $seen[$r.Server]) { $seen[$r.Server] = 1; $list.Add($r) }
  }
  $list
}

if ($SelfTest -eq 'OcrList') {
  Add-Type -AssemblyName System.Drawing
  $img = [System.Drawing.Image]::FromFile($ImagePath); $W = $img.Width; $H = $img.Height; $img.Dispose()
  $lines = Get-Ocr $ImagePath
  "OCR lines: $($lines.Count)  image: $($W)x$($H)"
  $st = @($lines | Where-Object { $_.X1 -gt $W * $L_Status[0] -and $_.X2 -lt $W * $L_Status[2] -and $_.Y1 -gt $H * $L_Status[1] -and $_.Y2 -lt $H * $L_Status[3] } | ForEach-Object Text) -join ' '
  "status text: $st"
  $rows = ConvertFrom-OcrList $lines $W $H
  $rows | Format-Table Server, Ping, Residential, Testing, ClickX, ClickY, Text -AutoSize | Out-String -Width 220
  'Candidate order: ' + ((Select-Candidates $rows | ForEach-Object { "#$($_.Server)" + $(if ($_.Fallback) { '(fallback)' } else { "($($_.Ping)ms)" }) }) -join ', ')
  'Connect button at: ' + [int]($W * $L_Connect[0]) + ',' + [int]($H * $L_Connect[1]) + '   refresh: ' + [int]($W * $L_Refresh[0]) + ',' + [int]($H * $L_Refresh[1]) + '   search: ' + [int]($W * $L_Search[0]) + ',' + [int]($H * $L_Search[1])
  return
}

# ---------- Status (no admin) ----------
if ($Action -eq 'Status') {
  $s = Get-NetSnapshot
  $s['result'] = 'ok'; $s['message'] = 'status read'
  Save-Status $s
  'connected : ' + $(if ($s.connected) { 'yes' } else { 'no' })
  'hong kong : ' + $(if ($s.hongKong) { 'yes' } else { 'no' })
  'server    : ' + $(if ($s.server) { '#' + $s.server } else { '(unknown)' })
  "ip        : $($s.ip)  ($($s.country), $($s.org)) via $($s.geoSource)"
  return
}

# ---------- Disconnect no-op: FlyVPN not running or no TAP adapter up ----------
if ($Action -eq 'Disconnect' -and ((Get-TapUp).Count -eq 0 -or -not (Get-Process FlyVPN -ErrorAction SilentlyContinue))) {
  $s = Get-NetSnapshot; $s['result'] = 'ok'; $s['message'] = 'not connected; nothing to do'
  Write-Log "no-op: FlyVPN not running or no TAP adapter up (ip=$($s.ip) $($s.countryCode))"; Save-Status $s; exit 0
}

# ---------- Connect: already in Hong Kong? (Angus 10 Dec 2026: no VPN needed when the laptop is in HK) ----------
if ($Action -eq 'Connect') {
  $s = Get-NetSnapshot
  if ($s.hongKong -and -not $s.connected) {
    $s['result'] = 'ok'; $s['message'] = 'already in Hong Kong, no VPN needed'
    Write-Log "no-op: public IP $($s.ip) is HK and no TAP adapter is up"; Save-Status $s; exit 0
  }
  if ($s.hongKong -and $s.connected) {
    $s['result'] = 'ok'; $s['message'] = 'already connected'
    Write-Log "already connected in HK ($($s.ip))"; Save-Status $s; exit 0
  }
}

# ---------- everything below drives the FlyVPN UI and needs admin ----------
if (-not (Test-Admin)) {
  Write-Log 'refused: Connect/Disconnect/Diagnose must run elevated (use the HKTV VPN scheduled tasks)'
  Save-Status ([ordered]@{ result = 'failed'; message = 'not elevated' }); exit 2
}
if ($Action -in @('Connect','Diagnose') -and (Get-Process -Name consent -ErrorAction SilentlyContinue)) {
  Write-Log 'uac_prompt: a UAC consent prompt is open; not driving FlyVPN'
  Save-Status ([ordered]@{ result = 'uac_prompt'; message = 'uac_prompt: a UAC consent prompt is open; not launching FlyVPN or clicking' })
  exit 4
}
$mutex = [Threading.Mutex]::new($false, 'Global\HKTV-FlyVPN-Control')
if (-not $mutex.WaitOne(0)) { Write-Log 'another FlyVPN-Control run is active; exiting'; exit 3 }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public static class HkU {
  public delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EP e, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int p);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Ri, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, int f, IntPtr e);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(int f, int x, int y, int d, IntPtr e);
  [DllImport("user32.dll")] public static extern IntPtr SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(int a, int b, bool f);
  [DllImport("kernel32.dll")] public static extern int GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct PT { public int x, y; }
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(PT p);
  [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, int f);
  public static List<IntPtr> Windows() { var l = new List<IntPtr>(); EnumWindows((h, x) => { l.Add(h); return true; }, IntPtr.Zero); return l; }
  public static int Pid(IntPtr h) { int p; GetWindowThreadProcessId(h, out p); return p; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Title(IntPtr h) { var s = new StringBuilder(256); GetWindowText(h, s, 256); return s.ToString(); }
  public static void Topmost(IntPtr h, bool on) { SetWindowPos(h, new IntPtr(on ? -1 : -2), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040); }  // NOSIZE|NOMOVE|SHOWWINDOW
  public static string Hit(int x, int y) { PT p = new PT(); p.x = x; p.y = y; IntPtr h = WindowFromPoint(p); if (h == IntPtr.Zero) return "0|none|0";
    IntPtr t = GetAncestor(h, 2); if (t == IntPtr.Zero) t = h; return Pid(t) + "|" + Cls(t) + "|" + t.ToString(); }
  public static void Front(IntPtr h) {
    IntPtr fg = GetForegroundWindow(); int fp; int ft = fg == IntPtr.Zero ? 0 : GetWindowThreadProcessId(fg, out fp); int me = GetCurrentThreadId();
    bool att = ft != 0 && ft != me && AttachThreadInput(me, ft, true);
    keybd_event(0x12, 0, 0, IntPtr.Zero); BringWindowToTop(h); SetForegroundWindow(h); keybd_event(0x12, 0, 2, IntPtr.Zero);
    if (att) AttachThreadInput(me, ft, false); }
  public static void Click(int x, int y, bool dbl) {
    SetCursorPos(x - 40, y - 25); System.Threading.Thread.Sleep(80); SetCursorPos(x, y);
    mouse_event(1, 1, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(30); mouse_event(1, -1, 0, 0, IntPtr.Zero);   // real WM_MOUSEMOVE so the page sees hover
    System.Threading.Thread.Sleep(300);
    mouse_event(2, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(70); mouse_event(4, 0, 0, 0, IntPtr.Zero);
    if (dbl) { System.Threading.Thread.Sleep(110); mouse_event(2, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(70); mouse_event(4, 0, 0, 0, IntPtr.Zero); } }
}
"@
[void][HkU]::SetProcessDpiAwarenessContext([IntPtr](-4))   # per-monitor v2: window rects and clicks in physical pixels
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

function Get-FlyWindows {
  $p = Get-Process FlyVPN -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $p) { return @() }
  @([HkU]::Windows() | Where-Object { [HkU]::Pid($_) -eq $p.Id -and [HkU]::Cls($_) -eq 'H-SMILE-FRAME' } | ForEach-Object {
      $r = New-Object HkU+R; [void][HkU]::GetWindowRect($_, [ref]$r)
      [pscustomobject]@{ H = $_; Title = [HkU]::Title($_); Visible = [HkU]::IsWindowVisible($_); L = $r.L; T = $r.T; W = $r.Ri - $r.L; Hh = $r.B - $r.T }
    })
}
function Hide-Toasters { foreach ($h in [HkU]::Windows()) { if ([HkU]::Cls($h) -eq 'GeniumToaster') { [void][HkU]::ShowWindow($h, 0) } } }
function Get-Main { Get-FlyWindows | Where-Object { $_.Visible -and $_.Title -eq 'FlyVPN' } | Sort-Object { $_.W * $_.Hh } -Descending | Select-Object -First 1 }
function Save-Shot($w, [string]$path) {
  # 26 Dec 2026: CopyFromScreen can fail with "handle is invalid" on a secure desktop or locked screen.
  # Retry briefly, then BitBlt the same rectangle. If both fail, raise screen_unavailable instead of a bare exception.
  $last = $null
  for ($i = 1; $i -le 3; $i++) {
    try {
      $bmp = New-Object System.Drawing.Bitmap $w.W, $w.Hh
      $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($w.L, $w.T, 0, 0, $bmp.Size)
      $bmp.Save($path); $g.Dispose(); $bmp.Dispose(); return $path
    } catch {
      $last = $_.Exception.Message
      try { if ($g) { $g.Dispose() } } catch {}
      try { if ($bmp) { $bmp.Dispose() } } catch {}
      Start-Sleep -Seconds 2
    }
  }
  try {
    if (-not ('HkBlit' -as [type])) {
      Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public class HkBlit {
 [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
 [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
 [DllImport("gdi32.dll")] public static extern bool BitBlt(IntPtr d,int x,int y,int w,int h,IntPtr s,int sx,int sy,int r);
 [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
 [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleBitmap(IntPtr dc,int w,int h);
 [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
 [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
 [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
}
'@
    }
    $dc = [HkBlit]::GetDC([IntPtr]::Zero)
    $mem = [HkBlit]::CreateCompatibleDC($dc)
    $hb = [HkBlit]::CreateCompatibleBitmap($dc, $w.W, $w.Hh)
    [void][HkBlit]::SelectObject($mem, $hb)
    $ok = [HkBlit]::BitBlt($mem, 0, 0, $w.W, $w.Hh, $dc, $w.L, $w.T, 0x00CC0020)
    if ($ok) {
      $img = [System.Drawing.Image]::FromHbitmap($hb)
      $img.Save($path); $img.Dispose()
    }
    [void][HkBlit]::DeleteObject($hb); [void][HkBlit]::DeleteDC($mem); [void][HkBlit]::ReleaseDC([IntPtr]::Zero, $dc)
    if ($ok) { Write-Log 'screen capture: CopyFromScreen failed, BitBlt succeeded'; return $path }
  } catch { $last = $_.Exception.Message }
  throw ('screen_unavailable: CopyFromScreen failed (' + $last + '); BitBlt also failed. Secure desktop, UAC prompt, or locked screen.')
}
function Read-Window($w) { $png = Save-Shot $w (Join-Path $WorkDir 'now.png'); Get-Ocr $png }
function Get-StatusText($w, $lines) {
  @($lines | Where-Object { $_.X1 -gt $w.W * $L_Status[0] -and $_.X2 -lt $w.W * $L_Status[2] -and $_.Y1 -gt $w.Hh * $L_Status[1] -and $_.Y2 -lt $w.Hh * $L_Status[3] } | ForEach-Object Text) -join ' '
}
function Get-ProcName([int]$id) { try { (Get-Process -Id $id -ErrorAction Stop).Name } catch { "pid$id" } }
function Get-EnvReport($m) {
  $fg = [HkU]::GetForegroundWindow(); $fpid = [HkU]::Pid($fg)
  $r = "foreground=$(Get-ProcName $fpid)/$([HkU]::Cls($fg))/'$([HkU]::Title($fg))'"
  if ($m) {
    foreach ($pt in @(@('connect', $L_Connect), @('search', $L_Search), @('refresh', $L_Refresh))) {
      $x = [int]($m.L + $m.W * $pt[1][0]); $y = [int]($m.T + $m.Hh * $pt[1][1]); $h = ([HkU]::Hit($x, $y)).Split('|')
      $r += "; $($pt[0])@$x,$y -> $(Get-ProcName ([int]$h[0]))/$($h[1])"
    }
  }
  $r
}
# Make FlyVPN topmost + foreground and confirm that it is what is under (x,y). Returns $true when safe to click.
function Ready-Click([int]$x, [int]$y) {
  # Hard requirement: FlyVPN is the foreground window. The pointer hit-test is advisory (logged only).
  $flyPid = (Get-Process FlyVPN -ErrorAction SilentlyContinue | Select-Object -First 1).Id
  $fgOk = $false; $note = ''
  for ($i = 1; $i -le 4; $i++) {
    Hide-Toasters
    $m = Get-Main
    if (-not $m) { $m = Open-FlyMain; if (-not $m) { return $false } }
    [HkU]::Topmost($m.H, $true); [HkU]::Front($m.H); Start-Sleep -Milliseconds 400
    $fg = [HkU]::GetForegroundWindow(); $hit = ([HkU]::Hit($x, $y)).Split('|')
    $fgOk = ($fg -eq $m.H)
    if ($fgOk -and [int]$hit[0] -eq $flyPid) { return $true }
    $note = "foreground=$(Get-ProcName ([HkU]::Pid($fg)))/$([HkU]::Cls($fg)); under pointer=$(Get-ProcName ([int]$hit[0]))/$($hit[1]) (raw $($hit -join '|'))"
    Write-Log "not ready (try $i): $note"
    Start-Sleep -Milliseconds 600
  }
  if ($fgOk) { Write-Log "proceeding: FlyVPN is foreground, hit-test is advisory only"; return $true }
  return $false
}
function Click-At([int]$x, [int]$y, [switch]$Double) {
  if (-not (Ready-Click $x $y)) { Write-Log "click at $x,$y skipped: FlyVPN not foreground / something is over it"; Save-Diag "click blocked at $x,$y"; return $false }
  [HkU]::Click($x, $y, [bool]$Double); return $true
}
function Click-Rel($w, $frac, [switch]$Double) { $w = Get-Main; if (-not $w) { return $false }; Click-At ([int]($w.L + $w.W * $frac[0])) ([int]($w.T + $w.Hh * $frac[1])) -Double:$Double }
function Click-Img($w, [int]$x, [int]$y, [switch]$Double) { $w = Get-Main; if (-not $w) { return $false }; Click-At ($w.L + $x) ($w.T + $y) -Double:$Double }
function Save-Diag([string]$why) {
  try {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $out = [Collections.Generic.List[string]]::new(); $out.Add("reason: $why")
    foreach ($w in Get-FlyWindows) { $out.Add("WINDOW h=$($w.H) title='$($w.Title)' visible=$($w.Visible) rect=$($w.L),$($w.T) $($w.W)x$($w.Hh)") }
    $m = Get-Main
    $out.Add("ENV " + (Get-EnvReport $m))
    if ($m) {
      $png = Save-Shot $m (Join-Path $DiagDir "shot-$stamp.png")
      foreach ($l in (Get-Ocr $png)) { $out.Add("OCR $($l.X1),$($l.Y1)-$($l.X2),$($l.Y2): $($l.Text)") }
    }
    Set-Content -Path (Join-Path $DiagDir "diag-$stamp.txt") -Value $out -Encoding utf8
    Get-ChildItem $DiagDir -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip 20 | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Log "diagnostics saved: $DiagDir (*-$stamp)"
  } catch { Write-Log ('diag failed: ' + $_.Exception.Message) }
}
function Test-UacPrompt {
  [bool](Get-Process -Name consent -ErrorAction SilentlyContinue)
}
function Start-FlyVpnUnelevated {
  # 26 Dec 2026: do not Start-Process FlyVPN.exe from this elevated task or a normal shell; that raised UAC.
  # explorer.exe starts it with the interactive user's token.
  if (Test-UacPrompt) { throw 'uac_prompt: a UAC consent prompt is already open; not launching FlyVPN' }
  Start-Process -FilePath (Join-Path $env:WINDIR 'explorer.exe') -ArgumentList ('"' + $FlyExe + '"')
  Start-Sleep 2
  if (Test-UacPrompt) { throw 'uac_prompt: launching FlyVPN raised a UAC consent prompt' }
}
function Open-FlyMain {
  Hide-Toasters
  if (Test-UacPrompt) { throw 'uac_prompt: a UAC consent prompt is open; not launching FlyVPN' }
  if (-not (Get-Process FlyVPN -ErrorAction SilentlyContinue)) {
    Write-Log 'FlyVPN not running; starting it via explorer (no UAC)'
    Start-FlyVpnUnelevated
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline -and -not (Get-FlyWindows | Where-Object { $_.Title -eq 'FlyVPN' })) { Start-Sleep 2 }
    Start-Sleep 10
  } else {
    # 27 Dec 2026: FlyVPN is already running. Do not start it again; explorer.exe launching FlyVPN.exe raised UAC at 00:08.
    # The hidden main window is restored below with ShowWindow.
    Write-Log 'FlyVPN already running; restoring its window without launching it'
  }
  $m = Get-Main
  if (-not $m) {
    $c = Get-FlyWindows | Where-Object { $_.Title -eq 'FlyVPN' } | Sort-Object { $_.W * $_.Hh } -Descending | Select-Object -First 1
    if ($c) { [void][HkU]::ShowWindow($c.H, 9); Start-Sleep 1; $m = Get-Main }
  }
  if ($m) { [HkU]::Front($m.H); Start-Sleep -Milliseconds 800; Hide-Toasters; $m = Get-Main }
  $m
}
# v5 (IT Lead, 11 Dec 2026): hiding the window with SW_HIDE alone left the (now invisible) FlyVPN window as the FOREGROUND window,
# so no other process could bring StreamFab to front (batch error code 3). Now: un-topmost, minimize (deactivates), hide, then if a
# FlyVPN window still holds foreground hand it to the desktop shell window. Retries until nothing visible and FlyVPN is not foreground.
function Test-FlyForeground { $fg = [HkU]::GetForegroundWindow(); $ids = @(Get-Process FlyVPN -ErrorAction SilentlyContinue | ForEach-Object Id); [bool]($fg -ne [IntPtr]::Zero -and ($ids -contains [HkU]::Pid($fg))) }
function Close-FlyMain {
  $ok = $false; $vis = -1; $fgFly = $false
  for ($i = 1; $i -le 5; $i++) {
    foreach ($w in (Get-FlyWindows | Where-Object Visible)) { [HkU]::Topmost($w.H, $false); [void][HkU]::ShowWindow($w.H, 6); Start-Sleep -Milliseconds 400; [void][HkU]::ShowWindow($w.H, 0) }
    Start-Sleep -Milliseconds 300
    if (Test-FlyForeground) { [void][HkU]::SetForegroundWindow([HkU]::GetShellWindow()); Start-Sleep -Milliseconds 400 }
    $vis = @(Get-FlyWindows | Where-Object Visible).Count; $fgFly = Test-FlyForeground
    if ($vis -eq 0 -and -not $fgFly) { $ok = $true; break }
    Start-Sleep -Milliseconds 500
  }
  $fg = [HkU]::GetForegroundWindow()
  Write-Log ("Close-FlyMain: visibleFlyWindows=$vis flyIsForeground=$fgFly attempts=$i foreground=$(Get-ProcName ([HkU]::Pid($fg)))/$([HkU]::Cls($fg)) ok=$ok")
}
function Wait-Tap([bool]$up, [int]$sec) {
  $deadline = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $deadline) { if (((Get-TapUp).Count -gt 0) -eq $up) { return $true }; Start-Sleep 2 }
  return $false
}
function Get-HkRows($m, [switch]$Refresh) {
  $lines = Read-Window $m
  $rows = @(ConvertFrom-OcrList $lines $m.W $m.Hh)
  if ($rows.Count -eq 0) {
    $hk = $lines | Where-Object { $_.X2 -lt $m.W * $L_ListLeft -and $_.Text -match '(?i)^hong\s*kong\s*\(' } | Select-Object -First 1
    if ($hk) { Write-Log 'selecting Hong Kong group'; Click-Img $m ([int](($hk.X1 + $hk.X2) / 2)) ([int]$hk.CY); Start-Sleep 3; $lines = Read-Window $m; $rows = @(ConvertFrom-OcrList $lines $m.W $m.Hh) }
  }
  if ($Refresh -and $rows.Count) {
    Click-Rel $m $L_Refresh; Start-Sleep 6
    $deadline = (Get-Date).AddSeconds(25)
    do { Start-Sleep 3; $rows = @(ConvertFrom-OcrList (Read-Window $m) $m.W $m.Hh) } while ((Get-Date) -lt $deadline -and (@($rows | Where-Object Testing).Count -gt 0 -or $rows.Count -eq 0))
  }
  Write-Log ('list: ' + (($rows | ForEach-Object { "#$($_.Server)=" + $(if ($null -ne $_.Ping) { "$($_.Ping)ms" } else { '?' }) + $(if ($_.Residential) { 'R' } else { '' }) }) -join ' '))
  $rows
}
function Assert-FlyForeground {
  $m = Get-Main
  $fg = [HkU]::GetForegroundWindow()
  [bool]($m -and $fg -eq $m.H)
}
function Find-ByServer($m, [string]$num) {
  $pat = '(?i)hong\s*kong\s*[#\W]?\s*' + $num + '\b|#\s*' + $num + '\b'
  foreach ($text in @($num, "Hong Kong $num")) {
    if (-not (Click-Rel $m $L_Search)) { return $null }
    Start-Sleep -Milliseconds 600
    if (-not (Assert-FlyForeground)) { Write-Log 'search: FlyVPN lost foreground before typing; not typing'; return $null }
    # Clear leftover search text. Ctrl+A did not clear it on 26 Dec 2026, so also send Backspace repeatedly and verify.
    [System.Windows.Forms.SendKeys]::SendWait('^a'); Start-Sleep -Milliseconds 200
    [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}'); Start-Sleep -Milliseconds 150
    1..24 | ForEach-Object { [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}') }
    Start-Sleep -Milliseconds 300
    $cleared = $false
    $probe = Get-Main
    if ($probe) {
      $top = @(Read-Window $probe | Where-Object { $_.Y2 -lt $probe.Hh * 0.11 -and $_.X1 -gt $probe.W * 0.30 -and $_.X2 -lt $probe.W * 0.70 })
      $topText = (($top | ForEach-Object Text) -join ' ')
      if ($topText -notmatch '\d') { $cleared = $true }
      else { Write-Log ("search box still has text after clear: " + $topText) }
    }
    if (-not $cleared) {
      [System.Windows.Forms.SendKeys]::SendWait('^a'); Start-Sleep -Milliseconds 150
      1..30 | ForEach-Object { [System.Windows.Forms.SendKeys]::SendWait('{DELETE}'); [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}') }
      [System.Windows.Forms.SendKeys]::SendWait('{HOME}'); Start-Sleep -Milliseconds 80
      [System.Windows.Forms.SendKeys]::SendWait('+{END}'); Start-Sleep -Milliseconds 80
      [System.Windows.Forms.SendKeys]::SendWait('{DEL}')
      Start-Sleep -Milliseconds 300
      $probe = Get-Main
      if ($probe) {
        $top = @(Read-Window $probe | Where-Object { $_.Y2 -lt $probe.Hh * 0.11 -and $_.X1 -gt $probe.W * 0.30 -and $_.X2 -lt $probe.W * 0.70 })
        $topText = (($top | ForEach-Object Text) -join ' ')
        if ($topText -notmatch '\d') { $cleared = $true } else { Write-Log ("search box still not clear; not typing over '" + $topText + "'") }
      } else { $cleared = $true }
    }
    if (-not $cleared) { continue }
    [System.Windows.Forms.SendKeys]::SendWait($text); Start-Sleep -Milliseconds 2500
    $probe = Get-Main
    if ($probe) {
      $top = @(Read-Window $probe | Where-Object { $_.Y2 -lt $probe.Hh * 0.11 -and $_.X1 -gt $probe.W * 0.28 -and $_.X2 -lt $probe.W * 0.72 })
      $topText = (($top | ForEach-Object Text) -join ' ')
      $want = ($text -replace '\s','')
      $got = ($topText -replace '\s','')
      if ($got -and $got -notmatch [regex]::Escape($num)) { Write-Log ("search text not verified, wanted '" + $text + "' saw '" + $topText + "'") }
      elseif ($got -match [regex]::Escape($num)) { Write-Log ("search text verified: '" + $topText + "'") }
      else { Write-Log ("search text not verified, wanted '" + $text + "' (search box OCR empty)") }
    }
    foreach ($enter in @($false, $true)) {
      if ($enter) { if (-not (Assert-FlyForeground)) { return $null }; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}'); Start-Sleep -Milliseconds 2500 }
      $mm = Get-Main; if (-not $mm) { return $null }
      $lines = Read-Window $mm
      $hit = $lines | Where-Object { $_.Text -match $pat -and $_.Y1 -gt $mm.Hh * 0.11 } | Sort-Object Y1 | Select-Object -First 1
      if ($hit) {
        Write-Log "search '$text'$(if ($enter) { ' +Enter' }): found '$($hit.Text)' at $([int]$hit.X1),$([int]$hit.Y1)"
        $script:LastRowPt = @([int](($hit.X1 + $hit.X2) / 2), [int]$hit.CY)
        if (-not (Click-Img $mm $script:LastRowPt[0] $script:LastRowPt[1])) { return $null }
        Start-Sleep -Seconds 2
        return $true
      }
    }
    Write-Log "search '$text': #$num not on screen (OCR: " + ((($lines | Select-Object -First 14 | ForEach-Object Text) -join ' / ')) + ')'
  }
  return $null
}
# Click Connect and confirm FlyVPN reacted (status leaves "Disconnected" within ~10 s). Re-click once, then double-click the row.
function Press-Connect($rowPt) {
  for ($try = 1; $try -le 3; $try++) {
    $m = Get-Main; if (-not $m) { $m = Open-FlyMain }; if (-not $m) { return $false }
    if ($try -eq 1) { [void](Click-Rel $m $L_Connect) }
    elseif ($try -eq 2) { Write-Log 'no reaction; re-clicking Connect'; [void](Click-Rel $m $L_Connect) }
    else {
      if (-not $rowPt) { break }
      Write-Log 'no reaction; double-clicking the selected server row instead'; [void](Click-Img $m $rowPt[0] $rowPt[1] -Double)
    }
    $deadline = (Get-Date).AddSeconds(10); $st = ''
    while ((Get-Date) -lt $deadline) {
      if ((Get-TapUp).Count -gt 0) { return $true }
      Start-Sleep -Milliseconds 1500
      $m2 = Get-Main; if ($m2) { $st = Get-StatusText $m2 (Read-Window $m2) }
      if ($st -match '(?i)(?<!dis)connect|hong\s*kong\s*#|cancel') { Write-Log "press accepted (status '$st')"; return $true }
    }
    Write-Log "no reaction after click $try (status '$st')"
    if ($st -notmatch '(?i)disconnected') { Write-Log 'status unclear; not clicking again, waiting for the adapter'; return $true }
  }
  return $false
}
function Connect-Server($m, $cand, $rows) {
  $script:LastRowPt = $null
  if ($cand.Fallback) {
    $f = Find-ByServer $m $cand.Server
    if (-not $f) { return $false }
  } else {
    $row = @($rows | Where-Object Server -eq $cand.Server) | Select-Object -First 1
    if (-not $row) { Write-Log "server #$($cand.Server) no longer on screen"; return $false }
    $script:LastRowPt = @($row.ClickX, $row.ClickY)
    if (-not (Click-Img $m $row.ClickX $row.ClickY)) { return $false }
    Start-Sleep -Milliseconds 1500
  }
  $m = Get-Main; if (-not $m) { Write-Log 'main window vanished'; return $false }
  $before = Get-StatusText $m (Read-Window $m)
  Write-Log "selected #$($cand.Server); status '$before'; clicking Connect"
  if (-not (Press-Connect $script:LastRowPt)) { Write-Log "Connect did not register for #$($cand.Server)"; return $false }
  if (-not (Wait-Tap $true 75)) {
    $m2 = Get-Main; $after = if ($m2) { Get-StatusText $m2 (Read-Window $m2) } else { '' }
    Write-Log "TAP adapter did not come up for #$($cand.Server); status '$after'"; return $false
  }
  Start-Sleep 4
  $g = $null
  for ($i = 0; $i -lt 3; $i++) {
    $g = Get-Geo
    if ($g -and $g.cc -eq 'HK') { Write-Log "connected #$($cand.Server): $($g.ip) $($g.country) ($($g.org))"; return $true }
    Start-Sleep 4
  }
  Write-Log ('connected #' + $cand.Server + ' but IP is not Hong Kong: ' + $(if ($g) { "$($g.ip) $($g.cc)" } else { 'geo lookup failed' }))
  return $false
}
function Disconnect-Ui {
  if ((Get-TapUp).Count -eq 0) { return $true }
  $m = Open-FlyMain
  if ($m) {
    $st = Get-StatusText $m (Read-Window $m)
    Write-Log "status '$st'; clicking Disconnect"
    [void](Click-Rel $m $L_Connect)
    if (Wait-Tap $false 12) { Close-FlyMain; return $true }
    Write-Log 'still connected after 12 s; clicking Disconnect once more'
    [void](Click-Rel $m $L_Connect)
    if (Wait-Tap $false 30) { Close-FlyMain; return $true }
  }
  Save-Diag 'disconnect via UI failed'
  Write-Log 'fallback: ending FlyVPN process'
  Get-Process FlyVPN -ErrorAction SilentlyContinue | Stop-Process -Force
  return (Wait-Tap $false 30)
}

try {
  switch ($Action) {
    'Diagnose' {
      Write-Log 'diagnose start (read-only: show window, screenshot + OCR, hide)'
      [void](Open-FlyMain); Start-Sleep 2; Save-Diag 'manual diagnose'; Close-FlyMain
      $s = Get-NetSnapshot; $s['result'] = 'ok'; $s['message'] = 'diagnostics saved'; Save-Status $s
    }
    'Disconnect' {
      Save-Status ([ordered]@{ result = 'running'; message = 'disconnecting' })
      $ok = Disconnect-Ui
      $s = Get-NetSnapshot
      $s['result'] = if ($ok -and -not $s.connected -and $s.ip) { 'ok' } else { 'failed' }
      $s['message'] = if ($s['result'] -eq 'ok') { 'disconnected' } elseif (-not $s.ip) { 'disconnected but no internet (check FlyVPN Network Lock)' } else { 'still connected' }
      Write-Log ("disconnect result: $($s['result']) - $($s['message']); ip=$($s.ip) $($s.countryCode)")
      Save-Status $s
      Close-FlyMain
      if ($s['result'] -ne 'ok') { exit 1 }
    }
    'Connect' {
      Save-Status ([ordered]@{ result = 'running'; message = 'connecting' })
      if ((Get-TapUp).Count -gt 0) { Write-Log 'connected but not HK; disconnecting first'; [void](Disconnect-Ui) }
      $m = Open-FlyMain
      if (-not $m) { Save-Diag 'main window not found'; throw 'FlyVPN main window not found' }
      $rows = Get-HkRows $m -Refresh
      $cands = @(Select-Candidates $rows)
      Write-Log ('candidates: ' + (($cands | ForEach-Object { "#$($_.Server)" + $(if ($_.Fallback) { '(fallback)' } else { "($($_.Ping)ms)" }) }) -join ', '))
      $done = $false; $n = 0; $used = $null
      $fb = $cands | Where-Object { $_.Fallback } | Select-Object -First 1
      foreach ($c in $cands) {
        if ($n -ge $MaxAttempts) { break }
        # last-attempt override to the single fallback removed 26 Dec 2026; candidates already include fallback and other HK servers
        $n++
        Write-Log "attempt $n of $($MaxAttempts): #$($c.Server)"
        $m = Get-Main; if (-not $m) { $m = Open-FlyMain }
        if (Connect-Server $m $c $rows) { $done = $true; $used = $c; break }
        Save-Diag "attempt $n failed (#$($c.Server))"
        [void](Disconnect-Ui)
        $m = Open-FlyMain; if ($m) { $rows = Get-HkRows $m }
        # 26 Dec 2026: keep trying the remaining Hong Kong candidates after the fallback fails
      }
      if ($done) { Save-State ([pscustomobject]@{ server = $used.Server; ping = $used.Ping; connectedAt = (Get-Date).ToString('s') }) }
      $s = Get-NetSnapshot
      $s['result'] = if ($done -and $s.connected -and $s.hongKong) { 'ok' } else { 'failed' }
      $s['message'] = if ($s['result'] -eq 'ok') { "connected #$($used.Server)" } else { "could not connect after $n attempt(s); see log and $DiagDir" }
      Write-Log "connect result: $($s['result']) - $($s['message'])"
      Save-Status $s
      Close-FlyMain
      if ($s['result'] -ne 'ok') { exit 1 }
    }
  }
} catch {
  $msg = $_.Exception.Message
  $code = 'failed'
  if ($msg -match '^uac_prompt') { $code = 'uac_prompt' }
  elseif ($msg -match '^screen_unavailable') { $code = 'screen_unavailable' }
  Write-Log ('ERROR: ' + $msg)
  Save-Diag ('error: ' + $msg)
  Save-Status ([ordered]@{ result = $code; message = $msg })
  Close-FlyMain
  exit 1
} finally {
  try { $mutex.ReleaseMutex() } catch {}
  Remove-Item (Join-Path $WorkDir 'now.png') -Force -ErrorAction SilentlyContinue
}


