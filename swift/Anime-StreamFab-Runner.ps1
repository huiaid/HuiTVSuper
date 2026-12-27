# Anime-StreamFab-Runner.ps1 - IT Lead, 20 Dec 2026
# Automated StreamFab runner for Crunchyroll and Netflix on the Angus-SWIFT laptop.
#
# Preferences enforced:
#   - Services: Crunchyroll or Netflix (both registered in StreamFab on SWIFT)
#   - Video: highest available (1080p), MKV container preferred for clean switchable ASS/SRT subs
#   - Audio: Japanese (ja) ONLY; audio codec AAC (the most common / universally compatible codec)
#     when StreamFab offers it (Angus, 20 Dec 2026: "select audio codec to the most common one").
#   - Netflix profile: -NetflixProfile (default "Wai") is picked on the "Who's watching?" screen.
#   - Subtitles: Embedded switchable tracks ONLY in Traditional Chinese (zh-Hant / zh-TW),
#     Japanese (ja), and English (en) - all other subtitle languages explicitly unchecked.
#   - Sign-in, Crunchyroll: Windows Credential Manager HKTV-Crunchyroll via CredRead
#     (never logged/printed; never signs out; stops + alerts on 2FA/captcha/Cloudflare/unknown screen).
#   - Sign-in, Netflix: NO password (Angus, 20 Dec 2026). Email-only + "Use a sign-in code" flow with
#     -NetflixEmail (default huiaid@yahoo.com). The one-time code is read from -NetflixOtpFile
#     (default \\HuiNAS\Backup\TMP\netflix-otp.txt), written by fetch_netflix_otp.py on the box and
#     deleted right after it is entered. The code is never logged. If the code file has not arrived
#     within -NetflixOtpTimeoutSec, status.json is set to state=error (needs_netflix_otp) so the watcher alerts.
#     Stops + alerts on captcha/Cloudflare/unknown screen; never signs out.
#   - Safety: checks no myTV SUPER or ViuTV batch is running; skips StreamFab updater ("Skip this version");
#     clears only failed/leftover items in Download list (never Downloaded tab history);
#     mirrors status.json to \\HuiNAS\Backup\TMP\Anime-StreamFab-status.json for the Mac mini Gemma watcher;
#     always quits StreamFab and verifies no StreamFab64 process remains on finish or error.
#
# Usage:
#   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-StreamFab-Runner.ps1" -Service Crunchyroll -Url "https://www.crunchyroll.com/series/G8DHV78ZM/clevatess" -Season 2 -Episodes "1-13" -ShowName "魔獸之王與嬰兒與屍之勇者" -DryRun
#   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-StreamFab-Runner.ps1" -Status
#   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-StreamFab-Runner.ps1" -Stop

param(
  [ValidateSet('','Crunchyroll','Netflix')]
  [string]$Service = '',
  [string]$Url = '',
  [int]$Season = 0,
  [string]$Episodes = 'All',
  [string]$ShowName = '',
  [string]$Initiator = 'IT Lead',
  [switch]$DryRun,
  [switch]$Status,
  [switch]$Stop,
  [int]$PollSeconds = 30,
  [int]$StallMinutes = 45,
  [string]$NetflixEmail = 'huiaid@yahoo.com',
  [string]$NetflixOtpFile = '\\HuiNAS\Backup\TMP\netflix-otp.txt',
  [int]$NetflixOtpTimeoutSec = 240,
  [string]$NetflixProfile = 'Wai',
  [string]$AudioCodec = 'AAC'
)

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Continue'

$ScriptsDir   = 'C:\Users\Angus Hui\Scripts'
$WorkDir      = Join-Path $ScriptsDir 'Anime-StreamFab'
$StatusFile   = Join-Path $WorkDir 'status.json'
$LogFile      = Join-Path $WorkDir 'runner.log'
$MirrorFile   = '\\HuiNAS\Backup\TMP\Anime-StreamFab-status.json'
$SFExe        = 'C:\Program Files\StreamFab\StreamFab\StreamFab64.exe'
$SFLog        = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
$SFOutBase    = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output'
$UpdaterPs1   = Join-Path $ScriptsDir 'HKTV-Updater.ps1'
$PopupsPs1    = Join-Path $ScriptsDir 'HKTV-Popups.ps1'
$ClearFailPs1 = Join-Path $ScriptsDir 'HKTV-ClearFailed.ps1'

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

function L([string]$msg) {
  $line = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  Add-Content -Path $LogFile -Value $line -Encoding utf8
  Write-Host $line
}

function IsoNow { ([datetimeoffset](Get-Date)).ToString('yyyy-MM-ddTHH:mm:sszzz') }
function EpochNow { [int64][datetimeoffset]::UtcNow.ToUnixTimeSeconds() }

