param([uint32]$ProcId)
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices; using System.Collections.Generic;
public class WR { public delegate bool P(IntPtr h, IntPtr l);
[DllImport("user32.dll")] public static extern bool EnumWindows(P p, IntPtr l);
[DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);
[StructLayout(LayoutKind.Sequential)] public struct R { public int L,T,Ri,B; }
public static List<string> List(uint want){ var o=new List<string>(); EnumWindows((h,l)=>{ var s=new StringBuilder(256); GetWindowText(h,s,256); uint pid; GetWindowThreadProcessId(h,out pid); if(pid==want){ R r; GetWindowRect(h,out r); o.Add(h.ToInt64()+" | "+s+" | vis="+IsWindowVisible(h)+" | "+r.L+","+r.T+" "+(r.Ri-r.L)+"x"+(r.B-r.T)); } return true; }, IntPtr.Zero); return o; } }
"@
[WR]::List($ProcId)
