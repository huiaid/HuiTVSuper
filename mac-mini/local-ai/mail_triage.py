#!/usr/bin/env python3
"""SHADOW beta: local Ollama mail triage. Writes digest under beta/mail/ only.
Never sends output off the Mini. Exit nonzero if any model batch failed.
Usage:
  python3 ~/Projects/local-ai/mail_triage.py --input /path/to/items.json
  # items.json = JSON array OR JSONL; each item: account, folder, from, subject, date, snippet|body
  # optional: list_unsubscribe (header), headers (dict)
"""
from __future__ import annotations
import argparse, datetime, json, os, re, sys, time, urllib.request, urllib.error
from collections import Counter, defaultdict
from zoneinfo import ZoneInfo

PT = ZoneInfo("America/Los_Angeles")
OLLAMA = "http://127.0.0.1:11434/api/chat"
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


MODEL_DEFAULT = _selected_local_model("text", "qwen3:14b")
MODEL_CN = "qwen3:14b"
DIR = os.path.expanduser("~/Projects/local-ai")
OUT_DIR = os.path.join(DIR, "beta", "mail")
BATCH = 12
TIMEOUT_S = 180  # overall wall-ish budget per batch call
RETRIES = 2       # retries after the first attempt (3 tries total)
BACKOFF_S = (1.5, 3.0)

# Watch hints checked on From+Subject (always win over deal-sender promo).
WATCH_SENDER_SUBJECT_HINTS = (
    # statement-ready / banks
    "CMB Wing Lung", "Wing Lung", "cmbwinglung", "DBS", "statement ready",
    "e-Statement", "e-statement", "estatement", "月結單", "月结单",
    # OTP / codes
    "verification code", "one-time", "one time", "OTP", "密碼", "密码",
    "驗證碼", "验证码", "一次性",
    # security / login / fraud
    "security", "login", "sign-in", "sign in", "signed in", "fraud",
    "登入", "登录",
    # parking / travel keep-attention (subject/from)
    "parking", "boarding pass", "itinerary",
    # insurance / FCSN
    "insurance", "FCSN", "Patty Chou",
)

# Booking-ish words: body hits alone do NOT beat known deal senders.
WATCH_BOOKING_WORDS = ("reservation", "booking")

# Promo keywords (EN + ZH). Applied only when NOT a watch/real-booking hit.
PROMO_KEYWORDS = (
    "unsubscribe", "sale", "% off", "percent off", "flash sale", "deal",
    "rewards points", "reward points", "free shipping", "coupon", "promo",
    "newsletter", "limited time", "discount", "clearance", "buy now",
    "flexible payments", "warranty offer", "home warranty",
    "personal loan", "home buying", "loan opportunity", "money-saving",
    "特價", "特价", "優惠", "优惠", "推廣", "推广", "限時", "限时",
    "折", "減", "减", "立減", "立减", "促銷", "促销", "折扣",
)

PROMO_FROM_MARKERS = (
    "promo@", "marketing@", "newsletter@", "deals@", "offers@", "rewards@",
)

PROMO_FROM_SUBDOMAINS = (
    "m", "mail", "email", "s", "reply", "news", "e",
)

# Known deal / cruise / retail-deal senders → promo-spam unless transactional booking.
DEAL_SENDER_MARKERS = (
    "travelzoo",
    "royalcaribbean", "carnival", "ncl.com", "ncl.", "norwegiancruise",
    "princess.com", "princesscruises", "celebritycruises", "celebrity.com",
    "hollandamerica", "vikingcruises", "viking.com",
    "groupon", "livingsocial", "slickdeals", "retailmenot", "rakuten",
    "honey.com", "dealnews", "bradfordexchange",
)

# Airline / hotel hosts for real trip confirmations → needs-attention.
AIRLINE_HOTEL_HOST_MARKERS = (
    "southwest", "united.com", "ual.com", "delta.com", "aa.com", "americanair",
    "alaskaair", "jetblue", "spirit.com", "spiritair", "hawaiianair",
    "aircanada", "britishairways", "lufthansa", "singaporeair", "cathay",
    "marriott", "hilton.com", "hyatt", "ihg.com", "wyndham", "choicehotels",
    "iflyoak",  # airport parking confirmations already covered by parking; keep host known
)

