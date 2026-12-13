param([int]$X, [int]$Y, [switch]$Double)
Add-Type @"
using System; using System.Runtime.InteropServices;
public class MC { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e); }
"@
[MC]::SetProcessDPIAware() | Out-Null
[MC]::SetCursorPos($X, $Y) | Out-Null
Start-Sleep -Milliseconds 200
$n = if ($Double) { 2 } else { 1 }
for ($i = 0; $i -lt $n; $i++) {
  [MC]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
  [MC]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 80
}
"clicked $X,$Y double=$Double"
