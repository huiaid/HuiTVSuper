param([switch]$Mute, [switch]$Unmute, [switch]$Check)
Add-Type @"
using System;using System.Runtime.InteropServices;
[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAEV{int f1();int f2();int f3();int f4();int SetMasterVolumeLevelScalar(float l,ref Guid g);int f6();int GetMasterVolumeLevelScalar(out float l);int f8();int f9();int f10();int f11();int SetMute([MarshalAs(UnmanagedType.Bool)]bool m,ref Guid g);int GetMute([MarshalAs(UnmanagedType.Bool)]out bool m);}
[Guid("D666063F-1587-4E43-81F1-B948E807363F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMD{int Activate(ref Guid id,int ctx,IntPtr p,[MarshalAs(UnmanagedType.IUnknown)]out object o);}
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDE{int f1();int GetDefaultAudioEndpoint(int flow,int role,out IMMD d);}
[ComImport,Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDE{}
public static class LVVol{
 static IAEV V(){var e=(IMMDE)new MMDE();IMMD d;e.GetDefaultAudioEndpoint(0,1,out d);var id=typeof(IAEV).GUID;object o;d.Activate(ref id,23,IntPtr.Zero,out o);return (IAEV)o;}
 public static bool GetMute(){bool m;V().GetMute(out m);return m;}
 public static float GetLevel(){float l;V().GetMasterVolumeLevelScalar(out l);return l;}
 public static void SetMute(bool m){var g=Guid.Empty;V().SetMute(m,ref g);}
 public static void SetLevel(float l){var g=Guid.Empty;V().SetMasterVolumeLevelScalar(l,ref g);}
}
"@
if ($Mute) { [LVVol]::SetMute($true) }
if ($Unmute) { [LVVol]::SetMute($false); [LVVol]::SetLevel(0.30) }
"muted=" + [LVVol]::GetMute() + " level=" + [math]::Round([LVVol]::GetLevel(),3)
