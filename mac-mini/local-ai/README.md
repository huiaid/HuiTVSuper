# Local AI shadow beta (1 week)

**Purpose:** Run small local models on the Mac mini beside existing mail / WhatsApp flows. Output is saved **on the Mini only** under `beta/` for comparison. Nothing here is posted to Admin, CEO, or any webhook. The live relay / mail digests are unchanged.

**Machine:** Mac mini (`/Users/process`), Ollama on `127.0.0.1:11434` only.

## Models

| Use | Tag | Notes |
|-----|-----|-------|
| Mail triage (default) | `gemma4:e4b` | labels + watch flags |
| Heavy Chinese mail | `qwen3:14b` | auto when Chinese-heavy |
| WhatsApp text summary | `qwen3:14b` | 1–3 EN lines + Action needed? |
| WhatsApp image/voice (NOT wired) | `gemma4:e4b` | Described only: WAV/PNG via `/api/chat` `images`; shadow is text-only this beta |

Every call: `"think": false`, `options.temperature: 0`, `stream: false`.

## Layout

```
~/Projects/local-ai/
  mail_triage.py      # mail shadow digest writer
  wa_shadow.py        # WhatsApp shadow (imported by watcher)
  README.md
  beta/mail/*.md
  beta/whatsapp/YYYY-MM-DD.md
```

## Mail — how to run

After a yahoo-imap pull has produced a JSON array or JSONL of items
(`account`, `folder`, `from`, `subject`, `date`, `snippet` or `body` — same fields
as `~/Projects/yahoo-mail/yahoo_new_mail.py` JSONL), run **exactly**:

```bash
python3 ~/Projects/local-ai/mail_triage.py --input /path/to/items.json
```

Example chaining a pull into a temp JSONL then triage:

```bash
python3 ~/Projects/yahoo-mail/yahoo_new_mail.py --account huiaid@yahoo.com --since "YYYY-MM-DD HH:MM" --folder INBOX --max 50 \
  > /tmp/mail-items.jsonl
python3 ~/Projects/local-ai/mail_triage.py --input /tmp/mail-items.jsonl
```

Digest path is printed on stdout: `~/Projects/local-ai/beta/mail/<YYYYMMDD-HHMMSS>.md`.
Exit code is always 0 (errors are written into the digest).

## WhatsApp — how it runs

`~/Projects/whatsapp-watcher/watcher.py` (launchd `com.angus.whatsapp-watcher`) calls
`wa_shadow.schedule_after_post(items)` **after** the webhook POST returns (success or failure).
The POST payload is unchanged. Shadow runs in a daemon thread (≤ ~60s timeout per model call)
so it must not delay the next poll. Image/voice: described only (not wired). If wired later, Cantonese voice → Gemma ASR needs a
16 kHz mono WAV (`afconvert`). WhatsApp `.opus` often cannot be converted without extra tools —
those items get a skip note, not a crash.

## Revert

```bash
cp -p ~/Projects/whatsapp-watcher/watcher.py.bak-pre-localai-20261031 \
      ~/Projects/whatsapp-watcher/watcher.py
launchctl kickstart -k "gui/$(id -u)/com.angus.whatsapp-watcher"
# optional: remove the whole tree
rm -rf ~/Projects/local-ai
```

Do **not** delete `watcher.py.bak-pre-localai-20261031` until the beta ends.
