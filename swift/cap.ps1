param([uint32]$ProcId, [string]$Title, [string]$Out)
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices; using System.Collections.Generic;
public class WC { public delegate bool P(IntPtr h, IntPtr l);
[DllImport("user32.dll")] public static extern bool EnumWindows(P p, IntPtr l);
[DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
[StructLayout(LayoutKind.Sequential)] public struct R { public int L,T,Ri,B; }
public static List<IntPtr> Find(uint want, string title){ var o=new List<IntPtr>(); EnumWindows((h,l)=>{ var s=new StringBuilder(256); GetWindowText(h,s,256); uint pid; GetWindowThreadProcessId(h,out pid); if((want==0||pid==want) && s.ToString().Contains(title)) o.Add(h); return true; }, IntPtr.Zero); return o; } }
"@
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public class DPA { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
"@
[DPA]::SetProcessDPIAware() | Out-Null
$i = 0
foreach ($h in [WC]::Find($ProcId, $Title)) {
  $r = New-Object WC+R; [WC]::GetWindowRect($h, [ref]$r) | Out-Null
  $w = $r.Ri - $r.L; $hh = $r.B - $r.T
  if ($w -lt 50 -or $hh -lt 50) { "$i tiny ${w}x${hh}"; $i++; continue }
  $bmp = New-Object System.Drawing.Bitmap $w, $hh
  $g = [System.Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
  $ok = [WC]::PrintWindow($h, $dc, 2); $g.ReleaseHdc($dc)
  $bmp.Save("$Out-$i.png")
  "$i ${w}x${hh} vis=$([WC]::IsWindowVisible($h)) print=$ok"
  $i++
}
