#!/usr/bin/env python3
"""Local media enrichment for WhatsApp watcher (on-Mini only).

Voice: ffmpeg -> 16 kHz mono WAV -> whisper.cpp (-l yue) -> bilingual summary (qwen3:14b).
Pictures: gemma4:e4b vision describe/OCR -> bilingual summary (qwen3:14b).
Never sends `format` to Ollama (501). think=false, temperature=0.
No installs. Absolute tool paths (LaunchAgent PATH lacks Homebrew).
"""
from __future__ import annotations
import base64, datetime, json, os, re, subprocess, tempfile, time, urllib.request
from zoneinfo import ZoneInfo

PT = ZoneInfo("America/Los_Angeles")
DIR = os.path.expanduser("~/Projects/local-ai")
OLLAMA_CHAT = "http://127.0.0.1:11434/api/chat"
MODEL_TEXT = "qwen3:14b"
def _selected_local_model(kind, default):
    """Shared model selection. Set model_override to gemma4:e4b to restore Gemma everywhere."""
    import json as _json, os as _os, sys as _sys
    _env = _os.environ.get("LOCAL_AI_MODEL") or _os.environ.get("LOCAL_AI_" + kind.upper() + "_MODEL")
    if _env:
        return _env
    _path = _os.path.expanduser("~/Projects/local-ai/model-settings.json")
    try:
        with open(_path, encoding="utf-8") as _f:
            _cfg = _json.load(_f)
        if not isinstance(_cfg, dict):
            raise ValueError("model settings must be an object")
    except FileNotFoundError:
        _cfg = {}
    except (OSError, ValueError) as _ex:
        print("Could not read %s: %s" % (_path, _ex), file=_sys.stderr)
        _cfg = {}
    return _cfg.get("model_override") or _cfg.get(kind + "_model") or default


MODEL_VISION = _selected_local_model("vision", "qwen3-vl:8b")
FFMPEG = "/opt/homebrew/bin/ffmpeg"
WHISPER = "/opt/homebrew/bin/whisper-cli"
WHISPER_MODEL = os.path.join(DIR, "models", "ggml-large-v3.bin")
VOICE_TIMEOUT_S = 120
IMAGE_TIMEOUT_S = 60
CHAT_TIMEOUT_S = 60

# Common Simplified characters to flag when OpenCC is not installed
SIMP_HINTS = set("这说们账电费请给时间钱号发个为来对与关开现经还过从会后当面东车门长马风鱼龙")

_DIGIT_RE = re.compile(r"\d+(?:\.\d+)?")


def _now_pt():
    return datetime.datetime.now(PT)


def _log(msg: str):
    try:
        with open(os.path.join(DIR, "media.log"), "a", encoding="utf-8") as f:
            f.write("%s %s\n" % (_now_pt().isoformat(timespec="seconds"), msg))
    except Exception:
        pass


