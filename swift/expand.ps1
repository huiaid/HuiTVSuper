Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::RootElement
$items = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TreeItem)))
"treeitems: $($items.Count)"
foreach ($it in $items) {
  try { $p = $it.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern); $p.Expand(); "expanded" } catch { "no expand: $($_.Exception.Message)" }
}
Start-Sleep 2
$items = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TreeItem)))
"treeitems now: $($items.Count)"
function Walk($e, $d) {
  $c = $e.Current
  $n = $c.Name
  if ($n) { "{0}{1} | {2}" -f ('  ' * $d), $c.ControlType.ProgrammaticName.Replace('ControlType.',''), $n }
  foreach ($k in $e.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) { Walk $k ($d + 1) }
}
foreach ($it in $items) { Walk $it 0 }
