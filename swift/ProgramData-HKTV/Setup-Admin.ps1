<#
 Setup-Admin.ps1  -  ONE-TIME setup for the HKTV FlyVPN tasks on Angus-SWIFT (prepared by IT Lead, 10 Dec 2026)
 Run once from an ADMIN prompt (Windows asks "Do you want to allow this app to make changes?" -> Yes):
   powershell -NoProfile -ExecutionPolicy Bypass -File C:\ProgramData\HKTV\Setup-Admin.ps1
 What it does:
   a) Locks C:\ProgramData\HKTV: Administrators + SYSTEM full control, Users read/execute only, owner = Administrators.
   b) Registers on-demand tasks "HKTV VPN Connect", "HKTV VPN Disconnect", "HKTV VPN Diagnose":
      run as you, only while logged on, with highest privileges, hidden (conhost --headless + pwsh 7),
      and lets your normal (non-admin) account START them, but not change them.
   c) Prints a confirmation. Safe to re-run.
#>
$ErrorActionPreference = 'Stop'
$Base   = 'C:\ProgramData\HKTV'
$Script = Join-Path $Base 'FlyVPN-Control.ps1'
$Pwsh   = 'C:\Program Files\PowerShell\7\pwsh.exe'
$Conhost = Join-Path $env:WINDIR 'System32\conhost.exe'

$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host 'Please run this from an administrator PowerShell (right-click > Run as administrator).' -ForegroundColor Red
  Read-Host 'Press Enter to close'; exit 1
}
$UserName = $me.Name            # the signed-in user, elevated (e.g. ANGUS-SWIFT\Angus Hui)
$UserSid  = $me.User.Value
foreach ($f in $Script, $Pwsh, $Conhost) { if (-not (Test-Path $f)) { throw "Missing: $f" } }

Write-Host "Setting up HKTV VPN tasks for $UserName ..." -ForegroundColor Cyan

# ---- a) lock the folder ----
& icacls.exe $Base /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /C /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls (folder) failed: $LASTEXITCODE" }
& icacls.exe "$Base\*" /reset /T /C /Q | Out-Null           # children: inherit only from the locked folder
& icacls.exe $Base /setowner '*S-1-5-32-544' /T /C /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls (owner) failed: $LASTEXITCODE" }
$acl = Get-Acl $Base
$bad = $acl.Access | Where-Object {
  $_.AccessControlType -eq 'Allow' -and
  $_.IdentityReference.Value -notmatch '^(BUILTIN\\Administrators|NT AUTHORITY\\SYSTEM)$' -and
  ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]'Write, Delete, ChangePermissions, TakeOwnership')
}
if ($bad) { throw ('Folder still writable by: ' + (($bad | ForEach-Object IdentityReference) -join ', ')) }

# ---- b) scheduled tasks ----
$sddl = "D:P(A;;FA;;;BA)(A;;FA;;;SY)(A;;GRGX;;;$UserSid)"   # admins/system full; you: read + start only
$svc = New-Object -ComObject Schedule.Service; $svc.Connect()
$root = $svc.GetFolder('\')
foreach ($a in 'Connect', 'Disconnect', 'Diagnose') {
  $name = "HKTV VPN $a"
  $arg = "--headless ""$Pwsh"" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""$Script"" -Action $a"
  $action    = New-ScheduledTaskAction -Execute $Conhost -Argument $arg -WorkingDirectory $Base
  $principal = New-ScheduledTaskPrincipal -UserId $UserName -LogonType Interactive -RunLevel Highest
  $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
  $desc = "HKTV: FlyVPN $a (on demand). Runs $Script -Action $a. Set up by IT Lead."
  Register-ScheduledTask -TaskName $name -TaskPath '\' -Action $action -Principal $principal -Settings $settings -Description $desc -Force | Out-Null
  $root.GetTask($name).SetSecurityDescriptor($sddl, 0)
  $got = $root.GetTask($name).GetSecurityDescriptor(4)
  if ($got -notmatch [regex]::Escape($UserSid)) { throw "Task security not applied on '$name'" }
}

# remove IT Lead's temporary permission-test task (non-admin could not delete it)
Get-ScheduledTask -TaskName 'HKTV SDDL test (temp)' -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false

# ---- c) confirmation ----
Write-Host ''
Write-Host 'Done.' -ForegroundColor Green
Write-Host "  Folder locked : $Base (admins/system full, users read only)"
Get-ScheduledTask -TaskName 'HKTV VPN *' | ForEach-Object {
  Write-Host ("  Task          : {0}  [{1}, highest privileges, on demand]" -f $_.TaskName, $_.State)
}
Write-Host '  Your normal account can start these tasks but cannot edit them or the scripts.'
Write-Host '  Nothing was connected or disconnected. You can close this window.'
Read-Host 'Press Enter to close'
