
Start-Sleep -Seconds 700
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Get-Date -Format o
Get-Content -LiteralPath 'C:\Users\Angus Hui\Scripts\ViuTV-Runner\runner.log' -Encoding UTF8 -Tail 8
$s = Get-Content -LiteralPath 'C:\Users\Angus Hui\Scripts\ViuTV-Runner\state.json' -Raw -Encoding UTF8 | ConvertFrom-Json
"runnerState=$($s.runnerState) item=$($s.items[0].state) reason=$($s.items[0].reason)"
$o = 'C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\DRM MPD'
Get-ChildItem -LiteralPath $o -Force -ErrorAction SilentlyContinue | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String -Width 240
& 'C:\Users\Angus Hui\Scripts\ViuTV-Daily-Audio.ps1' -Check
