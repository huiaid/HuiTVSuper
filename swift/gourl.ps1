param([string]$Url)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public class FG { [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c); }
"@
$id = 'StreamMainWnd.widget_Main.widgetRight.stackedWidget.pageBrower.tabWidget.browserChromeHost.StreamNavigateBar.widgetEdit.lineEdit'
$root = [System.Windows.Automation.AutomationElement]::RootElement
$e = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, $id)))
if (-not $e) { "address bar not found"; exit 1 }
$h = (Get-Process StreamFab64).MainWindowHandle
[FG]::ShowWindow($h, 9) | Out-Null; [FG]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 400
$e.SetFocus()
$vp = $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
$vp.SetValue($Url)
Start-Sleep -Milliseconds 300
[System.Windows.Forms.SendKeys]::SendWait("{ENTER}")
"entered: " + $vp.Current.Value