def _chat(model: str, content: str, images=None, timeout: int = CHAT_TIMEOUT_S) -> str:
    msg = {"role": "user", "content": content}
    if images:
        msg["images"] = images
    body = json.dumps({
        "model": model,
        "messages": [msg],
        "stream": False,
        "think": False,
        "options": {"temperature": 0},
    }).encode("utf-8")
    req = urllib.request.Request(
        OLLAMA_CHAT, data=body, method="POST",
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    return ((data.get("message") or {}).get("content") or "").strip()


def _find_simp(text: str) -> list:
    return sorted({c for c in text if c in SIMP_HINTS})


def _digit_strings(text: str) -> list:
    return _DIGIT_RE.findall(text or "")


def _amount_digits(text: str) -> list:
    """Digit strings that look like amounts/dates to preserve (not every phone fragment)."""
    src = text or ""
    if len(src) <= 220:
        return _digit_strings(src)
    found = []
    for m in re.finditer(r"(\d+(?:\.\d+)?)\s*(?:元|萬|呎|港幣|HKD|\$|費|價|租|萬港)", src):
        found.append(m.group(1))
    # also bare year-like and multi-digit amounts near 號
    for m in re.finditer(r"(?:共|餘款|租金|開價|售價|放[緊价價]?|合計)?\s*(\d{3,})\s*(?:元|萬)?", src):
        found.append(m.group(1))
    # unique preserve order
    out = []
    for d in found:
        if d not in out:
            out.append(d)
    return out or _digit_strings(src)[:8]


def _parse_bilingual(raw: str) -> tuple[str, str]:
    """Split model output into English and 繁體中文 sections."""
    en, zh = "", ""
    # Normalize fullwidth colon variants
    t = raw.replace("\r\n", "\n")
    # Try labeled sections
    m_en = re.search(r"(?is)^\s*English\s*[:：]\s*(.*?)(?=^\s*繁體中文\s*[:：]|^\s*Traditional\s*Chinese\s*[:：]|\Z)", t, re.M)
    m_zh = re.search(r"(?is)^\s*(?:繁體中文|Traditional\s*Chinese)\s*[:：]\s*(.*?)(?=^\s*Action needed\?|\Z)", t, re.M)
    if m_en:
        en = m_en.group(1).strip()
    if m_zh:
        zh = m_zh.group(1).strip()
    if not en and not zh:
        # fallback: whole block as EN if unlabeled
        en = t.strip()
    return en, zh



def _ensure_digits(section: str, digits: list) -> str:
    """Append a numeral facts line if any required digit string is missing."""
    s = section or ""
    missing = [d for d in digits if d not in s]
    if not missing:
        return s
    line = "Amounts/數字: " + ", ".join(digits)
    if line in s:
        return s
    return (s.rstrip() + "\n" + line).strip()


def bilingual_summary(source_text: str, context: str = "WhatsApp message from 楊小姐") -> dict:
    """Return summary_en, summary_zh_hant, media_model, check flags. Retries once on Simplified."""
    src = (source_text or "").strip()
    prompt = (
        "You summarize a %s for the landlord.\n"
        "Output EXACTLY this format (no other headings):\n"
        "English:\n"
        "<1-3 short English lines with the same facts>\n"
        "繁體中文：\n"
        "<1-3 short Traditional Chinese (繁體, NEVER Simplified) lines with the same facts>\n"
        "Action needed? yes/no – <brief why>\n\n"
        "Rules:\n"
        "- Keep EVERY amount, date, phone number and proper name IDENTICAL in both sections.\n"
        "- CRITICAL: copy amount digit strings EXACTLY (e.g. 1200 not 12 million; 1000 not one thousand).\n"
        "- Traditional Chinese only in the 繁體中文 section (e.g. 給/開/門/車, never 给/开/门/车).\n"
        "- Be concise. Message may be Cantonese or Chinese.\n\n"
        "SOURCE:\n%s"
    ) % (context, src)

    raw = ""
    model_used = MODEL_TEXT
    notes = []
    for attempt in range(2):
        p = prompt
        if attempt == 1:
            p = (
                "STRICT RETRY. Previous output had Simplified Chinese or missing digits. "
                "Use ONLY Traditional Chinese (繁體) in the 繁體中文 section. "
                "Copy every amount digit string from SOURCE into BOTH sections as numerals (1200 not 12 million).\n\n"
            ) + prompt
        try:
            raw = _chat(MODEL_TEXT, p, timeout=CHAT_TIMEOUT_S)
        except Exception as e:
            return {
                "summary_en": "",
                "summary_zh_hant": "",
                "media_model": model_used,
                "media_error": "bilingual_chat_%s: %s" % (type(e).__name__, e),
                "checks": {"simp": [], "missing_digits_en": [], "missing_digits_zh": []},
                "raw": "",
            }
        en, zh = _parse_bilingual(raw)
        simp = _find_simp(zh)
        digits = _amount_digits(src)
        miss_en = [d for d in digits if d not in en]
        miss_zh = [d for d in digits if d not in zh]
        if not simp and not miss_en and not miss_zh:
            break
        notes.append("attempt%d simp=%s miss_en=%s miss_zh=%s" % (attempt + 1, simp, miss_en, miss_zh))
        if attempt == 0 and (simp or miss_en or miss_zh):
            continue
        break

    en, zh = _parse_bilingual(raw)
    req = _amount_digits(src)
    en = _ensure_digits(en, req)
    zh = _ensure_digits(zh, req)
    checks = {
        "simp": _find_simp(zh),
        "missing_digits_en": [d for d in req if d not in en],
        "missing_digits_zh": [d for d in req if d not in zh],
        "notes": notes,
    }
    out = {
        "summary_en": en,
        "summary_zh_hant": zh,
        "media_model": model_used,
        "media_error": "",
        "checks": checks,
        "raw": raw,
    }
    if checks["simp"] or checks["missing_digits_en"] or checks["missing_digits_zh"]:
        flags = []
        if checks["simp"]:
            flags.append("simp_chars=%s" % "".join(checks["simp"]))
        if checks["missing_digits_en"] or checks["missing_digits_zh"]:
            flags.append("missing_digits en=%s zh=%s" % (checks["missing_digits_en"], checks["missing_digits_zh"]))
        out["media_error"] = "check_flags: " + "; ".join(flags)
    return out


def transcribe_voice(path: str, timeout_s: int = VOICE_TIMEOUT_S) -> dict:
    """ffmpeg to 16k mono wav, whisper-cli -l yue. Returns transcript or error."""
    t0 = time.time()
    if not path or not os.path.isfile(path):
        return {"transcript": "", "media_model": "whisper.cpp/yue", "media_error": "voice_file_missing", "elapsed_s": 0}
    if not os.path.isfile(WHISPER_MODEL):
        return {"transcript": "", "media_model": "whisper.cpp/yue", "media_error": "whisper_model_missing", "elapsed_s": 0}
    tmpdir = tempfile.mkdtemp(prefix="wa-voice-")
    wav = os.path.join(tmpdir, "audio16k.wav")
    try:
        # Convert
        conv = subprocess.run(
            [FFMPEG, "-y", "-i", path, "-ac", "1", "-ar", "16000", "-f", "wav", wav],
            capture_output=True, text=True, timeout=min(30, timeout_s),
        )
        if conv.returncode != 0 or not os.path.isfile(wav):
            err = (conv.stderr or conv.stdout or "")[-400:]
            return {
                "transcript": "",
                "media_model": "whisper.cpp/yue",
                "media_error": "ffmpeg_fail: %s" % err.replace("\n", " "),
                "elapsed_s": round(time.time() - t0, 2),
            }
        remaining = max(5, timeout_s - (time.time() - t0))
        out_prefix = os.path.join(tmpdir, "out")
        wh = subprocess.run(
            [WHISPER, "-m", WHISPER_MODEL, "-l", "yue", "-nt", "-np", "-of", out_prefix, "-otxt", "-f", wav],
            capture_output=True, text=True, timeout=remaining,
        )
        txt_path = out_prefix + ".txt"
        transcript = ""
        if os.path.isfile(txt_path):
            transcript = open(txt_path, encoding="utf-8", errors="replace").read().strip()
        if not transcript:
            # fallback to stdout
            transcript = (wh.stdout or "").strip()
            # strip whisper banners if any
            lines = [ln.strip() for ln in transcript.splitlines() if ln.strip() and not ln.strip().startswith("[")]
            transcript = "\n".join(lines).strip()
        if wh.returncode != 0 and not transcript:
            err = (wh.stderr or wh.stdout or "")[-400:]
            return {
                "transcript": "",
                "media_model": "whisper.cpp/yue+" + MODEL_TEXT,
                "media_error": "whisper_fail: %s" % err.replace("\n", " "),
                "elapsed_s": round(time.time() - t0, 2),
            }
        return {
            "transcript": transcript,
            "media_model": "whisper.cpp/yue+" + MODEL_TEXT,
            "media_error": "",
            "elapsed_s": round(time.time() - t0, 2),
        }
    except subprocess.TimeoutExpired:
        return {
            "transcript": "",
            "media_model": "whisper.cpp/yue",
            "media_error": "voice_timeout_%ss" % timeout_s,
            "elapsed_s": round(time.time() - t0, 2),
        }
    except Exception as e:
        return {
            "transcript": "",
            "media_model": "whisper.cpp/yue",
            "media_error": "voice_%s: %s" % (type(e).__name__, e),
            "elapsed_s": round(time.time() - t0, 2),
        }
    finally:
        try:
            for name in os.listdir(tmpdir):
                try:
                    os.remove(os.path.join(tmpdir, name))
                except Exception:
                    pass
            os.rmdir(tmpdir)
        except Exception:
            pass


def describe_image(path: str, timeout_s: int = IMAGE_TIMEOUT_S) -> dict:
    """Gemma vision: describe + OCR. macOS Vision/pyobjc not installed — vision model only."""
    t0 = time.time()
    if not path or not os.path.isfile(path):
        return {"transcript": "", "media_model": MODEL_VISION, "media_error": "image_file_missing", "elapsed_s": 0}
    try:
        # Cap image size for Ollama: if huge, still try (her photos are usually <1MB)
        raw = open(path, "rb").read()
        b64 = base64.b64encode(raw).decode("ascii")
        prompt = (
            "This is a photo from tenant 楊小姐 on WhatsApp. "
            "1) Briefly describe what you see in English (1-2 sentences). "
            "2) Transcribe ALL readable text in the image EXACTLY as written "
            "(keep original language/script; do not translate amounts). "
            "If no text is readable, write OCR: (none). "
            "Format:\nDescription: ...\nOCR: ..."
        )
        remaining = max(10, timeout_s - (time.time() - t0))
        content = _chat(MODEL_VISION, prompt, images=[b64], timeout=remaining)
        return {
            "transcript": content.strip(),
            "media_model": MODEL_VISION + "+" + MODEL_TEXT,
            "media_error": "" if content.strip() else "vision_empty",
            "elapsed_s": round(time.time() - t0, 2),
        }
    except Exception as e:
        return {
            "transcript": "",
            "media_model": MODEL_VISION,
            "media_error": "image_%s: %s" % (type(e).__name__, e),
            "elapsed_s": round(time.time() - t0, 2),
        }


def enrich_media_fields(item: dict) -> dict:
    """Mutate item with transcript, summary_en, summary_zh_hant, media_model, media_error.
    Never raises; on failure sets media_error and leaves summaries empty so POST can proceed.
    """
    typ = (item.get("type") or "").lower()
    path = item.get("staged_path") or ""
    caption = (item.get("caption") or item.get("text") or "").strip()
    fields = {
        "transcript": "",
        "summary_en": "",
        "summary_zh_hant": "",
        "media_model": "",
        "media_error": "",
    }
    try:
        if typ in ("audio", "voice"):
            tr = transcribe_voice(path, timeout_s=VOICE_TIMEOUT_S)
            fields["transcript"] = tr.get("transcript") or ""
            fields["media_model"] = tr.get("media_model") or ""
            fields["media_error"] = tr.get("media_error") or ""
            fields["media_elapsed_s"] = tr.get("elapsed_s")
            src = fields["transcript"]
            if caption:
                src = (src + "\n" + caption).strip() if src else caption
            if src and not fields["media_error"]:
                bi = bilingual_summary(src, context="WhatsApp voice note from 楊小姐 (Cantonese/Chinese)")
                fields["summary_en"] = bi.get("summary_en") or ""
                fields["summary_zh_hant"] = bi.get("summary_zh_hant") or ""
                fields["media_model"] = bi.get("media_model") and (tr.get("media_model") or bi["media_model"]) or fields["media_model"]
                # prefer combined model label
                fields["media_model"] = "whisper.cpp/yue+" + MODEL_TEXT
                if bi.get("media_error"):
                    fields["media_error"] = (fields["media_error"] + "; " if fields["media_error"] else "") + bi["media_error"]
            elif not src and not fields["media_error"]:
                fields["media_error"] = "voice_empty_transcript"
        elif typ in ("image", "photo"):
            im = describe_image(path, timeout_s=IMAGE_TIMEOUT_S)
            fields["transcript"] = im.get("transcript") or ""
            fields["media_model"] = im.get("media_model") or ""
            fields["media_error"] = im.get("media_error") or ""
            fields["media_elapsed_s"] = im.get("elapsed_s")
            src = fields["transcript"]
            if caption:
                src = (src + "\nCaption: " + caption).strip() if src else ("Caption: " + caption)
            if src and not (fields["media_error"] and not fields["transcript"]):
                bi = bilingual_summary(src, context="WhatsApp photo from 楊小姐")
                fields["summary_en"] = bi.get("summary_en") or ""
                fields["summary_zh_hant"] = bi.get("summary_zh_hant") or ""
                fields["media_model"] = MODEL_VISION + "+" + MODEL_TEXT
                if bi.get("media_error"):
                    fields["media_error"] = (fields["media_error"] + "; " if fields["media_error"] else "") + bi["media_error"]
            elif not src:
                fields["media_error"] = fields["media_error"] or "image_unreadable"
        else:
            # video/doc/file: no ASR/OCR wiring beyond caption note
            fields["media_model"] = ""
            fields["media_error"] = "media_type_not_processed:%s" % typ
            if caption:
                bi = bilingual_summary(caption, context="WhatsApp %s caption from 楊小姐" % typ)
                fields["transcript"] = caption
                fields["summary_en"] = bi.get("summary_en") or ""
                fields["summary_zh_hant"] = bi.get("summary_zh_hant") or ""
                fields["media_model"] = MODEL_TEXT
                if bi.get("media_error"):
                    fields["media_error"] = fields["media_error"] + "; " + bi["media_error"]
    except Exception as e:
        fields["media_error"] = "enrich_%s: %s" % (type(e).__name__, e)
        _log("enrich error %s" % fields["media_error"])
    item.update(fields)
    _log("enrich type=%s file=%s err=%s model=%s" % (
        typ, item.get("file_name") or "", fields.get("media_error") or "", fields.get("media_model") or ""))
    return item


if __name__ == "__main__":
    import sys
    if len(sys.argv) < 3:
        print("usage: wa_media.py voice|image <path>")
        raise SystemExit(2)
    kind, p = sys.argv[1], sys.argv[2]
    it = {"type": "audio" if kind == "voice" else "image", "staged_path": p, "caption": "", "text": "", "file_name": os.path.basename(p)}
    enrich_media_fields(it)
    print(json.dumps({k: it.get(k) for k in (
        "type", "file_name", "transcript", "summary_en", "summary_zh_hant", "media_model", "media_error", "media_elapsed_s"
    )}, ensure_ascii=False, indent=2))
