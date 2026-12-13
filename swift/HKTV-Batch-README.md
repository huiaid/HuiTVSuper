# StreamFab myTV SUPER batch (IT Lead, 10 Dec 2026)

Parts:
- Angus-SWIFT: C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1 (runner), HKTV-Next.ps1 (starts one episode; backup HKTV-Next.ps1.bak-20261210),
  HKTV-Move.ps1 (task "HKTV move to NAS", unchanged). Runner files: C:\Users\Angus Hui\Scripts\HKTV-Batch\ (status.json, runner.log, dlg-<batch>-ep<N>.png).
  Scheduled task "HKTV batch runner": every 2 min, hidden (conhost --headless pwsh), Interactive as Angus Hui, runs on battery. DISABLED when idle.
- Shared status: \\HuiNAS\Backup\TMP\HKTV-batch-status.json and HKTV-batch-dlg-ep<N>.png (Mac mini: /Volumes/Backup/TMP, mounted with the saved keychain login).
- Mac mini: /Users/process/Projects/streamfab-watch/ (watch.py, watchctl.sh, alerts.jsonl, watch.log, state.json, shots/).
  launchd agent com.huicapital.streamfab-watch (every 4 min). Idle = ~/Library/LaunchAgents/com.huicapital.streamfab-watch.plist.disabled, not loaded.

## Start a batch (FlyVPN on Hong Kong first, unless the laptop is physically in Hong Kong)
SWIFT:  pwsh -File "C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1" -Start -ShowUrl "<episode page URL>" -Title "悠長假期 (雙語版)" -Episodes "12-20"
Mac:    ~/Projects/streamfab-watch/watchctl.sh on
VPN (Angus, 10 Dec 2026): before each episode the runner checks the public IP country. A public IP in HK is OK even with no tap0901 adapter (laptop in Hong Kong), and then "HKTV VPN Connect" is not started. Otherwise it tries "HKTV VPN Connect" (at most every 15 min) and waits/alerts if still not HK.
status.json has vpnStartedByBatch: true only if this batch's own "HKTV VPN Connect" succeeded. At wrap-up, "HKTV VPN Disconnect" runs only when vpnStartedByBatch is true; a VPN Angus started himself is left alone. vpn.reason in status.json says why the check passed.
(-Episodes takes "6-11" or "6,8,10-11"; add -Name <x> to name the batch; add -DryRun for a fake run with no StreamFab.)

## Check / stop / resume
SWIFT:  ... HKTV-Batch.ps1 -Status
SWIFT:  ... HKTV-Batch.ps1 -Stop            (disables the task; a download already running in StreamFab keeps going)
SWIFT:  ... HKTV-Batch.ps1 -Stop -WrapUp    (also quits StreamFab, unmutes, volume 30%)
SWIFT:  ... HKTV-Batch.ps1 -Resume          (after NEEDS_HELP: retries the failed episode)
Mac:    ~/Projects/streamfab-watch/watchctl.sh off | status

## What it does
Mute -> one episode at a time (3 start tries, each reloads the page) -> next one as soon as StreamFab logs sig_downloadFinished.
Flags: VPN not on HK, start failed 3x (state NEEDS_HELP), stuck (no temp growth 10 min), StreamFab crashed, wrong settings
(log: VideoSelectionFacts highest offered vs chosen, all audio; Gemma reads the dialog screenshot), file not on NAS 30 min after finish.
End: quit StreamFab, unmute at 30%, run "HKTV VPN Disconnect" only if vpnStartedByBatch is true, wait up to 45 min for NAS moves, DONE, task disables itself.
The Mac watcher writes one JSON line per problem plus one DONE to alerts.jsonl, then turns itself off. Dry-run batches write alerts-dryrun.jsonl instead.

## Multi-show list (added 10 Dec 2026)
List file: one show per line,  <url> <episodes> [| Title]   (episodes like 12-20, 1,3,5 or 1-3,7; # lines and blank lines ignored).
Without "| Title" the episode links are matched by "第 N 集" alone.
Start a list:   pwsh -File "C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1" -Start -ListFile "C:\Users\Angus Hui\Scripts\HKTV-list.txt"
Then on the Mac:  ~/Projects/streamfab-watch/watchctl.sh on
-ShowUrl/-Title/-Episodes still works as a one-show list.
Shows run in order, one episode at a time. VPN is connected once at the start (unless the public IP is already HK); the per-episode HK check and recovery stay.
Wrap-up (quit StreamFab, unmute 30%, disconnect VPN only if vpnStartedByBatch, wait for NAS moves, confirm every file of every show) runs only after the LAST show's last episode.
status.json: shows[] (index,url,title,state,done,total,onNas,episodes[]), currentShow, showTotal. -Status prints show index/total and per-show progress.
-Resume continues from the first unfinished episode, including mid-list.
Mac watcher: exactly one DONE alert for the whole list, with a per-show summary. Alert lines add a "show" field (schema otherwise unchanged).

## Ad overlays
HKTV-Next calls HKTV-Overlay.ps1 after the show page loads and after opening an episode. It closes 關閉 / Close / X overlays via UIA, then Windows OCR, then a pixel fallback
(the laptop's OCR only has English, so it cannot read 關閉). It never clicks 開啟. After 4 tries still blocked: exit 7, ALERT overlay_blocking with a screenshot.
