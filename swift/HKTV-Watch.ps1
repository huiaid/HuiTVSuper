# HKTV-Watch.ps1 - IT Lead, 10 Dec 2026. Every 2 min: if StreamFab finished the current episode, start the next one in the queue.
# Queue: HKTV-Queue.txt lines "ShowUrl|Title|Ep". State: HKTV-State.txt = time the current episode was started, or DONE.
$dir='C:\Users\Angus Hui\Scripts'; $Q="$dir\HKTV-Queue.txt"; $S="$dir\HKTV-State.txt"; $Log="$dir\HKTV-Watch.log"
$SFLog='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
function L($m){ Add-Content -Path $Log -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
if(-not (Test-Path $S)){ exit 0 }
$st=(Get-Content $S -Raw).Trim(); if($st -eq 'DONE' -or $st -eq ''){ exit 0 }
$since=[datetime]$st
$f=Get-Content $SFLog -Tail 3000 -Encoding UTF8 | Select-String 'sig_downloadFinished' | select -Last 1
if(-not $f){ exit 0 }
$ts=[datetime]::ParseExact($f.Line.Substring(0,19),'yyyy:MM:dd-HH:mm:ss',$null)
if($ts -le $since){ exit 0 }
L "download finished at $ts"
$lines=@(Get-Content $Q -Encoding UTF8 | ? { $_.Trim() })
if($lines.Count -eq 0){ Set-Content $S 'DONE'; L "ALL DONE"; exit 0 }
$p=$lines[0].Split('|')
L "ep $($p[2]) : starting (previous finished $ts)"
Set-Content $S (Get-Date).ToString('o')
& "$dir\HKTV-Next.ps1" -ShowUrl $p[0] -Title $p[1] -Ep ([int]$p[2])
if($LASTEXITCODE -eq 0){ Set-Content $Q ($lines | select -Skip 1) -Encoding utf8BOM } else { L "ep $($p[2]) : start failed (code $LASTEXITCODE), will retry next run"; Set-Content $S $since.ToString('o') }

