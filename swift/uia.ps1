param([int]$ProcId, [int]$Depth = 6)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::RootElement
$cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $ProcId)
$wins = $root.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)
function Walk($e, $d) {
  if ($d -gt $Depth) { return }
  $c = $e.Current
  $r = $c.BoundingRectangle
  $rect = if ($r.IsEmpty) { "" } else { "{0},{1} {2}x{3}" -f [int]$r.X,[int]$r.Y,[int]$r.Width,[int]$r.Height }
  "{0}{1} | {2} | {3} | {4}" -f ('  ' * $d), $c.ControlType.ProgrammaticName.Replace('ControlType.',''), $c.Name, $c.AutomationId, $rect
  $kids = $e.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
  foreach ($k in $kids) { Walk $k ($d + 1) }
}
"windows: $($wins.Count)"
foreach ($w in $wins) { Walk $w 0 }
