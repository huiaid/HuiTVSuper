# HKTV-Batch.ps1 - IT Lead, 10 Dec 2026. Unattended myTV SUPER batch runner for StreamFab on Angus-SWIFT.
# The scheduled task "HKTV batch runner" (every 2 min, hidden) runs it with no arguments = one "tick".
# Control:  -Start -ListFile <path>  (one show per line: <url> <episodes> [| Title])   or   -Start -ShowUrl <episode-or-show url> -Title "<title as in the episode list>" -Episodes "12-20" [-Name x] [-DryRun]
#           -Stop [-WrapUp]   -Resume   -Status
# Rules (Angus): FlyVPN on Hong Kong first; highest resolution, every audio, every subtitle; one episode at a time;
# mute before downloading; when ALL done quit StreamFab, unmute at 30%; FlyVPN is elevated: we use the 'HKTV VPN Connect/Disconnect' tasks. Angus 10 Dec 2026: a public IP in HK needs no VPN; disconnect at the end only if this batch started the VPN.
param([string]$Initiator='IT Lead',[string]$FileDrama,[string]$Year,[string]$RenameFolder,[switch]$Start,[string]$ListFile,[switch]$Stop,[switch]$Resume,[switch]$Status,[switch]$WrapUp,[string]$ShowUrl,[string]$Title,[string]$Episodes,[string]$Name,[switch]$DryRun,[string]$SimShot,[int]$SimFail=0,[switch]$SimVpnOff,[string]$SimCountry='',[switch]$Force,[switch]$ClearFailedOnly,[switch]$CheckOnly,[string]$TvRootOverride,[switch]$FilePending,[string]$PendingId,[string]$ScratchRoot,[switch]$PendingList,[string]$DestDir)
$ErrorActionPreference='Continue'
$NL=[Environment]::NewLine
$Root='C:\Users\Angus Hui\Scripts'
$Dir="$Root\HKTV-Batch"; $StatF="$Dir\status.json"; $Log="$Dir\runner.log"
$Share='\\HuiNAS\Backup\TMP'      # mirror read by the Mac mini watcher (existing folder; our files all start HKTV-batch-)
$Pre='HKTV-batch-'
$TaskName='HKTV batch runner'
$SFExe='C:\Program Files\StreamFab\StreamFab\StreamFab64.exe'
$RealLog='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Log\StreamFab.log'
$RealTmp='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Temp\outputTemp\DRM MPD'
$RealNas='\\HuiNAS\Movies\HKTV\DRM MPD'
$StuckMin=10; $MaxAttempts=3; $NasWaitMin=45; $Vol=0.30
$RealOut='C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\DRM MPD'   # StreamFab's local output folder (HKTV-Move.ps1 moves finished files to the NAS from here)
$PendF="$Dir\pending-filing.json"; $PendLog="$Dir\file-pending.log"            # NAS-offline pending-filing manifest and its log (13 Dec 2026)
if($ScratchRoot){ $RealNas="$ScratchRoot\DRM MPD"; $Share="$ScratchRoot\Share"; $PendF="$ScratchRoot\pending-filing.json"; $PendLog="$ScratchRoot\file-pending.log" }   # test mode only
New-Item -ItemType Directory -Path $Dir -Force | Out-Null
function L($m){ Add-Content -Path $Log -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) -Encoding utf8 }
function SkipUpdater($S){ if($S -and $S.dryRun){ return }; try{ $n=& pwsh -NoProfile -File "$Root\HKTV-Updater.ps1" -LogPath $Log; if([int]("$n".Trim()) -gt 0){ L "StreamFab updater dialog skipped ($n)" } }catch{ L "SkipUpdater error: $($_.Exception.Message)" } }  # Angus 11 Dec 2026: updater dialog -> Skip this version, never Update Now / Cancel
function Iso([datetime]$d){ $d.ToString('yyyy-MM-ddTHH:mm:sszzz') }
function PD($s){ if($s){ [datetimeoffset]::Parse($s).LocalDateTime } else { $null } }
function SfTs([datetime]$d){ $d.ToString('yyyy:MM:dd-HH:mm:ss') }