# Transactional local-parts that signal a real booking account.
TXN_LOCALPARTS = (
    "reservations@", "reservation@", "confirmation@", "confirmations@",
    "itinerary@", "itineraries@", "booking@", "bookings@",
)

DOORDASH_ORDER_RE = re.compile(r"doordash", re.I)
DOORDASH_ORDER_SUBJ_RE = re.compile(r"order\s+confirmation", re.I)

# Confirmation / itinerary number-ish patterns (keep loose; codes masked in digest).
TXN_NUMBER_RE = re.compile(
    r"(confirmation|itinerary|record\s*locator|pnr|conf\.?\s*no\.?|confirmation\s*#)"
    r"\s*[:#]?\s*[A-Z0-9]{5,}",
    re.I,
)
TXN_PHRASE_RE = re.compile(
    r"your\s+(reservation|booking|trip|itinerary)\s+(is\s+)?confirm",
    re.I,
)
TRIP_CONFIRM_SUBJ_RE = re.compile(
    r"(confirm(ing|ation)|itinerary|boarding\s*pass|your\s+trip|e-?ticket|"
    r"flight\s+confirm)",
    re.I,
)


def _haystack(it: dict) -> str:
    return " ".join([
        it.get("from") or "",
        it.get("subject") or "",
        it.get("snippet") or "",
    ])


def _sender_subject(it: dict) -> str:
    return " ".join([it.get("from") or "", it.get("subject") or ""])


def _from_addr(from_header: str) -> str:
    if not from_header:
        return ""
    m = re.search(r"<([^>]+)>", from_header)
    return (m.group(1) if m else from_header).strip().lower()


def _from_host(from_addr: str) -> str:
    addr = _from_addr(from_addr)
    if "@" not in addr:
        return ""
    return addr.rsplit("@", 1)[-1].strip().strip(">")


def _from_local(from_addr: str) -> str:
    addr = _from_addr(from_addr)
    if "@" not in addr:
        return ""
    return addr.split("@", 1)[0]


def has_list_unsubscribe(it: dict) -> bool:
    lu = it.get("list_unsubscribe") or ""
    if isinstance(lu, str) and lu.strip():
        return True
    headers = it.get("headers") or {}
    if isinstance(headers, dict):
        for k, v in headers.items():
            if str(k).lower() == "list-unsubscribe" and str(v or "").strip():
                return True
    return False


def has_promo_from_subdomain(it: dict) -> bool:
    host = _from_host(it.get("from") or "")
    if not host or "." not in host:
        return False
    labels = host.split(".")
    if len(labels) < 3:
        return False
    return labels[0] in PROMO_FROM_SUBDOMAINS


def is_doordash_order_confirmation(it: dict) -> bool:
    frm = it.get("from") or ""
    subj = it.get("subject") or ""
    return bool(DOORDASH_ORDER_RE.search(frm) and DOORDASH_ORDER_SUBJ_RE.search(subj))


def is_xai_notice(it: dict) -> bool:
    """Product notices from *.x.ai (incl. email.api.x.ai) → FYI whitelist."""
    host = _from_host(it.get("from") or "")
    return host == "x.ai" or host.endswith(".x.ai")


def is_deal_sender(it: dict) -> bool:
    hay = (_from_addr(it.get("from") or "") + " " + (it.get("from") or "")).lower()
    return any(m in hay for m in DEAL_SENDER_MARKERS)


def is_airline_hotel_host(it: dict) -> bool:
    host = _from_host(it.get("from") or "")
    frm = (it.get("from") or "").lower()
    blob = host + " " + frm
    return any(m in blob for m in AIRLINE_HOTEL_HOST_MARKERS)


