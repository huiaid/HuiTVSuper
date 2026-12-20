# HKTV-DownloadedList.ps1 - IT Lead, 13 Dec 2026 (listclean). Read-only inventory of StreamFab's Downloaded tab (history of finished downloads).
# StreamFab keeps that history in %APPDATA%\StreamFab\StreamFab\localdata\DRM MPD (Qt binary; records start with the group name "DRM MPD").
# This script only READS that file (copied to TEMP first) and checks where each video is now. It never clicks and never deletes.
# -ClearDownloaded is accepted but refuses to delete: removing Downloaded-tab entries needs StreamFab's own delete dialog, and whether that dialog
# can also delete the video file has not been verified. Until it is verified with no batch running, nothing in the Downloaded tab is removed.
param([switch]$ListOnly,[switch]$DryRun,[switch]$ClearDownloaded,[string]$ProtectTitlesFile,[string]$LogPath='C:\Users\Angus Hui\Scripts\HKTV-Batch\runner.log')
$ErrorActionPreference='Continue'
$f="$env:APPDATA\StreamFab\StreamFab\localdata\DRM MPD"
$res=[ordered]@{ok=$false;mode='downloaded-history';entries=0;onNas=0;localOnly=0;notFound=0;cleared=0;msg=''}
try{
  if(-not (Test-Path -LiteralPath $f)){ $res.msg='history file not found'; $res | ConvertTo-Json -Compress; exit 0 }
  $tmp=Join-Path $env:TEMP 'hktv-localdata-copy'; Copy-Item -LiteralPath $f -Destination $tmp -Force
  $by=[IO.File]::ReadAllBytes($tmp); Remove-Item $tmp -Force -EA SilentlyContinue
  function U32($i){ ([uint32]$by[$i] -shl 24) -bor ([uint32]$by[$i+1] -shl 16) -bor ([uint32]$by[$i+2] -shl 8) -bor [uint32]$by[$i+3] }
  $starts=@(); for($i=4;$i -lt $by.Length-18;$i++){ if((U32 $i) -eq 14){ if([Text.Encoding]::BigEndianUnicode.GetString($by,$i+4,14) -eq 'DRM MPD'){ $starts+=$i } } }
  $nasOk=[bool](Test-Path -LiteralPath '\\HuiNAS\Movies\HKTV' -EA SilentlyContinue)
  $nasNames=@{}
  if($nasOk){
    foreach($root in '\\HuiNAS\Movies\HKTV\DRM MPD','\\HuiNAS\TVSeries'){ Get-ChildItem -LiteralPath $root -Recurse -File -EA SilentlyContinue | % { $nasNames[$_.Name]=1 } } }
  $rows=@()
  for($k=0;$k -lt $starts.Count;$k++){
    $st=$starts[$k]; $en=$(if($k+1 -lt $starts.Count){$starts[$k+1]}else{$by.Length})
    $strs=@(); $i=$st
    while($i -lt $en-4){ $len=U32 $i
      if($len -gt 0 -and $len -lt 2000 -and ($len % 2) -eq 0 -and $i+4+$len -le $en){ $t=[Text.Encoding]::BigEndianUnicode.GetString($by,$i+4,$len); if($t -match '^[\x20-\x7e\u4e00-\u9fff\uff00-\uffef]+$'){ $strs+=$t; $i+=4+$len; continue } }
      $i++ }
    $path=@($strs | ? { $_ -match '^[A-Za-z]:/' }) | select -First 1
    if(-not $path){ continue }
    $name=Split-Path ($path -replace '/','\') -Leaf
    $local=Test-Path -LiteralPath ($path -replace '/','\')
    $onNas=$nasNames.ContainsKey($name)
    $where=$(if($onNas){'on NAS'}elseif($local){'local only'}elseif(-not $nasOk){'NAS unreachable, not local'}else{'not found'})
    if($onNas){$res.onNas++} elseif($local){$res.localOnly++} else {$res.notFound++}
    $rows+=[pscustomobject]@{name=$name;where=$where} }
  $res.entries=$rows.Count; $res.ok=$true
  if($ClearDownloaded -and -not $DryRun -and -not $ListOnly){ $res.msg='Downloaded-tab removal is not enabled: the delete dialog has not been verified to keep the video files. Nothing removed.' }
  else { $res.msg='read-only inventory' }
  $res.sample=@($rows | select -Last 8)
}catch{ $res.msg=$_.Exception.Message }
$res | ConvertTo-Json -Compress -Depth 4