Add-Type @"
using System;using System.Runtime.InteropServices;
[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAEV{int f1();int f2();int f3();int f4();int SetMasterVolumeLevelScalar(float l,ref Guid g);int f6();int GetMasterVolumeLevelScalar(out float l);int f8();int f9();int f10();int f11();int SetMute([MarshalAs(UnmanagedType.Bool)]bool m,ref Guid g);int GetMute([MarshalAs(UnmanagedType.Bool)]out bool m);}
[Guid("D666063F-1587-4E43-81F1-B948E807363F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMD{int Activate(ref Guid id,int ctx,IntPtr p,[MarshalAs(UnmanagedType.IUnknown)]out object o);}
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDE{int f1();int GetDefaultAudioEndpoint(int flow,int role,out IMMD d);}
[ComImport,Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDE{}
public static class HKVol{
 static IAEV V(){var e=(IMMDE)new MMDE();IMMD d;e.GetDefaultAudioEndpoint(0,1,out d);var id=typeof(IAEV).GUID;object o;d.Activate(ref id,23,IntPtr.Zero,out o);return (IAEV)o;}
 public static bool GetMute(){bool m;V().GetMute(out m);return m;}
 public static float GetLevel(){float l;V().GetMasterVolumeLevelScalar(out l);return l;}
 public static void SetMute(bool m){var g=Guid.Empty;V().SetMute(m,ref g);}
 public static void SetLevel(float l){var g=Guid.Empty;V().SetMasterVolumeLevelScalar(l,ref g);}
}
"@ -ErrorAction SilentlyContinue

function Load { if(Test-Path $StatF){ Get-Content $StatF -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable -DateKind String } else { $null } }
function Save($S){ $S.updatedAt=Iso (Get-Date)
  $S.shareOk=[bool]((NasUp) -and (Test-Path $Share))
  if($S.shareOk){ foreach($e in @(AllEps $S)){ if($e.dialogShot -and (Test-Path $e.dialogShot) -and -not $e.shotShared){ $dst=$Share+'\'+$Pre+'dlg-s'+(ShowNo $e)+'-ep'+$e.ep+'.png'; try{ Copy-Item $e.dialogShot $dst -Force -ErrorAction Stop; $e.shotShared=$dst }catch{ L "shot copy failed: $($_.Exception.Message)" } } } }
  SyncView $S
  $S.logTail=@(Get-Content $Log -Tail 15 -Encoding utf8 -ErrorAction SilentlyContinue)
  $j=$S | ConvertTo-Json -Depth 10; [IO.File]::WriteAllText("$StatF.tmp",$j,[Text.UTF8Encoding]::new($false)); Move-Item "$StatF.tmp" $StatF -Force
  if($S.shareOk){ $dst=$Share+'\'+$Pre+'status.json'; $ok=$false; $err=''
    for($k=1;$k -le 4 -and -not $ok;$k++){ try{ [IO.File]::WriteAllBytes($dst,[IO.File]::ReadAllBytes($StatF)); $ok=$true }catch{ $err=$_.Exception.Message; Start-Sleep -Milliseconds 750 } }
    if(-not $ok){ $S.shareOk=$false; L "status copy failed after 4 tries: $err" } } }
function Err($S,$ep,$kind,$msg,$excerpt){ $sh=$(if($S.shows){$S.currentShow}else{1}); L "ERROR show $sh ep $ep [$kind] $msg"; $S.errors=@($S.errors)+@(@{at=(Iso (Get-Date));show=$sh;ep=$ep;kind=$kind;msg=$msg;log=$excerpt}) }
function Terminal($S){ $S -and ($S.state -in 'DONE','STOPPED') }
function SetTask([bool]$on){ try{ if($on){ Enable-ScheduledTask -TaskName $TaskName -ErrorAction Stop | Out-Null } else { Disable-ScheduledTask -TaskName $TaskName -ErrorAction Stop | Out-Null } }catch{ L "task enable=$on failed: $($_.Exception.Message)" } }
function Paths($S){ if($S.dryRun){ @{log=$S.sim.log;tmp=$S.sim.tmp;nas=$S.sim.nas} } else { @{log=$RealLog;tmp=$RealTmp;nas=$RealNas} } }
function SFLines($S,[datetime]$since,[int]$tail=25000){ $p=Paths $S; if(-not (Test-Path $p.log)){ return @() }; $k=SfTs $since
  @(Get-Content $p.log -Tail $tail -Encoding UTF8 | ? { $_.Length -ge 19 -and $_.Substring(0,19) -ge $k }) }
function SFRunning($S){ if($S.dryRun){ return $true }; [bool](Get-Process StreamFab64 -ErrorAction SilentlyContinue) }
function Vpn($S){ $a=@(Get-NetAdapter -ErrorAction SilentlyContinue | ? { $_.ComponentID -eq 'tap0901' -and $_.Status -eq 'Up' })
  $cc=$null; try{ $cc=(Invoke-RestMethod 'https://ipinfo.io/country' -TimeoutSec 8).Trim() }catch{}
  $up=($a.Count -gt 0); if($S.dryRun){ if($S.sim.vpnOff){ $up=$false }; if($S.sim.vpnOn){ $up=$true }; if($S.sim.country){ $cc=$S.sim.country } }
  $hk=($cc -eq 'HK'); $reason=$(if($hk -and -not $up){'public IP in HK, no VPN needed (laptop in Hong Kong)'}elseif($hk){'FlyVPN on Hong Kong'}elseif($up -and -not $cc){'VPN adapter up, country lookup failed'}else{'not in Hong Kong'})
  # OK when the public IP is in HK (with or without FlyVPN), or when the VPN adapter is up and the country could not be looked up
  $ok=$hk -or ($up -and -not $cc); $S.vpn=@{adapterUp=$up;adapter=($a | % Name) -join ',';country=$cc;hongKong=$hk;ok=$ok;reason=$reason;checkedAt=(Iso (Get-Date))}; $ok }

$VpnStatF='C:\ProgramData\HKTV\vpn-status.json'
function VpnTask($S,[string]$which){  # 'Connect' or 'Disconnect': run the elevated FlyVPN-Control task, wait up to 6 min for a fresh result
  $tn="HKTV VPN $which"
  if(-not (Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue)){ L "VPN task '$tn' not registered"; return @{ran=$false;ok=$false;msg="task '$tn' not registered"} }
  $t0=Get-Date; try{ Start-ScheduledTask -TaskName $tn -ErrorAction Stop }catch{ return @{ran=$false;ok=$false;msg="could not start '$tn': $($_.Exception.Message)"} }
  L "started '$tn', waiting up to 6 min"
  while(((Get-Date)-$t0).TotalMinutes -lt 6){ Start-Sleep 10
    try{ $v=Get-Content $VpnStatF -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -DateKind String }catch{ continue }
    $vt=PD $v.time; if(-not $vt -or $vt -lt $t0.AddSeconds(-2)){ continue }
    if($v.result -in 'ok','failed'){ $ok=($v.result -eq 'ok'); if($which -eq 'Connect'){ $ok=$ok -and [bool]$v.hongKong }
      L "'$tn' result=$($v.result) hongKong=$($v.hongKong) connected=$($v.connected)"; return @{ran=$true;ok=$ok;msg="result=$($v.result) hongKong=$($v.hongKong) connected=$($v.connected) $($v.message)"} } }
  L "'$tn' gave no result in 6 min"; return @{ran=$true;ok=$false;msg="no result from '$tn' within 6 min"} }
$VpnStateF='C:\ProgramData\HKTV\vpn-state.json'
function VpnTaskConnectedAt {  # connectedAt written by FlyVPN-Control.ps1 (the 'HKTV VPN Connect' task) each time it connects FlyVPN; $null if unreadable
  try{ $j=Get-Content -LiteralPath $VpnStateF -Raw -ErrorAction Stop | ConvertFrom-Json -DateKind String; if($j.connectedAt){ return [datetime]::Parse([string]$j.connectedAt) } }catch{}
  $null }
function ClaimVpnOwnership($S,[string]$when){  # 27 Dec 2026 (fox1978-1-10): the 'HKTV VPN Connect' task can be run by hand while the batch waits, and the batch is then -Resumed;
  # the batch never saw that connect succeed, so vpnStartedByBatch stayed false and wrap-up left FlyVPN connected. The task writes vpn-state.json connectedAt whenever it brings FlyVPN up.
  # If that time is after this batch started, the task brought FlyVPN up for this batch: own it. A connection made before the batch started has an older connectedAt and is not claimed.
  if($S.vpnStartedByBatch -or $S.dryRun){ return }
  if(-not $S.vpn -or -not $S.vpn.adapterUp){ return }
  $at=VpnTaskConnectedAt; if(-not $at){ return }
  $created=PD $S.createdAt; if(-not $created){ return }
  if($at -lt $created.AddSeconds(-2)){ return }
  if($S.vpnStateAtStart -and $at -le ([datetime]::Parse([string]$S.vpnStateAtStart)).AddSeconds(1)){ return }   # same connection that was already up when the batch started
  $S.vpnStartedByBatch=$true; $S.vpnOwnedBy='HKTV VPN Connect task'; $S.vpnOwnedAt=Iso (Get-Date)
  L "$when`: FlyVPN was connected by the 'HKTV VPN Connect' task at $($at.ToString('yyyy-MM-dd HH:mm:ss')), after this batch started ($($created.ToString('yyyy-MM-dd HH:mm:ss'))); vpnStartedByBatch=true" }
function MuteNow($S){ if($S.dryRun){ $S.audio=@{muted=[HKVol]::GetMute();level=[math]::Round([HKVol]::GetLevel(),3);note='dry run: read only'}; L "DRY: would mute (now muted=$($S.audio.muted) level=$($S.audio.level))"; return }
  try{ [HKVol]::SetMute($true); $S.audio=@{muted=[HKVol]::GetMute();level=[math]::Round([HKVol]::GetLevel(),3)}; L "muted=$($S.audio.muted)" }catch{ Err $S $null 'mute_failed' $_.Exception.Message $null } }
function EpByNo($S,$n){ $S.episodes | ? { $_.ep -eq $n } | select -First 1 }
function AllEps($S){ if($S.shows){ foreach($sh in $S.shows){ foreach($e in $sh.episodes){ $e } } } else { $S.episodes } }
function CurShow($S){ if($S.shows){ $S.shows | ? { $_.index -eq $S.currentShow } | select -First 1 } else { $null } }
function ShowNo($e){ if($e -and $e.show){ $e.show } else { 1 } }
function ShowLabel($S,$e){ if($S.shows){ "show $(ShowNo $e)/$(@($S.shows).Count) ep $($e.ep)" } else { "ep $($e.ep)" } }
function AllShowsSummary($S){ $out=@(); $list=$(if($S.shows){$S.shows}else{@(@{index=1;title=$S.title;episodes=$S.episodes})})
  foreach($sh in $list){ $eps=@($sh.episodes); $d=@($eps|?{$_.result -eq 'done'}).Count; $nn=@($eps|?{$_.nas -and $_.nas.found}).Count
    $fx=$(if($sh.filing){ " [" + $sh.filing.result + "]" }else{""})
    $out += ("show {0} {1}: {2}/{3} episodes done, {4}/{3} on NAS{5}" -f $sh.index,$sh.title,$d,$eps.Count,$nn,$fx) }; $out }
function SyncView($S){  # flat top-level view (episodes = current show, title, showUrl) for -Status and the Mac watcher
  if(-not $S.shows){ return }
  $cs=CurShow $S; if(-not $cs){ $cs=$S.shows[-1] }
  $S.showUrl=$cs.url; $S.title=$cs.title; $S.episodes=@($cs.episodes); $S.showTotal=@($S.shows).Count
  foreach($sh in $S.shows){ $eps=@($sh.episodes)
    $sh.done=@($eps | ? { $_.result -eq 'done' }).Count; $sh.total=$eps.Count; $sh.onNas=@($eps | ? { $_.nas -and $_.nas.found }).Count
    $sh.state=$(if($sh.done -eq $sh.total){'done'}elseif(@($eps | ? { $_.result -ne 'pending' }).Count){'in progress'}else{'pending'}) } }

function NoSubOffered($e){ $t0=PD $e.startedAt; if(-not $t0){ return $false }; $t0=$t0.AddMinutes(-3); foreach($l in @(Get-Content $Log -Tail 3000 -Encoding utf8 | Select-String ('ep '+$e.ep+' : no subtitle tracks offered by the site') -SimpleMatch)){ try{ if([datetime]::ParseExact($l.Line.Substring(0,19),'yyyy-MM-dd HH:mm:ss',$null) -ge $t0){ return $true } }catch{} }; return $false }  # IT Lead 10 Dec 2026: show with no subtitle tracks is not a settings problem
function Settings-AtStart($S,$e){ $ls=SFLines $S (PD $e.startedAt)
  $v=$ls | Select-String 'video info width: (\d+) height: (\d+)' | select -Last 1
  $au=@($ls | Select-String 'audio info lang: (\S+)' | % { $_.Matches[0].Groups[1].Value } | select -Unique)
  $sub=$ls | Select-String 'selected subtitle :\s+QList\((.*)\)' | select -Last 1
  $e.settingsStart=@{width=$(if($v){[int]$v.Matches[0].Groups[1].Value});height=$(if($v){[int]$v.Matches[0].Groups[2].Value});audio=$au;subtitleSelected=$(if($sub){$sub.Matches[0].Groups[1].Value.Length -gt 2}else{$null});subtitleOffered=$(if(NoSubOffered $e){0}else{$null})} }
function Settings-AtFinish($S,$e){ $ls=SFLines $S (PD $e.startedAt)
  $f=$ls | Select-String '\[VideoSelectionFacts\] (\{.*)$' | select -Last 1; $r=@{ok=$null;problems=@()}
  if($f){ try{ $j=$f.Matches[0].Groups[1].Value | ConvertFrom-Json -AsHashtable
      $maxH=($j.video_candidates.items | % { [int]$_.height } | Measure-Object -Maximum).Maximum; $gotH=($j.matched_video.items | % { [int]$_.height } | Measure-Object -Maximum).Maximum
      $cand=@($j.audio_candidates.items | % { $_.language } | select -Unique); $got=@($j.matched_audio.items | % { $_.language } | select -Unique)
      $miss=@($cand | ? { $_ -notin $got })
      $r.maxHeightOffered=$maxH; $r.heightChosen=$gotH; $r.audioOffered=$cand; $r.audioChosen=$got
      if($gotH -lt $maxH){ $r.problems+=('resolution '+$gotH+'p chosen but '+$maxH+'p offered') }
      if($miss.Count){ $r.problems+=('audio missing: '+($miss -join ',')) } }catch{ $r.problems+='could not parse VideoSelectionFacts' } } else { $r.problems+='no VideoSelectionFacts line in log' }
  $st=$e.settingsStart; if($st -and $st.subtitleSelected -eq $false -and -not (NoSubOffered $e)){ $r.problems+='no subtitle track selected' }
  $r.subtitleInFile=-not [bool]($ls | Select-String 'collectRemuxStreams not found subtitle stream')
  $r.ok=($r.problems.Count -eq 0); $e.settings=$r; $e.settingsOk=$r.ok
  if(-not $r.ok){ Err $S $e.ep 'wrong_settings' ($r.problems -join '; ') (($ls | Select-String 'video info|audio info|selected subtitle' | select -Last 6 | % Line) -join $NL) } }
function TempDirFor($S,$e){ $p=Paths $S; $t=PD $e.startedAt
  Get-ChildItem $p.tmp -Directory -ErrorAction SilentlyContinue | ? { $_.CreationTime -gt $t.AddSeconds(-30) } | sort CreationTime | select -First 1 }
function ShowFolderName($t){ if(-not $t){ return $null }; $n=([string]$t) -replace '[\\/:*?"<>|\x00-\x1F]',''; $n=$n.Trim().TrimEnd('.',' ').Trim(); if(-not $n -or $n -in '.','..'){ return $null }; $n }  # Angus 11 Dec 2026 1:46 PM PT: show subfolder name
function NasCheck($S,$e){ if(-not $S.dryRun -and -not (NasUp)){ return }; $p=Paths $S; $t=(PD $e.startedAt).AddMinutes(-2); $ti=$(if($e.title){$e.title}else{$S.title}); if(-not $ti){ $ti='' }; $t4=$ti.Substring(0,[math]::Min(4,$ti.Length))
  # look in the show subfolder DRM MPD\<show title>\ first (Angus 11 Dec 2026 1:46 PM PT), then in the root (older batches)
  $dirs=@(); $sf=ShowFolderName $ti; if($sf){ $sub=Join-Path $p.nas $sf; if(Test-Path -LiteralPath $sub -PathType Container){ $dirs+=$sub } }; $dirs+=$p.nas
  $f=$null; foreach($d in $dirs){ $f=Get-ChildItem -LiteralPath $d -File -Filter ('第'+$e.ep+'集*') -ErrorAction SilentlyContinue | ? { $_.Name -notlike '*-old-*' -and $_.LastWriteTime -gt $t -and (($ti -and $_.Name -like ('*'+$ti+'*')) -or ($t4 -and $_.Name -like ('*'+$t4+'*')) -or (-not $ti)) } | select -First 1; if($f){ break } }
  if($f){ $e.nas=@{found=$true;path=$f.FullName;bytes=$f.Length;seenAt=(Iso (Get-Date))} } elseif(-not $e.nas){ $e.nas=@{found=$false} } }

function StartOne($S,$e){
  $shot=$Dir+'\dlg-'+$S.batch+'-s'+(ShowNo $e)+'-ep'+$e.ep+'.png'; $t0=Get-Date
  if($S.dryRun){
    if($S.sim.failLeft -gt 0){ $S.sim.failLeft--; L "DRY ep $($e.ep) : simulated start failure (code 4)"; return 4 }
    $ts=SfTs (Get-Date); New-Item -ItemType Directory ($S.sim.tmp+'\'+(Get-Date -Format 'yyyy_MM_dd_HH_mm_ss')+'_dry'+$e.ep) -Force | Out-Null
    $q='"'; Add-Content $S.sim.log -Encoding utf8 -Value @(($ts+'-08:00 0x0 [Info]: [RFC.commondl] selected subtitle :  QList('+$q+'{languagecode:x_tc}'+$q+')'),($ts+'-08:00 0x0 [Info]: [DC.Base] video info width: 1280 height: 720 realBitrate: 1307871 res: 4'),($ts+'-08:00 0x0 [Info]: [DC.Base] audio info lang: Cantonese codecs: mp4a.40.2'),($ts+'-08:00 0x0 [Info]: [DC.Base] audio info lang: Japanese codecs: mp4a.40.2'))
    if($S.sim.shot -and (Test-Path $S.sim.shot)){ Copy-Item $S.sim.shot $shot -Force }
    L "DRY ep $($e.ep) : simulated download started"; if(Test-Path $shot){ $e.dialogShot=$shot }; return 0 }
  if(-not (Get-Process StreamFab64 -ErrorAction SilentlyContinue)){ L "StreamFab not running: launching"; Start-Process $SFExe; Start-Sleep 60; SkipUpdater $S }
  & "$Root\HKTV-Next.ps1" -ShowUrl $(if($e.url){$e.url}else{$S.showUrl}) -Title $(if($e.title){$e.title}elseif($e.show){''}else{$S.title}) -Ep ([int]$e.ep) -LogPath $Log -ShotPath $shot -OverlayShotPath ($Dir+'\overlay-s'+(ShowNo $e)+'-ep'+$e.ep+'.png') -LoginTest:([bool]$e.loginTest); $code=$LASTEXITCODE
  if(Test-Path $shot){ $e.dialogShot=$shot; $e.shotShared=$null }
  if($code -eq 7){ $os=$Dir+'\overlay-s'+(ShowNo $e)+'-ep'+$e.ep+'.png'; $shared=$null
    if($S.shareOk -and (Test-Path $os)){ $shared=$Share+'\'+$Pre+'overlay-s'+(ShowNo $e)+'-ep'+$e.ep+'.png'; try{ Copy-Item $os $shared -Force }catch{} }
    $e.overlayShot=$shared; Err $S $e.ep 'overlay_blocking' 'ad overlay (e.g. 關閉/開啟 ad) still blocking after retries' ((Get-Content $Log -Tail 8) -join $NL) }
  if($code -eq 9){ $sh2=@(Get-ChildItem $Dir -Filter 'login-failed-*.png' -EA SilentlyContinue | sort LastWriteTime | select -Last 1); if($sh2.Count){ $e.loginShot=$sh2[0].FullName }; Err $S $e.ep 'login_needed' ('login step failed; see runner.log LOGIN TEST FAILED line and screenshot ' + $e.loginShot) ((Get-Content $Log -Tail 8) -join $NL); $e.loginFailed=$true }
  if($code -eq 6){ Start-Sleep 30; $p=Paths $S; if(Get-ChildItem $p.tmp -Directory -ErrorAction SilentlyContinue | ? { $_.CreationTime -gt $t0 }){ L "ep $($e.ep) : temp folder appeared late, treating as started"; $code=0 } }
  return $code }

# ---------- clear leftover failed entries (Angus 12 Dec 2026 11:13 PM PT) ----------
# At the start of every new batch (once, after the VPN and mute steps, before the first episode is queued) the leftover entries in StreamFab's Downloading list are removed.
# HKTV-ClearFailed.ps1 does it through the StreamFab window (OCR reads each row's status; only "Ready to Download" / Fail / Error rows are deleted; active rows are skipped;
# the Pause and Cancel buttons are never pressed; no video file is ever deleted). A failure here is only a WARNING in runner.log; the batch carries on.
# Manual: HKTV-Batch.ps1 -ClearFailedOnly [-DryRun]   (-DryRun = list only). Rollback: restore HKTV-Batch.ps1.bak-20261213-clearfailed (and optionally delete HKTV-ClearFailed.ps1).
# ---------- list clean (Angus 13 Dec 2026 7:02 PM PT) ----------
# ProtectTitles: episode titles ("第N集 - <show>") of the batch in status.json that are still in progress or not yet saved (done but not on the NAS and not recorded as saved locally).
# HKTV-ClearFailed.ps1 never removes a Downloading-list entry with such a title. Entries of earlier batches are not protected.
function ProtectTitles($S){
  $out=@(); if(-not $S -or (Terminal $S)){ return $out }
  $list=$(if($S.shows){@($S.shows)}else{@(@{title=$S.title;episodes=$S.episodes})})
  foreach($sh in $list){ $ti=$(if($sh.title){$sh.title}else{$S.title}); if(-not $ti){ continue }
    foreach($e in @($sh.episodes)){ $saved=($e.nas -and ($e.nas.found -or $e.nas.pendingFiling)); if($e.result -ne 'done' -or -not $saved){ $out+=('第'+$e.ep+'集 - '+$ti) } } }
  return $out }
function WriteProtect($S,[string]$Path){ $t=@(ProtectTitles $S); [IO.File]::WriteAllLines($Path,[string[]]$t,[Text.UTF8Encoding]::new($true)); return $t }
function ClearDownloadedHistory([switch]$Dry){   # Downloaded tab (finished-download history): list only when -Dry; otherwise remove entries through StreamFab's own dialog if it is verified not to delete files
  try{ $a=@('-ClearDownloaded'); if($Dry){ $a+='-DryRun' }; $o=@(& pwsh -NoProfile -File "$Root\HKTV-DownloadedList.ps1" -LogPath $Log @a) | ? { "$_".Trim().StartsWith('{') } | select -Last 1
    if($o){ L ("downloaded-history$(if($Dry){' (dry run)'}): " + $o) } else { L "WARNING: downloaded-history cleanup gave no result" } }catch{ L "WARNING: downloaded-history cleanup error: $($_.Exception.Message)" } }
function ClearFailedEntries($S){
  if($S.dryRun){ L "DRY: would clear leftover failed entries from StreamFab's Downloads list"; return }
  try{
    if(-not (Get-Process StreamFab64 -ErrorAction SilentlyContinue)){ L "StreamFab not running: launching (clear failed entries)"; Start-Process $SFExe; Start-Sleep 60; SkipUpdater $S }
    $pf="$Dir\protect-titles.txt"; try{ WriteProtect $S $pf | Out-Null }catch{ L "protect list write failed: $($_.Exception.Message)" }
    $o=@(& pwsh -NoProfile -File "$Root\HKTV-ClearFailed.ps1" -LogPath $Log -ProtectTitlesFile $pf) | ? { "$_".Trim().StartsWith('{') } | select -Last 1
    if(-not $o){ L "WARNING: clear failed entries gave no result; batch continues"; $S.failedCleanup=@{ok=$false;msg='no result';at=(Iso (Get-Date))}; return }
    ClearDownloadedHistory
    $j=$o | ConvertFrom-Json
    $S.failedCleanup=@{ok=[bool]$j.ok;before=$j.before;cleared=$j.cleared;after=$j.after;skipped=@($j.skipped);msg=[string]$j.msg;at=(Iso (Get-Date))}
    if($j.ok){ L "cleared leftover Downloads entries: before=$($j.before) cleared=$($j.cleared) after=$($j.after) skipped=[$(@($j.skipped) -join '; ')]" }
    else { L "WARNING: clear failed entries did not finish ($($j.msg)): before=$($j.before) cleared=$($j.cleared) after=$($j.after); batch continues" }
  }catch{ L "WARNING: clear failed entries error: $($_.Exception.Message); batch continues" } }
# ---------- NAS offline handling (Angus 13 Dec 2026 6:41 PM PT) ----------
# If \\HuiNAS cannot be reached when a batch starts (e.g. Angus is travelling), -Start skips the TVSeries duplicate check, logs
# "NAS OFFLINE - duplicate check skipped, saving locally" and starts the batch anyway. StreamFab already saves to the laptop first
# (Output\DRM MPD; HKTV-Move.ps1 moves files to the NAS only when it is reachable). Every show of such a batch is recorded in the
# pending-filing manifest HKTV-Batch\pending-filing.json (title, myTV SUPER id, main_cat, prod_year, local path, episodes, local files).
# If the NAS is offline when the wrap-up runs, the files stay on the laptop, are recorded in the manifest, nothing fails or is deleted.
# -FilePending (scheduled task "HKTV file pending", as angus: at logon, on network connect and every 30 min; silent no-op when the
# manifest has no pending entry, the NAS is unreachable, a batch is active or StreamFab is running) processes the manifest when the NAS is back:
#   1. dramas: the TVSeries duplicate check. A title already on TVSeries -> status held-duplicate: nothing is merged or overwritten, files stay on the laptop, warning to the initiator.
#   2. copy each local file to \\HuiNAS\Movies\HKTV\DRM MPD\<show title>\ (temp name, size verified, then renamed); the local copy is deleted ONLY after the size is verified; an existing target is never overwritten (warning).
#   3. dramas AND shows: rename to 01.mp4 ... (_rename-log.txt) unless DRM MPD\<show title> already had files before the batch (then existing names kept; Angus 16 Dec 2026 11:01 PM PT); dramas are then filed into TVSeries\<prod_year>\<title> (Move-DramaFolder: copy, verify, then remove the source; never overwrites). Shows stay in DRM MPD\<show title>.
# Manual: -PendingList | -FilePending [-DryRun] [-PendingId <id> [-Force]]   (-Force = skip the duplicate check for that one entry, only when Angus says go ahead)
# Test only: -ScratchRoot <folder> replaces \\HuiNAS paths (DRM MPD, TVSeries, Share, manifest) with <folder>\...; never touches real files or the real batch.
# Rollback: copy HKTV-Batch.ps1.bak-20261213-nasoffline over HKTV-Batch.ps1 and disable the task "HKTV file pending".
$PendTask='HKTV file pending'
$PendSkipExt=@('.part','.tmp','.temp','.download','.crdownload','.hktv-tmp')
$script:NasUpAt=$null; $script:NasUpVal=$false
function NasUp([switch]$Fresh){   # $true when the NAS share is reachable (TCP 445 within 4 s, then Test-Path); cached 60 s per process
  if($ScratchRoot){ return [bool](Test-Path -LiteralPath $ScratchRoot -PathType Container) }
  if(-not $Fresh -and $script:NasUpAt -and ((Get-Date)-$script:NasUpAt).TotalSeconds -lt 60){ return $script:NasUpVal }
  $probe=$(if($TvRootOverride){$TvRootOverride}else{'\\HuiNAS\Movies\HKTV'}); $ok=$true
  if($probe -match '^\\\\([^\\]+)\\'){ $h=$matches[1]; $ok=$false; $tc=$null
    try{ $tc=[Net.Sockets.TcpClient]::new(); $ar=$tc.BeginConnect($h,445,$null,$null); if($ar.AsyncWaitHandle.WaitOne(4000,$false)){ $tc.EndConnect($ar); $ok=$tc.Connected } }catch{ $ok=$false }
    finally{ if($tc){ try{ $tc.Close() }catch{} } } }
  if($ok){ $ok=[bool](Test-Path -LiteralPath $probe -PathType Container -ErrorAction SilentlyContinue) }
  $script:NasUpAt=Get-Date; $script:NasUpVal=$ok; return $ok }
function Pend-Lock{ $m=[System.Threading.Mutex]::new($false,'Global\HKTVPendingManifest'); $got=$false
  try{ $got=$m.WaitOne(30000) }catch [System.Threading.AbandonedMutexException]{ $got=$true }
  if(-not $got){ $m.Dispose(); throw 'pending manifest is locked' }; return $m }
function Pend-Unlock($m){ try{ $m.ReleaseMutex() }catch{}; $m.Dispose() }
function Pend-Read{ $r=@{version=1;entries=@()}
  if(Test-Path -LiteralPath $PendF){ try{ $j=Get-Content -LiteralPath $PendF -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable -DateKind String; if($j -and $j.entries){ $r=$j; $r.entries=@($j.entries) } }catch{ throw "pending manifest unreadable: $($_.Exception.Message)" } }
  return $r }
function Pend-Write($M){ $M.updatedAt=Iso (Get-Date); $j=$M | ConvertTo-Json -Depth 10; $d=Split-Path $PendF -Parent
  if(-not (Test-Path -LiteralPath $d)){ New-Item -ItemType Directory -Path $d -Force | Out-Null }
  [IO.File]::WriteAllText("$PendF.tmp",$j,[Text.UTF8Encoding]::new($false)); Move-Item -LiteralPath "$PendF.tmp" -Destination $PendF -Force }
function Pend-Set([string]$Id,[hashtable]$F){ $lk=Pend-Lock
  try{ $M=Pend-Read; foreach($e in $M.entries){ if($e.id -eq $Id){ foreach($k in $F.Keys){ $e[$k]=$F[$k] }; if($F.ContainsKey('status')){ $e.statusAt=Iso (Get-Date) } } }; Pend-Write $M }finally{ Pend-Unlock $lk } }
function Pend-Upsert([hashtable]$New){ $lk=Pend-Lock
  try{ $M=Pend-Read; $found=$false; $list=@()
    foreach($e in $M.entries){ if($e.id -eq $New.id){ foreach($k in $New.Keys){ if($k -eq 'localFiles' -and @($New[$k]).Count -eq 0 -and @($e[$k]).Count){ continue }; $e[$k]=$New[$k] }; if($New.ContainsKey('status')){ $e.statusAt=Iso (Get-Date) }; $found=$true }; $list+=,$e }
    if(-not $found){ $list+=,$New }
    $M.entries=$list; Pend-Write $M }finally{ Pend-Unlock $lk } }
function Pend-Entry($S,$sh,$meta,[string]$reason){
  $eps=@(@($sh.episodes) | % { [int]$_.ep })
  $ti=$(if($sh.title){$sh.title}else{@(@($sh.episodes) | ? { $_.title } | select -First 1).title})
  return @{ id="$($S.batch)-s$($sh.index)"; batch=[string]$S.batch; initiator=$(if($S.initiator){[string]$S.initiator}else{'IT Lead'}); show=[int]$sh.index; title=[string]$ti; url=[string]$sh.url
    programmeId=[string]$meta.progId; mainCat=[string]$meta.category; kind=$(if($meta.kind){[string]$meta.kind}else{'unknown'}); prodYear=$(if($meta.year){[string]$meta.year}else{$null})
    episodes=$eps; localPath=$RealOut; localFiles=@(); createdAt=(Iso (Get-Date)); reason=$reason; status='downloading'; statusAt=(Iso (Get-Date)); message='saved locally while the NAS is offline' } }
function Pend-AddShows($S,$metas){ foreach($sh in @($S.shows)){ $m=@($metas | ? { $_.index -eq $sh.index }) | select -First 1; Pend-Upsert (Pend-Entry $S $sh $m 'nas-offline-at-start') } }
function Pend-LocalFiles([string]$LocalPath,[string]$Title,[datetime]$Since){   # local files of one show: name contains the title, written since $Since
  $res=@(); if(-not $Title -or -not (Test-Path -LiteralPath $LocalPath -PathType Container)){ return $res }
  $base=[IO.Path]::GetFullPath($LocalPath).TrimEnd('\'); $t2=ShowFolderName $Title
  foreach($f in @(Get-ChildItem -LiteralPath $base -Recurse -File -Force -ErrorAction SilentlyContinue)){
    if($PendSkipExt -contains $f.Extension.ToLower()){ continue }
    if($f.LastWriteTime -lt $Since){ continue }
    if($f.Name.IndexOf($Title,[StringComparison]::OrdinalIgnoreCase) -lt 0 -and (-not $t2 -or $f.Name.IndexOf($t2,[StringComparison]::OrdinalIgnoreCase) -lt 0)){ continue }
    $res+=@{rel=$f.FullName.Substring($base.Length).TrimStart('\');bytes=[int64]$f.Length} }
  return $res }
function Pend-FinishBatch($S){   # wrap-up of a local-only batch: record what is on the laptop, set every show pending
  if($S.dryRun){ L "DRY: would record the batch in the pending-filing manifest"; return }
  foreach($sh in @($S.shows)){
    $id="$($S.batch)-s$($sh.index)"
    $ti=$(if($sh.title){$sh.title}else{@(@($sh.episodes) | ? { $_.title } | select -First 1).title})
    $starts=@(@($sh.episodes) | ? { $_.startedAt } | % { PD $_.startedAt } | sort)
    $since=$(if($starts.Count){ $starts[0].AddMinutes(-5) }else{ (PD $S.createdAt).AddMinutes(-5) })
    $files=@(Pend-LocalFiles $RealOut ([string]$ti) $since)
    $ex=$null; try{ $ex=@((Pend-Read).entries | ? { $_.id -eq $id }) | select -First 1 }catch{}
    $upd=@{id=$id;status='pending';localFiles=$files;message=("saved locally ($(@($files).Count) file(s)); filing runs when the laptop is home (task '$PendTask')");finishedAt=(Iso (Get-Date))}
    if($ex){ Pend-Upsert $upd } else { $mt=Get-ProgrammeMeta ([string]$sh.url); $en=Pend-Entry $S $sh $mt 'nas-offline-at-wrapup'; foreach($k in $upd.Keys){ $en[$k]=$upd[$k] }; Pend-Upsert $en }
    L "pending filing recorded: show $($sh.index) $ti : $(@($files).Count) local file(s) ($id)"
    foreach($e in @($sh.episodes | ? { $_.result -eq 'done' -and -not ($_.nas -and $_.nas.found) })){ $e.nas=@{found=$false;pendingFiling=$true} }
    $sh.filing=@{result='saved locally, filing pending (NAS offline)';detail=$upd.message} } }
function PL($m){ $line=("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m); try{ Add-Content -LiteralPath $PendLog -Value $line -Encoding utf8 }catch{}; Write-Host $line }
function Pend-Mirror{   # copy the manifest (and, once per local-only batch, its final status.json) to the share the Mac mini watcher reads
  try{ if(-not (NasUp)){ return }; if(-not (Test-Path -LiteralPath $Share)){ return }
    if(Test-Path -LiteralPath $PendF){ [IO.File]::WriteAllBytes($Share+'\'+$Pre+'pending.json',[IO.File]::ReadAllBytes($PendF)) }
  }catch{ PL "mirror failed: $($_.Exception.Message)" } }
function File-PendingEntry($e){
  $id=[string]$e.id; $ti=[string]$e.title; $sf=ShowFolderName $ti
  PL "== $id : $ti (kind $($e.kind), year $($e.prodYear), $(@($e.localFiles).Count) recorded file(s), status $($e.status))"
  if($ScratchRoot -and -not ([string]$e.localPath).StartsWith($ScratchRoot,[StringComparison]::OrdinalIgnoreCase)){ PL "test mode: local path $($e.localPath) is outside $ScratchRoot, skipped"; return }
  if(-not $sf){ if(-not $DryRun){ Pend-Set $id @{status='warning';message='no show title in the manifest; nothing filed'} }; PL 'no show title: warning'; return }
  $dst=Join-Path $RealNas $sf
  # files not recorded yet (batch stopped before its wrap-up): look them up by title
  if($e.status -eq 'downloading' -or -not @($e.localFiles).Count){ $lf=@(Pend-LocalFiles ([string]$e.localPath) $ti ((PD $e.createdAt).AddMinutes(-5))); if($lf.Count){ $e.localFiles=$lf; if(-not $DryRun){ Pend-Set $id @{localFiles=$lf} }; PL "found $($lf.Count) local file(s) by title" } }
  if(-not @($e.localFiles).Count -and -not (Test-Path -LiteralPath $dst -PathType Container)){ if(-not $DryRun){ Pend-Set $id @{status='warning';message="no files found on the laptop or in $dst"} }; PL 'nothing found: warning'; return }
  # category / year
  if($e.kind -notin 'drama','show' -or ($e.kind -eq 'drama' -and -not $e.prodYear)){
    $mt=Get-ProgrammeMeta ([string]$e.url)
    if(-not $mt.ok){ PL "category check failed ($($mt.why)); will retry on the next run"; return }
    $e.kind=[string]$mt.kind; $e.mainCat=[string]$mt.category; $e.prodYear=$(if($mt.year){[string]$mt.year}else{$null})
    if(-not $DryRun){ Pend-Set $id @{kind=$e.kind;mainCat=$e.mainCat;prodYear=$e.prodYear} } }
  if($e.kind -notin 'drama','show'){ if(-not $DryRun){ Pend-Set $id @{status='warning';message="category unclear [$($e.mainCat)]; files left on the laptop"} }; PL 'category unclear: warning'; return }
  if($e.kind -eq 'drama' -and -not $e.prodYear){ if(-not $DryRun){ Pend-Set $id @{status='warning';message='drama but the year is unclear; files left on the laptop'} }; PL 'year unclear: warning'; return }
  # 1. TVSeries duplicate check (dramas)
  if($e.kind -eq 'drama' -and -not $Force){
    $dup=Test-DramaOnTvSeries @(,@([string]$e.url,((@($e.episodes)) -join ','),$ti))
    foreach($ln in $dup.lines){ PL $ln }
    if($dup.offline){ PL 'NAS went offline during the check; retry on the next run'; return }
    if($dup.code -eq 3){ if(-not $DryRun){ $msg=("ALREADY IN TVSERIES, not filed (nothing merged or overwritten). "+((@($dup.lines) | select -Skip 1) -join ' | ')+" Files stay on the laptop in "+$e.localPath+". To file anyway when Angus says go ahead: HKTV-Batch.ps1 -FilePending -PendingId "+$id+" -Force"); Pend-Set $id @{status='held-duplicate';message=$msg} }; PL 'held: already on TVSeries'; return }
    if($dup.block){ PL 'duplicate check could not run; retry on the next run'; return } }
  # 2. copy to DRM MPD\<show>, verify, then (only then) remove the local copy
  if($DryRun){ foreach($f in @($e.localFiles)){ PL "DRY: would copy $($e.localPath)\$($f.rel) -> $dst\$($f.rel), verify size, then remove the local copy" }; PL "DRY: then $(if($e.kind -eq 'drama'){'rename 01.mp4 ... and file into TVSeries\'+$e.prodYear+'\'}else{'rename 01.mp4 ... and stay in DRM MPD\'}) + ' (no rename if that folder already had files before the batch)'})$sf"; return }
  $bad=@(); $retry=$false
  if($null -eq $e.destHadFiles){ $e.destHadFiles=[bool](@(Get-ChildItem -LiteralPath $dst -File -Force -EA SilentlyContinue | ? { $_.Name -ne '_rename-log.txt' }).Count); if(-not $DryRun){ Pend-Set $id @{destHadFiles=[bool]$e.destHadFiles} } }   # numnames 16 Dec 2026: did DRM MPD\<show> already have files before this batch's files were copied?
  if(-not (Test-Path -LiteralPath $dst -PathType Container)){ New-Item -ItemType Directory -Path $dst -Force | Out-Null }
  foreach($f in @($e.localFiles)){
    $src=Join-Path $e.localPath $f.rel; $tg=Join-Path $dst $f.rel
    try{
      if(Test-Path -LiteralPath $src -PathType Leaf){
        $len=[int64](Get-Item -LiteralPath $src).Length; $verified=$false
        if(Test-Path -LiteralPath $tg){ if([int64](Get-Item -LiteralPath $tg).Length -eq $len){ PL "already on the NAS with the same size: $($f.rel)"; $verified=$true } else { $bad+="target exists with a different size, NOT overwritten: $tg" } }
        else {
          $td=Split-Path $tg -Parent; if(-not (Test-Path -LiteralPath $td)){ New-Item -ItemType Directory -Path $td -Force | Out-Null }
          $tmp=$tg+'.hktv-tmp'
          Copy-Item -LiteralPath $src -Destination $tmp -Force -ErrorAction Stop
          if([int64](Get-Item -LiteralPath $tmp).Length -ne $len){ throw "size mismatch after copy: $($f.rel)" }
          Rename-Item -LiteralPath $tmp -NewName (Split-Path $tg -Leaf) -ErrorAction Stop
          if(-not (Test-Path -LiteralPath $tg) -or [int64](Get-Item -LiteralPath $tg).Length -ne $len){ throw "target missing or wrong size after rename: $($f.rel)" }
          PL "copied and size-verified ($len bytes): $($f.rel)"; $verified=$true }
        if($verified){ Remove-Item -LiteralPath $src -Force -ErrorAction Stop; PL "removed local copy (verified copy on the NAS): $($f.rel)" }
      } else {
        if((Test-Path -LiteralPath $tg) -and [int64](Get-Item -LiteralPath $tg).Length -eq [int64]$f.bytes){ PL "already on the NAS (no local copy left): $($f.rel)" }
        else { $bad+="missing: not on the laptop and not on the NAS with the recorded size: $($f.rel)" } }
    }catch{ $retry=$true; PL "ERROR $($f.rel): $($_.Exception.Message)" } }
  if($bad.Count){ Pend-Set $id @{status='warning';message=("NOT filed: "+(($bad | select -First 5) -join '; '))}; PL ("warning: "+($bad -join '; ')); return }
  if($retry){ PL 'some files could not be copied; will retry on the next run'; return }
  # 3. rename to 01.mp4 ... for dramas AND shows (Angus 16 Dec 2026 11:01 PM PT; supersedes the 12 Dec 4:32 PM drama-only rename), unless DRM MPD\<show> already had files before the batch; then dramas are filed into TVSeries
  $mx=0; foreach($n in @($e.episodes)){ $mx=[math]::Max($mx,[int]$n) }
  if($e.destHadFiles){ PL "rename skipped: $dst already had files before this batch; existing names kept (match the folder's existing naming by hand if needed)" }
  $M=Update-ShowMapFromSpecialShows @($sf) $false { param($m) PL $m }
  $sp=Get-MappedDest $sf $M
  if($sp){
    PL "specialshows: filing $sf -> $sp"
    Move-ShowToSpecialShows $dst $sp $false { param($m) PL $m }
    Pend-Set $id @{status='filed';message="mapped show filed into $sp"}
    PL "filed: mapped show is in $sp"
    return
  }
  else { Rename-ShowFolder $dst $false $mx { param($m) PL $m } | Out-Null }
  if($e.kind -eq 'show'){ Pend-Set $id @{status='filed';message="non-drama: files are in $dst"}; PL "filed: non-drama stays in $dst"; return }
  $mv=Move-DramaFolder $dst ([string]$e.prodYear) $false
  switch($mv.status){
    'moved'  { Pend-Set $id @{status='filed';message=[string]$mv.msg}; PL ("filed: "+$mv.msg) }
    'exists' { Pend-Set $id @{status='warning';message=("NOT moved, "+$mv.msg+". Episodes are renamed and sit in "+$dst)}; PL ("warning: "+$mv.msg) }
    default  { Pend-Set $id @{status='warning';message=("NOT moved ("+$mv.status+"): "+$mv.msg+". Episodes sit in "+$dst)}; PL ("warning: "+$mv.msg) } } }
function Invoke-FilePending{
  $M=Pend-Read
  if(-not @($M.entries).Count){ return 0 }                                    # empty manifest: nothing to do
  $work=@($M.entries | ? { $_.status -in 'pending','downloading' })
  if($PendingId){ $work=@($M.entries | ? { $_.id -eq $PendingId -and $_.status -in 'pending','downloading','held-duplicate','warning' }) }
  if(-not (NasUp -Fresh)){ return 0 }                                         # NAS unreachable: nothing to do
  $mx=[System.Threading.Mutex]::new($false,'Global\HKTVFilePending'); $got=$false
  try{ $got=$mx.WaitOne(0) }catch [System.Threading.AbandonedMutexException]{ $got=$true }
  if(-not $got){ $mx.Dispose(); return 0 }
  try{
    if(-not $ScratchRoot){ $S0=Load; if($S0 -and -not (Terminal $S0)){ return 0 }; if(Get-Process StreamFab64 -ErrorAction SilentlyContinue){ return 0 } }   # a batch is active / StreamFab is running
    if(-not $ScratchRoot){   # once per local-only batch: let the Mac watcher see its final status.json
      $S0=Load; if($S0 -and (Terminal $S0) -and $S0.localOnly -and -not $S0.dryRun -and -not (@($M.mirroredBatches) -contains $S0.batch) -and (Test-Path -LiteralPath $Share)){
        try{ [IO.File]::WriteAllBytes($Share+'\'+$Pre+'status.json',[IO.File]::ReadAllBytes($StatF)); $lk=Pend-Lock; try{ $M2=Pend-Read; $M2.mirroredBatches=@(@($M2.mirroredBatches)+@([string]$S0.batch)); Pend-Write $M2 }finally{ Pend-Unlock $lk }; PL "mirrored final status of batch $($S0.batch) to the share" }catch{ PL "status mirror failed: $($_.Exception.Message)" } } }
    if($work.Count){ PL "=== file pending: $($work.Count) entr$(if($work.Count -eq 1){'y'}else{'ies'})$(if($DryRun){' (DRY RUN)'})$(if($ScratchRoot){' (TEST, scratch root '+$ScratchRoot+')'})"
      foreach($w in $work){ try{ File-PendingEntry $w }catch{ PL "ERROR entry $($w.id): $($_.Exception.Message)" } } }
    if(-not $DryRun){ $lk=Pend-Lock; try{ $M3=Pend-Read; $M3.entries=@($M3.entries | ? { -not ($_.status -eq 'filed' -and $_.statusAt -and (PD $_.statusAt) -lt (Get-Date).AddDays(-3)) }); Pend-Write $M3 }finally{ Pend-Unlock $lk } }   # drop filed records after 3 days
    Pend-Mirror
  } finally { $mx.ReleaseMutex(); $mx.Dispose() }
  return 0 }
function Tick($S){
  SkipUpdater $S
  foreach($d in @(AllEps $S | ? { $_.result -eq 'done' -and -not $_.nas.found })){ NasCheck $S $d }
  if($S.state -eq 'NEEDS_HELP'){ return }
  if($S.state -in 'FINISHING','WAITING_NAS'){ WrapUpPhase $S; return }
  $cur=$null; if($S.currentEp){ if($S.shows){ $cs=CurShow $S; if($cs){ $m=@($cs.episodes | ? { $_.ep -eq $S.currentEp }); $cur=$m | ? { $_.result -in 'starting','downloading' } | select -Last 1; if(-not $cur){ $cur=$m | select -Last 1 } } } else { $m=@($S.episodes | ? { $_.ep -eq $S.currentEp }); $cur=$m | ? { $_.result -in 'starting','downloading' } | select -Last 1; if(-not $cur){ $cur=$m | select -Last 1 } } }
  if($cur -and $cur.result -eq 'downloading'){
    if(-not (SFRunning $S)){ Err $S $cur.ep 'streamfab_crashed' 'StreamFab is not running during a download' $null; $cur.result='pending' }
    else {
      $fin=SFLines $S (PD $cur.startedAt) | Select-String 'emit sig_downloadFinished: success :(\d)' | select -Last 1
      if($fin){ $ok=$fin.Matches[0].Groups[1].Value -eq '1'
        if($ok){ $cur.result='done'; $cur.finishedAt=Iso (Get-Date); $S.lastFinish=$cur.finishedAt; L "$(ShowLabel $S $cur) : finished"; Settings-AtFinish $S $cur }
        else { Err $S $cur.ep 'download_failed' 'StreamFab reported success :0' $fin.Line; $cur.result='pending' } }
      else { $td=TempDirFor $S $cur
        if($td){ $sz=[int64](Get-ChildItem $td.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum; $cur.tempDir=$td.FullName
          if($sz -gt [int64]$cur.tempBytes){ $cur.tempBytes=$sz; $cur.lastGrowthAt=Iso (Get-Date); if($cur.stuck){ $cur.stuck=$false; L "ep $($cur.ep) : growing again" } } }
        $idle=((Get-Date)-(PD $cur.lastGrowthAt)).TotalMinutes
        if($idle -ge $StuckMin -and -not $cur.stuck){ $cur.stuck=$true; Err $S $cur.ep 'stuck' ("no temp-file growth for {0:N0} min" -f $idle) ((SFLines $S (Get-Date).AddMinutes(-15) 3000 | select -Last 8) -join $NL) }
        return } } }
  if($cur -and $cur.result -eq 'pending' -and [int]$cur.attempts -ge $MaxAttempts){ $cur.result='failed'; $S.state='NEEDS_HELP'; Err $S $cur.ep 'start_failed' "gave up after $MaxAttempts attempts" ((Get-Content $Log -Tail 12) -join $NL); return }
  # redo entries (Angus 10 Dec 2026 6:55 PM PT): an episode marked redo is downloaded again only after every normal episode is done/failed
  if(@(AllEps $S | ? { $_.redo -and $_.result -eq 'pending' -and -not $_.redoReady }).Count -gt 0 -and @(AllEps $S | ? { -not $_.redo -and $_.result -in 'pending','starting','downloading' }).Count -eq 0){
    foreach($r in @(AllEps $S | ? { $_.redo -and $_.result -eq 'pending' -and -not $_.redoReady })){ $r.redoReady=$true; L "$(ShowLabel $S $r) : redo released (all normal episodes finished)" } }
  $next=@(AllEps $S | ? { $_.result -eq 'pending' -and (-not $_.redo -or $_.redoReady) }) | select -First 1
  if(-not $next -and $S.redoQueue){
    $q=@($S.redoQueue | ? { $_.state -eq 'queued' }) | select -First 1
    $busy=@(AllEps $S | ? { $_.result -in 'pending','starting','downloading' }).Count
    if($q -and $busy -eq 0){
      $sh=$(if($S.shows){ $S.shows | ? { $_.index -eq $q.show } | select -First 1 } else { $null })
      $lst=$(if($S.shows){ if($sh){ $sh.episodes } else { @() } } else { $S.episodes })
      $oe=@($lst | ? { $_.ep -eq $q.ep -and -not $_.redo }) | select -First 1
      if($oe){
        $q.previous=[ordered]@{result=$oe.result;attempts=$oe.attempts;startedAt=$oe.startedAt;finishedAt=$oe.finishedAt;settingsOk=$oe.settingsOk;settings=$oe.settings;settingsStart=$oe.settingsStart;nas=$oe.nas}
        $q.previous.supersededNote=("first download superseded by the redo requested by Angus (10 Dec 2026 6:55 PM PT); old file kept as *"+$q.oldSuffix+"*")
        if($S.shows){ $sh.episodes=@($sh.episodes | ? { -not [object]::ReferenceEquals($_,$oe) }) } else { $S.episodes=@($S.episodes | ? { -not [object]::ReferenceEquals($_,$oe) }) }
        $new=[ordered]@{show=$oe.show;ep=$oe.ep;url=$oe.url;title=$oe.title;result='pending';attempts=0;startedAt=$null;finishedAt=$null;settingsOk=$null;dialogShot=$null;nas=$null;redo=$true;redoReady=$true;redoNote=$q.note;loginTest=[bool]$q.loginTest}
        if($S.shows){ $sh.episodes=@($sh.episodes)+@($new) } else { $S.episodes=@($S.episodes)+@($new) }
        $q.state='started'; $q.startedAt=Iso (Get-Date)
        L "$(ShowLabel $S $oe) : all normal episodes finished; old ep entry moved to redoQueue.previous, redo entry added at the end"
        SyncView $S; $next=$new } } }
  if(-not $next){ $S.state='FINISHING'; $S.currentEp=$null; L "all episodes of all shows downloaded"; WrapUpPhase $S; return }
  if($S.shows -and $next.show -ne $S.currentShow){ L "=== next: show $($next.show)/$(@($S.shows).Count) $($next.title) $($next.url)"; $S.currentShow=$next.show; SyncView $S }
  if(-not $S.vpnStartDone){ $S.vpnStartDone=$true; L "VPN check at start"
    $null=Vpn $S; $S.vpnUpAtStart=[bool]$S.vpn.adapterUp; $vs0=VpnTaskConnectedAt; $S.vpnStateAtStart=$(if($vs0){$vs0.ToString('s')}else{$null}); L "VPN at start: adapter up=$($S.vpnUpAtStart), last 'HKTV VPN Connect' connect at $($S.vpnStateAtStart)"   # 27 Dec 2026: baseline for ClaimVpnOwnership
    if(-not $S.vpn.ok){
      if($S.dryRun){ L "DRY: start: not HK (country=$($S.vpn.country)); would run 'HKTV VPN Connect' once (dry run never starts VPN tasks)" }
      else { $S.lastVpnTry=Iso (Get-Date); $c=VpnTask $S 'Connect'; $S.vpnConnect=$c; if($c.ok){ $S.vpnStartedByBatch=$true; L "batch started FlyVPN (vpnStartedByBatch=true)" } else { Err $S $null 'vpn_connect_failed' $c.msg $null } } }
    elseif($S.vpn.adapterUp){ L "start: FlyVPN already connected (not started by this batch)" } }
  if(-not (Vpn $S)){
    if($S.dryRun){ L "DRY: not HK (adapter up=$($S.vpn.adapterUp), country=$($S.vpn.country)); would try 'HKTV VPN Connect' (dry run never starts VPN tasks)" }
    elseif(-not $S.lastVpnTry -or ((Get-Date)-(PD $S.lastVpnTry)).TotalMinutes -ge 15){ $S.lastVpnTry=Iso (Get-Date); $c=VpnTask $S 'Connect'; $S.vpnConnect=$c
      if($c.ok){ $S.vpnStartedByBatch=$true; L "batch started FlyVPN (vpnStartedByBatch=true)" }
      if(-not $c.ok){ Err $S $null 'vpn_connect_failed' $c.msg $null } } }
  elseif(-not $S.vpn.adapterUp){ if($S.hkNoVpnLogged -ne $true){ L "public IP is HK with no VPN adapter: no VPN needed"; $S.hkNoVpnLogged=$true } }
  ClaimVpnOwnership $S 'tick'
  if(-not (Vpn $S)){ if($S.state -ne 'WAITING_VPN'){ Err $S $next.ep 'vpn_off' ("FlyVPN not connected to Hong Kong (adapter up=$($S.vpn.adapterUp), country=$($S.vpn.country))") $null }; $S.state='WAITING_VPN'; return }
  if(-not $S.mutedOnce){ MuteNow $S; $S.mutedOnce=$true } elseif(-not $S.dryRun -and -not [HKVol]::GetMute()){ MuteNow $S }
  if(-not $S.failedCleared){ $S.failedCleared=$true; ClearFailedEntries $S }   # Angus 12 Dec 2026 11:13 PM PT: leftover failed entries removed once per batch, before the first episode is queued
  while([int]$next.attempts -lt $MaxAttempts){
    $next.attempts=[int]$next.attempts+1; $S.currentEp=$next.ep; $S.state='STARTING_EP'; $next.result='starting'; $next.startedAt=Iso (Get-Date); Save $S
    L "$(ShowLabel $S $next) : start attempt $($next.attempts)"
    $code=StartOne $S $next
    if($code -eq 0){ $next.result='downloading'; $next.lastGrowthAt=Iso (Get-Date); $next.tempBytes=0; $next.stuck=$false; $S.state='DOWNLOADING'; Start-Sleep 5; Settings-AtStart $S $next; return }
    if($code -eq 9){ $next.result='failed'; $next.lastCode=9; $S.state='NEEDS_HELP'; L ('ep ' + $next.ep + ' : login failed, stopping without retry'); break }
    $next.result='pending'; $next.lastCode=$code; L "$(ShowLabel $S $next) : start failed code $code"; Start-Sleep 5 }
  $next.result='failed'; $S.state='NEEDS_HELP'; Err $S $next.ep 'start_failed' "start failed $MaxAttempts times (last code $($next.lastCode))" ((Get-Content $Log -Tail 12) -join $NL) }

# ---------- rename episodes to 01, 02, ... (Angus 12 Dec 2026 10:13 AM PT; generalized to any drama's filename 10:21 AM PT) ----------
# SUPERSEDED 16 Dec 2026 11:01 PM PT (Angus to IT Worker: "Please change name to 01,02,03,… in general"): the 12 Dec 2026 4:32 PM PT drama-only rename. Now dramas AND non-drama shows are renamed 01.mp4, 02.mp4 ... (DRM MPD\<show> for shows). -RenameFolder stays a manual override.
# 16 Dec 2026 11:01 PM PT: if DRM MPD\<show> already had other files before the batch started ($S.destBefore snapshot taken at -Start), the rename is skipped and the existing names are kept, so the folder's existing naming can be matched by hand/bot. Files with no parsable episode number keep their name (WARNING logged). Never overwrites.
# After a batch is done and every finished episode is verified on the NAS, episode files in each show subfolder
# \\HuiNAS\Movies\HKTV\DRM MPD\<show title>\ become NN.<ext> (NNN if any episode number is > 99).
# Episode number, tried in order: 第N集/話/回 (N digits or Chinese numerals), SxxEyy (yy), EP N / Ep.N / E N,
# "N集", then as a last resort exactly one standalone number. Numbers that are a resolution, year, codec, audio
# layout, bit depth, season number or CRC are ignored. A file with several candidate numbers, no number, or an
# episode number shared with another file is skipped and the reason logged; nothing is guessed.
# Sidecar files with the same base name (e.g. .srt/.ass) get the same new base and keep their extension/language suffix.
# Files already named NN/NNN are left alone. Never overwrites; never touches the DRM MPD root or "-old-" copies.
# Old -> new names are appended to _rename-log.txt in the show folder.
$RenameVideoExt=@('.mp4','.mkv','.ts','.m4v','.mov','.avi','.wmv','.rmvb','.rm','.flv','.webm')
function Convert-EpNum([string]$t){
  if($t -match '^\d+$'){ return [int]$t }
  $d=@{'零'=0;'〇'=0;'一'=1;'二'=2;'兩'=2;'两'=2;'三'=3;'四'=4;'五'=5;'六'=6;'七'=7;'八'=8;'九'=9}
  $u=@{'十'=10;'百'=100;'千'=1000}
  if($t -notmatch '[十百千]'){ $s=''; foreach($c in $t.ToCharArray()){ if(-not $d.ContainsKey([string]$c)){ return $null }; $s+=[string]$d[[string]$c] }; if($s){ return [int]$s } else { return $null } }
  $total=0; $cur=0
  foreach($c in $t.ToCharArray()){ $k=[string]$c
    if($d.ContainsKey($k)){ $cur=$d[$k] } elseif($u.ContainsKey($k)){ if($cur -eq 0){ $cur=1 }; $total+=$cur*$u[$k]; $cur=0 } else { return $null } }
  return $total+$cur }
function Get-EpNumber([string]$Base){
  $cn='[0-9０-９零〇一二兩两三四五六七八九十百千]+'
  $norm={ param($x) $y=$x; for($i=0;$i -lt 10;$i++){ $y=$y.Replace([string][char](0xFF10+$i),[string]$i) }; Convert-EpNum $y }
  $pats=@(
    @{n='第N集/話/回'; rx=('第\s*(' + $cn + ')\s*[集话話回]')},
    @{n='SxxEyy'; rx='(?i)(?<![A-Za-z0-9])S\d{1,2}[\s._-]*E(\d{1,4})(?!\d)'},
    @{n='EP n'; rx='(?i)(?<![A-Za-z0-9])(?:EP|E)[\s._-]*(\d{1,4})(?!\d)'},
    @{n='n集'; rx=('(' + $cn + ')\s*[集話话]')}
  )
  foreach($p in $pats){
    $ms=[regex]::Matches($Base,$p.rx)
    if($ms.Count){
      $vals=@($ms | % { & $norm $_.Groups[1].Value } | ? { $null -ne $_ } | select -Unique)
      if($vals.Count -eq 1){ return @{ep=[int]$vals[0];how=$p.n} }
      if($vals.Count -gt 1){ return @{ep=$null;why=("several episode numbers (" + (($vals | sort) -join ', ') + ") in pattern " + $p.n)} }
    } }
  # last resort: exactly one standalone number, ignoring resolution/year/codec/audio/bit depth/season/CRC
  $s=$Base
  $ign=@(
    '(?i)(?<![0-9])\d{3,4}\s*[pi](?![A-Za-z0-9])',      # 1080p 720i
    '(?i)\d{3,4}\s*[x×]\s*\d{3,4}',                     # 1920x1080
    '(?i)(?<![A-Za-z0-9])[xh][\s.]?26[45](?![0-9])',   # x264 h.265
    '(?i)(?<![A-Za-z0-9])\d{1,2}\.\d(?![0-9])',         # 5.1 2.0
    '(?i)(?<![0-9])\d{1,2}\s*bits?(?![A-Za-z])',        # 10bit
    '(?<![0-9])(?:19|20)\d{2}(?![0-9])',                # years
    '(?i)(?<![A-Za-z0-9])S\d{1,2}(?![0-9])',            # season S3
    '\[[0-9A-Fa-f]{8}\]',                               # CRC
    '(?i)(?<![A-Za-z0-9])(?:AAC|AC3|DDP|EAC3|DTS|AVC|HEVC)\s*\d(?:\.\d)?'
  )
  foreach($x in $ign){ $s=[regex]::Replace($s,$x,' ') }
  $nums=@([regex]::Matches($s,'(?<![A-Za-z0-9])\d{1,4}(?![A-Za-z0-9])') | % { [int]$_.Value } | select -Unique)
  if($nums.Count -eq 1){ return @{ep=[int]$nums[0];how='standalone number'} }
  if($nums.Count -gt 1){ return @{ep=$null;why=("several standalone numbers (" + (($nums | sort) -join ', ') + ")")} }
  return @{ep=$null;why='no episode number found'} }

# ---- myTV SUPER Plex names + SpecialShows map (Angus 25 Dec 2026 6:19 PM and 6:23 PM PT) ----
$SpecialRoot='\\HuiNAS\SpecialTVShows\SpecialShows'
$MapFile=Join-Path $Root 'mytvsuper-specialshows-map.json'
if($ScratchRoot){ $SpecialRoot="$ScratchRoot\SpecialShows"; $MapFile="$ScratchRoot\mytvsuper-specialshows-map.json" }

function Test-PlexName([string]$Name){ return [bool]([IO.Path]::GetFileNameWithoutExtension($Name) -match '^\d{2,3} - ') }
function Test-NumberedName([string]$Name){ return [bool]([IO.Path]::GetFileNameWithoutExtension($Name) -match '^\d{2,3}$') }
function Get-LeadingNumber([string]$Name){
  $b=[IO.Path]::GetFileNameWithoutExtension($Name)
  if($b -match '^(\d{2,3})(?: - .*|$)'){ return [int]$matches[1] }
  return $null
}
function Format-EpWidth([int]$Ep,[int]$Width){ return ('{0:D'+$Width+'}') -f $Ep }

function Get-FreeFileName([string]$Dir,[string]$Name,[hashtable]$Claimed,[string]$SelfName=''){
  $stem=[IO.Path]::GetFileNameWithoutExtension($Name)
  $ext=[IO.Path]::GetExtension($Name)
  $cand=$Name; $i=0
  while($true){
    $sameSelf = $SelfName -and ($cand -eq $SelfName)
    $key=($Dir + '\' + $cand).ToLower()
    $onDisk = (Test-Path -LiteralPath (Join-Path $Dir $cand)) -and -not $sameSelf
    $claimedHit = $Claimed -and ($Claimed.ContainsKey($key) -or $Claimed.ContainsKey($cand.ToLower())) -and -not $sameSelf
    if(-not $onDisk -and -not $claimedHit){ return $cand }
    $i++
    $cand = $stem + '-' + $i + $ext
    if($i -gt 50){ return $cand }
  }
}

function Read-ShowMap {
  $m=@{version=1; excludeShows=@('勁歌金曲'); shows=@{}}
  if(-not (Test-Path -LiteralPath $MapFile)){ return $m }
  try{
    $j=Get-Content -LiteralPath $MapFile -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
    if($j.excludeShows){ $m.excludeShows=@($j.excludeShows) }
    if($j.shows){
      foreach($k in @($j.shows.Keys)){
        $v=$j.shows[$k]
        $isDict = ($v -is [hashtable]) -or ($v -is [System.Collections.IDictionary])
        $dest=$(if($isDict){ [string]$v.dest } else { [string]$v })
        $from=$(if($isDict){ [string]$v.from } else { '' })
        if($dest){ $m.shows[[string]$k]=@{dest=$dest; from=$from} }
      }
    }
  }catch{ L ("specialshows map: could not read $MapFile : " + $_.Exception.Message) }
  return $m
}
function Save-ShowMap($M){
  $shows=[ordered]@{}
  foreach($k in @($M.shows.Keys | sort)){ $shows[$k]=[ordered]@{dest=[string]$M.shows[$k].dest; from=[string]$M.shows[$k].from} }
  $obj=[ordered]@{version=1; updated=(Get-Date -Format 'yyyy-MM-dd HH:mm'); specialShowsRoot='\\HuiNAS\SpecialTVShows\SpecialShows'; excludeShows=@($M.excludeShows); shows=$shows}
  $json=$obj | ConvertTo-Json -Depth 6
  [IO.File]::WriteAllText($MapFile, $json, [Text.UTF8Encoding]::new($false))
}

function Find-SpecialShowFolders([string]$ShowName){
  $hits=@()
  if(-not $ShowName -or -not (Test-Path -LiteralPath $SpecialRoot -PathType Container)){ return $hits }
  foreach($cat in @(Get-ChildItem -LiteralPath $SpecialRoot -Directory -Force -EA SilentlyContinue)){
    if($cat.Name -in '#recycle','TMP'){ continue }
    $p=Join-Path $cat.FullName $ShowName
    if(Test-Path -LiteralPath $p -PathType Container){ $hits += ($cat.Name + '/' + $ShowName) }
  }
  return $hits
}

function Update-ShowMapFromSpecialShows([string[]]$ShowNames,[bool]$Dry,[scriptblock]$LogFn){
  $say={ param($m) if($LogFn){ & $LogFn $m } }
  $M=Read-ShowMap
  $changed=$false
  foreach($name in @($ShowNames | ? { $_ } | select -Unique)){
    if(@($M.excludeShows) -contains $name){ & $say "specialshows map: $name is excluded (left where the current destination logic puts it)"; continue }
    if($M.shows.ContainsKey($name)){
      $dest=Join-Path $SpecialRoot (($M.shows[$name].dest) -replace '/','\')
      if(-not (Test-Path -LiteralPath $dest -PathType Container)){ & $say "specialshows map: $name -> $($M.shows[$name].dest) but that folder is missing; this show falls back to the current destination" }
      continue
    }
    $hits=@(Find-SpecialShowFolders $name)
    if($hits.Count -eq 1){
      $M.shows[$name]=@{dest=$hits[0]; from=('SpecialShows rescan ' + (Get-Date -Format 'yyyy-MM-dd'))}
      $changed=$true
      & $say "specialshows map: added $name -> $($hits[0]) (folder name matches the StreamFab show name)"
    } elseif($hits.Count -gt 1){
      & $say ("specialshows map: $name matches more than one SpecialShows folder (" + ($hits -join ', ') + "); not added, current destination kept")
    }
  }
  if($changed -and -not $Dry){ try{ Save-ShowMap $M; & $say "specialshows map: saved $MapFile" }catch{ & $say ("specialshows map: could not save: " + $_.Exception.Message) } }
  return $M
}

function Get-MappedDest([string]$ShowName,$M){
  if(-not $ShowName -or -not $M){ return $null }
  if(@($M.excludeShows) -contains $ShowName){ return $null }
  if(-not $M.shows.ContainsKey($ShowName)){ return $null }
  $rel=[string]$M.shows[$ShowName].dest
  $dest=Join-Path $SpecialRoot ($rel -replace '/','\')
  if(-not (Test-Path -LiteralPath $dest -PathType Container)){ return $null }
  return $dest
}

function Get-FolderVideos([string]$Dir){
  if(-not (Test-Path -LiteralPath $Dir -PathType Container)){ return @() }
  return @(Get-ChildItem -LiteralPath $Dir -File -Force -EA SilentlyContinue | ? { $RenameVideoExt -contains $_.Extension.ToLower() -and $_.Name -notlike '*-old-*' })
}

function Get-DestStyle([string]$Dir){
  $files=@(Get-FolderVideos $Dir)
  if(-not $files.Count){ return 'plex' }
  $plex=@($files | ? { Test-PlexName $_.Name }).Count
  $num=@($files | ? { Test-NumberedName $_.Name }).Count
  if($plex -gt 0){ return 'plex' }
  if($num -gt 0){ return 'numbered' }
  return 'plex'
}

function Get-MaxEpisodeInFolder([string]$Dir){
  $max=0
  foreach($f in @(Get-FolderVideos $Dir)){
    $n=Get-LeadingNumber $f.Name
    if($null -eq $n){ $r=Get-EpNumber $f.BaseName; if($null -ne $r.ep){ $n=[int]$r.ep } }
    if($null -ne $n){ $max=[math]::Max($max,[int]$n) }
  }
  return $max
}

function Resolve-SpecialDest([string]$ShowDest,[string]$FileName){
  $years=@(Get-ChildItem -LiteralPath $ShowDest -Directory -Force -EA SilentlyContinue | ? { $_.Name -match '^(19|20)\d{2}$' })
  $rootVids=@(Get-FolderVideos $ShowDest)
  if($years.Count -and -not $rootVids.Count){
    $found=@([regex]::Matches($FileName,'(19|20)\d{2}') | % { $_.Value } | select -Unique)
    $match=@($found | ? { Test-Path -LiteralPath (Join-Path $ShowDest $_) -PathType Container })
    if($match.Count -eq 1){ return (Join-Path $ShowDest $match[0]) }
  }
  return $ShowDest
}

function Get-FiledName([string]$OriginalName,[int]$Ep,[string]$Style,[int]$Width){
  $ext=[IO.Path]::GetExtension($OriginalName)
  $nn=Format-EpWidth $Ep $Width
  if($Style -eq 'numbered'){ return ($nn + $ext) }
  if(Test-PlexName $OriginalName){ return $OriginalName }
  if(Test-NumberedName $OriginalName){ return ($nn + ' - ' + $OriginalName) }
  return ($nn + ' - ' + $OriginalName)
}

function Copy-VerifiedThenRemove([string]$Src,[string]$DestFile){
  $len=[int64](Get-Item -LiteralPath $Src).Length
  $tmp=$DestFile + '.hktv-tmp'
  if(Test-Path -LiteralPath $tmp){ Remove-Item -LiteralPath $tmp -Force }
  Copy-Item -LiteralPath $Src -Destination $tmp -Force -ErrorAction Stop
  if([int64](Get-Item -LiteralPath $tmp).Length -ne $len){ Remove-Item -LiteralPath $tmp -Force -EA SilentlyContinue; throw "size mismatch after copy: $Src" }
  if(Test-Path -LiteralPath $DestFile){ Remove-Item -LiteralPath $tmp -Force -EA SilentlyContinue; throw "target appeared, not overwritten: $DestFile" }
  Rename-Item -LiteralPath $tmp -NewName (Split-Path $DestFile -Leaf) -ErrorAction Stop
  if(-not (Test-Path -LiteralPath $DestFile) -or [int64](Get-Item -LiteralPath $DestFile).Length -ne $len){ throw "target missing or wrong size: $DestFile" }
  Remove-Item -LiteralPath $Src -Force -ErrorAction Stop
  return $len
}

function Move-ShowToSpecialShows([string]$SrcFolder,[string]$ShowDest,[bool]$Dry,[scriptblock]$LogFn){
  $say={ param($m) if($LogFn){ & $LogFn $m } }
  if(-not (Test-Path -LiteralPath $SrcFolder -PathType Container)){ & $say "specialshows: source folder not found: $SrcFolder"; return }
  $files=@(Get-ChildItem -LiteralPath $SrcFolder -File -Force -EA SilentlyContinue | ? { $_.Name -ne '_rename-log.txt' -and $_.Name -notlike '*-old-*' -and $_.Name -notlike '*.hktv-tmp' })
  $vids=@($files | ? { $RenameVideoExt -contains $_.Extension.ToLower() })
  $sides=@($files | ? { $RenameVideoExt -notcontains $_.Extension.ToLower() })
  $claimed=@{}
  $videoNew=@{}
  foreach($v in ($vids | sort Name)){
    $destDir=Resolve-SpecialDest $ShowDest $v.Name
    $style='plex'   # myTV SUPER always 'NN - <StreamFab name>.mp4' (Angus 25 Dec 2026 6:19/6:23 PM PT), even when the mapped SpecialShows folder already holds 01.mp4-style files; was Get-DestStyle, which copied the folder's numbered style (26 Dec 2026 Wynners fix)
    $info=Get-EpNumber $v.BaseName
    $ep=$info.ep
    if($null -eq $ep){
      $lead=Get-LeadingNumber $v.Name
      if($null -ne $lead){ $ep=$lead; $how='number already in the file name' }
      else { $ep=(Get-MaxEpisodeInFolder $destDir) + 1; $how='continued after existing episodes' }
    } else { $how=$info.how }
    $maxSeen=[math]::Max([int]$ep, (Get-MaxEpisodeInFolder $destDir))
    $w=$(if($maxSeen -gt 99){3}else{2})
    $want=Get-FiledName $v.Name ([int]$ep) $style $w
    $final=Get-FreeFileName $destDir $want $claimed
    $claimed[(($destDir + '\' + $final).ToLower())]=$true
    $videoNew[$v.BaseName]=@{dir=$destDir; name=$final; style=$style}
    $tag=$(if($Dry){'DRY specialshows: '}else{'specialshows: '})
    if($Dry){ & $say ($tag + $v.Name + " -> " + (Join-Path $destDir $final) + " (" + $v.Length + " bytes, " + $how + ", style " + $style + ")"); continue }
    try{
      $len=Copy-VerifiedThenRemove $v.FullName (Join-Path $destDir $final)
      & $say ($tag + $v.Name + " -> " + (Join-Path $destDir $final) + " ($len bytes verified, source removed, " + $how + ", style " + $style + ")")
    }catch{ & $say ($tag + "ERROR " + $v.Name + " : " + $_.Exception.Message + " (source kept)") }
  }
  foreach($f in $sides){
    $m=@($videoNew.Keys | ? { $f.Name.StartsWith($_ + '.', [StringComparison]::OrdinalIgnoreCase) } | sort Length -Descending)
    if(-not $m.Count){ & $say ("specialshows: sidecar left in place (no matching video): " + $f.Name); continue }
    $vn=$videoNew[$m[0]]
    if($vn.style -eq 'numbered'){
      $sideName=[IO.Path]::GetFileNameWithoutExtension($vn.name) + $f.Name.Substring($m[0].Length)
    } else {
      $lead=Get-LeadingNumber $vn.name
      $nn=$(if($null -ne $lead){ ([IO.Path]::GetFileNameWithoutExtension($vn.name) -replace ' - .*','') } else { '00' })
      if(Test-PlexName $f.Name){ $sideName=$f.Name } else { $sideName=$nn + ' - ' + $f.Name }
    }
    $final=Get-FreeFileName $vn.dir $sideName $claimed
    $claimed[(($vn.dir + '\' + $final).ToLower())]=$true
    if($Dry){ & $say ("DRY specialshows sidecar: " + $f.Name + " -> " + (Join-Path $vn.dir $final)); continue }
    try{
      $len=Copy-VerifiedThenRemove $f.FullName (Join-Path $vn.dir $final)
      & $say ("specialshows sidecar: " + $f.Name + " -> " + (Join-Path $vn.dir $final) + " ($len bytes verified)")
    }catch{ & $say ("specialshows sidecar ERROR " + $f.Name + " : " + $_.Exception.Message + " (source kept)") }
  }
}

function Get-BatchShowNames($S){
  $list=$(if($S.shows){@($S.shows)}else{@(@{index=1;title=$S.title;episodes=$S.episodes})})
  $names=@()
  foreach($sh in $list){
    $ti=$(if($sh.title){$sh.title}else{@(@($sh.episodes) | ? { $_.title } | select -First 1).title})
    $sf=ShowFolderName $ti
    if($sf){ $names += $sf }
  }
  $pn=Paths $S
  if(Test-Path -LiteralPath $pn.nas -PathType Container){
    foreach($d in @(Get-ChildItem -LiteralPath $pn.nas -Directory -Force -EA SilentlyContinue)){ $names += $d.Name }
  }
  return @($names | select -Unique)
}

function File-MappedShows($S){
  $pn=Paths $S; $dry=[bool]$S.dryRun
  $names=@(Get-BatchShowNames $S)
  $batch=@(Get-BatchShowNames $S)
  $M=Update-ShowMapFromSpecialShows $names $dry { param($m) L $m }
  $list=$(if($S.shows){@($S.shows)}else{@(@{index=1;title=$S.title;episodes=$S.episodes})})
  foreach($sh in $list){
    $ti=$(if($sh.title){$sh.title}else{@(@($sh.episodes) | ? { $_.title } | select -First 1).title})
    $sf=ShowFolderName $ti
    if(-not $sf){ continue }
    $dest=Get-MappedDest $sf $M
    if(-not $dest){ L "specialshows: $sf is not mapped; current destination logic kept"; continue }
    $folder=Join-Path $pn.nas $sf
    if(-not (Test-Path -LiteralPath $folder -PathType Container)){ L "specialshows: $sf mapped to $dest but source folder not found: $folder"; continue }
    L "specialshows: filing $sf -> $dest"
    Move-ShowToSpecialShows $folder $dest $dry { param($m) L $m }
    if($sh.filing){ } 
    $sh.specialFiled=$true
  }
}

function Test-ShowMapped([string]$ShowName){
  if(-not $ShowName){ return $false }
  $M=Read-ShowMap
  return [bool](Get-MappedDest $ShowName $M)
}
function Rename-ShowFolder([string]$Folder,[bool]$Dry,[int]$MaxEpHint=0,[scriptblock]$LogFn=$null){
  $out=[Collections.Generic.List[string]]::new()
  function Say($m){ $out.Add($m); if($LogFn){ & $LogFn $m } }
  if(-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)){ Say "rename: folder not found: $Folder"; return $out }
  $full=[IO.Path]::GetFullPath($Folder).TrimEnd('\')
  if((Split-Path $full -Leaf) -in 'DRM MPD','HKTV','Movies'){ Say "rename: refusing to rename in $full (only show subfolders)"; return $out }
  $files=@(Get-ChildItem -LiteralPath $full -File -Force -ErrorAction SilentlyContinue)
  $isVid={ param($f) $RenameVideoExt -contains $f.Extension.ToLower() }
  $skipOld=@($files | ? { $_.Name -like '*-old-*' -and (& $isVid $_) })
  $vids=@($files | ? { (& $isVid $_) -and $_.Name -notlike '*-old-*' })
  $sides=@($files | ? { -not (& $isVid $_) -and $_.Name -ne '_rename-log.txt' -and $_.Name -notlike '*-old-*' })
  $already=@($vids | ? { $_.BaseName -match '^\d{2,3}$' -or $_.BaseName -match '^\d{2,3} - ' })
  $todo=@($vids | ? { $_.BaseName -notmatch '^\d{2,3}$' -and $_.BaseName -notmatch '^\d{2,3} - ' })
  if(-not $todo.Count){ Say "rename: $full : no episode files to rename ($(@($already).Count) already numbered)"; return $out }
  $info=@{}   # video base -> result
  foreach($v in $todo){ $info[$v.BaseName]=Get-EpNumber $v.BaseName }
  # width: 3 digits if any episode number (found, already numbered, or in the batch) is > 99
  $maxEp=$MaxEpHint
  foreach($v in $todo){ if($null -ne $info[$v.BaseName].ep){ $maxEp=[math]::Max($maxEp,[int]$info[$v.BaseName].ep) } }
  foreach($a in $already){ $n=Get-LeadingNumber $a.Name; if($null -ne $n){ $maxEp=[math]::Max($maxEp,[int]$n) } }
  $w=$(if($maxEp -gt 99){3}else{2})
  # duplicates: same episode number on two different videos (including one already numbered)
  $byEp=@{}
  foreach($v in $todo){ $e=$info[$v.BaseName].ep; if($null -ne $e){ if(-not $byEp[[int]$e]){ $byEp[[int]$e]=@() }; $byEp[[int]$e]+=$v.Name } }
  foreach($a in $already){ $e=Get-LeadingNumber $a.Name; if($null -ne $e){ if(-not $byEp[$e]){ $byEp[$e]=@() }; $byEp[$e]+=$a.Name } }
  $tag=$(if($Dry){'DRY rename: '}else{'rename: '})
  $skip=0; $plan=@(); $okBase=@{}
  foreach($v in ($todo | sort Name)){
    $r=$info[$v.BaseName]
    if($null -eq $r.ep){ $skip++; Say ($tag + "WARNING, SKIP (" + $r.why + ") " + $v.Name); continue }
    if(@($byEp[[int]$r.ep]).Count -gt 1){ $skip++; Say ($tag + "SKIP (episode " + $r.ep + " found in more than one file: " + (@($byEp[[int]$r.ep]) -join ' | ') + ") " + $v.Name); continue }
    $okBase[$v.BaseName]=[int]$r.ep
    $plan += [pscustomobject]@{ep=[int]$r.ep;old=$v.Name;new=(('{0:D'+$w+'}') -f [int]$r.ep)+' - '+$v.Name;len=$v.Length;how=$r.how}   # myTV SUPER Plex name (Angus 25 Dec 2026 6:19 PM PT)
  }
  # sidecars follow their video's base name
  $allVidBases=@($vids | % BaseName)
  foreach($f in $sides){
    $m=@($okBase.Keys | ? { $f.Name.StartsWith($_ + '.', [StringComparison]::OrdinalIgnoreCase) } | sort Length -Descending)
    if($m.Count){ $b=$m[0]; $plan += [pscustomobject]@{ep=$okBase[$b];old=$f.Name;new=(('{0:D'+$w+'}') -f $okBase[$b])+' - '+$f.Name;len=$f.Length;how='sidecar'}; continue }
    if($f.BaseName -match '^\d{2,3}$' -or (Test-PlexName $f.Name) -or @($already | ? { $f.Name.StartsWith($_.BaseName + '.', [StringComparison]::OrdinalIgnoreCase) }).Count){ continue }  # sidecar of an already numbered episode
    $m2=@($todo | ? { $f.Name.StartsWith($_.BaseName + '.', [StringComparison]::OrdinalIgnoreCase) })
    if($m2.Count){ $skip++; Say ($tag + "SKIP (its video was skipped) " + $f.Name); continue }
    $r=Get-EpNumber ([IO.Path]::GetFileNameWithoutExtension($f.Name))
    if($null -ne $r.ep -and $okBase.Values -contains [int]$r.ep){ $skip++; Say ($tag + "SKIP (subtitle without a matching video base name) " + $f.Name); continue }
  }
  $plan=@($plan | sort ep,old)
  $done=0; $planned=0; $logLines=@(); $claimed=@{}
  foreach($p in $plan){
    $tp=Join-Path $full $p.new
    # case-insensitive NAS: a target equal to this file's own old name is fine; otherwise never overwrite
    $taken=(Test-Path -LiteralPath $tp) -and ($p.new -ne $p.old)
    $want=$p.new
    $free=Get-FreeFileName $full $want $claimed $p.old
    if($free -ne $want){ Say ($tag + "name clash, using " + $free + " instead of " + $want) }
    $p.new=$free
    $tp=Join-Path $full $p.new
    $claimed[$p.new.ToLower()]=$true
    if($Dry){ Say ($tag + $p.old + " -> " + $p.new + " (" + $p.len + " bytes, " + $p.how + ")"); $planned++; continue }
    try{
      Rename-Item -LiteralPath (Join-Path $full $p.old) -NewName $p.new -ErrorAction Stop
      $nf=Get-Item -LiteralPath $tp -ErrorAction Stop
      if($nf.Length -ne $p.len){ Say ("rename: WARNING size changed " + $p.new) }
      $done++; $logLines += ("{0}  {1} -> {2}  ({3} bytes)" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$p.old,$p.new,$p.len)
      Say ("rename: " + $p.old + " -> " + $p.new)
    }catch{ $skip++; Say ("rename: ERROR " + $p.old + " -> " + $p.new + " : " + $_.Exception.Message) }
  }
  if($logLines.Count){ try{ Add-Content -LiteralPath (Join-Path $full '_rename-log.txt') -Value $logLines -Encoding utf8 }catch{ Say ("rename: could not write _rename-log.txt: " + $_.Exception.Message) } }
  Say ("rename: $full : " + $(if($Dry){"planned " + $planned}else{"renamed $done"}) + ", skipped $skip, already numbered $(@($already).Count) (width $w)")
  return $out
}

function Save-DestBefore($S){   # numnames 16 Dec 2026: at -Start, record which files each DRM MPD\<show> folder already has (before this batch adds any)
  $pn=Paths $S; $snap=@{}; $taken=$false
  if(($S.dryRun -or (NasUp)) -and (Test-Path -LiteralPath $pn.nas -PathType Container)){
    foreach($d in @(Get-ChildItem -LiteralPath $pn.nas -Directory -Force -EA SilentlyContinue)){ $snap[$d.Name]=@(Get-ChildItem -LiteralPath $d.FullName -File -Force -EA SilentlyContinue | ? { $_.Name -ne '_rename-log.txt' } | % Name) }
    $taken=$true }
  $S.destBefore=$snap; $S.destBeforeTaken=$taken
  L ("rename: snapshot of existing DRM MPD show folders at start: " + $(if($taken){"$($snap.Count) folder(s)"}else{'not taken (NAS offline); wrap-up falls back to file creation times'})) }

function RenameBatchShows($S){
  $pn=Paths $S; $dry=[bool]$S.dryRun
  $notDone=@(AllEps $S | ? { $_.result -ne 'done' })
  $missing=@(AllEps $S | ? { $_.result -eq 'done' -and -not $_.nas.found })
  if($notDone.Count -or $missing.Count){ L ("rename skipped: not every episode is done and verified on the NAS (not done: " + $notDone.Count + ", missing on NAS: " + $missing.Count + ")"); return }
  $list=$(if($S.shows){@($S.shows)}else{@(@{index=1;title=$S.title;episodes=$S.episodes})})
  foreach($sh in $list){
    $ti=$(if($sh.title){$sh.title}else{@(@($sh.episodes) | ? { $_.title } | select -First 1).title})
    $sf=ShowFolderName $ti
    if(-not $sf){ L "rename skipped for show $($sh.index): no show title, files are in the DRM MPD root"; continue }
    $folder=Join-Path $pn.nas $sf
    if(-not (Test-Path -LiteralPath $folder -PathType Container)){ L "rename skipped for show $($sh.index): folder not found $folder"; continue }
    if(Test-ShowMapped $sf){ L "rename skipped for show $($sh.index) $ti : mapped to SpecialShows; filed there with the SpecialShows naming"; continue }
    # Dramas AND shows (Angus 16 Dec 2026 11:01 PM PT, "Please change name to 01,02,03,… in general"); supersedes the 12 Dec 4:32 PM drama-only rename. No category check needed any more.
    # Skip when the show folder already had other files before the batch (existing naming kept; matching it is done by the bot).
    $pre=$null
    if($S.destBeforeTaken -and $S.destBefore){ $pre=@(if($S.destBefore.ContainsKey($sf)){ @($S.destBefore[$sf]) | ? { $_ } }) }
    elseif($S.destBeforeTaken){ $pre=@() }
    else {   # batch started before this change (no snapshot): files created before the batch count as pre-existing
      $cut=PD $S.createdAt
      $pre=@(Get-ChildItem -LiteralPath $folder -File -Force -EA SilentlyContinue | ? { $_.Name -ne '_rename-log.txt' -and $_.CreationTime -lt $cut } | % Name) }
    if(@($pre).Count){ $ex=((@($pre) | select -First 3) -join ' | '); L "rename skipped for show $($sh.index) $ti : $folder already had $(@($pre).Count) file(s) before this batch (e.g. $ex); existing names kept, match the folder's existing naming if needed"; continue }
    L "rename, show $($sh.index) $ti : renaming episodes to NN - <StreamFab name> (myTV SUPER, Angus 25 Dec 2026 6:19 PM PT)"
    $mx=0; foreach($e in @($sh.episodes)){ $mx=[math]::Max($mx,[int]$e.ep) }
    Rename-ShowFolder $folder $dry $mx { param($m) L $m } | Out-Null
  }
}

# ---------- file dramas into \\HuiNAS\TVSeries\<year>\ (Angus 12 Dec 2026 10:28 AM PT) ----------
# After the rename, for each show: read the myTV SUPER programme page (Invoke-WebRequest, no installs) and its tags:
#   main_cat = 劇集 / Drama  -> drama (anything else, e.g. 音樂/綜藝 Variety, is a SHOW and stays in DRM MPD)
#   prod_year = exactly one year -> the year folder. (The page's ad prodyear field is NOT used: it is often wrong.)
# Drama + one clear year -> target TVSeries\<year>\<title>, or TVSeries\<year>\<title> <year> when other versions exist (see Test-DramaDest; Angus 11:03 AM PT).
# Copy to <target>.filing-tmp, verify file count and every size, rename to the target name, verify again, and only then remove the source folder.
# Anything unclear (page unreadable, category/year missing or ambiguous, year folder missing, the chosen target already there)
# -> nothing is moved; a 'drama_filing_warning' goes to runner.log and status.json errors, which the Mac mini watcher alerts to the batch's initiator.
$TvRoot='\\HuiNAS\TVSeries'
if($ScratchRoot){ $TvRoot="$ScratchRoot\TVSeries" }   # test mode only
function Get-ProgrammeMeta([string]$Url){
  $r=@{ok=$false;why='';kind='unknown';category='';year=$null;years=@();name='';eps=$null;url=$Url}
  try{
    $u=$Url; if($Url -match '^(https?://[^/]+/(?:tc|sc|en)/programme/[^/?#]+/[^/?#]*/?)'){ $u=$matches[1] }   # an episode link -> its programme page
    $r.url=$u
    $resp=Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 45 -Headers @{'Accept-Language'='zh-HK';'User-Agent'='Mozilla/5.0'} -ErrorAction Stop
    $mm=[regex]::Match([string]$resp.Content,'<script id="__NEXT_DATA__"[^>]*>(.*?)<\/script>','Singleline')
    if(-not $mm.Success){ $r.why='no page data (__NEXT_DATA__) on the programme page'; return $r }
    $d=($mm.Groups[1].Value | ConvertFrom-Json -Depth 50).props.pageProps.programmeData.details
    if(-not $d){ $r.why='programme details missing in the page data'; return $r }
    $r.name=[string]$d.name_tc; $r.nameEn=[string]$d.name_en; $r.eps=$d.num_of_episodes
    $r.progId=[string]$d.programme_id; if(-not $r.progId -and $u -match '/programme/[^/?#]+/([^/?#]+)'){ $r.progId=$matches[1] }
    $tags=@($d.tags)
    $cats=@($tags | ? { $_.type -eq 'main_cat' })
    $r.category=(($cats | % { $_.name_tc + '/' + $_.name_en }) -join ', ')
    $r.years=@($tags | ? { $_.type -eq 'prod_year' } | % { [string]$_.name_en } | ? { $_ -match '^(19|20)\d{2}$' } | select -Unique)
    if($r.years.Count -eq 1){ $r.year=$r.years[0] }
    if($cats.Count -eq 0){ $r.kind='unknown'; $r.why='no main category tag on the page' }
    elseif(@($cats | ? { $_.name_en -eq 'Drama' -or $_.name_tc -eq '劇集' }).Count -eq 1 -and $cats.Count -eq 1){ $r.kind='drama' }
    elseif(@($cats | ? { $_.name_en -eq 'Drama' -or $_.name_tc -eq '劇集' }).Count -ge 1){ $r.kind='unknown'; $r.why="ambiguous categories: $($r.category)" }
    else { $r.kind='show' }
    $r.ok=$true
  }catch{ $r.why="could not read the programme page: $($_.Exception.Message)" }
  return $r }
function Get-NasTitleFolders([string]$Title){   # folders named exactly <title> or "<title> YYYY" anywhere under TVSeries (year folders and one level down); #recycle and @eaDir skipped
  $res=@{ok=$false;hits=@();why=''}
  try{
    if(-not (Test-Path -LiteralPath $TvRoot -PathType Container)){ $res.why="$TvRoot not reachable"; return $res }
    $rx='^'+[regex]::Escape($Title)+' (19|20)\d{2}$'
    $hits=@()
    foreach($top in @(Get-ChildItem -LiteralPath $TvRoot -Directory -Force -ErrorAction Stop)){
      if($top.Name -in '#recycle','@eaDir'){ continue }
      if($top.Name -eq $Title -or $top.Name -match $rx){ $hits+=$top.Name }
      foreach($sub in @(Get-ChildItem -LiteralPath $top.FullName -Directory -Force -ErrorAction Stop)){
        if($sub.Name -like '*.filing-tmp'){ continue }
        if($sub.Name -eq $Title -or $sub.Name -match $rx){ $hits+=($top.Name+'\'+$sub.Name) }
        foreach($g in @(Get-ChildItem -LiteralPath $sub.FullName -Directory -Force -ErrorAction SilentlyContinue)){
          if($g.Name -eq $Title -or $g.Name -match $rx){ $hits+=($top.Name+'\'+$sub.Name+'\'+$g.Name) } } } }
    $res.ok=$true; $res.hits=$hits
  }catch{ $res.why=$_.Exception.Message }
  return $res }
# ---------- drama already on TVSeries? checked at -Start (Angus 13 Dec 2026 6:11 PM PT) ----------
# Before a new batch is created (before status.json is written, the runner task is enabled, or StreamFab is opened), -Start reads each
# requested programme's myTV SUPER page. A drama (main_cat 劇集/Drama) is looked up in every folder under \\HuiNAS\TVSeries (all year folders,
# and the non-year folders at the top, two levels down; #recycle/@eaDir skipped), the same places drama filing's Get-NasTitleFolders looks:
# a folder named exactly <title> or "<title> <YYYY>". Titles tried: the page's Chinese title (name_tc), its English title (name_en), and the -Title / list title.
# Any match -> the batch is NOT started: "ALREADY IN TVSERIES" lines (each path, its .mp4 count, the requested episode count) are printed and
# written to runner.log, exit code 3. -Force skips this check (only when Angus says go ahead, e.g. a different version or missing episodes).
# If TVSeries cannot be read, or a programme page/category cannot be read, the batch is NOT started either (exit code 4).
# Programmes that are not dramas are not checked. -CheckOnly runs just this check (also while another batch is active) and never starts anything:
# exit 0 = would start, 3 = already in TVSeries, 4 = could not check.
# -TvRootOverride <folder> is for testing the "NAS unreachable" path only.
# Rollback: copy HKTV-Batch.ps1.bak-20261213-dupcheck over HKTV-Batch.ps1.
function Test-DramaOnTvSeries($defs){
  $root=$(if($TvRootOverride){$TvRootOverride}else{$TvRoot})
  $out=[ordered]@{block=$false;code=0;offline=$false;metas=[Collections.Generic.List[object]]::new();lines=[Collections.Generic.List[string]]::new()}
  $nasUpNow=NasUp   # NAS unreachable = not a failure: the duplicate check is skipped (Angus 13 Dec 2026 6:41 PM PT)
  $norm={ param($x) ([string]$x).Normalize([Text.NormalizationForm]::FormKC).Trim() }
  $k=0
  foreach($d in $defs){
    $k++; $u=[string]$d[0]; $given=ShowFolderName $d[2]; $req=@(ParseEps ([string]$d[1])).Count
    $meta=Get-ProgrammeMeta $u
    if(-not $meta.ok){ $out.lines.Add("TVSERIES CHECK FAILED: show $k ($u): could not read the myTV SUPER programme page ($($meta.why)), so it is not known whether this is a drama. Batch NOT started."); $out.block=$true; if($out.code -ne 3){ $out.code=4 }; continue }
    $tc=ShowFolderName $meta.name; $label=$(if($tc){$tc}elseif($given){$given}else{$u})
    $out.metas.Add(@{index=$k;url=$meta.url;kind=$meta.kind;category=$meta.category;year=$meta.year;progId=$meta.progId;name=$meta.name})
    if($meta.kind -eq 'show'){ $out.lines.Add("TVSeries check: show $k $label is not a drama (myTV SUPER category [$($meta.category)]); not checked."); continue }
    if($meta.kind -ne 'drama'){ $out.lines.Add("TVSERIES CHECK FAILED: show $k ${label}: category unclear ($($meta.why) [$($meta.category)]), so it is not known whether this is a drama. Batch NOT started."); $out.block=$true; if($out.code -ne 3){ $out.code=4 }; continue }
    $names=@(); foreach($n in @($tc,(ShowFolderName $meta.nameEn),$given)){ if($n -and -not (@($names | % { & $norm $_ }) -contains (& $norm $n))){ $names+=$n } }
    if(-not $names.Count){ $out.lines.Add("TVSERIES CHECK FAILED: show $k ($u): drama, but no title found to look up. Batch NOT started."); $out.block=$true; if($out.code -ne 3){ $out.code=4 }; continue }
    if(-not $nasUpNow){ $out.offline=$true; $out.lines.Add("NAS OFFLINE - duplicate check skipped, saving locally: show $k $label is a drama (year $($meta.year)); $root is not reachable, so it cannot be looked up. OK to start."); continue }
    $hits=@(); $fail=$null
    try{
      if(-not (Test-Path -LiteralPath $root -PathType Container)){ throw "$root not reachable" }
      $tops=@(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction Stop)
      foreach($nm in $names){
        $want=& $norm $nm; $rx='^'+[regex]::Escape($want)+' (19|20)\d{2}$'
        foreach($top in $tops){
          if($top.Name -in '#recycle','@eaDir'){ continue }
          $tn=& $norm $top.Name
          if($tn -eq $want -or $tn -match $rx){ $hits+=$top.FullName }
          foreach($sub in @(Get-ChildItem -LiteralPath $top.FullName -Directory -Force -ErrorAction Stop)){
            if($sub.Name -like '*.filing-tmp'){ continue }
            $sn=& $norm $sub.Name
            if($sn -eq $want -or $sn -match $rx){ $hits+=$sub.FullName }
            foreach($g in @(Get-ChildItem -LiteralPath $sub.FullName -Directory -Force -ErrorAction Stop)){
              $gn=& $norm $g.Name
              if($gn -eq $want -or $gn -match $rx){ $hits+=$g.FullName } } } } }
    }catch{ $fail=$_.Exception.Message }
    if($fail -and -not (NasUp -Fresh)){ $out.offline=$true; $out.lines.Add("NAS OFFLINE - duplicate check skipped, saving locally: show $k $label is a drama; $root became unreachable during the check ($fail). OK to start."); continue }
    if($fail){ $out.lines.Add("TVSERIES CHECK FAILED: show $k ${label}: cannot read $root ($fail). Batch NOT started; check the NAS and try again."); $out.block=$true; if($out.code -ne 3){ $out.code=4 }; continue }
    $hits=@($hits | select -Unique)
    if(-not $hits.Count){ $out.lines.Add("TVSeries check: show $k $label is a drama (year $($meta.year)); not found on $root (looked for: $($names -join ' / ')). OK to start."); continue }
    $out.block=$true; $out.code=3
    $out.lines.Add("ALREADY IN TVSERIES: show $k $label (drama, myTV SUPER year $($meta.year), $($meta.eps) episodes on myTV SUPER) is already on $root. Batch NOT started. Tell Angus where it is and how many episodes it has, and wait for his go-ahead; only then start again with -Force.")
    foreach($h in $hits){
      $all=@(Get-ChildItem -LiteralPath $h -Recurse -File -Filter '*.mp4' -Force -ErrorAction SilentlyContinue)
      $eps=@($all | ? { $_.Name -notlike '*-old-*' }); $old=$all.Count-$eps.Count
      $out.lines.Add(("  ALREADY IN TVSERIES: {0} : {1} .mp4 episode file(s){2}; requested now: {3} episode(s)" -f $h,$eps.Count,$(if($old){" (+$old '-old-' copy/copies not counted)"}else{''}),$req)) } }
  return $out }
function Get-MytvTitleCount([string]$Title){   # how many myTV SUPER programmes have exactly this title (public search API the website uses)
  $res=@{ok=$false;count=0;names=@();why=''}
  try{
    $all=@(); $off=0; $total=$null
    do{
      $u='https://content-api.mytvsuper.com/v1/search/programmes?keyword='+[uri]::EscapeDataString($Title)+"&offset=$off&limit=60&profile_class=general"
      $r=Invoke-RestMethod -Uri $u -TimeoutSec 45 -Headers @{'User-Agent'='Mozilla/5.0'} -ErrorAction Stop
      if($null -eq $r -or -not ($r.PSObject.Properties.Name -contains 'programmes')){ $res.why='search answer has no programme list'; return $res }
      $all+=@($r.programmes); $total=[int]$r.total; $off+=60
    } while($off -lt $total -and $off -lt 600)
    if($off -lt $total){ $res.why="search has $total results, only $($all.Count) read"; return $res }
    $ex=@($all | ? { ([string]$_.name_tc).Trim() -eq $Title })
    $res.ok=$true; $res.count=@($ex | % { [string]$_.programme_id } | select -Unique).Count; $res.names=@($ex | % { "$($_.programme_id) $($_.name_en)" })
  }catch{ $res.why=$_.Exception.Message }
  return $res }
function Test-DramaDest([string]$Title,[string]$Year){
  # Naming (Angus 12 Dec 2026 11:03 AM PT): plain <title> when the drama name is unique; "<title> <year>" only when other versions exist.
  # Other versions = a folder named <title> or "<title> YYYY" anywhere under TVSeries, or more than one myTV SUPER programme with that exact title.
  # If either check cannot be done, add the year (safe default for Plex). If the chosen target exists: don't move, warn.
  $yd=Join-Path $TvRoot $Year
  if(-not (Test-Path -LiteralPath $yd -PathType Container)){ return @{status='noyear';why="year folder $yd does not exist"} }
  $nas=Get-NasTitleFolders $Title; $web=Get-MytvTitleCount $Title
  $multi=$false; $unknown=$false; $whyN=@()
  if(-not $nas.ok){ $unknown=$true; $whyN+="TVSeries scan failed: $($nas.why)" } elseif(@($nas.hits).Count){ $multi=$true; $whyN+="TVSeries already has: " + (@($nas.hits) -join ' | ') }
  if(-not $web.ok){ $unknown=$true; $whyN+="myTV SUPER search failed: $($web.why)" } elseif($web.count -gt 1){ $multi=$true; $whyN+="myTV SUPER lists $($web.count) programmes titled $Title" } elseif($web.count -eq 0){ $unknown=$true; $whyN+="myTV SUPER search found no programme titled exactly $Title" }
  $addYear=[bool]($multi -or $unknown)
  $name=$(if($addYear){ "$Title $Year" } else { $Title })
  $whyName=$(if($addYear){ "named '$name': " + ($whyN -join '; ') } else { "named '$name': unique title (no other folder on TVSeries, one myTV SUPER programme)" })
  $dest=Join-Path $yd $name
  if(Test-Path -LiteralPath $dest){ return @{status='exists';why="target already exists: $dest ($whyName)";dest=$dest;name=$name} }
  return @{status='free';dest=$dest;yearDir=$yd;name=$name;whyName=$whyName} }
function Move-DramaFolder([string]$Folder,[string]$Year,[bool]$Dry,[datetime]$Deadline=[datetime]::MaxValue,[scriptblock]$Beat=$null){
  $res=@{status='error';msg='';msgs=@()}
  $src=[IO.Path]::GetFullPath($Folder).TrimEnd('\'); $title=Split-Path $src -Leaf
  if(-not (Test-Path -LiteralPath $src -PathType Container)){ $res.msg="folder not found: $src"; return $res }
  if((Split-Path $src -Parent) -ne $RealNas){ $res.msg="refusing: $src is not a show folder directly under $RealNas"; return $res }
  if($Year -notmatch '^(19|20)\d{2}$'){ $res.msg="bad year '$Year'"; return $res }
  $chk=Test-DramaDest $title $Year
  if($chk.status -ne 'free'){ $res.status=$chk.status; $res.msg=$chk.why; return $res }
  $files=@(Get-ChildItem -LiteralPath $src -Recurse -File -Force)
  $bytes=[int64]($files | Measure-Object Length -Sum).Sum
  $dest=$chk.dest; $tmp=$dest+'.filing-tmp'; $leaf=Split-Path $dest -Leaf
  if($Dry){ $res.status='dry'; $res.msg=("DRY: would copy {0} file(s), {1:N1} GB from {2} to {3}, verify counts and sizes, then remove the source [{4}]" -f $files.Count,($bytes/1GB),$src,$dest,$chk.whyName); return $res }
  if(Test-Path -LiteralPath $dest){ $res.msg="destination appeared: $dest"; $res.status='exists'; return $res }
  New-Item -ItemType Directory -Path $tmp -Force | Out-Null
  $n=0
  foreach($f in $files){
    $rel=$f.FullName.Substring($src.Length).TrimStart('\'); $t=Join-Path $tmp $rel
    $td=Split-Path $t -Parent; if(-not (Test-Path -LiteralPath $td)){ New-Item -ItemType Directory -Path $td -Force | Out-Null }
    if(-not ((Test-Path -LiteralPath $t) -and (Get-Item -LiteralPath $t).Length -eq $f.Length)){ Copy-Item -LiteralPath $f.FullName -Destination $t -Force -ErrorAction Stop }
    $n++; if($Beat -and ($n % 5 -eq 0)){ & $Beat }
    if((Get-Date) -gt $Deadline){ $res.status='partial'; $res.msg="copy paused after $n of $($files.Count) files; continues on the next tick"; return $res } }
  # verify the copy: same file count, same relative names, same sizes
  $bad=@(); $cf=@(Get-ChildItem -LiteralPath $tmp -Recurse -File -Force)
  if($cf.Count -ne $files.Count){ $bad+="file count $($cf.Count) != $($files.Count)" }
  foreach($f in $files){ $rel=$f.FullName.Substring($src.Length).TrimStart('\'); $t=Join-Path $tmp $rel; if(-not (Test-Path -LiteralPath $t) -or (Get-Item -LiteralPath $t).Length -ne $f.Length){ $bad+="size/name mismatch: $rel" } }
  if($bad.Count){ $res.msg="verification failed, source kept, copy left in $tmp : " + (($bad | select -First 5) -join '; '); return $res }
  if(Test-Path -LiteralPath $dest){ $res.status='exists'; $res.msg="destination appeared before the final rename: $dest (copy left in $tmp, source kept)"; return $res }
  Rename-Item -LiteralPath $tmp -NewName $leaf -ErrorAction Stop
  $cf2=@(Get-ChildItem -LiteralPath $dest -Recurse -File -Force)
  $sum2=[int64]($cf2 | Measure-Object Length -Sum).Sum
  if($cf2.Count -ne $files.Count -or $sum2 -ne $bytes){ $res.msg="final check failed ($($cf2.Count) files, $sum2 bytes vs $($files.Count), $bytes); source kept"; return $res }
  Remove-Item -LiteralPath $src -Recurse -Force -ErrorAction Stop
  $res.status='moved'; $res.msg=("moved {0} file(s), {1:N1} GB: {2} -> {3} (counts and sizes verified, source removed) [{4}]" -f $files.Count,($bytes/1GB),$src,$dest,$chk.whyName); $res.dest=$dest; return $res }

function Move-DramaToExactDest([string]$Folder,[string]$Dest,[bool]$Dry,[datetime]$Deadline=[datetime]::MaxValue,[scriptblock]$Beat=$null){
  # 26 Dec 2026: Angus chose an exact TVSeries folder (雪山飛狐 1978 -> \\HuiNAS\TVSeries\1978\雪山飛狐), overriding the programme year and the "title year" folder name.
  $res=@{status='error';msg='';dest=$Dest}
  $src=[IO.Path]::GetFullPath($Folder).TrimEnd('\')
  if(-not (Test-Path -LiteralPath $src -PathType Container)){ $res.msg="folder not found: $src"; return $res }
  if((Split-Path $src -Parent) -ne $RealNas){ $res.msg="refusing: $src is not a show folder directly under $RealNas"; return $res }
  $destFull=[IO.Path]::GetFullPath($Dest).TrimEnd('\')
  $tv=[IO.Path]::GetFullPath($TvRoot).TrimEnd('\')
  if(-not $destFull.StartsWith($tv + '\', [StringComparison]::OrdinalIgnoreCase)){ $res.msg="refusing: destination is not under $tv : $destFull"; return $res }
  $yearDir=Split-Path $destFull -Parent
  if(-not (Test-Path -LiteralPath $yearDir -PathType Container)){ $res.status='noyear'; $res.msg="year folder $yearDir does not exist"; return $res }
  if(Test-Path -LiteralPath $destFull){
    $existing=@(Get-ChildItem -LiteralPath $destFull -Force -EA SilentlyContinue)
    if($existing.Count){
      $srcNames=@{}
      foreach($f in @(Get-ChildItem -LiteralPath $src -Recurse -File -Force)){ $srcNames[$f.FullName.Substring($src.Length).TrimStart('\')] = [int64]$f.Length }
      $foreign=$false
      foreach($e in $existing){
        $rel=$e.FullName.Substring($destFull.Length).TrimStart('\')
        if(-not $e.PSIsContainer){ if(-not $srcNames.ContainsKey($rel) -or $srcNames[$rel] -ne [int64]$e.Length){ $foreign=$true } }
      }
      if($foreign){ $res.status='exists'; $res.msg="target already exists and is not empty: $destFull"; return $res }
    }
  }
  $files=@(Get-ChildItem -LiteralPath $src -Recurse -File -Force)
  $bytes=[int64]($files | Measure-Object Length -Sum).Sum
  if($Dry){ $res.status='dry'; $res.msg="DRY: would copy $($files.Count) file(s) from $src to $destFull"; return $res }
  if(-not (Test-Path -LiteralPath $destFull)){ New-Item -ItemType Directory -Path $destFull -Force | Out-Null }
  $n=0
  foreach($f in $files){
    $rel=$f.FullName.Substring($src.Length).TrimStart('\')
    $t=Join-Path $destFull $rel
    $td=Split-Path $t -Parent
    if(-not (Test-Path -LiteralPath $td)){ New-Item -ItemType Directory -Path $td -Force | Out-Null }
    if(Test-Path -LiteralPath $t){
      if((Get-Item -LiteralPath $t).Length -eq $f.Length){ $n++; continue }
      $res.status='exists'; $res.msg="NOT overwritten, different file already at $t; source kept"; return $res
    }
    Copy-Item -LiteralPath $f.FullName -Destination $t -ErrorAction Stop
    if((Get-Item -LiteralPath $t).Length -ne $f.Length){ $res.msg="size mismatch after copy: $rel; source kept"; return $res }
    $n++
    if($Beat -and ($n % 5 -eq 0)){ & $Beat }
    if((Get-Date) -gt $Deadline){ $res.status='partial'; $res.msg="copy paused after $n of $($files.Count) files; continues on the next tick"; return $res }
  }
  $cf=@(Get-ChildItem -LiteralPath $destFull -Recurse -File -Force)
  $sum=[int64]($cf | Measure-Object Length -Sum).Sum
  if($cf.Count -lt $files.Count){ $res.msg="verification failed: $($cf.Count) files at destination vs $($files.Count) source; source kept"; return $res }
  Remove-Item -LiteralPath $src -Recurse -Force -ErrorAction Stop
  $res.status='moved'; $res.msg=("moved {0} file(s), {1:N1} GB: {2} -> {3} (sizes verified, source removed) [exact destination chosen by Angus]" -f $files.Count,($bytes/1GB),$src,$destFull)
  return $res
}
function FileDramaBatch($S){   # $true = finished (or nothing to do); $false = copy paused, continue next tick
  $pn=Paths $S
  if($S.dryRun){ L "DRY: would read each show's myTV SUPER category/year and file dramas into $TvRoot"; return $true }
  $notDone=@(AllEps $S | ? { $_.result -ne 'done' }); $missing=@(AllEps $S | ? { $_.result -eq 'done' -and -not $_.nas.found })
  if($notDone.Count -or $missing.Count){ L "drama filing skipped: not every episode is done and verified on the NAS"; return $true }
  $deadline=(Get-Date).AddMinutes(35)
  $list=$(if($S.shows){@($S.shows)}else{@(@{index=1;title=$S.title;url=$S.showUrl;episodes=$S.episodes})})
  foreach($sh in $list){
    if($sh.filing -and $sh.filing.final){ continue }
    $ti=$(if($sh.title){$sh.title}else{@(@($sh.episodes) | ? { $_.title } | select -First 1).title}); $sf=ShowFolderName $ti
    $setF={ param($result,$reason,$final) $sh.filing=@{result=$result;reason=$reason;final=$final;at=(Iso (Get-Date))} }
    $warn={ param($m) $full="drama filing warning, show $($sh.index) $($ti) : $m"; L $full; Err $S $null 'drama_filing_warning' $full $null }
    if(-not $sf){ & $setF 'no title' 'no show title' $true; continue }
    $folder=Join-Path $pn.nas $sf
    if(-not (Test-Path -LiteralPath $folder -PathType Container)){ & $setF 'folder not found' $folder $true; & $warn "folder $folder not found, nothing filed"; continue }
    if(Test-ShowMapped $sf){ & $setF 'mapped to SpecialShows' $sf $true; L "show $($sh.index) $ti : mapped to SpecialShows, not filed to TVSeries"; continue }
    $meta=Get-ProgrammeMeta $sh.url
    if(-not $meta.ok){ & $setF 'not filed (page unreadable)' $meta.why $true; & $warn "$($meta.why) ($($sh.url)); folder left in DRM MPD"; continue }
    L "show $($sh.index) $ti : myTV SUPER category [$($meta.category)] kind=$($meta.kind) prod_year=[$($meta.years -join ',')] episodes=$($meta.eps) ($($meta.url))"
    if($meta.kind -eq 'show'){ & $setF 'show (not a drama), stays in DRM MPD' "category $($meta.category)" $true; L "show $($sh.index) $ti : not a drama, stays in DRM MPD"; continue }
    if($meta.kind -ne 'drama'){ & $setF 'not filed (category unclear)' $meta.why $true; & $warn "category unclear: $($meta.why) [$($meta.category)]; folder left in DRM MPD"; continue }
    if(-not $meta.year){ & $setF 'not filed (year unclear)' "prod_year tags: [$($meta.years -join ',')]" $true; & $warn "drama but the year is unclear (prod_year tags: [$($meta.years -join ', ')]); folder left in DRM MPD"; continue }
    $beat={ Save $S }
    if($S.destDirOverride){ $mv=Move-DramaToExactDest $folder ([string]$S.destDirOverride) $false $deadline $beat; L ("show $($sh.index) $ti : exact destination override " + $S.destDirOverride) }
    else { $mv=Move-DramaFolder $folder $meta.year $false $deadline $beat }
    switch($mv.status){
      'moved'  { & $setF $(if($S.destDirOverride){"moved to " + $S.destDirOverride}else{"moved to TVSeries\$($meta.year)"}) $mv.msg $true; L $mv.msg }
      'partial'{ L "show $($sh.index) $ti : $($mv.msg)"; return $false }
      'exists' { & $setF "not moved (destination exists)" $mv.msg $true; & $warn "NOT moved, $($mv.msg). Folder left in DRM MPD; Angus to decide" }
      default  { & $setF "not moved ($($mv.status))" $mv.msg $true; & $warn "NOT moved, $($mv.msg). Folder left in DRM MPD" } } }
  return $true }

function WrapUpPhase($S){
  if(-not $S.wrapUpDone){
    if($S.dryRun){ L "DRY: would quit StreamFab, unmute, set volume 30%" } else {
      if(Get-Process StreamFab64 -ErrorAction SilentlyContinue){ try{ $pf="$Dir\protect-titles.txt"; WriteProtect $S $pf | Out-Null; $o=@(& pwsh -NoProfile -File "$Root\HKTV-ClearFailed.ps1" -LogPath $Log -ProtectTitlesFile $pf) | ? { "$_".Trim().StartsWith('{') } | select -Last 1; L ("wrap-up clear of leftover Downloading entries: " + $o); ClearDownloadedHistory }catch{ L "WARNING: wrap-up list cleanup error: $($_.Exception.Message)" } }   # listclean 13 Dec 2026: before StreamFab is quit
      $p=Get-Process StreamFab64 -ErrorAction SilentlyContinue; if($p){ Start-Sleep 10; $p | % { $_.CloseMainWindow() | Out-Null }; Start-Sleep 30; if(Get-Process StreamFab64 -ErrorAction SilentlyContinue){ Stop-Process -Name StreamFab64 -Force } ; L "StreamFab quit" }
      try{ [HKVol]::SetMute($false); [HKVol]::SetLevel($Vol); $S.audio=@{muted=[HKVol]::GetMute();level=[math]::Round([HKVol]::GetLevel(),3)}; L "unmuted, volume $($S.audio.level)" }catch{ Err $S $null 'unmute_failed' $_.Exception.Message $null } }
    $S.wrapUpDone=$true; $S.wrapUpAt=Iso (Get-Date); $S.state='WAITING_NAS'
    if(-not $S.dryRun){ try{ Start-ScheduledTask -TaskName 'HKTV move to NAS' -ErrorAction Stop; L "kicked 'HKTV move to NAS' right after StreamFab quit" }catch{ L "could not kick move task: $($_.Exception.Message)" } } }
  foreach($e in @(AllEps $S | ? { $_.result -eq 'done' })){ NasCheck $S $e }
  $localFlow=$false; if(-not $S.dryRun){ if($S.localOnly){ $localFlow=$true } elseif(-not (NasUp)){ $localFlow=$true; $S.localOnly=$true; L "NAS OFFLINE at wrap-up - files stay on the laptop and are recorded for filing when home" } }
  $missing=@(AllEps $S | ? { $_.result -eq 'done' -and -not $_.nas.found })
  if($localFlow -or $missing.Count -eq 0 -or ((Get-Date)-(PD $S.wrapUpAt)).TotalMinutes -ge $NasWaitMin){
    if($missing.Count -and -not $localFlow){ Err $S $null 'nas_missing' ("not on NAS after $NasWaitMin min: " + (($missing | % { "show $(ShowNo $_) ep $($_.ep)" }) -join ', ')) $null }
    Vpn $S | Out-Null
    ClaimVpnOwnership $S 'wrap-up'
    if($S.vpnStartedByBatch -and $S.vpn.adapterUp -and -not $S.dryRun){ $d=VpnTask $S 'Disconnect'; $S.vpnDisconnect=$d; Vpn $S | Out-Null
      if($S.vpn.adapterUp){ L "wrap-up: FlyVPN still connected after disconnect ($($d.msg)); retrying once"; $d=VpnTask $S 'Disconnect'; $S.vpnDisconnectRetry=$d; Vpn $S | Out-Null }   # 27 Dec 2026: verify, retry once
      if($S.vpn.adapterUp){ L "WARNING wrap-up: FlyVPN is still connected after disconnect and one retry; disconnect it with 'HKTV VPN Disconnect'" } else { L "wrap-up: FlyVPN disconnected (started by this batch or its 'HKTV VPN Connect' task)" } }
    elseif($S.vpn.adapterUp){ L "FlyVPN was not started by this batch: leaving it connected" }
    $S.vpnNeedsDisconnect=[bool]($S.vpnStartedByBatch -and $S.vpn.adapterUp)
    if($localFlow -and -not $S.pendingRecorded){ try{ Pend-FinishBatch $S }catch{ L ('pending manifest error: ' + $_.Exception.Message); Err $S $null 'pending_manifest_error' ('could not record the local-only batch in the pending-filing manifest: ' + $_.Exception.Message) $null }; $S.pendingRecorded=$true; $S.renameDone=$true; $S.dramaFilingDone=$true }   # NAS offline: no rename/filing now; -FilePending does it when home
    if(-not $S.specialFilingDone){ try{ File-MappedShows $S }catch{ L ('specialshows filing error: ' + $_.Exception.Message) }; $S.specialFilingDone=$true }
    if(-not $S.renameDone){ try{ RenameBatchShows $S }catch{ L ('rename error: ' + $_.Exception.Message) }; $S.renameDone=$true }
    if(-not $S.dramaFilingDone){ $fd=$true; try{ $fd=FileDramaBatch $S }catch{ L ('drama filing error: ' + $_.Exception.Message); Err $S $null 'drama_filing_warning' ('drama filing error: ' + $_.Exception.Message) $null }; if($fd){ $S.dramaFilingDone=$true } else { return } }
    $S.state='DONE'; $S.doneAt=Iso (Get-Date); SyncView $S; $S.summary=@(AllShowsSummary $S); L ("LIST DONE: " + ($S.summary -join " | ") + " (FlyVPN still connected=$($S.vpnNeedsDisconnect))"); SetTask $false } }

function ParseListFile($path){ $shows=[Collections.Generic.List[object]]::new()
  foreach($ln in (Get-Content -LiteralPath $path -Encoding utf8)){ $ln=$ln.Trim(); if(-not $ln -or $ln.StartsWith('#')){ continue }
    $t=$null; if($ln -match '^(.*?)\s*\|\s*(.+)$'){ $t=$matches[2].Trim(); $ln=$matches[1].Trim() }
    $parts=$ln -split '\s+'; if($parts.Count -lt 2){ throw "bad list line (need: <url> <episodes> [| Title]): $ln" }
    $shows.Add(@($parts[0],$parts[1],$t)) }
  foreach($x in $shows){ ,$x } }
function ParseEps($t){ $o=@(); foreach($p in $t -split ','){ $p=$p.Trim(); if($p -match '^(\d+)-(\d+)$'){ $o+=[int]$matches[1]..[int]$matches[2] } elseif($p -match '^\d+$'){ $o+=[int]$p } }; $o }

# ---------- control commands ----------
if($FileDrama){ $yy=$Year; $why=''
  if(-not $yy){ if($ShowUrl){ $mt=Get-ProgrammeMeta $ShowUrl; if($mt.ok -and $mt.kind -eq 'drama' -and $mt.year){ $yy=$mt.year; "myTV SUPER: drama, prod_year $yy ($($mt.url))" } else { $why="not filed: kind=$($mt.kind) category=[$($mt.category)] years=[$($mt.years -join ',')] $($mt.why)" } } else { $why='need -Year <yyyy> or -ShowUrl <programme url>' } }
  if($why){ $why; exit 1 }
  $rs=Move-DramaFolder $FileDrama $yy ([bool]$DryRun); "$($rs.status): $($rs.msg)"; exit $(if($rs.status -in 'moved','dry'){0}else{1}) }   # manual: -FileDrama <show folder> (-Year yyyy | -ShowUrl <programme url>) [-DryRun]
if($RenameFolder){ Rename-ShowFolder $RenameFolder ([bool]$DryRun) 0 $null | % { $_ }; exit 0 }   # manual: -RenameFolder <show subfolder> [-DryRun]
if($ClearFailedOnly){   # manual: -ClearFailedOnly [-DryRun] [-Force]  removes (or with -DryRun only lists) leftover failed entries in StreamFab's Downloading list; quits StreamFab if this run launched it; restores mute/volume
  $old=Load; if($old -and -not (Terminal $old) -and -not $Force){ "A batch is active ($($old.batch), $($old.state)). Not touching StreamFab. Use -Force to run anyway."; exit 1 }
  $wasMuted=[HKVol]::GetMute(); $lvl=[HKVol]::GetLevel(); $launched=$false
  try{ [HKVol]::SetMute($true)
    if(-not (Get-Process StreamFab64 -ErrorAction SilentlyContinue)){ L "clear-failed-only: launching StreamFab"; Start-Process $SFExe; $launched=$true; Start-Sleep 45; SkipUpdater $null }
    $o=@(& pwsh -NoProfile -File "$Root\HKTV-ClearFailed.ps1" -LogPath $Log $(if($DryRun){'-ListOnly'})) | ? { "$_".Trim().StartsWith('{') } | select -Last 1
    if($o){ L "clear-failed-only$(if($DryRun){' (list only)'}): $o"; $o } else { L "clear-failed-only: no result"; "no result" } }
  finally{ if($launched){ $pp=Get-Process StreamFab64 -ErrorAction SilentlyContinue; if($pp){ $pp | % { $_.CloseMainWindow() | Out-Null }; for($i=0;$i -lt 15 -and (Get-Process StreamFab64 -ErrorAction SilentlyContinue);$i++){ Start-Sleep 2 }; if(Get-Process StreamFab64 -ErrorAction SilentlyContinue){ Stop-Process -Name StreamFab64 -Force } }; L "clear-failed-only: StreamFab quit" }
    [HKVol]::SetLevel($lvl); [HKVol]::SetMute($wasMuted) }
  exit 0 }
if($PendingList){ $M=Pend-Read; if(-not @($M.entries).Count){ "pending-filing manifest is empty ($PendF)" } else { "manifest: $PendF"; foreach($e in $M.entries){ "{0}  [{1}]  {2}  kind={3} year={4} files={5}  {6}" -f $e.id,$e.status,$e.title,$e.kind,$e.prodYear,@($e.localFiles).Count,$e.message } }; exit 0 }
if($FilePending){ $rc=0; try{ $rc=Invoke-FilePending }catch{ PL "FILE-PENDING ERROR: $($_.Exception.Message)"; $rc=1 }; exit $rc }   # NAS-offline catch-up: scheduled task 'HKTV file pending'
if($Status){ $S=Load; if($S){ SyncView $S; "{0}  state={1}  show {2}/{3}  current ep={4}  updated={5}  vpnStartedByBatch={6}  initiator={7}" -f $S.batch,$S.state,$(if($S.currentShow){$S.currentShow}else{1}),$(if($S.showTotal){$S.showTotal}else{1}),$S.currentEp,$S.updatedAt,$S.vpnStartedByBatch,$(if($S.initiator){$S.initiator}else{'IT Lead'})
  if($S.vpn){ "  vpn: ok=$($S.vpn.ok) country=$($S.vpn.country) adapterUp=$($S.vpn.adapterUp) ($($S.vpn.reason))" }
  $list=$(if($S.shows){$S.shows}else{@(@{index=1;title=$S.title;url=$S.showUrl;episodes=$S.episodes;state=''})})
  foreach($sh in $list){ $eps=@($sh.episodes); "  show {0}: {1}  [{2}]  {3}/{4} done, {5} on NAS  {6}" -f $sh.index,$sh.title,$sh.state,@($eps|?{$_.result -eq 'done'}).Count,$eps.Count,@($eps|?{$_.nas -and $_.nas.found}).Count,$sh.url
    $eps | % { "    ep {0}: {1} (attempts {2}) settingsOk={3} nas={4}" -f $_.ep,$_.result,$_.attempts,$_.settingsOk,($_.nas -and $_.nas.found) } }
  if($S.errors){ "errors:"; $S.errors | % { "  {0} show {1} ep {2} [{3}] {4}" -f $_.at,$_.show,$_.ep,$_.kind,$_.msg } } } else { "no batch" }; exit 0 }
if($CheckOnly){   # TVSeries duplicate check only (Angus 13 Dec 2026 6:11 PM PT): never starts a batch, never touches status.json or StreamFab
  $defs=@()
  if($ListFile){ if(-not (Test-Path -LiteralPath $ListFile)){ "List file not found: $ListFile"; exit 1 }; try{ $defs=@(ParseListFile $ListFile) }catch{ $_.Exception.Message; exit 1 } }
  else { if(-not $ShowUrl -or -not $Episodes){ "Need -ListFile, or -ShowUrl and -Episodes"; exit 1 }; $defs=@(,@($ShowUrl,$Episodes,$Title)) }
  if($defs.Count -eq 0){ "The list is empty"; exit 1 }
  $dup=Test-DramaOnTvSeries $defs; foreach($ln in $dup.lines){ $ln; L ("check-only: " + $ln) }
  if($dup.block){ "CHECK ONLY: would NOT start (exit $($dup.code))."; exit $dup.code }
  if($dup.offline -or -not (NasUp)){ "CHECK ONLY: would start (NAS OFFLINE - duplicate check skipped, saving locally)." } else { "CHECK ONLY: would start (no drama already on TVSeries)." }; exit 0 }
if($Start){  $old=Load; if($old -and -not (Terminal $old) -and -not $Force){ "A batch is active ($($old.batch), $($old.state)). Use -Stop first or -Force."; exit 1 }
  $defs=@()
  if($ListFile){ if(-not (Test-Path -LiteralPath $ListFile)){ "List file not found: $ListFile"; exit 1 }; try{ $defs=@(ParseListFile $ListFile) }catch{ $_.Exception.Message; exit 1 } }
  else { if(-not $ShowUrl -or -not $Episodes){ "Need -ListFile, or -ShowUrl and -Episodes"; exit 1 }; $defs=@(,@($ShowUrl,$Episodes,$Title)) }
  if($defs.Count -eq 0){ "The list is empty"; exit 1 }
  $nasOffStart=-not (NasUp -Fresh); $metas=@()
  if(-not $Force){ $dup=Test-DramaOnTvSeries $defs; foreach($ln in $dup.lines){ $ln; L $ln }; if($dup.block){ $m="NOT STARTED: TVSeries duplicate check blocked this batch (exit $($dup.code)). Nothing was changed."; $m; L $m; exit $dup.code }; $metas=@($dup.metas); if($dup.offline){ $nasOffStart=$true } }
  else { $m="TVSeries duplicate check skipped (-Force)"; $m; L $m }
  if($nasOffStart){ $m="NAS OFFLINE - duplicate check skipped, saving locally"; $m; L $m   # Angus 13 Dec 2026 6:41 PM PT: start anyway; files stay on the laptop until -FilePending files them
    if(-not $metas.Count){ $kk=0; foreach($d in $defs){ $kk++; $mt=Get-ProgrammeMeta ([string]$d[0]); $metas+=@{index=$kk;url=$mt.url;kind=$mt.kind;category=$mt.category;year=$mt.year;progId=$mt.progId;name=$mt.name} } } }
  $shows=@(); $k=0
  foreach($d in $defs){ $eps=ParseEps $d[1]; if($eps.Count -eq 0){ "No episodes in: $($d[0]) $($d[1])"; exit 1 }; $k++; $tt=$(if($d[2]){$d[2]}else{''})
    $shows += [ordered]@{index=$k;url=$d[0];title=$tt;state='pending';episodes=@($eps | % { [ordered]@{show=$k;ep=$_;url=$d[0];title=$tt;result='pending';attempts=0;startedAt=$null;finishedAt=$null;settingsOk=$null;dialogShot=$null;nas=$null} })} }
  if(-not $Name){ $Name=(Get-Date -Format 'yyyyMMdd-HHmm') }
  $S=[ordered]@{batch=$Name;initiator=$(if($Initiator){$Initiator}else{'IT Lead'});shows=$shows;showTotal=$shows.Count;currentShow=1;showUrl=$shows[0].url;title=$shows[0].title;dryRun=[bool]$DryRun;state='NEW';currentEp=$null;createdAt=(Iso (Get-Date));lastFinish=$null;errors=@();mutedOnce=$false;wrapUpDone=$false;vpnNeedsDisconnect=$null;vpnStartedByBatch=$false;vpnStartDone=$false;localOnly=$nasOffStart;nasOfflineStart=$nasOffStart;
    episodes=@($shows[0].episodes)}
  if($DryRun){ $sd="$Dir\dry"; New-Item -ItemType Directory "$sd\Temp","$sd\NAS" -Force | Out-Null; if(-not (Test-Path "$sd\StreamFab.log")){ Set-Content "$sd\StreamFab.log" '' }
    $S.sim=@{log="$sd\StreamFab.log";tmp="$sd\Temp";nas="$sd\NAS";shot=$SimShot;failLeft=$SimFail;vpnOff=[bool]$SimVpnOff;country=$SimCountry} }
  if($DestDir){ $S.destDirOverride=$DestDir; L "destination override: $DestDir" }
  L ("=== START batch $Name : " + (($shows | % { "show $($_.index) $($_.title) $($_.url) ep " + (($_.episodes | % ep) -join ',') }) -join ' ; ') + " dryRun=$([bool]$DryRun)"); Save $S
  try{ Save-DestBefore $S; Save $S }catch{ L "WARNING: could not snapshot existing DRM MPD show folders: $($_.Exception.Message)" }   # numnames 16 Dec 2026
  if($nasOffStart -and -not $DryRun){ try{ Pend-AddShows $S $metas; L "pending-filing manifest: $(@($S.shows).Count) show(s) recorded ($PendF)" }catch{ L "WARNING: pending-filing manifest write failed: $($_.Exception.Message)" } }
  SetTask $true; try{ Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop }catch{ L "could not kick task: $($_.Exception.Message)" }
  "Started batch $Name ($($shows.Count) show(s), $(@(AllEps $S).Count) episodes). Check: HKTV-Batch.ps1 -Status$(if($nasOffStart){' (NAS offline: saving locally, filing pending)'})"; exit 0 }
if($Stop){ $S=Load; SetTask $false; if($S -and -not (Terminal $S)){ $S.state='STOPPED'; $S.stoppedAt=Iso (Get-Date); L "=== STOPPED by command"
    if($WrapUp -and -not $S.dryRun){ Get-Process StreamFab64 -ErrorAction SilentlyContinue | Stop-Process -Force; [HKVol]::SetMute($false); [HKVol]::SetLevel($Vol); L "stop wrap-up: StreamFab quit, unmuted at 30%" }
    Save $S }; "Stopped. Task disabled."; exit 0 }
if($Resume){ $S=Load; if($S -and $S.state -in 'NEEDS_HELP','STOPPED','WAITING_VPN'){ @(AllEps $S) | ? { $_.result -in 'failed','starting','downloading' } | % { $_.result='pending'; $_.attempts=0 }; $S.state='RESUMED'; if($S.shows){ $nx=@(AllEps $S | ? { $_.result -eq 'pending' }) | select -First 1; if($nx){ $S.currentShow=$nx.show } }; L "=== RESUMED"; try{ Vpn $S | Out-Null; ClaimVpnOwnership $S 'resume' }catch{ L "resume: VPN ownership check failed: $($_.Exception.Message)" }; Save $S; SetTask $true; Start-ScheduledTask -TaskName $TaskName; "Resumed." } else { "Nothing to resume." }; exit 0 }

# ---------- scheduled tick ----------
$mtx=[System.Threading.Mutex]::new($false,'Global\HKTVBatchRunner'); $got=$false
try{ $got=$mtx.WaitOne(0) }catch [System.Threading.AbandonedMutexException]{ $got=$true }
if(-not $got){ L "tick skipped: another run holds the lock"; exit 0 }
try{
  $S=Load
  if(-not $S -or (Terminal $S)){ if($S -and $S.state -eq 'DONE'){ SetTask $false }; exit 0 }
  $S.runnerPid=$PID
  Tick $S
  Save $S
  if($S.state -eq 'DONE' -and $S.localOnly -and -not $S.pendingKicked){ $S.pendingKicked=$true; Save $S; try{ Start-ScheduledTask -TaskName $PendTask -ErrorAction Stop; L "kicked '$PendTask'" }catch{ L "could not kick '$PendTask': $($_.Exception.Message)" } }   # no-op until the NAS is reachable
} catch { L "TICK EXCEPTION: $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)"; try{ Err $S $S.currentEp 'runner_exception' $_.Exception.Message $null; Save $S }catch{} }
finally { $mtx.ReleaseMutex(); $mtx.Dispose() }
