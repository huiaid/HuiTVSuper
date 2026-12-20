$ErrorActionPreference='Stop'
$name='HKTV file pending'
if(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue){ "task already exists: not changed"; exit 0 }
$user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
$act=New-ScheduledTaskAction -Execute 'C:\WINDOWS\system32\conhost.exe' -Argument '--headless "C:\Program Files\PowerShell\7\pwsh.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1" -FilePending'
$t1=New-ScheduledTaskTrigger -AtLogOn -User $user
$t2=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes 30)
$cls=Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
$t3=New-CimInstance -CimClass $cls -ClientOnly
$t3.Enabled=$true; $t3.Delay='PT1M'
$t3.Subscription='<QueryList><Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"><Select Path="Microsoft-Windows-NetworkProfile/Operational">*[System[Provider[@Name=''Microsoft-Windows-NetworkProfile''] and EventID=10000]]</Select></Query></QueryList>'
$set=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 6)
$pr=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $name -Action $act -Trigger @($t1,$t2,$t3) -Settings $set -Principal $pr -Description 'NAS-offline catch-up (IT Lead, 13 Dec 2026): HKTV-Batch.ps1 -FilePending. Files batches saved locally while the NAS was offline. No-op when the manifest has no pending entry, the NAS is unreachable, a batch is active or StreamFab is running.' | Out-Null
$x=Get-ScheduledTask -TaskName $name
"registered: " + $x.TaskName + " state=" + $x.State + " user=" + $x.Principal.UserId + " " + $x.Principal.LogonType + " " + $x.Principal.RunLevel
$x.Triggers | % { $_.CimClass.CimClassName + " rep=" + $_.Repetition.Interval + " delay=" + $_.Delay }
(Get-ScheduledTaskInfo -TaskName $name).NextRunTime
