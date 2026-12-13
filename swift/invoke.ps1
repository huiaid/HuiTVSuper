param([string]$AutomationId, [string]$Name)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::RootElement
$all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
foreach ($e in $all) {
  $c = $e.Current
  if (($AutomationId -and $c.AutomationId -eq $AutomationId) -or ($Name -and $c.Name -eq $Name -and -not $AutomationId)) {
    try {
      $p = $e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
      $p.Invoke(); "invoked: $($c.Name) / $($c.AutomationId)"
    } catch { "no invoke: $($_.Exception.Message)" }
    break
  }
}
