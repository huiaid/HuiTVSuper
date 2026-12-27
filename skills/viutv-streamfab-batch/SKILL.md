---
name: viutv-streamfab-batch
description: >-
  Use when Angus asks for a ViuTV show or drama download ("ViuTV <name>
  [episodes]", a viu.tv link, or a folder screenshot plus a ViuTV request) to
  run on the Angus-SWIFT laptop with StreamFab: one episode at a time via the
  ViuTV runner (fresh MPD key each), automated viu.tv sign-in, run unmonitored,
  then file/rename in one wrap-up.
---
# ViuTV StreamFab batch (IT Lead / IT Worker)

Full detail and troubleshooting: /home/box/agent-data/household/streamfab-batch-handover.md (sections "ViuTV dramas and shows", ViuTV watcher, one-at-a-time runner, viu.tv sign-in, "Run unmonitored", "Destination from a screenshot"). Machine: Angus-SWIFT laptop (214d6431-22e7-4766-a1ee-557252ef5fce), pwsh as `pwsh -NoProfile -Command '...'`. Never AngusUltimatePC. HKTV-Batch.ps1 / HKTV-Next.ps1 are myTV SUPER only: do not use them for ViuTV.

## 1. Resolve the request
1. Search viu.tv for the name; if more than one programme matches, ask Angus to pick. All aired episodes unless he names some. Collect each episode's page slug.
2. Destination: if he sent a folder screenshot, that folder (X: = \\192.168.1.88\SpecialTVShows; SWIFT drives T Music, U Backup, V Anime, W Photo, X SpecialTVShows, Y Movies, Z TvSeries; ask if a letter is unknown). Otherwise drama -> Z:\<prod_year>\<title>\NN.mp4, show -> Y:\HKTV\DRM MPD\<show>\. From SWIFT, \\192.168.1.88\SpecialTVShows gives "Access denied": use \\HuiNAS\SpecialTVShows (same share as X: on Angus's PC).
3. List the destination: skip episodes already there. For a drama, check TVSeries (all years) first; if it exists, tell Angus and wait. If the destination is non-empty, note its naming convention (e.g. "TVBOXNOW ViuTV Chill Club EP<n>.mp4"); empty folder = 01.mp4, 02.mp4 ... (3 digits past 99) for dramas and shows (Angus 16 Dec 2026 11:01 PM PT, "01,02,03,… in general").

## 2. Start (one run)
1. `HKTV-Batch.ps1 -Status` and `ViuTV-Runner.ps1 -Status`: if any batch is active, stop and report. One batch at a time.
2. Mute ALL audio output devices. Connect FlyVPN Hong Kong (Start-ScheduledTask "HKTV VPN Connect") unless the public IP is already HK; record that this batch connected it.
3. Launch StreamFab (maximize). Updater dialog -> "Skip this version". Failed/leftover rows in the Downloading list are cleared automatically by the runner on its first tick (before the first episode); to clear or check by hand: `ViuTV-Runner.ps1 -ClearFailed [-DryRun]`. Clear ONLY failed/leftover rows, never the Downloaded history.
4. Sign-in is automated: `ViuTV-Runner.ps1 -SignIn` uses the saved login in Windows Credential Manager target HKTV-ViuTV. Stop and report on any code, captcha or unknown screen. Never sign out.
5. Write the list file (lines `label ;; url ;; regex ;; ep#`), enable the "ViuTV runner" and "ViuTV status" scheduled tasks, then `ViuTV-Runner.ps1 -Start -Name <batch> -Initiator <bot> -ListFile <file> [-Dest <dir>]`. The runner downloads ONE episode at a time (open MAIN page, wait for orange MPD button, fresh key, highest resolution, every audio and subtitle, download, then the next). Never queue all episodes at once: keys expire.
6. The Mac mini ViuTV watcher (`/Users/process/Projects/viutv-watch`, launchd com.huicapital.viutv-watch) alerts the initiator on problems and DONE. Write the plan (episodes, slugs, destination, naming pattern, VPN-connected-by-batch flag) to the task body, then END. Do not poll or watch downloads.

## 3. Wrap-up (only after the watcher's DONE or problem alert)
1. Problem alert: fix per the runbook Troubleshooting section; the initiator escalates to IT Lead only if it can't.
2. File each finished file with `C:\Users\Angus Hui\Scripts\ViuTV-File.ps1 -Source -DestDir -NewName` (verifies bytes, never overwrites, removes source after). Naming: empty destination -> -NewName 01.mp4, 02.mp4 ...; non-empty -> the folder's existing convention. Never overwrite. Run it from a .ps1 file, not an inline command, when names contain Chinese. The HKTV move-to-NAS task may already have moved files to Y:\HKTV\DRM MPD; look there too.
3. Before quitting StreamFab, clear failed/leftover Downloading rows if any remain: `ViuTV-Runner.ps1 -ClearFailed` (the runner also does this when all items end; a failure is only a warning). Then quit StreamFab, confirm `Get-Process StreamFab*` returns nothing (stop it if not). Remove HKCU Run value "YouTubeToMP3" if present.
4. Unmute to 30%. Disconnect FlyVPN only if this batch connected it.
5. `ViuTV-Batch-Register.ps1 -Clear`, `ViuTV-Runner.ps1 -Stop`, disable the "ViuTV runner" and "ViuTV status" tasks.
6. Delete only per-batch temp files (keep the permanent scripts). Report to Angus: episodes filed, sizes, any skipped/failed; report results to CEO.

Note: ViuTV MP4s usually have no separate subtitle stream (subs are often burned into the picture).

Keep each helper run under ~35 minutes.
