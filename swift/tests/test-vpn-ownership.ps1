param([string]$src='C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1')   # offline test of the VPN ownership logic; touches no VPN, StreamFab or status.json
$ErrorActionPreference='Stop'
# usage: pwsh -NoProfile -File test-vpn-ownership.ps1 [-src <HKTV-Batch.ps1>]
$ast=[System.Management.Automation.Language.Parser]::ParseFile($src,[ref]$null,[ref]$null)
foreach($n in 'Iso','PD','VpnTaskConnectedAt','ClaimVpnOwnership'){ $f=$ast.Find({$args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq $n},$true); . ([scriptblock]::Create($f.Extent.Text)) }
$VpnStateF=Join-Path ([IO.Path]::GetTempPath()) 'hktv-test-vpn-state.json'
$script:log=@(); function L($m){ $script:log += $m }
function SetState($t){ if($t){ @{server='164';connectedAt=$t} | ConvertTo-Json -Compress | Set-Content $VpnStateF -Encoding utf8 } elseif(Test-Path $VpnStateF){ Remove-Item $VpnStateF } }
$pass=0; $fail=0
function Check($name,$got,$want){ if([bool]$got -eq [bool]$want){ $script:pass++; "PASS $name (owned=$([bool]$got))" } else { $script:fail++; "FAIL $name (owned=$([bool]$got), want $want)" } }
function NewS($created,$up,$flag=$false,$atStart=$null,$dry=$false){ $s=@{createdAt=$created;vpn=@{adapterUp=$up};vpnStartedByBatch=$flag;dryRun=$dry}; if($atStart){ $s.vpnStateAtStart=$atStart }; $s }

SetState '2026-12-27T00:13:49'; $S=NewS '2026-12-26T23:13:01-08:00' $true; ClaimVpnOwnership $S 'resume'; Check 'fox1978: task connected after start, before -Resume -> owned' $S.vpnStartedByBatch $true
SetState '2026-12-27T00:13:49'; $S=NewS '2026-12-26T23:13:01-08:00' $true; ClaimVpnOwnership $S 'wrap-up'; Check 'fox1978 without baseline field -> owned' $S.vpnStartedByBatch $true
SetState '2026-12-26T18:02:41'; $S=NewS '2026-12-26T18:31:04-08:00' $true $false '2026-12-26T18:02:41'; ClaimVpnOwnership $S 'tick'; Check 'already connected before start -> not owned' $S.vpnStartedByBatch $false
SetState '2026-12-26T18:02:41'; $S=NewS '2026-12-26T18:31:04-08:00' $true; ClaimVpnOwnership $S 'wrap-up'; Check 'already connected before start, no baseline -> not owned' $S.vpnStartedByBatch $false
SetState '2026-12-26T19:10:00'; $S=NewS '2026-12-26T18:31:04-08:00' $true $false '2026-12-26T18:02:41'; ClaimVpnOwnership $S 'tick'; Check 'dropped and task reconnected during batch -> owned' $S.vpnStartedByBatch $true
SetState '2026-12-27T00:13:49'; $S=NewS '2026-12-26T23:13:01-08:00' $false; ClaimVpnOwnership $S 'wrap-up'; Check 'adapter down -> not claimed' $S.vpnStartedByBatch $false
SetState $null; $S=NewS '2026-12-26T23:13:01-08:00' $true; ClaimVpnOwnership $S 'wrap-up'; Check 'no vpn-state.json -> not claimed' $S.vpnStartedByBatch $false
SetState '2026-12-27T00:13:49'; $S=NewS '2026-12-26T23:13:01-08:00' $true $false $null $true; ClaimVpnOwnership $S 'tick'; Check 'dry run -> not claimed' $S.vpnStartedByBatch $false
SetState '2026-12-26T18:02:41'; $S=NewS '2026-12-26T23:13:01-08:00' $true $true; $n=$script:log.Count; ClaimVpnOwnership $S 'tick'; Check 'already owned stays owned' $S.vpnStartedByBatch $true; Check 'already owned: no new log line' ($script:log.Count -eq $n) $true
SetState '2026-12-26T20:34:06'; $S=NewS '2026-12-26T23:13:01-08:00' $true $false $null; ClaimVpnOwnership $S 'wrap-up'; Check 'connected not by the task (old connectedAt) -> not owned' $S.vpnStartedByBatch $false

$w=$ast.Find({$args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'WrapUpPhase'},$true).Extent.Text -split "`n"
$needle='    Vpn ' + '$S | Out-Null'
$i0=($w | Select-String -SimpleMatch $needle | select -First 1).LineNumber
$i1=($w | Select-String -SimpleMatch 'vpnNeedsDisconnect=' | select -First 1).LineNumber
$block=($w[($i0-1)..($i1-1)] -join "`n")
"--- wrap-up block lines $i0..$i1 extracted"
$script:calls=0; $script:results=@()
function VpnTask($S,[string]$which){ $script:calls++; $ok=$script:results[$script:calls-1]; if($ok){ $S.vpn=@{adapterUp=$false} }; @{ran=$true;ok=$ok;msg="mock $which ok=$ok"} }
function Vpn($S){ [bool]$S.vpn.adapterUp }
function RunWrap($S){ $script:calls=0; $script:log=@(); . ([scriptblock]::Create($block)); [pscustomobject]@{calls=$script:calls;up=$S.vpn.adapterUp;needs=$S.vpnNeedsDisconnect;log=($script:log -join ' || ')} }
SetState '2026-12-27T00:13:49'
$script:results=@($true); $S=NewS '2026-12-26T23:13:01-08:00' $true; $r=RunWrap $S; Check 'wrap-up fox1978: disconnect called once, now down' ($r.calls -eq 1 -and -not $r.up -and -not $r.needs) $true; "   log: $($r.log)"
$script:results=@($false,$true); $S=NewS '2026-12-26T23:13:01-08:00' $true; $r=RunWrap $S; Check 'wrap-up: first disconnect fails, retry succeeds' ($r.calls -eq 2 -and -not $r.up) $true; "   log: $($r.log)"
$script:results=@($false,$false); $S=NewS '2026-12-26T23:13:01-08:00' $true; $r=RunWrap $S; Check 'wrap-up: both fail -> warning, still up' ($r.calls -eq 2 -and $r.up -and $r.needs -and $r.log -match 'WARNING') $true; "   log: $($r.log)"
$script:results=@($true); SetState '2026-12-26T18:02:41'; $S=NewS '2026-12-26T18:31:04-08:00' $true $false '2026-12-26T18:02:41'; $r=RunWrap $S; Check 'wrap-up: VPN up since before start -> left connected, no disconnect' ($r.calls -eq 0 -and $r.up -and $r.log -match 'leaving it connected') $true; "   log: $($r.log)"
$script:results=@($true); $S=NewS '2026-12-26T23:13:01-08:00' $true $true; $r=RunWrap $S; Check 'wrap-up: batch connected it itself -> disconnected' ($r.calls -eq 1 -and -not $r.up) $true
$script:results=@($true); $S=NewS '2026-12-26T23:13:01-08:00' $false $true; $r=RunWrap $S; Check 'wrap-up: owned but already down -> no disconnect call' ($r.calls -eq 0) $true
if(Test-Path $VpnStateF){ Remove-Item $VpnStateF }
"RESULT pass=$pass fail=$fail"
if($fail){ exit 1 }
