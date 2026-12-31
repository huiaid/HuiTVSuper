# hui-home-scripts

Backup of Angus Hui's home automation scripts, staged 12 Dec 2026 (PT), so they are not lost if a laptop fails.

It holds:

- the myTV SUPER / StreamFab batch download scripts on the **Angus-SWIFT** laptop,
- the ViuTV / StreamFab scripts on the **Angus-SWIFT** laptop and the separate **ViuTV watcher** on the **Mac mini** (added 16 Dec 2026),
- the **Gemma StreamFab watcher** on the **Mac mini**,
- other IT scripts on the Mac mini (Yahoo mail pull, local Gemma jobs, remote-access checks, captcha helpers, WhatsApp watcher/health, HuiVM weekly sync, Tesla OAuth callback),
- the Windows scheduled-task definitions used by the batch, exported as XML.

**Secrets are NOT in this repository.** See [Secrets](#secrets) below.

## Machines

| Machine | Role | Paths |
|---|---|---|
| Angus-SWIFT laptop (Windows, PowerShell 7) | Runs StreamFab and the download batch | `C:\Users\Angus Hui\Scripts\`, FlyVPN helper in `C:\ProgramData\HKTV\` |
| Mac mini (Anguss-Mac-mini.local, user `process`) | Gemma watcher for the batch; daily mail/Messages pulls and other IT jobs | `/Users/process/Projects/...`, `/Users/process/VMSync/...`, `/Users/process/Library/LaunchAgents/` |
| HuiNAS | Stores the downloads | `\\HuiNAS\Movies\HKTV\DRM MPD\`, `\\HuiNAS\TVSeries\`, status mirror `\\HuiNAS\Backup\TMP\` |
| AngusUltimatePC | Not part of this repository (only Chrome Remote Desktop on/off is allowed there) | — |

## Layout

```
swift/                      Scripts folder of the Angus-SWIFT laptop (C:\Users\Angus Hui\Scripts)
swift/HKTV-Batch/           example -ListFile inputs (batch lists)
swift/Anime-StreamFab/      anime StreamFab notes and parse check (C:\Users\Angus Hui\Scripts\Anime-StreamFab)
swift/ProgramData-HKTV/     FlyVPN helper and its one-time admin setup (C:\ProgramData\HKTV)
windows-tasks/              scheduled tasks on Angus-SWIFT, exported as XML (UTF-16, as schtasks writes them)
mac-mini/streamfab-watch/   Gemma StreamFab watcher (/Users/process/Projects/streamfab-watch)
mac-mini/viutv-watch/       separate ViuTV watcher (/Users/process/Projects/viutv-watch)
mac-mini/launchd/           launchd plists (~/Library/LaunchAgents)
mac-mini/yahoo-mail/        Yahoo IMAP pull and Messages pull
mac-mini/local-ai/          local Gemma/Ollama jobs: mail triage, receipt scan, remote-access checks, WhatsApp shadow
mac-mini/captcha-common/    captcha messenger helpers (192.168.1.76:5000)
mac-mini/captcha-messenger/ captcha messenger service scripts
mac-mini/mini-health/       Mac mini health logger
mac-mini/whatsapp-watcher/  read-only WhatsApp watcher
mac-mini/whatsapp-health/   WhatsApp relay health check
mac-mini/vmsync/            weekly HuiVM -> HuiVM-Mac sync (/Users/process/VMSync)
mac-mini/tesla/             Tesla Fleet API OAuth callback helper
```

## Swift: myTV SUPER / StreamFab batch

| File | What it does |
|---|---|
| `HKTV-Batch.ps1` | Main runner. The scheduled task "HKTV batch runner" calls it with no arguments every 2 minutes (one "tick"). Controls the whole batch from start to wrap-up. |
| `HKTV-Next.ps1` | Starts one episode in StreamFab: opens the show page, finds the episode, sets the download options, checks them, clicks Download Now. Called by the runner. |
| `HKTV-Move.ps1` | Scheduled task "HKTV move to NAS" (every 10 min). Moves finished files from StreamFab's output folder to `\\HuiNAS\Movies\HKTV\DRM MPD\<show title>\`. |
| `HKTV-Login.ps1` | myTV SUPER sign-in helper in StreamFab's browser. `-DetectOnly` (read-only), `-LoginTest`, `-Relogin` (only if signed out). Reads the login from Windows Credential Manager `HKTV-myTVSUPER`. |
| `HKTV-Popups.ps1` | Closes stray pop-up windows by close / X / Later / Skip only. Never accepts, installs, updates or signs in. |
| `HKTV-Overlay.ps1` | Closes full-page ad overlays (關閉 / Close / X). Never clicks 開啟. `-Probe` reports only. |
| `HKTV-Updater.ps1` | If the StreamFab Updater dialog appears, clicks only "Skip this version". If that button is missing, minimizes the dialog instead. `-Probe` reports only. |
| `HKTV-Watch.ps1` | Early (10 Dec) queue watcher, replaced by HKTV-Batch.ps1. Kept for history. |
| `Save-MyTVSuper-Cred.ps1` | Asks Angus for the myTV SUPER login and saves it as Credential Manager generic credential `HKTV-myTVSUPER`. Run with `powershell -ExecutionPolicy Bypass -File`. |
| `ProgramData-HKTV/FlyVPN-Control.ps1` | Live FlyVPN helper (v6): `-Action Connect \| Disconnect \| Status \| Diagnose`. Connect/Disconnect/Diagnose run elevated through the "HKTV VPN ..." tasks. |
| `FlyVPN-Control.new.ps1` | Older v4 copy of the FlyVPN helper, left in the Scripts folder. Not the live one. |
| `ProgramData-HKTV/Setup-Admin.ps1` | One-time admin setup: locks `C:\ProgramData\HKTV` and registers the three "HKTV VPN ..." tasks. |
| `cap.ps1`, `click.ps1`, `ep.ps1`, `expand.ps1`, `gourl.ps1`, `invoke.ps1`, `restore.ps1`, `settext.ps1`, `uia.ps1` | Small UI Automation / screenshot helpers from the first StreamFab tests on 10 Dec 2026. |
| `HKTV-Batch-README.md` | Original batch notes from 10 Dec 2026 (partly out of date; the current rules are below). |
| `HKTV-list.txt`, `HKTV-Batch/peak-tvb94-list*.txt` | Example batch list files. |
| `HKTV-Queue.txt`, `HKTV-State.txt` | Leftover state files of the early HKTV-Watch.ps1. |
| `HKTV-DownloadedList.ps1` | Read-only inventory of StreamFab's Downloaded tab (13 Dec 2026). Does not delete history. |
| `HKTV-Batch/register-filepending-task.ps1` | Registers the HKTV file pending task that files batches saved locally while the NAS was offline (13 Dec 2026). |
| `HKTV-Batch/file-zhouxing-20261216-2148.ps1` | One-off wrap-up that filed the 一周星星 batch of 16 Dec 2026 into SpecialTVShows. |
| `ViuTV-Daily-Audio.ps1`, `ViuTV-Daily-Q.ps1`, `ViuTV-Daily-S.ps1`, `ViuTV-Daily-Start.ps1`, `ViuTV-Daily-VPN.ps1` | One-off helpers from the 18 Dec 2026 ViuTV daily retry (mute/check audio, status, start, VPN check). |
| `Anime-StreamFab-Runner.ps1` | Anime download runner for StreamFab (Netflix first, Crunchyroll fallback), added 20 Dec 2026. |
| `Anime-File-To-Plex.ps1` | Files finished anime downloads into the matching Plex/NAS Anime folder, keeping that folder's existing filename format. |
| `Save-AnimeCreds.ps1` | Asks for a Netflix or Crunchyroll login and saves it in Windows Credential Manager. The password is not stored in this repository. |
| `Anime-StreamFab/README.md`, `Anime-StreamFab/parse-check.ps1` | Anime runner notes and a parse check. |
| `mytvsuper-specialshows-map.json` | Show-to-SpecialShows folder map used by the myTV SUPER wrap-up (25-26 Dec 2026). |
| `HKTV-Batch/wynners-list.txt`, `HKTV-Batch/wynners2-list.txt` | Batch list files for 溫拿狂想曲（Ｉ） and 溫拿狂想曲（ＩＩ） (26 Dec 2026). |

### HKTV-Batch.ps1 switches

Run on SWIFT in pwsh: `& 'C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1' <switch>`

| Switch | Meaning |
|---|---|
| `-Start` | Start a batch. Add `-ShowUrl <url> -Title "<title>" -Episodes "1-11"` for one show, or `-ListFile <path>` for several shows (one per line: `<url> <episodes> [\| Title]`). Add `-Name <x>` to name the batch. |
| `-Initiator "IT Lead"` / `"IT Worker"` | Who started the batch and gets the Gemma watcher alerts. Default IT Lead. Always set it with `-Start`. |
| `-Status` | Show the batch state and progress. Always run this first; only one batch at a time. |
| `-Resume` | After NEEDS_HELP, retry from the failed episode. |
| `-Stop` | Stop the batch (disables the runner task). `-Stop -WrapUp` also quits StreamFab and unmutes to 30%. |
| `-WrapUp` | Used with `-Stop` (see above). |
| `-DryRun` | Fake run without StreamFab; never moves or renames files. |
| `-RenameFolder <show folder>` | Manual rename of one myTV SUPER show folder to NN - <StreamFab name>.mp4 (since 25 Dec 2026 6:19 PM PT; previously 01.mp4, 02.mp4). Add `-DryRun` to only show the plan. Refuses the DRM MPD root. |
| `-FileDrama <folder> [-ShowUrl <page> \| -Year yyyy]` | Manual drama filing of one folder directly under DRM MPD. |
| `-Force`, `-SimShot`, `-SimFail`, `-SimVpnOff`, `-SimCountry` | Test/simulation switches. |



### myTV SUPER Plex names and SpecialShows map (25 Dec 2026)

Angus, 25 Dec 2026 6:19 PM PT: myTV SUPER downloads only. Finished episodes are renamed `NN - <StreamFab default filename>.mp4` so Plex recognizes them. Example: `01 - 第1集 街市趣劇 - BANG BANG 咁嘅聲 - myTV SUPER線上看.mp4`. The number is 2 digits, or 3 digits past 99, and comes from `第N集` when that is in the name. A StreamFab name that was cut short with `…` is kept as it is. Nothing already on the NAS is renamed by this change. ViuTV and other downloads keep `01.mp4`, `02.mp4`.

If the target name already exists, the new file gets `-1` before the extension instead of overwriting. A DRM MPD show folder that already had files before the batch is still left with its existing names.

Angus, 25 Dec 2026 6:23 PM PT: the wrap-up remembers where each show lives in SpecialShows.

- Map file: `swift/mytvsuper-specialshows-map.json` (on the laptop: `C:\Users\Angus Hui\Scripts\mytvsuper-specialshows-map.json`).
- Key: the show folder name StreamFab writes, which is the title with characters Windows cannot use in a file name removed.
- Value: the folder under `\\HuiNAS\SpecialTVShows\SpecialShows`, written as `<category>/<show>`.
- Built from the DRM MPD shows moved into SpecialShows in the 24 Dec 2026 HKTV categorize run. `勁歌金曲` is on `excludeShows` because Angus said on 24 Dec 2026 not to move it, so it keeps the current destination.
- At wrap-up, and in the NAS-offline catch-up `-FilePending`, a mapped show is copied into its SpecialShows folder. The copy size is checked before the DRM MPD copy is removed. The number comes from `第N集` when present; if the file has no episode number, numbering continues after the episodes already in that folder. A name clash gets `-1`.
- A show that is not in the map keeps the current destination: shows stay in `DRM MPD\<show>`, dramas go to TVSeries.
- Each wrap-up rescans SpecialShows. If exactly one category has a folder whose name matches the StreamFab show name, and the show is not already mapped and not excluded, that folder is added to the map. If the same show name is in more than one category, it is not added.
- If the mapped show folder is split into year folders and the episode name contains one of those years, the episode goes into that year folder.

Fix, 26 Dec 2026: new episodes of a mapped show always get `NN - <StreamFab name>.mp4` in its SpecialShows folder, even when that folder already holds `01.mp4`-style files (Angus, 25 Dec 2026 6:23 PM PT). Before this fix, `Move-ShowToSpecialShows` copied the folder's existing style, so the 26 Dec 2026 溫拿狂想曲（Ｉ） batch was filed as `01.mp4`, `03.mp4` ... next to the existing `02.mp4`, and the later rename step skipped the show because it was mapped. Those 16 files were renamed by hand to the myTV style. Backup on Angus-SWIFT: `C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1.bak-20261226-mytvnaming`.

Map addition, 26 Dec 2026: `溫拿狂想曲（ＩＩ）` -> `音樂節目/溫拿狂想曲（ＩＩ）` was added by hand for the Part II download (Angus, 26 Dec 2026 1:49 PM PT), and the empty destination folder was created on the NAS so the wrap-up files it there with `NN - <StreamFab name>.mp4`.

#### How to add a show

1. Open `swift/mytvsuper-specialshows-map.json`.
2. Under `shows`, add the StreamFab show folder name as the key, and `dest` as `<category>/<show>` under SpecialShows. Example: `"BANG BANG 咁嘅聲": {"dest": "音樂節目/BANG BANG 咁嘅聲", "from": "added by hand"}`.
3. Save the file, copy it to `C:\Users\Angus Hui\Scripts\mytvsuper-specialshows-map.json` on Angus-SWIFT, and commit it.
4. A show Angus moves by hand into SpecialShows does not need this if the SpecialShows folder name is the same as the StreamFab show name. The next wrap-up adds it.
5. To stop a show being filed into SpecialShows, add its StreamFab name to `excludeShows`.

## ViuTV / StreamFab batch (added 16 Dec 2026)

Skill: **viutv-streamfab-batch**. Full detail: runbook `/home/box/agent-data/household/streamfab-batch-handover.md` on the box (sections "ViuTV dramas and shows", "ViuTV watcher", "ViuTV one-at-a-time runner", "viu.tv sign-in", "Reusable ViuTV recipe and filing script").

Requests start with "ViuTV <drama or show name> [episodes]", a viu.tv link, or a folder screenshot plus a ViuTV request. HKTV-Batch.ps1 and HKTV-Next.ps1 are myTV SUPER only; don't use them for ViuTV.

| File | What it does |
|---|---|
| `swift/ViuTV-Runner.ps1` | One-at-a-time runner. Scheduled task "ViuTV runner" calls `-Tick` every 2 min while a runner batch is active. `-Start -Name <batch> -Initiator "IT Lead" -ListFile <list> [-Dest <folder>]`, `-Status`, `-Stop`, `-SignIn`, `-ClearFailed [-DryRun]`. State and log: `C:\Users\Angus Hui\Scripts\ViuTV-Runner\`. |
| `swift/ViuTV-Batch-Register.ps1` | Registers (`-Name -Initiator -Items [-Dest] [-StartedAt]`), shows (`-Show`) or clears (`-Clear`) a batch for the watcher. |
| `swift/ViuTV-Status.ps1` | Scheduled task "ViuTV status" (every 4 min while a batch is registered). Reads StreamFab.log and the runner state, writes `ViuTV-Batch\ViuTV-batch-status.json`, mirrored to `\\HuiNAS\Backup\TMP\`. |
| `swift/Save-ViuTV-Cred.ps1` | Angus runs it himself; it asks for the viu.tv login and stores it in Windows Credential Manager as `HKTV-ViuTV`. No login is stored in this repository. |
| `swift/ViuTV-File.ps1` | Files one finished download into its destination under a new name (see below). |
| `mac-mini/viutv-watch/` | Separate Mac mini ViuTV watcher (`viutv_watch.py`, `watchctl.sh`, `README.md`), plain rules, every 4 min from `mac-mini/launchd/com.huicapital.viutv-watch.plist`. Alerts the bot that started the batch. Built-in fallback webhook URL redacted, like the myTV SUPER watcher. |

### Recipe
1. Resolve the request: search viu.tv for the name; if more than one programme matches, ask Angus to pick. All aired episodes unless he names some.
2. Destination: a folder screenshot from Angus sets the destination (X: = `\\192.168.1.88\SpecialTVShows`; from SWIFT use `\\HuiNAS\SpecialTVShows`, the IP form gives Access denied). Otherwise dramas go to `Z:\<prod_year>\<title>\NN.mp4` and shows to `Y:\HKTV\DRM MPD\<show>\`. Skip episodes already there. For a drama, check TVSeries first.
3. `HKTV-Batch.ps1 -Status`: one batch at a time. Mute all audio. Connect FlyVPN to a Hong Kong server unless the public IP is already HK, and note that this batch connected it. Launch StreamFab; "Skip this version" on the Updater; clear only failed entries, never the Downloaded history.
4. Write the list file (one episode per line: `<label> ;; <url> ;; <match regex> ;; <episode number to pick, optional>`), register the batch with `ViuTV-Batch-Register.ps1`, start `ViuTV-Runner.ps1 -Start`, turn the ViuTV watcher on (`~/Projects/viutv-watch/watchctl.sh on` on the Mac mini), then end the run.
5. Wrap-up, only after the watcher's DONE or problem alert, in one run: file with `ViuTV-File.ps1`, quit StreamFab and confirm no `StreamFab*` process is left, unmute to 30%, disconnect FlyVPN only if this batch connected it, `-Clear` the registered batch, `ViuTV-Runner.ps1 -Stop`, disable tasks "ViuTV runner" and "ViuTV status", delete per-batch temp files only.

### One episode at a time
ViuTV downloads run ONE episode at a time, each with a fresh MPD key taken right before that download, because queued ViuTV keys expire (Angus 16 Dec 2026 1:17 PM PT). The runner opens the page, waits for the orange MPD button, sets the highest resolution, every audio track and every subtitle track, starts the download, and starts the next episode only after the current one ends. A failed episode is retried once with a fresh key.

### Sign-in
The runner may sign in to viu.tv automatically with the saved login in Windows Credential Manager, target `HKTV-ViuTV`, just like myTV SUPER (Angus 16 Dec 2026 1:58 PM PT). It stops and reports on any code, captcha or unknown screen, and never signs out.

### ViuTV-File.ps1
```
pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\ViuTV-File.ps1" -Source "<finished .mp4>" -DestDir "<folder>" -NewName "<name>.mp4"
```
Copies the file to `<name>.mp4.partial`, checks the byte count, refuses to overwrite (if the name exists it reports it and skips, exit 3), renames the verified copy, checks again, and removes the source only after that. Exit codes: 0 filed, 3 name exists, 4 bad input, 5 copy/verify failed (source kept). Look for sources in `Documents\StreamFab\StreamFab\Output\DRM MPD` and in `Y:\HKTV\DRM MPD`, where the "HKTV move to NAS" task may already have moved them.

### Rules from 16 Dec 2026
- Rename to the destination folder's existing naming convention when Angus gives a non-empty folder (e.g. `TVBOXNOW ViuTV Chill Club EP287.mp4`). ~~An empty folder keeps the default naming.~~ Since 16 Dec 2026 11:01 PM PT an empty folder gets `01.mp4`, `02.mp4`… for dramas and shows (ViuTV too).
- A folder screenshot from Angus sets the destination. Skip episodes already there, never overwrite, verify sizes before removing local copies.
- Runs are unmonitored: queue nothing by hand, don't poll downloads; the watcher alerts the bot that started the batch, then filing, renaming and wrap-up happen in one run.
- StreamFab auto-start at power-up is off (HKCU Run value "YouTubeToMP3" removed).
- StreamFab is quit as soon as downloads are done, and after any failed or stopped run; confirm with `Get-Process StreamFab*`.

## Mac mini: Gemma StreamFab watcher

| File | What it does |
|---|---|
| `streamfab-watch/watch.py` | Runs every 4 minutes from launchd. Reads the batch status mirrored on the NAS, uses the local Gemma model to read dialog screenshots, writes alerts (problems and DONE) and posts each alert, signed, to the webhook of the bot that started the batch (routes.json). Stays loaded and goes idle after a batch. |
| `streamfab-watch/watchctl.sh` | `on \| off \| status \| run`: loads/unloads the launchd agent. Run `watchctl.sh on` at every batch start. |
| `streamfab-watch/routes.json` | Alert routing by initiator: `{"default": ..., "routes": {"<initiator>": {"url": ..., "secret_file": ...}}}`. The webhook URLs are redacted in this repository. |
| `streamfab-watch/README.md` | Watcher notes, including webhook signing and routing. Webhook URL redacted. |
| `launchd/com.huicapital.streamfab-watch.plist` | launchd agent, every 240 s, RunAtLoad. |

## Mac mini: other scripts

| Folder / file | What it does |
|---|---|
| `yahoo-mail/yahoo_new_mail.py` | Read-only Yahoo IMAP fetch (EXAMINE + BODY.PEEK). App passwords come from the login Keychain. |
| `yahoo-mail/yahoo_send.py` | Sends one approved Yahoo email. Only after Angus approves that exact draft. |
| `yahoo-mail/messages_pull.py`, `messages_pull.sh` | Pull Messages since a given time into a digest file. |
| `local-ai/mail_triage.py`, `receipt_scan_gemma.py` | Local Gemma shadow jobs for mail triage and receipt/tax-document scans. |
| `local-ai/remote_access_check.py`, `remote_access_monthly_check.py` | Read-only remote/travel access checks (IP, DynDNS, VNC, NAS, Plex, RS700). |
| `local-ai/wa_shadow.py`, `wa_media.py` | Local WhatsApp summary and media (voice) enrichment. |
| `captcha-common/*.sh` | Ask the captcha messenger (192.168.1.76 port 5000) and use the answer only if two asks agree. |
| `captcha-messenger/*` | Captcha messenger service scripts. |
| `mini-health/log.sh`, `pmset-fix.command` | Mac mini health log; pmset power settings helper. |
| `whatsapp-watcher/watcher.py` | Read-only WhatsApp watcher; posts new items to the relay webhook (URL and key from Keychain). |
| `whatsapp-health/check.py` | Checks the WhatsApp relay is not stale; alerts through the relay webhook. |
| `vmsync/` | Weekly (Sunday 03:30) content copy of HuiVM onto the Mac mini, with snapshots. |
| `tesla/oauth_callback.py` | Local OAuth callback used once to sign in to the Tesla Fleet API. Keys and tokens stay in `/Users/process/.config/tesla` and the Keychain. |
| `launchd/*.plist` | launchd agents for the watcher, vmsync, mini-health, WhatsApp watcher and WhatsApp health. |

## Windows scheduled tasks (windows-tasks/)

| XML | Task | Runs |
|---|---|---|
| `HKTV-batch-runner.xml` | HKTV batch runner | `HKTV-Batch.ps1` every 2 min, hidden |
| `HKTV-move-to-NAS.xml` | HKTV move to NAS | `HKTV-Move.ps1` every 10 min |
| `HKTV-VPN-Connect.xml` | HKTV VPN Connect | `C:\ProgramData\HKTV\FlyVPN-Control.ps1 -Action Connect`, highest privileges, on demand |
| `HKTV-VPN-Disconnect.xml` | HKTV VPN Disconnect | same script, `-Action Disconnect` |
| `HKTV-VPN-Diagnose.xml` | HKTV VPN Diagnose | same script, `-Action Diagnose` |

The task XML names Angus's Windows account by its SID. On a new laptop or a new Windows account, change the `<UserId>` when importing.

## Key rules for StreamFab batches

- Exact drama destination (26 Dec 2026): `-Start ... -DestDir \\HuiNAS\TVSeries\1978\雪山飛狐` stores that folder on the batch. At wrap-up the drama is filed there instead of `TVSeries\<myTV year>\<title>`. Use it when Angus names the folder, for example when the programme year tag differs from the year he wants. Never overwrites; a destination that already holds other files is left alone.

- FlyVPN Connect hardening (26 Dec 2026): the helper no longer starts `FlyVPN.exe` directly, because that raised a UAC prompt. It starts or shows FlyVPN through `explorer.exe`, and if `consent.exe` is already open it stops with result `uac_prompt` instead of opening another prompt. The server search box is cleared with repeated Backspace/Delete and checked before typing; leftover digits are not typed over. Candidate order is residential servers with a ping, then residential servers with no latency, then fallback #160, then other visible Hong Kong servers, up to 6 attempts, and a failed fallback no longer ends the loop. If `CopyFromScreen` fails with "handle is invalid", the helper retries, then tries BitBlt, and otherwise stops with result `screen_unavailable` instead of a bare exception. The live file `C:\ProgramData\HKTV\FlyVPN-Control.ps1` is admin-locked; installing this copy needs an elevated copy by Angus. Backup of the previous live file: `C:\Users\Angus Hui\Scripts\FlyVPN-Control.ps1.bak-20261226-search`.
- FlyVPN scrolling Residential-only server picker (28 Dec 2026, v6): `FlyVPN-Control.ps1` now connects **only** to Hong Kong **Residential** servers (never falling back to non-residential servers such as #160). On `-Action Connect`, it dismisses any modal prompt (`The server is under maintenance, please choose another one.`), clears the search box cleanly (verifying it returns to empty/`Search` so text cannot concatenate), refreshes latency, and scrolls UP to the top and DOWN to the bottom of the Hong Kong server list via mouse wheel (`MOUSEEVENTF_WHEEL`) to scan all Hong Kong Residential servers. Rows marked `Under maintenance` or `Timeout` are skipped; the lowest-latency available Residential server on each viewport is tried immediately (up to 12 attempts, with unmeasured non-Timeout Residential servers as a final search fallback). Also fixes OCR space-in-number parsing (e.g. `#1 54` -> `154`). Backup on SWIFT: `C:\ProgramData\HKTV\FlyVPN-Control.ps1.bak-20261228-pre-scroll`.
- FlyVPN already running (27 Dec 2026): Connect no longer relaunches `FlyVPN.exe` through `explorer.exe` when the process is already running, because that relaunch raised UAC at 12:08 AM PT. It restores the hidden FlyVPN window with ShowWindow instead. `explorer.exe` is used only when FlyVPN is not running.
- Highest resolution offered, every audio language, every subtitle track. A show that offers no subtitles is not an error.
- Subtitle fix (26 Dec 2026, 一周星星 ep 21): `HKTV-Next.ps1` no longer runs the pop-up check or re-activates StreamFab while a combo drop-down is open. That check let the LiveUpdate window take the foreground, and bringing StreamFab back closed the drop-down before the subtitle item was clicked, so the offered subtitle stayed unticked (combo 'None', start code 8). If a mouse click still leaves a track unticked, it tries UI Automation Toggle once.
- After any myTV SUPER sign-in, pick the "Yau Pung" profile.
- Mute the laptop before downloading and check it stays muted. When all downloads are done: quit StreamFab and unmute to 30%.
- FlyVPN on a Hong Kong Residential server, unless the public IP is already Hong Kong. Disconnect FlyVPN at the end only if the batch itself connected it.
- FlyVPN ownership after a manual connect (27 Dec 2026, 雪山飛狐 run): if the "HKTV VPN Connect" task connects FlyVPN while the batch is waiting, and the batch is then restarted with `-Resume`, the batch never saw that connect succeed, so `vpnStartedByBatch` stayed false and wrap-up left FlyVPN connected. `HKTV-Batch.ps1` now reads `C:\ProgramData\HKTV\vpn-state.json`, whose `connectedAt` the task writes whenever it brings FlyVPN up. At the first VPN check the batch records whether the adapter was up and the `connectedAt` at that moment (`vpnUpAtStart`, `vpnStateAtStart`). On `-Resume`, on each tick and at wrap-up, if FlyVPN is up and `connectedAt` is after the batch started (and is not the connection already recorded at start), the batch sets `vpnStartedByBatch=true` (`vpnOwnedBy` = HKTV VPN Connect task). Wrap-up then disconnects it, checks the adapter, retries the disconnect once if it is still up, and logs the result or a WARNING. A VPN that was already connected before the batch started, or connected without the task, is still left connected. The helper script is unchanged. Offline test: `pwsh -NoProfile -File swift/tests/test-vpn-ownership.ps1 -src <HKTV-Batch.ps1>` (17 checks, no VPN or StreamFab action). Backup of the previous batch script on SWIFT: `C:\Users\Angus Hui\Scripts\HKTV-Batch.ps1.bak-20261227-vpnowner`.
- One batch at a time. On the StreamFab Updater dialog click "Skip this version", never Update Now or Cancel. Close ad overlays with 關閉 / X, never 開啟.
- LiveUpdate with no "Skip this version" button (26 Dec 2026, 7.0.6.2 to 7.0.6.4 offers only Update Now and Cancel): `HKTV-Updater.ps1` minimizes it with its own minimize button and does not bring a minimized LiveUpdate back to the foreground for OCR. It never presses Update Now, Cancel or the X.
- Every download goes into its own show folder: `\\HuiNAS\Movies\HKTV\DRM MPD\<show title>\`.
- At wrap-up, a **drama** (myTV SUPER `main_cat` 劇集) has its episodes renamed to `01.mp4`, `02.mp4`… (3 digits if over 99 episodes) (since 16 Dec 2026 11:01 PM PT shows are renamed too, see below), then is filed to `\\HuiNAS\TVSeries\<prod_year>\<title>`. " <year>" is added to the folder name only when other versions exist (same title folder anywhere on TVSeries, more than one myTV SUPER programme with that title, or the check fails). If the target exists or the page/year is unclear, nothing is moved and a warning is logged.
- ~~Shows that are not dramas keep their original StreamFab names and stay in `DRM MPD\<show title>\`. If the category cannot be read, the rename is skipped with a warning. `-RenameFolder` is a manual override.~~ Superseded 16 Dec 2026 11:01 PM PT.
- **Numbered names for everything (SUPERSEDED for myTV SUPER only, 25 Dec 2026 6:19 PM PT; ViuTV still uses 01.mp4) (Angus 16 Dec 2026 11:01 PM PT, "Please change name to 01,02,03,… in general"):** `HKTV-Batch.ps1` wrap-up renames episodes of dramas AND non-drama shows to `01.mp4`, `02.mp4`… (3 digits if over 99); no category check any more. Shows stay in `DRM MPD\<show title>\`, dramas are then filed to TVSeries as before. At `-Start` the script records the files each `DRM MPD\<show>` folder already has; if the folder already had other files before the batch, the wrap-up does not rename it and the existing names are kept (match the folder's existing naming when filing). The NAS-offline catch-up `-FilePending` does the same. A file with no parsable episode number keeps its name and gets a `WARNING, SKIP` line. `-RenameFolder` remains a manual override.
- Never overwrite a file. Ambiguous episode names are skipped. Every rename is logged in `_rename-log.txt` in the show folder so it can be undone. A redone old file is kept with an `-old-...` suffix.
- Alerts go from the Gemma watcher to the bot that started the batch (`-Initiator`). That bot tries the runbook fixes and escalates to IT Lead only if it cannot fix it.

## Restore on a new laptop (Angus-SWIFT)

1. Install PowerShell 7, StreamFab and FlyVPN if they are missing. StreamFab is expected at `C:\Program Files\StreamFab\StreamFab\` (`StreamFab64.exe`).
2. Copy `swift/` to `C:\Users\Angus Hui\Scripts\` (skip `swift/ProgramData-HKTV/`). Create `C:\Users\Angus Hui\Scripts\HKTV-Batch\` for status.json and runner.log.
3. Copy `swift/ProgramData-HKTV/` to `C:\ProgramData\HKTV\`. From an admin prompt run `powershell -NoProfile -ExecutionPolicy Bypass -File C:\ProgramData\HKTV\Setup-Admin.ps1` to lock the folder and register the three "HKTV VPN ..." tasks. (Or import `windows-tasks/HKTV-VPN-*.xml`.)
4. Re-import the other tasks, from an admin prompt if asked:
   `schtasks /create /tn "HKTV batch runner" /xml windows-tasks\HKTV-batch-runner.xml`
   `schtasks /create /tn "HKTV move to NAS" /xml windows-tasks\HKTV-move-to-NAS.xml`
   Adjust the `<UserId>` first if the Windows account is different.
5. Recreate the myTV SUPER login: Angus runs `powershell -ExecutionPolicy Bypass -File "C:\Users\Angus Hui\Scripts\Save-MyTVSuper-Cred.ps1"` and types the login himself. Check with `HKTV-Login.ps1 -DetectOnly`.
6. Make sure the NAS shares `\\HuiNAS\Movies\HKTV` and `\\HuiNAS\Backup\TMP` are reachable with the saved login.
7. Test with `HKTV-Batch.ps1 -Status`, then a `-DryRun` batch.

## Restore on the Mac mini

1. Copy `mac-mini/streamfab-watch/` to `/Users/process/Projects/streamfab-watch/` and `mac-mini/launchd/*.plist` to `/Users/process/Library/LaunchAgents/`.
2. Put back the real webhook URLs in `routes.json` and the built-in fallback in `watch.py` (redacted here), and recreate the signing-secret files `.webhook-secret` and `.webhook-secret-it-worker` (mode 600). Then `watchctl.sh on`.
3. Copy the other `mac-mini/` folders back to their places under `/Users/process/Projects/` and `/Users/process/VMSync/`, and restore Keychain items (see Secrets).

## Secrets

No passwords, tokens, webhook signing secrets, webhook URLs, keys or credential files are stored here. They live on the machines themselves (Windows Credential Manager, macOS Keychain, mode-600 files). The list of where each one is saved is on the box (cloud computer) at:

`/home/box/agent-data/household/credential-locations.md`

Redacted in this repository: the webhook URLs in `mac-mini/streamfab-watch/routes.json`, `watch.py` and `README.md`, replaced with `<REDACTED - see credential-locations.md>`.

Left out on purpose: logs, status/state files, screenshots, media, `.bak` backups, test and scratch folders, secret files (`.webhook-secret*`), and old bank login/statement scripts.

### Clearing failed/leftover StreamFab download rows (16 Dec 2026)

`HKTV-ClearFailed.ps1` no longer clicks a fixed spot for the trash icon. It finds the row through UI Automation, hovers the row so its icons show, clicks the rightmost icon (the trash; the play/start icon is to its left) and checks that the Delete Task dialog names the same title before pressing Delete. The group header's "Failed: 0" counter is no longer mistaken for a row, and the group chevron is found by pixels. `ViuTV-Runner.ps1` now runs the same clear on its first tick (before the first episode) and when all items have ended; `ViuTV-Runner.ps1 -ClearFailed [-DryRun]` runs it by hand (wrap-up: before quitting StreamFab). Only failed or leftover "Ready to Download" rows in the Downloading list are removed; the Downloaded history and video files are never touched. On 16 Dec 2026 the fixed script cleared the leftover rows (Downloading 6 -> 0; Downloaded stayed 314). Live copies of `HKTV-Batch.ps1` and `HKTV-Move.ps1` from the SWIFT laptop are included. Backups on SWIFT: `*.bak-20261216-clearfix`.

## Skills (bot runbooks)
- `skills/mytvsuper-streamfab-batch/SKILL.md`: myTV SUPER download recipe on the Angus-SWIFT laptop with HKTV-Batch.ps1 (NAS check, one-job start, Gemma watcher alerts, stop that also ends the running tick, subtitle-tick fix, updater Skip-only, `NN - <StreamFab title>.mp4` naming, wrap-up). Added 26 Dec 2026.
- `skills/viutv-streamfab-batch/SKILL.md`: ViuTV download recipe with ViuTV-Runner.ps1.
- `skills/streamfab-batch-handover.md`: copy of the full shared runbook and troubleshooting (source: bot computer /home/box/agent-data/household/streamfab-batch-handover.md).
## Model selection (31 Dec 2026)

On the Mac mini, `/Users/process/Projects/local-ai/model-settings.json` controls the local AI tasks migrated from Gemma to Qwen:

```json
{
  "model_override": "",
  "text_model": "qwen3:14b",
  "vision_model": "qwen3-vl:8b"
}
```

Text-only tasks use `qwen3:14b`; tasks that read images use `qwen3-vl:8b`. To switch all migrated tasks back to Gemma, set `"model_override": "gemma4:e4b"` in that file and leave Gemma installed. Set it back to `""` to use Qwen. For a single run, `LOCAL_AI_MODEL=gemma4:e4b` overrides all migrated tasks; `LOCAL_AI_TEXT_MODEL` and `LOCAL_AI_VISION_MODEL` override the corresponding type. The periodic jobs pick up the change on their next run. The shared file takes precedence over the generic job watcher's `config.json` model setting.
