# Save-AnimeCreds.ps1 - IT Lead, 20 Dec 2026 (updated 20 Dec 2026 5:40 PM PT: Netflix removed)
# Interactive helper on Angus-SWIFT to save the Crunchyroll login
# into Windows Credential Manager as the generic credential:
#   - HKTV-Crunchyroll
# Matches Save-MyTVSuper-Cred.ps1 / Save-ViuTV-Cred.ps1 (Angus's Windows account only).
# Never echoes, prints, or logs passwords.
#
# Netflix does NOT use a password (Angus, 20 Dec 2026): Netflix sign-in uses a one-time
# sign-in code emailed to huiaid@yahoo.com, so there is no Netflix credential to save here.
#
# Run:
#   powershell -ExecutionPolicy Bypass -File "C:\Users\Angus Hui\Scripts\Save-AnimeCreds.ps1"

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class AnimeCM {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct CRED {
    public int Flags;
    public int Type;
    public string TargetName;
    public string Comment;
    public long LastWritten;
    public int BlobSize;
    public IntPtr Blob;
    public int Persist;
    public int AttrCount;
    public IntPtr Attrs;
    public string Alias;
    public string UserName;
  }
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  public static extern bool CredWrite(ref CRED c, int flags);
}
"@

$Label = 'Crunchyroll'
$TargetName = 'HKTV-Crunchyroll'

Write-Host ""
Write-Host "Prompting for $Label login (cancel the dialog to keep the current $TargetName)..." -ForegroundColor Cyan
Write-Host "Netflix needs no saved login: it signs in with a one-time code emailed to huiaid@yahoo.com." -ForegroundColor Cyan
$cred = $null
try {
  $cred = Get-Credential -Message "$Label login (email address and password) -> $TargetName"
} catch {
  $cred = $null
}

$saved = $false
if (-not $cred) {
  Write-Host "Cancelled ($TargetName not changed)." -ForegroundColor Yellow
} else {
  $pw = $cred.GetNetworkCredential().Password
  if ([string]::IsNullOrEmpty($cred.UserName) -or [string]::IsNullOrEmpty($pw)) {
    Write-Host "Empty username or password for $Label - not saved." -ForegroundColor Yellow
    $pw = $null
  } else {
    $bytes = [Text.Encoding]::Unicode.GetBytes($pw)
    $ptr = [Runtime.InteropServices.Marshal]::AllocHGlobal($bytes.Length)
    try {
      [Runtime.InteropServices.Marshal]::Copy($bytes, 0, $ptr, $bytes.Length)
      $cr = New-Object AnimeCM+CRED
      $cr.Type = 1
      $cr.TargetName = $TargetName
      $cr.UserName = $cred.UserName
      $cr.BlobSize = $bytes.Length
      $cr.Blob = $ptr
      $cr.Persist = 2
      $cr.Comment = "$Label login for StreamFab Anime runner (IT Lead)"
      $ok = [AnimeCM]::CredWrite([ref]$cr, 0)
      if ($ok) {
        Write-Host "Saved $Label credential to Windows Credential Manager as $TargetName." -ForegroundColor Green
        $saved = $true
      } else {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        Write-Host "Failed to save $TargetName (Win32 error $err)." -ForegroundColor Red
      }
    } finally {
      [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)
      $pw = $null
      $bytes = $null
    }
  }
}

Write-Host ""
Write-Host "Crunchyroll target in Windows Credential Manager (name only):"
$hit = cmdkey /list | Select-String -Pattern 'Target:.*HKTV-Crunchyroll'
if ($hit) { $hit | ForEach-Object { "  " + $_.Line.Trim() } } else { "  HKTV-Crunchyroll not present" }

if (-not $saved) { exit 1 }
exit 0