function Write-Status($obj) {
  $obj.last_updated = IsoNow
  $obj.last_updated_epoch = EpochNow
  $json = $obj | ConvertTo-Json -Depth 8
  $tmp = "$StatusFile.tmp"
  [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $tmp -Destination $StatusFile -Force
  try {
    $mirrorDir = Split-Path -Parent $MirrorFile
    if (Test-Path -LiteralPath $mirrorDir) {
      $mtmp = "$MirrorFile.tmp"
      [IO.File]::WriteAllText($mtmp, $json, (New-Object Text.UTF8Encoding($false)))
      Move-Item -LiteralPath $mtmp -Destination $MirrorFile -Force
    }
  } catch {
    # NAS may be offline; local status.json remains authoritative
  }
}

function Quit-StreamFab {
  param([switch]$ClearFailedFirst)
  $sf = Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue
  if ($sf -and $ClearFailedFirst -and (Test-Path -LiteralPath $ClearFailPs1)) {
    L "Clearing failed/leftover download-list entries (Downloaded history untouched)..."
    try { & pwsh -NoProfile -File $ClearFailPs1 -LogPath $LogFile | Out-Null } catch { L "ClearFailed warning: $($_.Exception.Message)" }
  }
  $sf = Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue
  if ($sf) {
    L "Quitting StreamFab64 cleanly..."
    foreach ($p in $sf) { try { $p.CloseMainWindow() | Out-Null } catch {} }
    Start-Sleep -Seconds 6
    $rem = Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue
    if ($rem) {
      L "StreamFab64 still running after CloseMainWindow; forcing stop..."
      $rem | Stop-Process -Force -ErrorAction SilentlyContinue
      Start-Sleep -Seconds 3
    }
  }
  $check = Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue
  if ($check) {
    L "WARNING: StreamFab64 process still present (PIDs: $(($check.Id) -join ','))"
    return $false
  }
  L "Confirmed: no StreamFab64 process running."
  return $true
}

if ($Status) {
  if (Test-Path -LiteralPath $StatusFile) {
    Get-Content -LiteralPath $StatusFile -Raw -Encoding UTF8
  } else {
    Write-Output '{"job":"anime-streamfab","state":"idle","note":"no status file yet"}'
  }
  if (Test-Path -LiteralPath $LogFile) {
    Write-Host "--- recent log ---"
    Get-Content -LiteralPath $LogFile -Tail 20 -Encoding UTF8
  }
  exit 0
}

if ($Stop) {
  L "STOP requested by operator."
  Quit-StreamFab -ClearFailedFirst | Out-Null
  $st = if (Test-Path -LiteralPath $StatusFile) { Get-Content -LiteralPath $StatusFile -Raw -Encoding UTF8 | ConvertFrom-Json } else { [pscustomobject]@{ job = 'anime-streamfab'; started_at = IsoNow; log = $LogFile } }
  $st.state = 'done'
  $st | Add-Member -NotePropertyName stop_reason -NotePropertyValue 'stopped_by_user' -Force
  Write-Status $st
  exit 0
}

if (-not $Service -or -not $Url) {
  Write-Error "Must pass -Service (Crunchyroll|Netflix) and -Url <series-or-watch-url> (or use -Status / -Stop)."
  exit 2
}

function Parse-EpisodeSpec([string]$spec) {
  if ([string]::IsNullOrWhiteSpace($spec) -or $spec.Trim() -match '^(?i)all$') {
    return @{ mode = 'all'; numbers = @() }
  }
  $nums = New-Object System.Collections.Generic.List[int]
  foreach ($part in ($spec -split ',')) {
    $p = $part.Trim()
    if (-not $p) { continue }
    if ($p -match '^(\d+)\s*-\s*(\d+)$') {
      $a = [int]$matches[1]; $b = [int]$matches[2]
      if ($a -gt $b) { throw "Invalid episode range: $p" }
      for ($n = $a; $n -le $b; $n++) { if (-not $nums.Contains($n)) { $nums.Add($n) } }
    } elseif ($p -match '^\d+$') {
      $n = [int]$p
      if (-not $nums.Contains($n)) { $nums.Add($n) }
    } else {
      throw "Invalid episode token: $p"
    }
  }
  return @{ mode = 'list'; numbers = @($nums | Sort-Object) }
}

function Test-OtherBatchRunning {
  $conflicts = @()
  $hktvState = Join-Path $ScriptsDir 'HKTV-Batch\status.json'
  if (Test-Path -LiteralPath $hktvState) {
    try {
      $j = Get-Content -LiteralPath $hktvState -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($j.state -and $j.state -notin @('DONE','STOPPED','IDLE','CLEARED')) {
        $conflicts += "HKTV-Batch state=$($j.state)"
      }
    } catch {}
  }
  $viuState = Join-Path $ScriptsDir 'ViuTV-Runner\state.json'
  if (Test-Path -LiteralPath $viuState) {
    try {
      $j = Get-Content -LiteralPath $viuState -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($j.runnerState -eq 'RUNNING') {
        $conflicts += "ViuTV-Runner runnerState=RUNNING"
      }
    } catch {}
  }
  foreach ($tn in @('HKTV batch runner','ViuTV runner')) {
    $t = Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
    if ($t -and $t.State -eq 'Running') { $conflicts += "Task '$tn' is Running" }
  }
  return $conflicts
}

# P/Invoke for Credential Manager + UI Automation
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class AnimeUIA {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte v, byte s, uint f, UIntPtr e);
  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(150);
    mouse_event(2, 0, 0, 0, UIntPtr.Zero);
    mouse_event(4, 0, 0, 0, UIntPtr.Zero);
  }
  public static void Front(IntPtr h) {
    keybd_event(0x12, 0, 0, UIntPtr.Zero);
    SetForegroundWindow(h);
    keybd_event(0x12, 0, 2, UIntPtr.Zero);
  }
}
public class AnimeCred {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct CREDENTIAL {
    public int Flags; public int Type; public string TargetName; public string Comment;
    public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
    public int CredentialBlobSize; public IntPtr CredentialBlob;
    public int Persist; public int AttributeCount; public IntPtr Attributes;
    public string TargetAlias; public string UserName;
  }
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  public static extern bool CredRead(string target, int type, int flags, out IntPtr cred);
  [DllImport("advapi32.dll")]
  public static extern void CredFree(IntPtr p);
}
'@
[AnimeUIA]::SetProcessDPIAware() | Out-Null

