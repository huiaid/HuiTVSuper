# Save-ViuTV-Cred.ps1 - IT Lead, 16 Dec 2026 (Angus 1:58 PM PT: viu.tv sign-in automation like myTV SUPER). Copied from Save-MyTVSuper-Cred.ps1.
# Prompts Angus for the viu.tv login (email + password) in the Windows credential box and stores it in
# Windows Credential Manager (generic credential "HKTV-ViuTV", Angus's Windows account only). Never prints the password.
# Run:  powershell -ExecutionPolicy Bypass -File "C:\Users\Angus Hui\Scripts\Save-ViuTV-Cred.ps1"
Add-Type @"
using System;using System.Runtime.InteropServices;
public static class CM{
 [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] public struct CRED{public int Flags;public int Type;public string TargetName;public string Comment;public long LastWritten;public int BlobSize;public IntPtr Blob;public int Persist;public int AttrCount;public IntPtr Attrs;public string Alias;public string UserName;}
 [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool CredWrite(ref CRED c,int f);
}
"@
$c = Get-Credential -Message 'viu.tv login (email address and password)'
if(-not $c){ 'Cancelled - nothing saved'; exit 1 }
$pw = $c.GetNetworkCredential().Password
$b = [Text.Encoding]::Unicode.GetBytes($pw)
$p = [Runtime.InteropServices.Marshal]::AllocHGlobal($b.Length); [Runtime.InteropServices.Marshal]::Copy($b,0,$p,$b.Length)
$cr = New-Object CM+CRED; $cr.Type=1; $cr.TargetName='HKTV-ViuTV'; $cr.UserName=$c.UserName; $cr.BlobSize=$b.Length; $cr.Blob=$p; $cr.Persist=2; $cr.Comment='viu.tv login for StreamFab ViuTV runner (IT Lead)'
$ok=[CM]::CredWrite([ref]$cr,0); [Runtime.InteropServices.Marshal]::FreeHGlobal($p); $pw=$null; $b=$null
if($ok){ 'saved to Credential Manager as HKTV-ViuTV' } else { 'save failed, error ' + [Runtime.InteropServices.Marshal]::GetLastWin32Error() }
