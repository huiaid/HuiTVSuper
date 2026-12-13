param([int]$Ep)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$p = (Get-Process StreamFab64).Id
$root = [System.Windows.Automation.AutomationElement]::RootElement
$c = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p)
$wins = $root.FindAll([System.Windows.Automation.TreeScope]::Children, $c)
$hc = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Hyperlink)
$pat = "^悠長假期 \(雙語版\) 第 $Ep 集 "
foreach ($w in $wins) {
  foreach ($h in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, $hc)) {
    if ($h.Current.Name -match $pat) {
      "found: " + $h.Current.Name
      try { $h.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); "invoked" } catch { "invoke failed: $_" }
      exit 0
    }
  }
}
"not found"