function Get-SavedCred([string]$target) {
  $ptr = [IntPtr]::Zero
  if (-not [AnimeCred]::CredRead($target, 1, 0, [ref]$ptr)) { return $null }
  try {
    $c = [Runtime.InteropServices.Marshal]::PtrToStructure($ptr, [type][AnimeCred+CREDENTIAL])
    $pw = ''
    if ($c.CredentialBlobSize -gt 0 -and $c.CredentialBlob -ne [IntPtr]::Zero) {
      $buf = New-Object byte[] $c.CredentialBlobSize
      [Runtime.InteropServices.Marshal]::Copy($c.CredentialBlob, $buf, 0, $c.CredentialBlobSize)
      $pw = [Text.Encoding]::Unicode.GetString($buf)
    }
    return @{ User = $c.UserName; Pass = $pw }
  } finally {
    [AnimeCred]::CredFree($ptr)
  }
}

function Test-CredExists([string]$target) {
  $ptr = [IntPtr]::Zero
  if ([AnimeCred]::CredRead($target, 1, 0, [ref]$ptr)) {
    [AnimeCred]::CredFree($ptr)
    return $true
  }
  return $false
}

function Escape-SendKeys([string]$s) {
  return ($s -replace '([+^%~(){}\[\]])', '{$1}')
}

# Language matching rules (strict per Angus's confirmed preference):
# Audio: Japanese ONLY
$AudioAllowRx = '(?i)\b(japanese|jpn|ja)\b|日本語|日語'
# Subtitles: Traditional Chinese, Japanese, English ONLY (explicitly excluding Simplified Chinese)
$SubZhHantRx  = '(?i)(chinese\s*\(traditional\)|traditional\s*chinese|zh-hant|zh-tw|zh-hk|繁體中文|繁体中文|正體中文)'
$SubJaRx      = '(?i)\b(japanese|jpn|ja)\b|日本語|日語'
$SubEnRx      = '(?i)\b(english|eng|en)\b|英文|英語'
$SubExcludeRx = '(?i)(simplified|zh-hans|zh-cn|简体|簡體|none|無|关闭|關閉|off)'

function Test-SubtitleAllowed([string]$label) {
  if ([string]::IsNullOrWhiteSpace($label)) { return $false }
  if ($label -match $SubExcludeRx) { return $false }
  return ($label -match $SubZhHantRx) -or ($label -match $SubJaRx) -or ($label -match $SubEnRx)
}

function Test-AudioAllowed([string]$label) {
  if ([string]::IsNullOrWhiteSpace($label)) { return $false }
  return ($label -match $AudioAllowRx)
}

$epSpec = Parse-EpisodeSpec $Episodes
# Crunchyroll only: Netflix has no saved password (one-time sign-in code by email).
$credTarget = if ($Service -eq 'Crunchyroll') { 'HKTV-Crunchyroll' } else { '' }
$serviceOutDir = Join-Path $SFOutBase $Service
$conflicts = Test-OtherBatchRunning
$credPresent = if ($credTarget) { Test-CredExists $credTarget } else { $null }
$nasMirrorOk = Test-Path -LiteralPath (Split-Path -Parent $MirrorFile)

$startedAt = IsoNow
$stateObj = [pscustomobject]@{
  job                = 'anime-streamfab'
  state              = if ($DryRun) { 'done' } else { 'running' }
  dry_run            = [bool]$DryRun
  pid                = $PID
  initiator          = $Initiator
  service            = $Service
  show_name          = $ShowName
  url                = $Url
  season             = $Season
  episodes_spec      = $Episodes
  episodes_parsed    = $epSpec.numbers
  audio_policy       = 'Japanese only (ja)'
  subtitle_policy    = 'Embedded switchable ONLY: zh-Hant, ja, en'
  output_dir         = $serviceOutDir
  cred_target        = $credTarget
  cred_present       = $credPresent
  sign_in_method     = $(if ($Service -eq 'Netflix') { 'netflix_email_signin_code' } elseif ($Service -eq 'Crunchyroll') { 'credential_manager' } else { '' })
  nas_mirror_ok      = $nasMirrorOk
  started_at         = $startedAt
  last_updated       = $startedAt
  last_updated_epoch = EpochNow
  log                = $LogFile
  files_completed    = @()
  error              = $null
}

if ($DryRun) {
  L "DRY-RUN: Service=$Service Show='$ShowName' Season=$Season Episodes='$Episodes' Url=$Url"
  if ($Service -eq 'Netflix') {
    L "DRY-RUN: Netflix sign-in = email $NetflixEmail + one-time sign-in code via $NetflixOtpFile (no password) | Conflicts=$($conflicts.Count) | NAS mirror=$nasMirrorOk | OutputDir=$serviceOutDir"
  } else {
    L "DRY-RUN: Cred '$credTarget' present=$credPresent | Conflicts=$($conflicts.Count) | NAS mirror=$nasMirrorOk | OutputDir=$serviceOutDir"
  }
  if ($conflicts.Count -gt 0) { L "DRY-RUN CONFLICT: $($conflicts -join '; ')" }
  Write-Status $stateObj
  $stateObj | ConvertTo-Json -Depth 6
  exit 0
}

