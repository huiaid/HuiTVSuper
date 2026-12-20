Start-ScheduledTask -TaskName 'HKTV VPN Connect'
$ok = $false
for ($i = 0; $i -lt 30; $i++) {
  Start-Sleep -Seconds 5
  if (Test-Path 'C:\ProgramData\HKTV\vpn-status.json') {
    $raw = Get-Content 'C:\ProgramData\HKTV\vpn-status.json' -Raw
    $j = $raw | ConvertFrom-Json
    if ($j.time -like '2026-12-18*' -and $j.hongKong -eq $true) { $raw; $ok = $true; break }
    if ($j.time -like '2026-12-18*' -and $j.action -eq 'Connect' -and $i -ge 6 -and $j.hongKong -ne $true -and $j.result -ne 'running') { $raw; break }
  }
}
if (-not $ok) { 'VPN_CHECK'; Get-Content 'C:\ProgramData\HKTV\vpn-status.json' -Raw; Get-Content 'C:\ProgramData\HKTV\FlyVPN-Control.log' -Tail 15 }
