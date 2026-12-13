#!/usr/bin/env python3
"""SHADOW beta: local Ollama summary for WhatsApp 楊小姐 messages.
Writes ONLY under ~/Projects/local-ai/beta/whatsapp/. Never POSTs off-Mini.
Call schedule_after_post(items) from watcher AFTER webhook POST returns.

TEXT-ONLY for this beta shadow file. Live media enrichment happens in watcher
via wa_media.py before POST. Image/voice items here get a short note plus any
caption bilingual summary.
"""
from __future__ import annotations
import datetime, json, os, re, threading, urllib.request
from zoneinfo import ZoneInfo

PT = ZoneInfo("America/Los_Angeles")
DIR = os.path.expanduser("~/Projects/local-ai")
OUT_DIR = os.path.join(DIR, "beta", "whatsapp")
OLLAMA_CHAT = "http://127.0.0.1:11434/api/chat"
MODEL_TEXT = "qwen3:14b"       # heavy Chinese / Cantonese text
TIMEOUT_S = 60
SIMP_HINTS = set("这说们账电费请给时间钱号发个为来对与关开现经还过从会后当面东车门长马风鱼龙")
_DIGIT_RE = re.compile(r"\d+(?:\.\d+)?")

def _now_pt():
    return datetime.datetime.now(PT)

def _log_local(msg: str):
    try:
        p = os.path.join(DIR, "shadow.log")
        with open(p, "a", encoding="utf-8") as f:
            f.write("%s %s\n" % (_now_pt().isoformat(timespec="seconds"), msg))
    except Exception:
        pass

def _chat(model: str, content: str, timeout: int = TIMEOUT_S) -> str:
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": content}],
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
    return sorted({c for c in (text or "") if c in SIMP_HINTS})

def _digits(text: str) -> list:
    return _DIGIT_RE.findall(text or "")

def _amount_digits(text: str) -> list:
    src = text or ""
    if len(src) <= 220:
        return _digits(src)
    found = []
    for m in re.finditer(r"(\d+(?:\.\d+)?)\s*(?:元|萬|呎|港幣|HKD|\$|費|價|租)", src):
        found.append(m.group(1))
    out=[]
    for d in found:
        if d not in out: out.append(d)
    return out or _digits(src)[:8]

def _parse_bilingual(raw: str) -> tuple[str, str]:
    t = (raw or "").replace("\r\n", "\n")
    m_en = re.search(r"(?is)^\s*English\s*[:：]\s*(.*?)(?=^\s*繁體中文\s*[:：]|^\s*Traditional\s*Chinese\s*[:：]|\Z)", t, re.M)
    m_zh = re.search(r"(?is)^\s*(?:繁體中文|Traditional\s*Chinese)\s*[:：]\s*(.*?)(?=^\s*Action needed\?|\Z)", t, re.M)
    en = m_en.group(1).strip() if m_en else ""
    zh = m_zh.group(1).strip() if m_zh else ""
    if not en and not zh:
        en = t.strip()
    return en, zh

def _ensure_digits(section: str, digits: list) -> str:
    s = section or ""
    if not any(d not in s for d in digits):
        return s
    line = "Amounts/數字: " + ", ".join(digits)
    if line in s:
        return s
    return (s.rstrip() + "\n" + line).strip()

def _summarize_bilingual(text: str) -> str:
    """Return markdown block English: / 繁體中文： with checks. No format= to Ollama."""
    src = (text or "").strip()
    prompt = (
        "You summarize a WhatsApp message from 楊小姐 (tenant) for the landlord.\n"
        "Output EXACTLY this format (no other headings):\n"
        "English:\n"
        "<1-3 short English lines with the same facts>\n"
        "繁體中文：\n"
        "<1-3 short Traditional Chinese (繁體, NEVER Simplified) lines with the same facts>\n"
        "Action needed? yes/no – <brief why>\n\n"
        "Rules:\n"
        "- Keep EVERY amount, date, phone number and proper name IDENTICAL in both sections "
        "(same digits; do not rewrite numbers).\n"
        "- Traditional Chinese only in the 繁體中文 section.\n"
        "- Be concise. Message may be Cantonese or Chinese.\n\n"
        "MESSAGE:\n" + src
    )
    raw = ""
    checks_lines = []
    for attempt in range(2):
        p = prompt if attempt == 0 else (
            "STRICT RETRY. Previous output had Simplified Chinese or missing digits. "
            "Use ONLY Traditional Chinese (繁體). Copy every amount digit string from MESSAGE into BOTH sections as numerals (1200 not 12 million).\n\n" + prompt
        )
        try:
            raw = _chat(MODEL_TEXT, p, timeout=TIMEOUT_S)
        except Exception as e:
            return "(shadow bilingual error: %s)" % type(e).__name__
        en, zh = _parse_bilingual(raw)
        simp = _find_simp(zh)
        miss_en = [d for d in _amount_digits(src) if d not in en]
        miss_zh = [d for d in _amount_digits(src) if d not in zh]
        if not simp and not miss_en and not miss_zh:
            break
        checks_lines.append("retry flags: simp=%s miss_en=%s miss_zh=%s" % ("".join(simp), miss_en, miss_zh))
    en, zh = _parse_bilingual(raw)
    req = _amount_digits(src)
    en = _ensure_digits(en, req)
    zh = _ensure_digits(zh, req)
    simp = _find_simp(zh)
    miss_en = [d for d in req if d not in en]
    miss_zh = [d for d in req if d not in zh]
    parts = []
    # Prefer structured block even if model already labeled
    if en or zh:
        parts.append("English:\n%s" % (en or "(empty)"))
        parts.append("繁體中文：\n%s" % (zh or "(empty)"))
        # Keep Action needed line from raw if present
        m_act = re.search(r"(?im)^\s*Action needed\?.*$", raw)
        if m_act:
            parts.append(m_act.group(0).strip())
    else:
        parts.append(raw)
    if simp or miss_en or miss_zh or checks_lines:
        flags = []
        if simp:
            flags.append("simp_chars=%s" % "".join(simp))
        if miss_en or miss_zh:
            flags.append("missing_digits en=%s zh=%s" % (miss_en, miss_zh))
        flags.extend(checks_lines)
        parts.append("_checks: %s_" % "; ".join(flags))
    return "\n\n".join(parts)