if ($conflicts.Count -gt 0) {
  $msg = "Refusing to start: another StreamFab batch is active ($($conflicts -join '; '))"
  L "ERROR: $msg"
  $stateObj.state = 'error'
  $stateObj.error = $msg
  Write-Status $stateObj
  exit 3
}

$Root = [System.Windows.Automation.AutomationElement]::RootElement
$UA   = [System.Windows.Automation.AutomationElement]

function Take-Shot([string]$tag) {
  try {
    $p = Join-Path $WorkDir ("shot-$tag-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.png')
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bmp.Save($p)
    $g.Dispose(); $bmp.Dispose()
    return $p
  } catch { return '' }
}

function Fail-Run([string]$reason, [string]$tag = 'error') {
  $shot = Take-Shot $tag
  L "ERROR ($tag): $reason | screenshot=$shot"
  $stateObj.state = 'error'
  $stateObj.error = "$reason (screenshot: $shot)"
  Write-Status $stateObj
  Quit-StreamFab -ClearFailedFirst | Out-Null
  exit 1
}

function Get-SFMainWin {
  $sf = Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $sf) { return $null }
  return $Root.FindFirst([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition($UA::ProcessIdProperty, $sf.Id)))
}

function Get-VisibleEls($win) {
  if (-not $win) { return @() }
  $all = @($win) + @($win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition))
  return @($all | Where-Object {
    try { $b = $_.Current.BoundingRectangle; (-not $_.Current.IsOffscreen) -and $b.Width -gt 0 -and $b.Height -gt 0 -and $b.Width -lt 100000 } catch { $false }
  })
}

function Invoke-El($el) {
  try {
    $el.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  } catch {
    $b = $el.Current.BoundingRectangle
    [AnimeUIA]::Click([int]($b.X + $b.Width / 2), [int]($b.Y + $b.Height / 2))
  }
}

function Check-Challenge($els, [switch]$AllowNetflixCode) {
  $rx = '(?i)verification code|one-time|enter code|2fa|two-factor|captcha|verify you are human|cloudflare|just a moment|security check|enter your pin|驗證碼|安全驗證|雙重'
  # For Netflix the emailed sign-in code screen is expected; captcha / Cloudflare / PIN still stop the run.
  $netflixCodeRx = '(?i)sign-in code|sign in code|verification code|one-time|enter code|enter the code|驗證碼'
  $hardRx = '(?i)captcha|verify you are human|cloudflare|just a moment|security check|enter your pin|安全驗證'
  foreach ($e in $els) {
    $n = $e.Current.Name
    if (-not $n) { continue }
    if ($AllowNetflixCode) {
      if ($n -match $hardRx) { return $n.Trim() }
      if ($n -match $rx -and $n -notmatch $netflixCodeRx) { return $n.Trim() }
      continue
    }
    if ($n -match $rx) { return $n.Trim() }
  }
  return $null
}

function Test-NetflixCodeScreen($els) {
  $rx = '(?i)sign-in code|sign in code|enter the code|enter code|we sent|sent a code|check your email|驗證碼'
  foreach ($e in $els) { $n = $e.Current.Name; if ($n -and $n -match $rx) { return $true } }
  return $false
}

function Find-NetflixCodeOption($els) {
  $rx = '(?i)(use|send|email|get|text)?\s*(me\s+)?a?\s*sign[- ]?in code|use a code|send code|email me a code'
  foreach ($e in $els) {
    $n = $e.Current.Name
    if (-not $n) { continue }
    $ct = $e.Current.ControlType.ProgrammaticName
    if ($n.Trim() -match $rx -and $ct -in @('ControlType.Button','ControlType.Hyperlink','ControlType.RadioButton','ControlType.Text')) { return $e }
  }
  return $null
}

function Wait-NetflixOtp([int64]$requestedEpoch) {
  # Wait for the short-lived code file. Returns the code (caller must not log it) or $null on timeout.
  $deadline = (Get-Date).AddSeconds($NetflixOtpTimeoutSec)
  $stateObj | Add-Member -NotePropertyName needs_netflix_otp -NotePropertyValue $true -Force
  $stateObj | Add-Member -NotePropertyName netflix_otp_requested_epoch -NotePropertyValue $requestedEpoch -Force
  $stateObj | Add-Member -NotePropertyName netflix_otp_file -NotePropertyValue $NetflixOtpFile -Force
  Write-Status $stateObj
  L "Netflix sign-in code requested; waiting up to $NetflixOtpTimeoutSec s for the code file."
  while ((Get-Date) -lt $deadline) {
    Dismiss-Helpers
    if (Test-Path -LiteralPath $NetflixOtpFile) {
      $raw = ''
      try { $raw = [IO.File]::ReadAllText($NetflixOtpFile) } catch { $raw = '' }
      $m = [regex]::Match($raw, '(?<!\d)\d{4,8}(?!\d)')
      $raw = $null
      if ($m.Success) {
        # Delete the code file immediately after reading it.
        Remove-Item -LiteralPath $NetflixOtpFile -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $NetflixOtpFile) { L "WARNING: code file could not be deleted: $NetflixOtpFile" } else { L "Code file read and deleted." }
        return $m.Value
      }
    }
    Start-Sleep -Seconds 5
  }
  return $null
}