def is_transactional_booking(it: dict) -> bool:
    """Real booking account / confirmation signs (not deal-blast CTAs)."""
    frm = (it.get("from") or "").lower()
    addr = _from_addr(frm)
    local = _from_local(frm)
    # local-parts like reservations@ / confirmation@ / itinerary@
    if any(p.rstrip("@") == local or p in addr or p in frm for p in TXN_LOCALPARTS):
        return True
    # noreply@ from airline/hotel with trip-confirm subject
    hay = _haystack(it)
    if TXN_NUMBER_RE.search(hay) or TXN_PHRASE_RE.search(hay):
        return True
    if is_airline_hotel_host(it) and TRIP_CONFIRM_SUBJ_RE.search(it.get("subject") or ""):
        return True
    # noreply booking-ish from airline/hotel host
    if is_airline_hotel_host(it) and local in ("noreply", "no-reply", "donotreply", "do-not-reply"):
        subj = (it.get("subject") or "").lower()
        if any(w in subj for w in ("confirm", "itinerary", "trip", "boarding", "reservation", "booking")):
            return True
    return False


def watch_hints_in_sender_subject(it: dict) -> bool:
    if is_doordash_order_confirmation(it):
        return False
    hay = _sender_subject(it).lower()
    return any(h.lower() in hay for h in WATCH_SENDER_SUBJECT_HINTS)


def body_or_full_booking_hit(it: dict) -> bool:
    hay = _haystack(it).lower()
    return any(w in hay for w in WATCH_BOOKING_WORDS)


def is_promo_hit(it: dict) -> bool:
    """Deterministic promo signals (subdomain / LU / keywords / from markers)."""
    if is_doordash_order_confirmation(it):
        return False
    if is_xai_notice(it):
        return False
    hay = _haystack(it)
    hay_l = hay.lower()
    from_l = (it.get("from") or "").lower()
    if any(m.lower() in from_l for m in PROMO_FROM_MARKERS):
        return True
    if has_promo_from_subdomain(it):
        return True
    if has_list_unsubscribe(it):
        return True
    if any(k.lower() in hay_l for k in PROMO_KEYWORDS):
        return True
    return False


def apply_label_overrides(it: dict, label: str, watch: bool, watch_reason: str) -> tuple:
    """Deterministic post-model rules.

    Returns (final_label, watch, watch_reason, rule_name|None).
    rule_name is None when the final label equals the incoming (raw) label
    and watch was not forced on by a rule that changes semantics — we treat
    label equality as model-only; if a rule fires but leaves the same label,
    still tag the rule so the digest shows what enforced it? Spec: model-only
    when final == raw. So if rule sets needs-attention and raw was already
    needs-attention → model-only.
    """
    raw_in = label if label in ("needs-attention", "FYI", "promo-spam") else "FYI"

    # 1) DoorDash plain order confirmation → FYI
    if is_doordash_order_confirmation(it):
        return "FYI", False, "", "doordash-order"

    # 2) Watch-list hit from sender/subject always wins (incl. over deal-sender)
    if watch_hints_in_sender_subject(it):
        reason = watch_reason or "watch-list"
        return "needs-attention", True, reason, "watch-sender-subject"

    # 3) Real transactional / airline-hotel trip confirmation → needs-attention
    if is_transactional_booking(it):
        return "needs-attention", True, watch_reason or "transactional-booking", "real-booking"

    # 4) x.ai / SpaceXSI product notices → FYI (ahead of subdomain / LU promo)
    if is_xai_notice(it):
        return "FYI", False, "", "xai-fyi"

    # 5) Known deal senders → promo (beats body booking/reservation words)
    if is_deal_sender(it):
        return "promo-spam", False, "", "deal-sender"

    # 6) Body/full booking words (non-deal) → needs-attention
    if body_or_full_booking_hit(it):
        return "needs-attention", True, watch_reason or "watch-list", "watch-booking-body"

    # 7) Generic promo signals
    if is_promo_hit(it):
        return "promo-spam", False, "", "promo"

    # 8) Keep / sanitize model label
    if label not in ("needs-attention", "FYI", "promo-spam"):
        return "FYI", bool(watch), watch_reason or "", "label-sanitize"
    return label, bool(watch), watch_reason or "", None


