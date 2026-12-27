# anime-streamfab

Automated weekly Crunchyroll + Netflix anime download and Plex filing workflow for Angus Hui's household Plex server, using **StreamFab** on the **Angus-SWIFT** laptop and the **Mac mini Gemma watcher** for unattended monitoring.

**No secrets, tokens, or passwords are stored in this repository.**

---

## Confirmed Preferences & Rules

- **Services:** Both **Crunchyroll** and **Netflix** via StreamFab on Angus-SWIFT (`StreamFab 7.0.6.2`, both VIP modules registered & enabled).
- **Audio:** Japanese (`ja`) only.
- **Audio codec:** **AAC** (e.g. AAC 2.0), the most common and universally compatible codec, whenever StreamFab offers it alongside Atmos / EAC3 (Angus, 20 Dec 2026: "Please select audio codec to the most common one."). The runner selects the AAC radio button in the download dialog (`-AudioCodec`, default `AAC`).
- **Netflix profile:** **Wai** (Angus, 20 Dec 2026). If Netflix shows the "Who's watching?" profile picker after sign-in, the runner selects this profile (`-NetflixProfile`, default `Wai`).
- **Subtitles:** **Embedded switchable tracks (MKV/MP4)** in **Traditional Chinese (`zh-Hant` / `zh-TW`), Japanese (`ja`), and English (`en`) ONLY** — all other subtitle languages are excluded. MKV is preferred when remuxing ASS/styled subtitles so Plex clients (Google TV, Plex for Windows, iPad) switch cleanly without losing styling.
- **Approval gate (two-stage):**
  1. Weekly shortlist is presented to Angus; **nothing downloads until he approves**.
  2. Finished downloads are verified with `ffprobe`; **nothing moves into Plex / HuiNAS until he approves**.
- **StreamFab hygiene:** Check no myTV SUPER or ViuTV batch is running first; click **"Skip this version"** on the StreamFab updater; clear only failed/leftover entries from the Download list (never the Downloaded-tab history); quit StreamFab immediately on completion or error and confirm no `StreamFab64` process remains.
- **Never use AngusUltimatePC.**

---

## Repository Layout

```
build_streamfab_shortlist.py    Box script: reads CEO's missing-episodes.json + reported-log.md,
                                resolves Crunchyroll & Netflix URLs via AniList GraphQL,
                                cross-checks staged copies in \\HuiNAS\Movies\HKTV,
                                writes /workspace/anime/streamfab-shortlist.{json,md}.
fetch_netflix_otp.py            Box helper: reads the Netflix one-time sign-in code from
                                huiaid@yahoo.com over read-only IMAP and writes it to a file
                                (mode 600), later copied to \\HuiNAS\Backup\TMP\netflix-otp.txt.
                                Never prints the code.
swift/
  Save-AnimeCreds.ps1           Interactive SWIFT helper: saves the Crunchyroll login as
                                HKTV-Crunchyroll in Windows Credential Manager (never echoes
                                passwords). Netflix has no saved password.
  Anime-StreamFab-Runner.ps1    SWIFT runner: conflict check, auto sign-in, strict audio/sub
                                verification, unattended download, status mirror for Gemma watcher,
                                cleanup & StreamFab quit.
  Anime-File-To-Plex.ps1        SWIFT filing helper: dry-run by default; ffprobe verification,
                                continuous-numbering support, no-overwrite copy + byte-size
                                verification, optional Plex Section 4 refresh command.
```

---

## Machine & Path Map