function Enter-NetflixCode($win, [string]$code) {
  $els = Get-VisibleEls $win
  $edits = @($els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' -and $_.Current.AutomationId -notmatch '(?i)url|addr' -and $_.Current.Name -notmatch '(?i)address' })
  if ($edits.Count -eq 0) { $code = $null; Fail-Run "Netflix code screen: no code input field found" 'netflix_code_layout' }
  if ($edits.Count -ge $code.Length -and $edits.Count -gt 1) {
    # One box per digit
    for ($i = 0; $i -lt $code.Length; $i++) {
      Invoke-El $edits[$i]; Start-Sleep -Milliseconds 200
      [System.Windows.Forms.SendKeys]::SendWait([string]$code[$i]); Start-Sleep -Milliseconds 200
    }
  } else {
    Invoke-El $edits[0]; Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    [System.Windows.Forms.SendKeys]::SendWait($code)
  }
  $code = $null
  Start-Sleep -Milliseconds 500
  $btn = (Get-VisibleEls $win) | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button' -and $_.Current.Name -match '(?i)^(sign in|continue|next|submit|verify|登入)$' } | Select-Object -First 1
  if ($btn) { Invoke-El $btn } else { [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') }
  Start-Sleep -Seconds 8
}

function Select-NetflixProfile($win) {
  # Angus, 20 Dec 2026: Netflix profile is "Wai". If the "Who's watching?" picker is showing, click that profile.
  if ([string]::IsNullOrWhiteSpace($NetflixProfile)) { return $false }
  $els = Get-VisibleEls $win
  $picker = $els | Where-Object { $_.Current.Name -match "(?i)who'?s watching|who is watching|\u8ab0\u5728\u89c0\u770b|\u8c01\u5728\u89c2\u770b" } | Select-Object -First 1
  if (-not $picker) { return $false }
  $want = [regex]::Escape($NetflixProfile.Trim())
  $prof = $els | Where-Object {
    $n = ([string]$_.Current.Name).Trim()
    $ct = $_.Current.ControlType.ProgrammaticName
    $n -match "(?i)^$want$" -and $ct -in @('ControlType.Button','ControlType.Hyperlink','ControlType.ListItem','ControlType.Image','ControlType.Text','ControlType.Custom','ControlType.Group')
  } | Select-Object -First 1
  if (-not $prof) { Fail-Run "Netflix 'Who's watching?' picker is showing but profile '$NetflixProfile' was not found" 'netflix_profile_missing' }
  L "Netflix profile picker detected; selecting profile '$NetflixProfile'."
  Invoke-El $prof
  Start-Sleep -Seconds 6
  return $true
}

function Try-NetflixSignIn($win) {
  # Netflix (Angus, 20 Dec 2026): no password. Email huiaid@yahoo.com + "Use a sign-in code".
  $els = Get-VisibleEls $win
  $chal = Check-Challenge $els -AllowNetflixCode
  if ($chal) { Fail-Run "Challenge/captcha/Cloudflare screen detected on Netflix: $chal" 'challenge' }

  $signInBtn = $els | Where-Object { $_.Current.Name -match '(?i)^(log in|sign in|登入)$' } | Select-Object -First 1
  $emailEdit = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' -and ($_.Current.Name -match '(?i)email|phone|user|account' -or $_.Current.AutomationId -match '(?i)email|user|login') } | Select-Object -First 1
  $onCodeScreen = Test-NetflixCodeScreen $els
  if (-not $signInBtn -and -not $emailEdit -and -not $onCodeScreen) { return $true }

  L "Netflix sign-in screen detected; using email + sign-in code flow (no password)."
  if (-not $emailEdit -and -not $onCodeScreen -and $signInBtn) {
    Invoke-El $signInBtn
    Start-Sleep -Seconds 5
    $els = Get-VisibleEls $win
    $chal = Check-Challenge $els -AllowNetflixCode
    if ($chal) { Fail-Run "Challenge screen after clicking Sign In on Netflix: $chal" 'challenge' }
    $emailEdit = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' -and $_.Current.AutomationId -notmatch '(?i)url|addr' -and $_.Current.Name -notmatch '(?i)address' } | Select-Object -First 1
    $onCodeScreen = Test-NetflixCodeScreen $els
  }

  $requestedEpoch = EpochNow
  # Drop any stale code file so an old code is never entered.
  if (Test-Path -LiteralPath $NetflixOtpFile) { Remove-Item -LiteralPath $NetflixOtpFile -Force -ErrorAction SilentlyContinue; L "Removed a stale Netflix code file before requesting a new code." }
  if (-not $onCodeScreen) {
    if (-not $emailEdit) { Fail-Run "Unexpected Netflix sign-in layout (email field not found)" 'netflix_login_layout' }
    Invoke-El $emailEdit
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    [System.Windows.Forms.SendKeys]::SendWait((Escape-SendKeys $NetflixEmail))
    Start-Sleep -Milliseconds 500

    $els = Get-VisibleEls $win
    $opt = Find-NetflixCodeOption $els
    if ($opt) {
      Invoke-El $opt
    } else {
      $cont = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button' -and $_.Current.Name -match '(?i)^(continue|next|sign in|send|繼續)$' } | Select-Object -First 1
      if (-not $cont) { Fail-Run "Netflix sign-in: neither 'Use a sign-in code' nor a Continue button found" 'netflix_login_layout' }
      Invoke-El $cont
      Start-Sleep -Seconds 5
      $els = Get-VisibleEls $win
      $chal = Check-Challenge $els -AllowNetflixCode
      if ($chal) { Fail-Run "Challenge screen on Netflix after Continue: $chal" 'challenge' }
      if (-not (Test-NetflixCodeScreen $els)) {
        $opt = Find-NetflixCodeOption $els
        if (-not $opt) { Fail-Run "Netflix did not offer a sign-in code (password screen or unknown layout); stopping" 'netflix_no_code_option' }
        Invoke-El $opt
      }
    }
    $requestedEpoch = EpochNow
    Start-Sleep -Seconds 6
  }

  # Wait until the code entry screen is showing
  $ready = $false
  for ($w = 0; $w -lt 12; $w++) {
    $els = Get-VisibleEls $win
    $chal = Check-Challenge $els -AllowNetflixCode
    if ($chal) { Fail-Run "Challenge screen on Netflix while waiting for the code screen: $chal" 'challenge' }
    if (Test-NetflixCodeScreen $els) { $ready = $true; break }
    Start-Sleep -Seconds 5
  }
  if (-not $ready) { Fail-Run "Netflix sign-in code screen did not appear" 'netflix_code_screen' }

  $code = Wait-NetflixOtp $requestedEpoch
  if (-not $code) { Fail-Run "Netflix sign-in code file did not arrive within $NetflixOtpTimeoutSec s ($NetflixOtpFile)" 'needs_netflix_otp' }
  Enter-NetflixCode $win $code
  $code = $null

  $postEls = Get-VisibleEls $win
  $chal2 = Check-Challenge $postEls -AllowNetflixCode
  if ($chal2) { Fail-Run "Challenge screen after entering the Netflix code: $chal2" 'post_login_challenge' }
  if (Test-NetflixCodeScreen $postEls) { Fail-Run "Netflix still shows the sign-in code screen after entry (code rejected or expired)" 'netflix_code_rejected' }
  $stateObj | Add-Member -NotePropertyName needs_netflix_otp -NotePropertyValue $false -Force
  Write-Status $stateObj
  L "Netflix sign-in code submitted (never signing out)."
  for ($k = 0; $k -lt 4; $k++) {
    $win2 = Get-SFMainWin; if (-not $win2) { $win2 = $win }
    if (-not (Select-NetflixProfile $win2)) { Start-Sleep -Seconds 3 } else { break }
  }
  return $true
}

function Dismiss-Helpers {
  if (Test-Path -LiteralPath $UpdaterPs1) { try { & pwsh -NoProfile -File $UpdaterPs1 -LogPath $LogFile | Out-Null } catch {} }
  if (Test-Path -LiteralPath $PopupsPs1)  { try { & pwsh -NoProfile -File $PopupsPs1  -LogPath $LogFile | Out-Null } catch {} }
}

function Try-AutoSignIn($win) {
  $els = Get-VisibleEls $win
  $chal = Check-Challenge $els
  if ($chal) { Fail-Run "Challenge/2FA/Cloudflare screen detected: $chal" 'challenge' }

  $signInBtn = $els | Where-Object { $_.Current.Name -match '(?i)^(log in|sign in|登入)$' } | Select-Object -First 1
  $emailEdit = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' -and ($_.Current.Name -match '(?i)email|phone|user|account' -or $_.Current.AutomationId -match '(?i)email|user|login') } | Select-Object -First 1
  if (-not $signInBtn -and -not $emailEdit) { return $true }

  L "Sign-in screen detected for $Service; reading $credTarget from Credential Manager..."
  $cred = Get-SavedCred $credTarget
  if (-not $cred) { Fail-Run "Credential $credTarget missing in Windows Credential Manager. Run Save-AnimeCreds.ps1 first." 'nocred' }

  if (-not $emailEdit -and $signInBtn) {
    Invoke-El $signInBtn
    Start-Sleep -Seconds 4
    $els = Get-VisibleEls $win
    $chal = Check-Challenge $els
    if ($chal) { Fail-Run "Challenge screen after clicking Sign In: $chal" 'challenge' }
    $emailEdit = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' } | Select-Object -First 1
  }
  $pwEdit = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' -and ($_.Current.IsPassword -or $_.Current.Name -match '(?i)password|密碼') } | Select-Object -First 1
  if (-not $emailEdit -or -not $pwEdit) {
    $cred = $null
    Fail-Run "Unexpected $Service sign-in layout (email/password fields not found)" 'login_layout'
  }

  # Fill email with focus check
  Invoke-El $emailEdit
  Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('^a')
  [System.Windows.Forms.SendKeys]::SendWait((Escape-SendKeys $cred.User))
  Start-Sleep -Milliseconds 400

  # Fill password with focus check
  Invoke-El $pwEdit
  Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('^a')
  [System.Windows.Forms.SendKeys]::SendWait((Escape-SendKeys $cred.Pass))
  $cred = $null
  Start-Sleep -Milliseconds 400
  [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
  Start-Sleep -Seconds 8

  $postEls = Get-VisibleEls $win
  $chal2 = Check-Challenge $postEls
  if ($chal2) { Fail-Run "Post-login challenge/2FA/PIN screen detected: $chal2" 'post_login_challenge' }
  L "Sign-in submitted for $Service (never signing out)."
  return $true
}

function Get-PopupItems {
  $res = @()
  foreach ($p in $Root.FindAll([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition($UA::ClassNameProperty, 'QComboBoxPrivateContainer')))) {
    foreach ($i in $p.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition($UA::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)))) {
      $b = $i.Current.BoundingRectangle
      if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not $i.Current.IsOffscreen) { $res += $i }
    }
  }
  return $res
}

function Get-TogState($item) {
  try { return [string]$item.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState } catch { return 'n/a' }
}

function Configure-Combo($dlg, [string]$comboNameRx, [scriptblock]$allowPredicate, [string]$what) {
  $els = Get-VisibleEls $dlg
  $cb = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.ComboBox' -and ($_.Current.AutomationId -match $comboNameRx -or $_.Current.Name -match $comboNameRx) } | Select-Object -First 1
  if (-not $cb) { return @{ ok = $false; reason = "$what combo not found"; selected = @() } }

  Invoke-El $cb
  Start-Sleep -Milliseconds 700
  $items = @(Get-PopupItems)
  if ($items.Count -eq 0) { return @{ ok = $false; reason = "$what dropdown did not open"; selected = @() } }

  $selected = @()
  foreach ($it in $items) {
    $name = ''; if ($null -ne $it.Current.Name) { $name = ([string]$it.Current.Name).Trim() }
    $want = & $allowPredicate $name
    $st = Get-TogState $it
    if ($st -ne 'n/a') {
      if ($want -and $st -ne 'On')  { Invoke-El $it; Start-Sleep -Milliseconds 350 }
      if (-not $want -and $st -eq 'On') { Invoke-El $it; Start-Sleep -Milliseconds 350 }
      $stAfter = Get-TogState $it
      if ($stAfter -eq 'On') { $selected += $name }
    } elseif ($want) {
      Invoke-El $it
      Start-Sleep -Milliseconds 350
      $selected += $name
      break
    }
  }
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
  Start-Sleep -Milliseconds 300
  return @{ ok = ($selected.Count -gt 0); reason = ''; selected = $selected }
}

function Select-AudioCodec($dlg) {
  # Angus, 20 Dec 2026: "Please select audio codec to the most common one." AAC is the most universally
  # compatible codec. StreamFab shows radio buttons under "Audio Codec:" (Atmos / EAC3 / AAC); its AAC
  # radio AutomationId is spelled "radioButton_acc".
  $els = Get-VisibleEls $dlg
  $want = [regex]::Escape($AudioCodec)
  $radios = @($els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.RadioButton' })
  $aac = $radios | Where-Object {
    $n = ([string]$_.Current.Name).Trim(); $id = [string]$_.Current.AutomationId
    ($n -match "(?i)^$want\b") -or ($AudioCodec -eq 'AAC' -and $id -match '(?i)radioButton_a+cc$')
  } | Select-Object -First 1
  if (-not $aac) { L "Audio codec '$AudioCodec' not offered in this dialog; leaving the codec as is."; return $false }
  $on = $false
  try { $on = ([string]$aac.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected) -eq 'True' } catch {}
  if (-not $on) {
    try { $aac.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select() } catch { Invoke-El $aac }
    Start-Sleep -Milliseconds 800
    try { $on = ([string]$aac.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected) -eq 'True' } catch { $on = $true }
    if (-not $on) { Invoke-El $aac; Start-Sleep -Milliseconds 800 }
  }
  $on2 = 'unknown'
  try { $on2 = [string]$aac.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected } catch {}
  L "Audio codec: '$AudioCodec' selected (was already on: $on; now selected: $on2)."
  return $true
}

try {
  L "START Anime-StreamFab-Runner: Service=$Service Show='$ShowName' Season=$Season Episodes='$Episodes' Url=$Url"
  Write-Status $stateObj

  # 1. Launch StreamFab if not already running
  if (-not (Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue)) {
    L "Launching StreamFab64..."
    Start-Process -FilePath $SFExe
    Start-Sleep -Seconds 12
  }
  Dismiss-Helpers

  # Clear any leftover failed items at batch start (never Downloaded history)
  if (Test-Path -LiteralPath $ClearFailPs1) {
    try { & pwsh -NoProfile -File $ClearFailPs1 -LogPath $LogFile | Out-Null } catch {}
  }

  $win = Get-SFMainWin
  if (-not $win) { Fail-Run "StreamFab64 main window not found after launch" 'nowin' }
  [AnimeUIA]::Front([IntPtr]$win.Current.NativeWindowHandle)
  Start-Sleep -Seconds 2

  # 2. Navigate StreamFab's built-in browser to $Url
  $els = Get-VisibleEls $win
  $addr = $els | Where-Object { $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Edit' -and ($_.Current.Name -match '(?i)address|url|search' -or $_.Current.AutomationId -match '(?i)url|addr|lineEdit') } | Select-Object -First 1
  if (-not $addr) { Fail-Run "StreamFab address bar not found" 'noaddr' }
  Invoke-El $addr
  Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('^a')
  [System.Windows.Forms.SendKeys]::SendWait((Escape-SendKeys $Url))
  [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
  L "Navigated to $Url; waiting for page/analyzer..."
  Start-Sleep -Seconds 10
  Dismiss-Helpers

  # 3. Sign in automatically if prompted (stop on 2FA/captcha/Cloudflare/unknown)
  if ($Service -eq 'Netflix') { Try-NetflixSignIn $win | Out-Null } else { Try-AutoSignIn $win | Out-Null }

  # 4. Wait for StreamFab's VIP download dialog (analyzing URL)
  $dlg = $null
  for ($w = 0; $w -lt 24; $w++) {
    Dismiss-Helpers
    $win = Get-SFMainWin
    $els = Get-VisibleEls $win
    if ($Service -eq 'Netflix' -and (Select-NetflixProfile $win)) { $win = Get-SFMainWin; $els = Get-VisibleEls $win }
    $chal = Check-Challenge $els
    if ($chal) { Fail-Run "Challenge screen while loading show page: $chal" 'challenge' }
    $dlg = $els | Where-Object { $_.Current.Name -match '(?i)download\s*now|add\s*to\s*queue' } | Select-Object -First 1
    if ($dlg) { break }
    Start-Sleep -Seconds 5
  }
  if (-not $dlg) { Fail-Run "StreamFab download dialog did not appear within 120s for $Url" 'nodlg' }

  # 5. Enforce AAC audio codec, Japanese audio + ONLY zh-Hant, ja, en subtitles
  Select-AudioCodec $win | Out-Null
  $audioRes = Configure-Combo -dlg $win -comboNameRx '(?i)audio' -allowPredicate { param($n) Test-AudioAllowed $n } -what 'Audio'
  $subRes   = Configure-Combo -dlg $win -comboNameRx '(?i)subtitle|sub' -allowPredicate { param($n) Test-SubtitleAllowed $n } -what 'Subtitle'
  L "Verified audio=$($audioRes.selected -join ', ') | subtitles=$($subRes.selected -join ', ')"
  if (-not $audioRes.ok -or -not $subRes.ok) {
    Fail-Run "Options not verified (audio ok=$($audioRes.ok) [$($audioRes.reason)]; sub ok=$($subRes.ok) [$($subRes.reason)]) - nothing queued" 'opts_unverified'
  }

  # Snapshot existing files in output dir before queuing
  $beforeFiles = @{}
  if (Test-Path -LiteralPath $serviceOutDir) {
    Get-ChildItem -LiteralPath $serviceOutDir -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $beforeFiles[$_.FullName] = $_.Length }
  }

  # 6. Click Download Now
  $dlBtn = (Get-VisibleEls $win) | Where-Object { $_.Current.Name -match '(?i)^download\s*now$' } | Select-Object -First 1
  if (-not $dlBtn) { Fail-Run "Download Now button not found" 'nodlbtn' }
  Invoke-El $dlBtn
  L "Clicked Download Now; entering unattended monitor loop (mirroring status to $MirrorFile)..."

  # 7. Unattended monitor loop (Gemma watcher reads status.json)
  $lastProgress = Get-Date
  $lastCount = 0
  while ($true) {
    Start-Sleep -Seconds $PollSeconds
    Dismiss-Helpers

    $sf = Get-Process -Name StreamFab64 -ErrorAction SilentlyContinue
    if (-not $sf) { Fail-Run "StreamFab64 exited unexpectedly during download" 'sf_exited' }

    $newFiles = @()
    if (Test-Path -LiteralPath $serviceOutDir) {
      $newFiles = @(Get-ChildItem -LiteralPath $serviceOutDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
        $_.Extension -match '^\.(mkv|mp4)$' -and (-not $beforeFiles.ContainsKey($_.FullName)) -and $_.Length -gt 10MB
      } | Select-Object -ExpandProperty FullName)
    }
    if ($newFiles.Count -gt $lastCount) {
      $lastCount = $newFiles.Count
      $lastProgress = Get-Date
      $stateObj.files_completed = $newFiles
      L "Progress: $($newFiles.Count) finished file(s) detected in $serviceOutDir"
    }

    # Check if active download queue is empty via StreamFab temp/log idle heuristic
    $tmpActive = @(Get-ChildItem -LiteralPath 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Temp\outputTemp' -File -ErrorAction SilentlyContinue)
    Write-Status $stateObj

    if ($newFiles.Count -gt 0 -and $tmpActive.Count -eq 0 -and ((Get-Date) - $lastProgress).TotalSeconds -ge 90) {
      if ($epSpec.mode -eq 'list' -and $newFiles.Count -lt $epSpec.numbers.Count) {
        if (((Get-Date) - $lastProgress).TotalMinutes -ge $StallMinutes) {
          Fail-Run "Stalled at $($newFiles.Count)/$($epSpec.numbers.Count) episodes for $StallMinutes min" 'stalled'
        }
      } else {
        L "All queued downloads appear complete ($($newFiles.Count) file(s))."
        break
      }
    }

    if (((Get-Date) - $lastProgress).TotalMinutes -ge $StallMinutes) {
      Fail-Run "No download progress for $StallMinutes minutes" 'stalled'
    }
  }

  # 8. Wrap-up: clear failed items, quit StreamFab, verify gone, mark DONE
  Quit-StreamFab -ClearFailedFirst | Out-Null
  $stateObj.state = 'done'
  Write-Status $stateObj
  L "DONE: $($stateObj.files_completed.Count) file(s) ready for approval & filing via Anime-File-To-Plex.ps1."
  exit 0
} catch {
  Fail-Run "Unhandled exception: $($_.Exception.Message)" 'exception'
}