def _append_day_file(timestamp_iso: str, block: str, suffix: str = ""):
    os.makedirs(OUT_DIR, exist_ok=True)
    day = _now_pt().strftime("%Y-%m-%d")
    try:
        day = datetime.datetime.fromisoformat(timestamp_iso).astimezone(PT).strftime("%Y-%m-%d")
    except Exception:
        pass
    name = "%s%s.md" % (day, suffix)
    path = os.path.join(OUT_DIR, name)
    header_needed = not os.path.exists(path) or os.path.getsize(path) == 0
    with open(path, "a", encoding="utf-8") as f:
        if header_needed:
            f.write("# WhatsApp local-AI shadow (%s)\n\n" % day)
            f.write("On-Mini only. Model: text=%s. Bilingual EN + 繁體. think=false.\n\n" % MODEL_TEXT)
        f.write("## %s\n\n" % timestamp_iso)
        f.write(block.rstrip() + "\n\n")
    return path

def shadow_one(item: dict, out_suffix: str = "") -> str | None:
    """Process one message item. Text-only shadow; media notes only (live path uses wa_media)."""
    ts = item.get("time") or _now_pt().isoformat(timespec="seconds")
    typ = (item.get("type") or "text").lower()
    text = (item.get("text") or item.get("caption") or "").strip()
    # If live enrichment already filled bilingual fields, mirror them into the shadow file
    if item.get("summary_en") or item.get("summary_zh_hant") or item.get("transcript"):
        parts = []
        if typ in ("audio", "voice", "image", "photo", "video", "document", "sticker"):
            parts.append("_media type=%s (enriched at staging)._ " % typ)
        if item.get("transcript"):
            parts.append("**Transcript/OCR:** %s" % item.get("transcript"))
        if item.get("summary_en") or item.get("summary_zh_hant"):
            parts.append("English:\n%s" % (item.get("summary_en") or "(empty)"))
            parts.append("繁體中文：\n%s" % (item.get("summary_zh_hant") or "(empty)"))
        if item.get("media_model"):
            parts.append("_media_model: %s_" % item.get("media_model"))
        if item.get("media_error"):
            parts.append("_media_error: %s_" % item.get("media_error"))
        return _append_day_file(ts, "\n\n".join(parts), suffix=out_suffix)

    parts = []
    media_types = ("audio", "voice", "image", "photo", "video", "document", "sticker")
    if typ in media_types:
        parts.append(
            "_media type=%s — shadow mirrors caption only; live ASR/OCR is in watcher wa_media._" % typ
        )
        if text:
            parts.append("**Caption/text:** %s" % text)
            parts.append(_summarize_bilingual(text))
        else:
            parts.append("(no caption/text to summarize)")
    else:
        if not text:
            text = "(non-text item type=%s file=%s)" % (typ, item.get("file_name") or "")
        parts.append("**Original:** %s" % text)
        parts.append(_summarize_bilingual(text))
    block = "\n\n".join(parts)
    return _append_day_file(ts, block, suffix=out_suffix)

def _worker(items):
    try:
        for it in items or []:
            try:
                shadow_one(it)
            except Exception as e:
                _log_local("shadow_one error %s: %s" % (type(e).__name__, e))
                try:
                    ts = (it or {}).get("time") or _now_pt().isoformat(timespec="seconds")
                    _append_day_file(ts, "(shadow error: %s)" % type(e).__name__)
                except Exception:
                    pass
    except Exception as e:
        _log_local("worker fatal %s: %s" % (type(e).__name__, e))

def schedule_after_post(items) -> None:
    """Fire-and-forget daemon thread. Must never raise to caller / never delay watcher."""
    try:
        snapshot = list(items or [])
        t = threading.Thread(target=_worker, args=(snapshot,), name="localai-wa-shadow", daemon=True)
        t.start()
    except Exception as e:
        _log_local("schedule fail %s: %s" % (type(e).__name__, e))

def shadow_one_sync_for_test(item: dict, out_suffix: str = "") -> str | None:
    """Synchronous helper for dry-run tests (not used by watcher)."""
    return shadow_one(item, out_suffix=out_suffix)

if __name__ == "__main__":
    import sys
    fake = {
        "sender": "楊小姐",
        "chat": "許有朋租客",
        "time": _now_pt().isoformat(timespec="seconds"),
        "text": sys.argv[1] if len(sys.argv) > 1 else "聽日交租，唔該提我。",
        "type": "text",
    }
    print(shadow_one_sync_for_test(fake, out_suffix="-bilingual-test"))
