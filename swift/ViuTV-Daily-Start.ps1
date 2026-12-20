
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$list = 'C:\Users\Angus Hui\Scripts\ViuTV-Runner\longvac-ep4-20261218.txt'
& 'C:\Users\Angus Hui\Scripts\ViuTV-Batch-Register.ps1' -Name 'ViuTV 悠長假期 ep 4 daily retry 2' -Initiator 'IT Lead' -Items '悠長假期 ep 4=悠長假期' -Dest 'Z:\2026\悠長假期 Hong Kong version' | Out-Null
Enable-ScheduledTask -TaskName 'ViuTV runner' | Out-Null
Enable-ScheduledTask -TaskName 'ViuTV status' | Out-Null
& 'C:\Users\Angus Hui\Scripts\ViuTV-Runner.ps1' -Start -Name 'ViuTV 悠長假期 ep 4 daily retry 2' -Initiator 'IT Lead' -ListFile $list -Dest 'Z:\2026\悠長假期 Hong Kong version'
Start-ScheduledTask -TaskName 'ViuTV runner'
Get-Process StreamFab*, StreamUpdate -ErrorAction SilentlyContinue | Select-Object Id, ProcessName | Format-Table | Out-String
& 'C:\Users\Angus Hui\Scripts\ViuTV-Daily-Audio.ps1' -Check