def now_pt():
    return datetime.datetime.now(PT)

def chinese_heavy(text: str) -> bool:
    if not text:
        return False
    cn = sum(1 for c in text if "\u4e00" <= c <= "\u9fff")
    return cn >= 8 or (len(text) > 0 and cn / max(len(text), 1) >= 0.25)

def load_items(path: str):
    raw = open(path, "r", encoding="utf-8").read().strip()
    if not raw:
        return []
    if raw.startswith("["):
        data = json.loads(raw)
        if not isinstance(data, list):
            raise ValueError("JSON root must be a list")
        return data
    out = []
    for i, line in enumerate(raw.splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        try:
            out.append(json.loads(line))
        except json.JSONDecodeError as e:
            raise ValueError("JSONL line %d: %s" % (i, e))
    return out

def normalize(it: dict) -> dict:
    snippet = it.get("snippet") or it.get("body") or ""
    if isinstance(snippet, str) and len(snippet) > 500:
        snippet = snippet[:500]
    lu = it.get("list_unsubscribe") or ""
    if not lu:
        headers = it.get("headers") or {}
        if isinstance(headers, dict):
            for k, v in headers.items():
                if str(k).lower() == "list-unsubscribe":
                    lu = v or ""
                    break
    return {
        "account": it.get("account") or "unknown",
        "folder": it.get("folder") or "",
        "from": it.get("from") or "",
        "subject": it.get("subject") or "",
        "date": it.get("date") or "",
        "snippet": snippet,
        "list_unsubscribe": lu if isinstance(lu, str) else str(lu or ""),
    }

def mask_codes(text: str) -> str:
    if not text:
        return text
    text = re.sub(r"(?<!\d)(\d{4,8})(?!\d)", "••••••", text)
    return text

def ollama_chat(model: str, prompt: str, timeout: int = TIMEOUT_S) -> str:
    # NOTE: do NOT send "format":"json". gemma4:e4b (MLX) → HTTP 501 without xgrammar.
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": prompt}],
        "stream": False,
        "think": False,
        "options": {"temperature": 0},
    }).encode("utf-8")
    req = urllib.request.Request(
        OLLAMA, data=body, method="POST",
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    msg = data.get("message") or {}
    return (msg.get("content") or "").strip()

def ollama_chat_retry(model: str, prompt: str, timeout: int = TIMEOUT_S) -> str:
    last = None
    attempts = 1 + RETRIES
    for i in range(attempts):
        try:
            return ollama_chat(model, prompt, timeout=timeout)
        except Exception as e:
            last = e
            if i < attempts - 1:
                delay = BACKOFF_S[min(i, len(BACKOFF_S) - 1)]
                time.sleep(delay)
    raise last

def extract_json(text: str):
    if not text:
        raise ValueError("empty model output")
    text = text.strip()
    text = re.sub(r"^```(?:json)?\s*", "", text)
    text = re.sub(r"\s*```$", "", text)
    try:
        return json.loads(text)
    except Exception:
        pass
    m = re.search(r"\[[\s\S]*\]", text)
    if m:
        chunk = m.group(0)
        try:
            return json.loads(chunk)
        except Exception:
            try:
                obj, _ = json.JSONDecoder().raw_decode(chunk)
                return obj
            except Exception:
                pass
    m = re.search(r"\{[\s\S]*\}", text)
    if m:
        chunk = m.group(0)
        try:
            return json.loads(chunk)
        except Exception:
            try:
                obj, _ = json.JSONDecoder().raw_decode(chunk)
                return obj
            except Exception:
                pass
    objs = []
    dec = json.JSONDecoder()
    i = 0
    s = text
    while i < len(s):
        while i < len(s) and s[i].isspace():
            i += 1
        if i >= len(s):
            break
        try:
            obj, end = dec.raw_decode(s, i)
            objs.append(obj)
            i = end
        except Exception:
            i += 1
    if objs:
        if len(objs) == 1 and isinstance(objs[0], list):
            return objs[0]
        return objs
    raise ValueError("no JSON found in model output")

def _source_tag(raw_label: str, final_label: str, rule: str | None) -> str:
    if raw_label == final_label:
        return "model-only"
    if rule:
        return "rule-override:%s" % rule
    return "rule-override:unknown"

def triage_batch(items: list) -> tuple:
    """Return (results list, model name, elapsed_s). Raises on model failure."""
    blob = "\n".join(
        "%d. account=%s folder=%s from=%s subject=%s date=%s snippet=%s"
        % (i + 1, it["account"], it["folder"], it["from"], it["subject"], it["date"],
           mask_codes(it["snippet"]).replace("\n", " "))
        for i, it in enumerate(items)
    )
    joined = " ".join(it["subject"] + " " + it["snippet"] for it in items)
    model = MODEL_CN if chinese_heavy(joined) else MODEL_DEFAULT
    prompt = (
        "You triage FAKE or real email metadata for a local shadow digest. "
        "Return ONLY one JSON object: {\"items\":[...]} where items is an array of objects:\n"
        '{"n": <int>, "label": "needs-attention"|"FYI"|"promo-spam", '
        '"watch": true|false, "watch_reason": "<short or empty>", '
        '"note": "<one short line>"}\n'
        "Rules (a deterministic layer will enforce after you; still try to match):\n"
        "- needs-attention + watch=true: bank statement-ready, OTP/codes, sign-in/fraud, "
        "parking confirmations, REAL airline/hotel trip confirmations/itineraries "
        "(confirmation number, 'your reservation/booking is confirmed'). "
        "EXCEPT plain DoorDash order confirmations → FYI. "
        "EXCEPT Travelzoo/cruise/deal-blast mail that only mentions booking in the body → promo-spam.\n"
        "- promo-spam: marketing/deals/sales, Travelzoo, cruise line deals, retail blasts, "
        "List-Unsubscribe bulk, marketing From subdomains (m./mail./email./s./reply./news./e.).\n"
        "- FYI: informational, DoorDash order receipts, x.ai / SpaceXSI product notices "
        "(even with List-Unsubscribe).\n"
        "- Never put OTP digits in note (write 'code present (masked)').\n"
        "- Be concise. Deterministic.\n\n"
        "ITEMS:\n" + blob
    )
    t0 = time.time()
    raw = ollama_chat_retry(model, prompt)
    elapsed = time.time() - t0
    parsed = extract_json(raw)
    if isinstance(parsed, dict):
        if isinstance(parsed.get("items"), list):
            parsed = parsed["items"]
        elif "n" in parsed:
            parsed = [parsed]
        else:
            vals = list(parsed.values())
            if vals and isinstance(vals[0], list):
                parsed = vals[0]
            else:
                parsed = vals
    if not isinstance(parsed, list):
        raise ValueError("expected JSON array from model")
    by_n = {}
    for obj in parsed:
        if not isinstance(obj, dict):
            continue
        n = int(obj.get("n") or 0)
        by_n[n] = obj
    results = []
    for i, it in enumerate(items, 1):
        obj = by_n.get(i) or {}
        raw_label = obj.get("label") or "FYI"
        if raw_label not in ("needs-attention", "FYI", "promo-spam"):
            raw_label = "FYI"
        note = mask_codes(str(obj.get("note") or ""))
        watch = bool(obj.get("watch"))
        watch_reason = mask_codes(str(obj.get("watch_reason") or ""))
        final, watch, watch_reason, rule = apply_label_overrides(
            it, raw_label, watch, watch_reason
        )
        source = _source_tag(raw_label, final, rule)
        results.append({
            "item": it,
            "label": final,
            "raw_label": raw_label,
            "source": source,
            "rule": rule or "",
            "watch": watch,
            "watch_reason": watch_reason,
            "note": note,
            "model": model,
            "model_s": round(elapsed, 2),
        })
    return results, model, elapsed

def render_digest(results: list, errors: list, meta: dict | None = None) -> str:
    ts = now_pt().strftime("%Y-%m-%d %H:%M:%S %Z")
    lines = [
        "# Local AI mail triage (SHADOW)",
        "",
        "Generated: %s" % ts,
        "Models: %s (default), %s (heavy Chinese). think=false, temperature=0."
        % (MODEL_DEFAULT, MODEL_CN),
        "This file stays on the Mini only.",
        "",
    ]
    meta = meta or {}
    if errors:
        n_fb = sum(1 for r in results if (r.get("model") == "none"))
        lines.append("## FAILURE")
        lines.append(
            "Model triage FAILED. status/errors below. "
            "Fell back to keyword rules for %d item(s)." % n_fb
        )
        for e in errors:
            lines.append("- %s" % e)
        if meta.get("models_used"):
            lines.append("- models_attempted: %s" % ", ".join(meta["models_used"]))
        lines.append("")
    elif meta.get("models_used"):
        lines.append("## Model status")
        lines.append(
            "OK — Gemma/Qwen used. batches=%s timings_s=%s"
            % (meta.get("batches", "?"), meta.get("timings", []))
        )
        lines.append("- models_used: %s" % ", ".join(meta["models_used"]))
        lines.append("")

    # Override / agreement summary
    n_total = len(results)
    n_model_only = sum(1 for r in results if r.get("source") == "model-only")
    override_rules = Counter()
    for r in results:
        src = r.get("source") or ""
        if src.startswith("rule-override:"):
            override_rules[src.split(":", 1)[1]] += 1
    n_with_raw = sum(1 for r in results if (r.get("raw_label") or "n/a") != "n/a")
    n_agree = sum(
        1 for r in results
        if (r.get("raw_label") or "n/a") != "n/a" and r.get("label") == r.get("raw_label")
    )
    agree_pct = (100.0 * n_agree / n_with_raw) if n_with_raw else 0.0
    lines.append("## Label sources")
    lines.append(
        "model-only=%d overrides=%d model_agreement=%.1f%% (%d/%d with raw label)"
        % (n_model_only, sum(override_rules.values()), agree_pct, n_agree, n_with_raw)
    )
    if override_rules:
        parts = ["%s=%d" % (k, override_rules[k]) for k in sorted(override_rules)]
        lines.append("- overrides by rule: %s" % ", ".join(parts))
    else:
        lines.append("- overrides by rule: (none)")
    lines.append("")

    by_acct = defaultdict(list)
    for r in results:
        by_acct[r["item"]["account"]].append(r)
    order = ("needs-attention", "FYI", "promo-spam")
    for acct in sorted(by_acct.keys()):
        lines.append("## Account: %s" % acct)
        lines.append("")
        groups = defaultdict(list)
        for r in by_acct[acct]:
            groups[r["label"]].append(r)
        for lab in order:
            rows = groups.get(lab) or []
            if not rows:
                continue
            lines.append("### %s (%d)" % (lab, len(rows)))
            for r in rows:
                it = r["item"]
                watch = " **[WATCH]**" if r["watch"] else ""
                reason = (" (%s)" % r["watch_reason"]) if r["watch"] and r["watch_reason"] else ""
                raw_l = r.get("raw_label") or "n/a"
                src = r.get("source") or "n/a"
                lines.append(
                    "- **%s** | %s | from `%s` | folder `%s`%s%s"
                    % (it["date"], it["subject"] or "(no subject)", it["from"], it["folder"], watch, reason)
                )
                lines.append(
                    "  - final=`%s` raw=`%s` source=`%s`"
                    % (r["label"], raw_l, src)
                )
                if r["note"]:
                    lines.append("  - %s" % r["note"])
            lines.append("")
        lines.append("")
    watches = [r for r in results if r["watch"]]
    lines.append("## Watch-list hits (%d)" % len(watches))
    if not watches:
        lines.append("- (none)")
    else:
        for r in watches:
            it = r["item"]
            lines.append(
                "- [%s] %s — %s — %s"
                % (it["account"], it["subject"], r["label"], r["watch_reason"] or r["note"] or "watch")
            )
    lines.append("")
    lines.append("---")
    lines.append("counts: total=%d needs-attention=%d FYI=%d promo-spam=%d watch=%d"
                 % (len(results),
                    sum(1 for r in results if r["label"] == "needs-attention"),
                    sum(1 for r in results if r["label"] == "FYI"),
                    sum(1 for r in results if r["label"] == "promo-spam"),
                    len(watches)))
    lines.append(
        "sources: model-only=%d overrides=%d agreement=%.1f%%"
        % (n_model_only, sum(override_rules.values()), agree_pct)
    )
    return "\n".join(lines) + "\n"

def main():
    ap = argparse.ArgumentParser(description="SHADOW local Ollama mail triage")
    ap.add_argument("--input", required=True, help="JSON array or JSONL of mail items")
    ap.add_argument("--out", help="optional explicit output path under beta/mail/")
    ap.add_argument("--prefix", default="", help="filename prefix, e.g. test-")
    args = ap.parse_args()
    os.makedirs(OUT_DIR, exist_ok=True)
    errors = []
    results = []
    models_used = []
    timings = []
    batches_ok = 0
    try:
        items = [normalize(x) for x in load_items(args.input)]
    except Exception as e:
        errors.append("load input failed: %s: %s" % (type(e).__name__, e))
        items = []
    if items:
        for start in range(0, len(items), BATCH):
            batch = items[start:start + BATCH]
            try:
                batch_results, model, elapsed = triage_batch(batch)
                results.extend(batch_results)
                models_used.append(model)
                timings.append(round(elapsed, 2))
                batches_ok += 1
            except Exception as e:
                detail = "%s: %s" % (type(e).__name__, e)
                if isinstance(e, urllib.error.HTTPError):
                    try:
                        body = e.read().decode("utf-8", "replace")[:300]
                    except Exception:
                        body = ""
                    detail = "HTTP %s %s — %s" % (e.code, e.reason, body or e)
                errors.append("batch %d-%d failed after retries: %s"
                              % (start + 1, start + len(batch), detail))
                for it in batch:
                    final, watch, watch_reason, rule = apply_label_overrides(
                        it, "FYI", False, "heuristic-fallback"
                    )
                    raw_label = "n/a"
                    source = _source_tag(raw_label, final, rule or "heuristic-fallback")
                    # force override tag when model failed
                    if not source.startswith("rule-override"):
                        source = "rule-override:%s" % (rule or "heuristic-fallback")
                    results.append({
                        "item": it, "label": final, "raw_label": raw_label,
                        "source": source, "rule": rule or "heuristic-fallback",
                        "watch": watch,
                        "watch_reason": watch_reason if watch else "",
                        "note": "(triage failed; see FAILURE)",
                        "model": "none",
                    })
    stamp = now_pt().strftime("%Y%m%d-%H%M%S")
    if args.out:
        out_path = args.out
    else:
        out_path = os.path.join(OUT_DIR, "%s%s.md" % (args.prefix, stamp))
    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    meta = {
        "models_used": models_used,
        "timings": timings,
        "batches": batches_ok,
    }
    body = render_digest(results, errors, meta)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(body)
    print(out_path)
    if errors:
        return 1
    return 0

if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        try:
            os.makedirs(OUT_DIR, exist_ok=True)
            p = os.path.join(OUT_DIR, "error-%s.md" % now_pt().strftime("%Y%m%d-%H%M%S"))
            open(p, "w", encoding="utf-8").write(
                "# Local AI mail triage ERROR\n\n## FAILURE\n\n%s: %s\n" % (type(e).__name__, e)
            )
            print(p)
        except Exception:
            print("mail_triage fatal: %s: %s" % (type(e).__name__, e), file=sys.stderr)
        sys.exit(1)
