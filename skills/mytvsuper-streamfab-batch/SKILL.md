---
name: "mytvsuper-streamfab-batch"
description: "Use when Angus asks for a myTV SUPER show or drama download (\"MyTVSuper <name> [episodes]\", a mytvsuper.com link, or a folder screenshot plus a myTV SUPER request) to run on the Angus-SWIFT laptop with StreamFab via HKTV-Batch.ps1: NAS check, one unmonitored batch, Gemma watcher alerts, then myTV-named filing and cleanup."
---
# myTV SUPER StreamFab batch (IT Lead / IT Worker)

Full detail and troubleshooting: /home/box/agent-data/household/streamfab-batch-handover.md (myTV SUPER sections at the top: Commands, Angus's rules, Alerts, Troubleshooting). Machine: Angus-SWIFT laptop (214d6431-22e7-4766-a1ee-557252ef5fce), pwsh 7 as `pwsh -NoProfile -Command '...'`. Never AngusUltimatePC. Script: `C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1` (myTV SUPER only; ViuTV uses viutv-streamfab-batch). Repo: huiaid/HuiTVSuper. No software installs; no NAS/Plex changes beyond filing the requested episodes.

## 1. Resolve the request
1. Find the programme on mytvsuper.com (tc/programme/<slug>_<id>). If several match, ask Angus to pick. All aired episodes unless he names some.
2. Destination: a folder screenshot wins (X: = \\HuiNAS\SpecialTVShows from SWIFT; \\192.168.1.88 gives Access denied). A show already in `swift/mytvsuper-specialshows-map.json` files into its SpecialShows folder; add a new map entry when Angus wants a new SpecialShows folder (push the map change). Otherwise the script defaults (shows -> \\HuiNAS\Movies\HKTV\DRM MPD\<show>\, dramas -> \\HuiNAS\TVSeries\<year>\<title>\).
3. NAS check FIRST: list the destination (and DRM MPD\<show>) and skip episodes already there. Note the naming already in a non-empty folder; if it differs from myTV naming, ask Angus which to use.

## 2. Start (one run, one message to Angus)
1. `HKTV-Batch.ps1 -Status` (and ViuTV-Runner -Status). If any batch is active and you didn't start it, leave it and report. One batch at a time.
2. Start the whole set as ONE job: `-Start -ShowUrl <url> -Title "<title>" -Episodes "a-b" -Initiator "<IT Lead|IT Worker>" [-Name x]`, or `-Start -ListFile <file>` for several shows. The script mutes audio, connects FlyVPN HK if needed (records vpnStartedByBatch), launches StreamFab, signs in (credential HKTV-myTVSUPER, profile "Yau Pung"), clears failed/leftover rows, and downloads one episode at a time with a fresh MPD key, highest resolution, every audio and every subtitle.
3. Turn on the Mac mini Gemma watcher (`~/Projects/streamfab-watch/watchctl.sh on`); it alerts the initiator on PROBLEM and DONE. Send Angus one start line, record the plan in your task, then END. No polling, no progress notes.

## 3. On an alert
- Look it up in the runbook Troubleshooting section and fix it; escalate to IT Lead (SendToAgent) only if you can't, with batch, episode, alert kind and what you tried.
- To stop: `-Stop` only disables the runner task; a tick already running keeps going. Also run `schtasks /end /tn "HKTV batch runner"` and confirm no HKTV-Batch process is left before changing anything.
- Subtitle offered 1+ but ticked 0 (combo None, OPTIONS NOT VERIFIED, start code 8) is a script problem, fixed in HKTV-Batch.ps1 on 26 Dec 2026; if it comes back, check the runbook and repo history. "Offered 0" is a show with no subtitles and is fine.
- StreamFab updater: press "Skip this version" only. Never Update Now or Cancel (updating is an install that needs Angus's OK). If only Update Now/Cancel are shown, leave it alone.
- Close ad overlays with 關閉 or X only.

## 4. Wrap-up (after DONE)
1. The batch usually files and verifies itself; confirm it. Every episode in the destination named `NN - <StreamFab default title>.mp4` (2 digits, 3 past 99), e.g. `01 - 第1集 街市趣劇 - BANG BANG 咁嘅聲 - myTV SUPER線上看.mp4`. Never overwrite (clash -> -1/-2). Sizes match the download record.
2. Clear only failed/leftover Downloading rows, never the Downloaded history.
3. StreamFab quit (`Get-Process StreamFab*` empty), unmuted at 30%, FlyVPN disconnected only if this batch connected it.
4. HKTV batch runner task disabled, the watcher job disabled, per-batch temp files and alert screenshots deleted.
5. Any script change: .bak backup first, push to huiaid/HuiTVSuper with README updated.
6. One finish message to Angus: show, episodes filed, example name, anything skipped or failed. Report to CEO.

Keep each helper run under about 35 minutes.
