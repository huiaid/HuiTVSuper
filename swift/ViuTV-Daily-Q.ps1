
Start-Sleep -Seconds 1200
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Get-Content -LiteralPath 'C:\Users\Angus Hui\Scripts\ViuTV-Runner\runner.log' -Encoding UTF8 -Tail 6
$s = Get-Content -LiteralPath 'C:\Users\Angus Hui\Scripts\ViuTV-Runner\state.json' -Raw -Encoding UTF8 | ConvertFrom-Json
"runnerState=$($s.runnerState) item=$($s.items[0].state) reason=$($s.items[0].reason)"
& 'C:\Users\Angus Hui\Scripts\ViuTV-Daily-Audio.ps1' -Check
Get-Process StreamFab*, StreamUpdate -ErrorAction SilentlyContinue | Select-Object Id, ProcessName | Format-Table | Out-String
$o = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\DRM MPD'
Get-ChildItem -LiteralPath $o -Force -ErrorAction SilentlyContinue | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String -Width 220