| Component | Machine | Path |
| --- | --- | --- |
| Shortlist generator | Box | `/workspace/anime-streamfab/build_streamfab_shortlist.py` (symlinked at `/workspace/anime/build_streamfab_shortlist.py`) |
| Shortlist outputs | Box | `/workspace/anime/streamfab-shortlist.json`, `/workspace/anime/streamfab-shortlist.md` |
| SWIFT PowerShell scripts | Angus-SWIFT | `C:\Users\Angus Hui\Scripts\Save-AnimeCreds.ps1`, `Anime-StreamFab-Runner.ps1`, `Anime-File-To-Plex.ps1` |
| Runner state & logs | Angus-SWIFT | `C:\Users\Angus Hui\Scripts\Anime-StreamFab\status.json`, `runner.log` |
| Mirrored status (for watcher) | HuiNAS | `\\HuiNAS\Backup\TMP\Anime-StreamFab-status.json` (Mac mini: `/Volumes/Backup/TMP/Anime-StreamFab-status.json`) |
| Plex Anime library (Section 4) | HuiNAS | `\\HuiNAS\Anime\<Show>\season NN\<N>.<ext>` (`V:\` on SWIFT, `/mnt/o` on VM) |
| NAS staging folder | HuiNAS | `\\HuiNAS\Movies\HKTV` (`Y:\HKTV` on SWIFT, `/mnt/n/HKTV` on VM) |

---

## Sign-In: Crunchyroll vs Netflix

| Service | Sign-in method |
| --- | --- |
| **Crunchyroll** | Email + password saved in Windows Credential Manager on Angus-SWIFT as `HKTV-Crunchyroll`. |
| **Netflix** | **No password** (Angus, 20 Dec 2026). The login email is `huiaid@yahoo.com`; Netflix emails a one-time sign-in code to `huiaid@yahoo.com`. `HKTV-Netflix` was removed from Credential Manager on 20 Dec 2026. |

### Crunchyroll: saving the login on Angus-SWIFT

Run this once in PowerShell on **Angus-SWIFT** to save Crunchyroll (`HKTV-Crunchyroll`) in Windows Credential Manager (cancel the prompt to leave it unchanged):

```powershell
powershell -ExecutionPolicy Bypass -File "C:\Users\Angus Hui\Scripts\Save-AnimeCreds.ps1"
```

- Verify the target exists (names only, never prints passwords):
  ```powershell
  cmdkey /list | findstr /i "HKTV-Crunchyroll"
  ```
- Once saved, record the target in `/home/box/agent-data/household/credential-locations.md`.
- `Anime-StreamFab-Runner.ps1` reads it via `advapi32.dll!CredRead`, never logs usernames or passwords, never signs out, and immediately stops with a screenshot on any 2FA code, captcha, Cloudflare check, or profile PIN screen.

### Netflix: email + one-time sign-in code

1. If StreamFab lands on the Netflix sign-in page, the runner enters `-NetflixEmail` (default `huiaid@yahoo.com`) and chooses **"Use a sign-in code"**.
2. It records `needs_netflix_otp: true` and `netflix_otp_requested_epoch` in `status.json` and waits up to `-NetflixOtpTimeoutSec` (default 240) for the code file `-NetflixOtpFile` (default `\\HuiNAS\Backup\TMP\netflix-otp.txt`).
3. On the box, fetch the code from `huiaid@yahoo.com` (read-only IMAP: EXAMINE + BODY.PEEK, nothing is marked read):
   ```bash
   python3 /workspace/anime-streamfab/fetch_netflix_otp.py --check-login
   python3 /workspace/anime-streamfab/fetch_netflix_otp.py \
     --since-epoch <netflix_otp_requested_epoch> --timeout 150 \
     --out-file /workspace/anime-streamfab/tmp/netflix-otp.txt
   # then copy the file to \\HuiNAS\Backup\TMP\netflix-otp.txt and delete the box copy
   ```
   The app password comes from env `YAHOO_HUIAID_APP_PASSWORD` (on the Mac mini, the login keychain service `yahoo-imap-huiaid` is the fallback). The code is never printed.
4. The runner types the code, then deletes the code file immediately. The code is never written to the log or status.
5. If the code file does not arrive in time, the runner sets `state: error` with tag `needs_netflix_otp` so the Mac mini Gemma watcher alerts IT Lead. It still stops and alerts on any captcha, Cloudflare check, or unknown screen, and never signs out.

Optional runner parameters: `-NetflixEmail`, `-NetflixOtpFile`, `-NetflixOtpTimeoutSec`.

6. If the "Who's watching?" profile picker appears (right after the code, or later while the show page loads), the runner clicks the profile named by `-NetflixProfile` (default `Wai`). If the picker shows but that profile is not found, it stops with tag `netflix_profile_missing`. The picker is no longer treated as a challenge screen.

Optional runner parameters: `-NetflixProfile` (default `Wai`), `-AudioCodec` (default `AAC`).

---

## Mac Mini Gemma Watcher Integration

`Anime-StreamFab-Runner.ps1` writes status in the exact contract expected by `huiaid/mac-mini-gemma-watcher` (`/Users/process/Projects/mac-mini-gemma-watcher/gemma_job_watch.py`):

```json
{
  "job": "anime-streamfab",
  "status_file": "/Volumes/Backup/TMP/Anime-StreamFab-status.json",
  "log_file": "/Volumes/Backup/TMP/Anime-StreamFab-status.json",
  "stall_minutes": 45,
  "enabled": true
}
```

Add that entry to `/Users/process/Projects/mac-mini-gemma-watcher/jobs.json` on the Mac mini when enabling unattended alerts so IT Lead is woken only on `PROBLEM`, `STALLED`, or `DONE`.

---

## Weekly End-to-End Workflow

1. **Generate the shortlist (Sunday, after `check_missing.py` & CEO's report):**
   ```bash
   python3 /workspace/anime/build_streamfab_shortlist.py [--nas-listing /workspace/anime/tmp/hktv_staging_list.txt]
   ```
   Outputs `/workspace/anime/streamfab-shortlist.md` grouped into:
   - Ready for StreamFab — Crunchyroll
   - Ready for StreamFab — Netflix
   - Already staged on NAS (`\\HuiNAS\Movies\HKTV`)
   - Not on Crunchyroll or Netflix

2. **Get Angus's approval** on which items to download (or file from NAS staging).

3. **Dry-run / Run on Angus-SWIFT:**
   ```powershell
   # Dry-run check (does NOT launch StreamFab):
   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-StreamFab-Runner.ps1" ^
     -Service Crunchyroll ^
     -Url "https://www.crunchyroll.com/series/G8DHV78ZM/clevatess" ^
     -Season 2 -Episodes "1-13" -ShowName "魔獸之王與嬰兒與屍之勇者" -DryRun

   # Live run (after Angus approves):
   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-StreamFab-Runner.ps1" ^
     -Service Crunchyroll ^
     -Url "https://www.crunchyroll.com/series/G8DHV78ZM/clevatess" ^
     -Season 2 -Episodes "1-13" -ShowName "魔獸之王與嬰兒與屍之勇者"
   ```

4. **Verify & File to Plex (after Angus approves filing):**
   ```powershell
   # Dry-run (default — verifies 1080p, ja audio, ONLY zh-Hant/ja/en subtitles, checks conflicts):
   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-File-To-Plex.ps1" ^
     -SourceDir "C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\Crunchyroll\Clevatess" ^
     -ShowFolder "clevatess-魔獸之王與嬰兒與屍之勇者" -SeasonDir "season 02"

   # Apply after approval (add -EpisodeOffset 48 for continuous-numbered seasons like 藥師 S3):
   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-File-To-Plex.ps1" ^
     -SourceDir "C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\Crunchyroll\Clevatess" ^
     -ShowFolder "clevatess-魔獸之王與嬰兒與屍之勇者" -SeasonDir "season 02" -Apply
   ```

5. **Refresh Plex Section 4 (Anime) from Mac mini** (uses `~/.config/plex/token`, never hardcoded):
   ```bash
   TOK=$(cat ~/.config/plex/token)
   curl -sS -G "http://192.168.1.88:32400/library/sections/4/refresh" \
     --data-urlencode "path=/volume1/Anime/<ShowFolder>/<SeasonDir>" \
     -H "X-Plex-Token: $TOK"
   ```
