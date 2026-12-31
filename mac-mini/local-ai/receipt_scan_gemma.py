#!/usr/bin/env python3
"""SHADOW: local Gemma receipt/payment/tax scan over a JSON message list (v3).

Writes digest under beta/receipts/ only. Never touches seen-mids. No Grok.
No format field (gemma4:e4b MLX → 501). Masks OTPs/codes. Never logs passwords.

v3: HTML-stripped total regex (cross-line/cell), phishing drop only for clear
brand impersonation+bait (else review-sender keep), ESP allow-list, tighter
qwen fallback (parse fail / conf<0.4 / category conflict only).

Usage:
  /usr/bin/python3 ~/Projects/local-ai/receipt_scan_gemma.py --input msgs.json
  /usr/bin/python3 ~/Projects/local-ai/receipt_scan_gemma.py --input msgs.json --tag gmail-v2
"""
from __future__ import annotations

import argparse
import datetime
import json
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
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


MODEL = _selected_local_model("text", "qwen3:14b")
FALLBACK_MODEL = "qwen3:14b"
BATCH = 12
TIMEOUT_S = 180
RETRIES = 2
BACKOFF_S = (1.5, 3.0)
BODY_LIMIT = 6000
OUT_DIR = Path.home() / "Projects" / "local-ai" / "beta" / "receipts"
CATEGORIES = (
    "receipt", "payment", "renewal", "subscription",
    "trial", "order", "tax-form", "none",
)
HIT_CATS = set(CATEGORIES) - {"none"}
TAX_CATS = {"tax-form"}
RECEIPT_SUB_CATS = {"receipt", "payment", "renewal", "subscription", "trial", "order"}

# Brand → allowed From/Return-Path domains (exact or subdomain).
BRAND_DOMAINS: dict[str, tuple[str, ...]] = {
    "apple": ("apple.com", "email.apple.com", "id.apple.com", "orders.apple.com", "applecard.apple", "post.applecard.apple"),
    "apple card": ("apple.com", "applecard.apple", "post.applecard.apple"),
    "icloud": ("apple.com", "icloud.com", "me.com", "email.apple.com"),
    "amazon": ("amazon.com", "amazon.co.uk", "amazon.ca", "amazonses.com", "amazon.co.jp"),
    "youtube": ("youtube.com", "google.com", "googlemail.com"),
    "google": ("google.com", "googlemail.com", "gsuite.google.com"),
    "doordash": ("doordash.com", "mail.doordash.com"),
    "walmart": ("walmart.com", "email.walmart.com", "em.walmart.com"),
    "coinbase": ("coinbase.com", "info.coinbase.com", "mail.coinbase.com"),
    "slack": ("slack.com", "email.slack.com"),
    "linkedin": ("linkedin.com", "em.linkedin.com", "e.linkedin.com"),
    "netflix": ("netflix.com", "mailer.netflix.com"),
    "paypal": ("paypal.com", "paypal.co.uk"),
    "microsoft": ("microsoft.com", "email.microsoft.com", "accountprotection.microsoft.com"),
    "spotify": ("spotify.com", "mail.spotify.com"),
    "adobe": ("adobe.com", "mail.adobe.com"),
    "bestbuy": ("bestbuy.com", "email.bestbuy.com"),
    "target": ("target.com", "email.target.com", "email-target.com"),
    "costco": ("costco.com", "email.costco.com"),
    "southwest": ("southwest.com", "luv.southwest.com"),
    "united": ("united.com", "email.united.com"),
    "americanexpress": ("americanexpress.com", "aexp.com", "welcome.americanexpress.com"),
    "amex": ("americanexpress.com", "aexp.com"),
    "capitalone": ("capitalone.com", "email.capitalone.com"),
    "chase": ("chase.com", "email.chase.com", "jpmorganchase.com"),
    "bankofamerica": ("bankofamerica.com", "bofa.com", "email.bankofamerica.com"),
    "bofa": ("bankofamerica.com", "bofa.com"),
    "rocketmortgage": ("rocketmortgage.com", "t.rocketmortgage.com", "e.rocketmortgage.com", "quickenloans.com"),
    "rocket": ("rocketmortgage.com", "t.rocketmortgage.com", "e.rocketmortgage.com"),
    "birdie": ("birdie.com.hk",),
    "touchnet": ("touchnet.com", "purdue.edu"),
    "campus payments": ("touchnet.com", "purdue.edu"),
    "purdue": ("touchnet.com", "purdue.edu", "campusespmail.com"),
    "farmers": ("farmers.com", "farmersinsurance.com", "email.farmers.com", "farmersagency.com", "myfarmers.com"),
    "fedex": ("fedex.com", "email.fedex.com"),
    "ups": ("ups.com", "email.ups.com"),
    "usps": ("usps.com", "email.usps.com"),
    "kraken": ("kraken.com", "mail.kraken.com"),
    "honda": ("honda.com", "email.honda.com", "hondafinancialservices.com"),
    "parallels": ("parallels.com", "email.parallels.com"),
    "substack": ("substack.com",),
    "morgan stanley": ("morganstanley.com", "morganstanleyclientserv.com"),
    "empower": ("empower.com", "email.empower.com"),
}


# Known email-service / ESP domains (From or Return-Path may use these).
ESP_DOMAINS: tuple[str, ...] = (
    "sendgrid.net", "amazonses.com", "amazonaws.com",
    "exacttarget.com", "exct.net", "exacttarget.com", "mc.salesforce.com",
    "salesforce.com", "sfmc-content.com", "sfdc.net",
    "mailchimp.com", "mcsv.net", "mandrillapp.com",
    "braze.com", "brz.ai",
    "sparkpostmail.com", "sparkpost.com",
    "mailgun.org", "mailgun.com",
    "rsgsv.net", "list-manage.com",
    "epsilon.com", "cheetahmail.com",
    "klaviyo.com", "kla.v",
    "postmarkapp.com", "sendinblue.com", "brevo.com",
    "campaignmonitor.com", "cmail19.com",
    "mailjet.com", "mandrill.com",
    "constantcontact.com", "ctctcdn.com",
    "hubspotemail.net", "hs-sales-engage.com",
)

# Brands where hard-drop requires impersonation + bait (not soft review).
HARD_DROP_BRANDS = frozenset({"apple", "icloud", "amazon", "paypal", "microsoft", "google"})

PHISH_BAIT_RE = re.compile(
    r"(?i)("
    r"blocked\s+your\s+account|account\s+has\s+been\s+blocked|"
    r"photos?\s+and\s+videos?\s+will\s+be\s+deleted|"
    r"renew\s+your\s+(?:free\s+)?subscription|"
    r"payment\s+method\s+has\s+expired|"
    r"verify\s+(?:your\s+)?(?:account|identity|password)|"
    r"confirm\s+your\s+(?:password|identity|credentials)|"
    r"urgent(?:ly)?\s+(?:action|verify|update)|"
    r"click\s+here\s+to\s+(?:unlock|verify|restore)|"
    r"suspended\s+your\s+account|unusual\s+sign[- ]?in"
    r")"
)

# Few-shot examples (merchant / total / category only — no card or personal data).
FEW_SHOT = [
    {
        "from": "Apple Store <order_online_confirmation@email.apple.com>",
        "subject": "We're processing your order W1484275845",
        "body_excerpt": "Order Total $2,428.40  Subtotal $2,199.00  Tax $214.40",
        "category": "order",
        "merchant": "Apple Store",
        "amount": "$2,428.40",
    },
    {
        "from": "YouTube <noreply-purchases@youtube.com>",
        "subject": "Your YouTube Super Chat receipt from Oct 23, 2026",
        "body_excerpt": "Price: $20.00 Tax: $0.00 Total: $20.00",
        "category": "receipt",
        "merchant": "YouTube",
        "amount": "$20.00",
    },
    {
        "from": "Campus Payments <campuspayments@touchnet.com>",
        "subject": "Bursar Notice - Scheduled Payment Completed",
        "body_excerpt": "Amount: $3,670.75 Payment Method: bank Memo: Installment 2 of 3",
        "category": "payment",
        "merchant": "Campus Payments",
        "amount": "$3,670.75",
    },
    {
        "from": "DoorDash Order <noreply@doordash.com>",
        "subject": "Order Confirmation for Angus from Egghead",
        "body_excerpt": "Total $35.58  Subtotal $28.00  Tax $2.50  Tip $5.08",
        "category": "order",
        "merchant": "DoorDash",
        "amount": "$35.58",
    },
    {
        "from": "Rocket Mortgage Servicing <RocketMortgage@t.rocketmortgage.com>",
        "subject": "Your new monthly statement is ready for you to review.",
        "body_excerpt": "Your new monthly statement is now available online.",
        "category": "payment",
        "merchant": "Rocket Mortgage",
        "amount": "",
    },
]

TOTAL_LABEL_RE = re.compile(
    r"(?i)\b("
    r"order\s*total|grand\s*total|total\s*charged|amount\s*charged|"
    r"amount\s*paid|total\s*paid|total\s*due|amount\s*due|"
    r"total\s*amount(?:\s*due)?|payment\s*amount|amount\s*:\s*|total\s*:"
    r"|price\s*:\s*|you\s*paid|charged\s*)"
    r"\b"
)
EXCLUDE_LABEL_RE = re.compile(
    r"(?i)\b(subtotal|sub-total|tax(?!\s*form)|shipping|tip|discount|savings|"
    r"estimated\s*tax|sales\s*tax|vat)\b"
)
MONEY_RE = re.compile(
    r"(?i)(?:HK\$|US\$|USD\s*|\$|€|£)\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|"
    r"[0-9]+(?:\.[0-9]{1,2})?)"
    r"|"
    r"\b([0-9]{1,3}(?:,[0-9]{3})*\.[0-9]{2})\b"
)
# Specific IRS-style form types (NOT bare "1099" alone; NOT bare "tax form")
TAX_FORM_SPECIFIC_RE = re.compile(
    r"(?i)\b("
    r"1099-(?:DIV|INT|B|MISC|NEC|K|R|S|G|A|C|OID)|"
    r"W-?2|1098(?:-[TE])?|K-?1|5498|1095(?:-[ABC])?"
    r")\b"
)
# Bare 1099 allowed only with availability/issuer context (Coinbase path)
TAX_FORM_BARE_1099_RE = re.compile(r"(?i)\b1099\b")
TAX_FORM_CONTEXT_RE = re.compile(
    r"(?i)("
    r"(?:tax\s*year|ty)\s*20\d{2}|\b20\d{2}\s*tax\s*year\b|"
    r"\b(?:for|tax)\s*year\s*20\d{2}\b|"
    r"(?:will\s+be|is|are|now)\s+available(?:\s+online)?|"
    r"form\s+available|available\s+to\s+(?:download|view|access)|"
    r"ready\s+to\s+(?:download|view|access)|"
    r"tax\s+documents?\s+(?:are|is)\s+ready|"
    r"\bcoinbase\b"
    r")"
)
TAX_PROMO_RE = re.compile(
    r"(?i)\b(eligible for|tax relief|irs relief|behind on your taxes|"
    r"tax\s*season\s*deal|file\s*with\s*us|promo|offer|"
    r"save\s+half|halloween|markdowns?|%\s*off|sale)\b"
)
# Back-compat alias used elsewhere (mask_codes protect list still uses explicit forms)
TAX_FORM_TOKEN_RE = re.compile(
    r"(?i)\b("
    r"1099(?:-(?:DIV|INT|B|MISC|NEC|K|R|S|G|A|C|OID))?|"
    r"W-?2|1098(?:-[TE])?|K-?1|5498|1095(?:-[ABC])?"
    r")\b"
)


def now_pt() -> datetime.datetime:
    return datetime.datetime.now(PT)


def unique_paths(day: datetime.date, tag: str = "") -> tuple[Path, Path]:
    """YYYYMMDD.md + .json (or YYYYMMDD-<tag>); add -1/-2 if either exists. Never overwrite."""
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    tag_part = f"-{tag}" if tag else ""
    base = day.strftime("%Y%m%d") + tag_part
    n = 0
    while True:
        suffix = "" if n == 0 else f"-{n}"
        md = OUT_DIR / f"{base}{suffix}.md"
        js = OUT_DIR / f"{base}{suffix}.json"
        if not md.exists() and not js.exists():
            return md, js
        n += 1


def mask_codes(text: str) -> str:
    """Mask long digit runs, but keep tax-form ids (1099/W-2/…) and money amounts."""
    if not text:
        return text
    # Protect tax-form tokens so Coinbase 1099 etc. survive for the model + strict_tax_form
    protected: list[str] = []
    def _protect(m: re.Match) -> str:
        protected.append(m.group(0))
        return f"\x00P{len(protected)-1}P\x00"
    t = re.sub(
        r"(?i)\b(1099(?:-(?:DIV|INT|B|MISC|NEC|K|R|S|G|A|C|OID))?|W-?2|1098(?:-[TE])?|K-?1|5498|1095(?:-[ABC])?)\b",
        _protect,
        text,
    )
    # Protect currency amounts like $2,428.40 / HK$38.0 so regex-total results aren't mangled if re-masked
    t = re.sub(
        r"(?i)(?:HK\$|US\$|USD\s*|\$|€|£)\s*[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+\.[0-9]{2}",
        _protect,
        t,
    )
    t = re.sub(r"(?<!\d)(\d{4,8})(?!\d)", "••••••", t)
    for i, val in enumerate(protected):
        t = t.replace(f"\x00P{i}P\x00", val)
    return t


def extract_email_domain(addr: str) -> str:
    if not addr:
        return ""
    m = re.search(r"[\w.+\-]+@([\w.\-]+)", addr)
    if not m:
        # bare domain in angle brackets or Return-Path <...>
        m = re.search(r"@([\w.\-]+)", addr)
    if not m:
        m = re.search(r"\b([a-z0-9.\-]+\.[a-z]{2,})\b", addr.lower())
        return (m.group(1).lower() if m else "")
    return m.group(1).lower().rstrip(">")


def domain_matches(actual: str, allowed: tuple[str, ...]) -> bool:
    if not actual:
        return False
    a = actual.lower()
    for d in allowed:
        d = d.lower()
        if a == d or a.endswith("." + d):
            return True
    return False


def infer_brand(merchant: str, subject: str, frm: str) -> str:
    blob = f"{merchant} {subject} {frm}".lower()
    # longest brand key first; require word boundary so seekingalpha ≠ apple
    for brand in sorted(BRAND_DOMAINS.keys(), key=len, reverse=True):
        if re.search(r"(?<![a-z0-9])" + re.escape(brand) + r"(?![a-z0-9])", blob):
            return brand
    # special cases (also bounded)
    if re.search(r"(?<![a-z0-9])icloud(?![a-z0-9])", blob) or "cloud®" in blob or "cloud storage" in blob:
        return "icloud"
    if re.search(r"(?<![a-z0-9])apple(?![a-z0-9])", blob):
        return "apple"
    return ""


def is_esp_domain(dom: str) -> bool:
    return domain_matches(dom, ESP_DOMAINS) if dom else False


def sender_domain_ok(dom: str, brand: str) -> bool:
    if not dom:
        return False
    allowed = BRAND_DOMAINS.get(brand, ())
    if allowed and domain_matches(dom, allowed):
        return True
    if is_esp_domain(dom):
        return True
    return False


def display_claims_brand(frm: str, subject: str, body: str = "") -> str:
    """Detect Apple/iCloud (etc.) brand claim in display-name / subject / body bait."""
    blob = f"{frm} {subject} {body[:500]}".lower()
    if "icloud" in blob or "cloud®" in blob or "icloud®" in blob:
        return "icloud"
    if re.search(r"\bapple\b", blob) or "apple id" in blob or "apple store" in blob:
        return "apple"
    return ""


def phishing_check(
    frm: str,
    return_path: str,
    merchant: str,
    subject: str,
    body: str = "",
) -> dict:
    """v3: drop only clear brand-impersonation+bait; else review-sender keep in hits.

    Returns keys: suspected_phishing (hard drop), review_sender (soft flag),
    phishing_action in {accepted, flagged, dropped}, brand, domains, reason.
    """
    brand = infer_brand(merchant, subject, frm) or display_claims_brand(frm, subject, body)
    from_dom = extract_email_domain(frm)
    rp_dom = extract_email_domain(return_path) if return_path else ""
    out = {
        "suspected_phishing": False,
        "review_sender": False,
        "phishing_action": "accepted",
        "brand": brand,
        "from_domain": from_dom,
        "return_domain": rp_dom,
        "phishing_reason": "",
    }
    if not brand:
        return out

    from_ok = sender_domain_ok(from_dom, brand)
    rp_ok = sender_domain_ok(rp_dom, brand) if rp_dom else True
    ok = from_ok and rp_ok
    if ok:
        out["phishing_action"] = "accepted"
        return out

    bait = bool(PHISH_BAIT_RE.search(f"{subject}\n{body[:1200]}"))
    claimed = display_claims_brand(frm, subject, body) or brand
    # Hard drop: high-risk brand impersonation from non-brand/non-ESP + bait
    # (covers the two Gmail iCloud phishing samples).
    if (
        claimed in HARD_DROP_BRANDS
        and not from_ok
        and bait
    ):
        out["suspected_phishing"] = True
        out["phishing_action"] = "dropped"
        out["phishing_reason"] = (
            f"impersonation+bait brand={claimed} from_domain={from_dom or '?'}"
        )
        return out

    # Soft flag only when the message actually claims the brand (display/subject/body)
    # OR merchant clearly is that brand — skip accidental substring matches / random newsletters.
    claims = bool(display_claims_brand(frm, subject, body))
    merchant_claims = bool(brand and re.search(
        r"(?<![a-z0-9])" + re.escape(brand) + r"(?![a-z0-9])",
        (merchant or "").lower(),
    ))
    if not (claims or merchant_claims or bait):
        out["phishing_action"] = "accepted"
        out["phishing_reason"] = ""
        return out

    # Soft: domain mismatch without clear bait → keep in hits, flag for review
    out["review_sender"] = True
    out["phishing_action"] = "flagged"
    why = []
    if not from_ok:
        why.append(f"from_domain {from_dom or '?'} not brand/ESP for {brand}")
    if rp_dom and not rp_ok:
        why.append(f"return_path {rp_dom} not brand/ESP for {brand}")
    out["phishing_reason"] = "; ".join(why) or "sender domain review"
    return out


def strip_html_to_text(body: str) -> str:
    """Strip tags/entities and normalize whitespace/nbsp for total matching."""
    if not body:
        return ""
    t = body
    # block boundaries → newlines so label/amount split across cells/lines survive
    t = re.sub(r"(?i)<\s*br\s*/?>", "\n", t)
    t = re.sub(r"(?i)<\s*/\s*(p|div|tr|li|h[1-6]|table|section)\s*>", "\n", t)
    t = re.sub(r"(?i)<\s*(p|div|tr|li|td|th|h[1-6])(\s[^>]*)?>", "\n", t)
    t = re.sub(r"<[^>]+>", " ", t)
    # entities
    ents = {
        "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"',
        "&#39;": "'", "&apos;": "'", "&#160;": " ", "&thinsp;": " ",
    }
    for k, v in ents.items():
        t = t.replace(k, v)
        t = t.replace(k.upper(), v)
    t = re.sub(r"&#x0*a0;", " ", t, flags=re.I)
    t = re.sub(r"&#0*160;", " ", t)
    t = t.replace("\xa0", " ").replace("\u00a0", " ")
    # unicode nbsp if present as char
    t = t.replace("\u00a0", " ")
    try:
        t = t.replace("\xa0", " ")
    except Exception:
        pass
    t = t.replace(" ", " ")
    # collapse horizontal whitespace but keep newlines
    t = re.sub(r"[ \t\r\f\v]+", " ", t)
    t = re.sub(r" *\n *", "\n", t)
    t = re.sub(r"\n{3,}", "\n\n", t)
    return t.strip()


def _fmt_money(full: str, raw: str) -> str:
    full_u = full.upper()
    if full_u.startswith("HK") or "HK$" in full_u:
        return f"HK${raw}"
    if "€" in full:
        return f"€{raw}"
    if "£" in full:
        return f"£{raw}"
    return f"${raw}"


def find_regex_total(body: str) -> tuple[str, str]:
    """Return (amount_str, amount_source) where source is regex-total or ''.

    HTML is stripped first; label and amount may sit on adjacent lines/cells.
    """
    if not body:
        return "", ""
    text = strip_html_to_text(body)
    if not text:
        return "", ""
    # Join label words split across cells/lines: "Order\nTotal" / "Amount\nCharged"
    text = re.sub(
        r"(?i)\b(order|grand|amount|total|payment)\s*\n\s*(total|charged|paid|due|amount)\b",
        lambda m: m.group(1) + " " + m.group(2),
        text,
    )
    best = None  # (score, amount_str)
    for m in TOTAL_LABEL_RE.finditer(text):
        start = m.start()
        label_bit = text[start: start + 48]
        # skip Subtotal/Tax labels unless also Order/Grand Total
        if EXCLUDE_LABEL_RE.search(label_bit) and not re.search(
            r"(?i)order\s*total|grand\s*total|total\s*charged|amount\s*charged|amount\s*paid|total\s*due|total\s*amount",
            label_bit,
        ):
            continue
        # Search money after label: same line, then next 2 non-empty lines / 120 chars
        after = text[m.end(): m.end() + 160]
        mm = MONEY_RE.search(after)
        if not mm:
            # try following lines explicitly
            rest = text[m.end():]
            lines = [ln.strip() for ln in rest.split("\n")[:6] if ln.strip()]
            joined = "\n".join(lines[:3])
            mm = MONEY_RE.search(joined)
            if not mm:
                continue
            full = mm.group(0).strip()
            raw = mm.group(1) or mm.group(2)
        else:
            full = mm.group(0).strip()
            raw = mm.group(1) or mm.group(2)
        if not raw:
            continue
        amt = _fmt_money(full, raw)
        score = start
        # Prefer Order/Grand Total over "Amount charged to card" (Apple often shows both)
        if re.search(r"(?i)order\s*total|grand\s*total", label_bit):
            score += 300000
        elif re.search(r"(?i)total\s*charged|total\s*amount", label_bit):
            score += 200000
        elif re.search(r"(?i)amount\s*charged|amount\s*paid|total\s*paid", label_bit):
            score += 80000
        elif re.search(r"(?i)total\s*due|amount\s*due|you\s*paid", label_bit):
            score += 50000
        if best is None or score > best[0] or (score == best[0] and "order total" in label_bit.lower()):
            best = (score, amt)
    if best:
        return best[1], "regex-total"
    return "", ""


def _norm_money_key(s: str) -> str:
    """Normalize money for verbatim presence checks: digits + optional decimals only."""
    if not s:
        return ""
    # Keep currency letter hints lightly but compare on digit skeleton
    digits = re.sub(r"[^0-9.]", "", s)
    # collapse multiple dots
    if digits.count(".") > 1:
        parts = digits.split(".")
        digits = "".join(parts[:-1]) + "." + parts[-1]
    return digits


def amount_appears_in_text(amount: str, *blobs: str) -> bool:
    """True iff amount appears verbatim in email text ($-/comma-normalized)."""
    key = _norm_money_key(amount)
    if not key or key == ".":
        return False
    blob = "\n".join(b or "" for b in blobs)
    if not blob:
        return False
    # Build flexible pattern: $ optional, commas optional, same digits
    if "." in key:
        whole, frac = key.split(".", 1)
    else:
        whole, frac = key, ""
    # allow optional commas in thousands
    if len(whole) > 3:
        # e.g. 4604 → 4,?604
        groups = []
        w = whole
        while len(w) > 3:
            groups.append(w[-3:])
            w = w[:-3]
        groups.append(w)
        groups.reverse()
        whole_pat = groups[0] + "".join(r",?" + g for g in groups[1:])
    else:
        whole_pat = whole
    if frac:
        num_pat = whole_pat + r"\." + re.escape(frac)
    else:
        num_pat = whole_pat + r"(?:\.00)?"
    pat = re.compile(r"(?<![\d])" + num_pat + r"(?![\d])")
    # Also accept with currency symbols around
    return bool(pat.search(blob))


def find_subject_amount(subject: str) -> tuple[str, str]:
    """Pull an amount from the subject ONLY next to payment/total/order/charged/etc.

    Never treat promo amounts (off / save / % / get $ / up to / earn / credit offers).
    Returns (amount_str, 'subject') or ('', '').
    """
    if not subject:
        return "", ""
    promo = re.search(
        r"(?i)(\d+\s*%\s*off|%\s*off|\boff\b|\bsave\b|up\s+to|get\s+\$|earn\s+|"
        r"credit\s+(score|offer|card|line)|reward|cash\s*back|promo|deal|sale|discount|"
        r"half\s+off|markdown)",
        subject,
    )
    payish = re.search(
        r"(?i)\b(payment\s+of|your\s+payment|amount\s+due|order\s+total|total\s+of|"
        r"charged|receipt|you\s+paid|paid\s+|amount\s+charged)\b",
        subject,
    )
    # Promo framing without a clear payment/total cue → never take subject amount
    if promo and not payish:
        return "", ""
    # Even with payish, reject classic promo money phrasing
    if re.search(r"(?i)(\d+\s*%|%\s*off|\bsave\b.{0,20}\$|up\s+to\s+\$|get\s+\$|earn\s+\$)", subject):
        return "", ""

    m = re.search(
        r"(?i)(?:payment\s+of|total\s+of|order\s+total(?:\s+of)?|amount\s+due(?:\s*:)?|"
        r"amount\s+charged|charged?(?:\s+you)?|receipt(?:\s+for)?|you\s+paid|paid(?:\s+of)?|"
        r"amount\s+of)\s*"
        r"((?:HK\$|US\$|USD\s*|\$|€|£)\s*[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|"
        r"(?:HK\$|US\$|USD\s*|\$|€|£)\s*[0-9]+(?:\.[0-9]{1,2})?)",
        subject,
    )
    if not m:
        return "", ""
    full = m.group(1).strip()
    raw_m = re.search(r"[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?", full)
    raw = raw_m.group(0) if raw_m else ""
    if not raw:
        return "", ""
    try:
        val = float(raw.replace(",", ""))
    except Exception:
        return "", ""
    if val <= 0:
        return "", ""
    return _fmt_money(
        full if full.startswith(("$", "HK", "US", "€", "£")) or "$" in full or "HK" in full.upper() else f"${raw}",
        raw,
    ), "subject"


def total_area_text(body: str, limit: int = 400) -> str:
    """Pass model only the total-ish region when regex missed a clean total."""
    if not body:
        return ""
    idxs = [m.start() for m in re.finditer(
        r"(?i)\b(total|amount|paid|charged|due|price|order)\b", body
    )]
    if not idxs:
        return body[:limit]
    # take from first total-ish word to limit chars
    start = max(0, idxs[0] - 20)
    return body[start: start + limit]


def load_items(path: Path) -> list[dict]:
    raw = path.read_text(encoding="utf-8").strip()
    if not raw:
        return []
    try:
        data = json.loads(raw)
        if isinstance(data, list):
            return data
        if isinstance(data, dict) and isinstance(data.get("messages"), list):
            return data["messages"]
        raise ValueError("JSON root must be a list")
    except json.JSONDecodeError:
        out = []
        for line in raw.splitlines():
            line = line.strip()
            if not line:
                continue
            out.append(json.loads(line))
        return out


def normalize_item(it: dict, idx: int) -> dict:
    raw_body = str(it.get("body") or it.get("body_text") or it.get("snippet") or "")
    # Run total regex on raw HTML/text BEFORE truncating (Order Total often deep in HTML)
    regex_amt, regex_src = find_regex_total(raw_body[:20000])
    # Subject amount from RAW subject (before mask_codes digests digits)
    raw_subj = str(it.get("subject") or "")
    subj_amt, subj_src = find_subject_amount(raw_subj)
    # For the model: strip tags lightly and cap length
    body_for_model = strip_html_to_text(raw_body)
    body_for_model = re.sub(r"[ \t]+", " ", body_for_model).strip()[:BODY_LIMIT]
    frm = str(it.get("from") or "")
    rp = str(it.get("return_path") or it.get("return-path") or "")
    subj = raw_subj
    return {
        "n": idx,
        "date": str(it.get("date") or ""),
        "folder": str(it.get("folder") or ""),
        "from": mask_codes(frm),
        "return_path": mask_codes(rp),
        "subject": mask_codes(subj),
        "body": mask_codes(body_for_model),
        "message_id": str(it.get("message_id") or ""),
        "regex_amount": regex_amt,
        "regex_amount_source": regex_src,
        "subject_amount": subj_amt,
        "subject_amount_source": subj_src,
        "total_area": mask_codes(total_area_text(body_for_model)),
    }


def ollama_chat(prompt: str, model: str, timeout: int = TIMEOUT_S) -> str:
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


def ollama_chat_retry(prompt: str, model: str, timeout: int = TIMEOUT_S) -> str:
    last = None
    attempts = 1 + RETRIES
    for i in range(attempts):
        try:
            return ollama_chat(prompt, model=model, timeout=timeout)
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


def build_prompt(batch: list[dict]) -> str:
    slim = []
    for it in batch:
        entry = {
            "n": it["n"],
            "date": it["date"],
            "folder": it["folder"],
            "from": it["from"][:120],
            "subject": it["subject"][:200],
            "body": it["body"][:BODY_LIMIT],
        }
        if it.get("regex_amount"):
            entry["pre_extracted_total"] = it["regex_amount"]
            entry["amount_hint"] = "use pre_extracted_total as amount; do not replace with a line item"
        elif it.get("subject_amount"):
            entry["pre_extracted_total"] = it["subject_amount"]
            entry["amount_hint"] = (
                "use pre_extracted_total as amount (taken from the subject line); "
                "do not invent a different amount"
            )
            entry["total_area"] = (it.get("total_area") or "")[:400]
        else:
            entry["total_area"] = (it.get("total_area") or "")[:400]
            entry["amount_hint"] = (
                "no labeled total found by regex; you MUST fill amount from total_area or the body "
                "TOTAL / Amount Due / Order Total / Amount charged / You paid line when present. "
                "Also use a clear amount in the subject. "
                "Never use Subtotal or a single line-item price as the order total. "
                "Leave amount empty only if no total appears anywhere."
            )
        slim.append(entry)
    few = [
        {
            "from": e["from"],
            "subject": e["subject"],
            "body_excerpt": e["body_excerpt"],
            "category": e["category"],
            "merchant": e["merchant"],
            "amount": e["amount"],
        }
        for e in FEW_SHOT
    ]
    return (
        "You classify email messages for a personal receipt/payment scan.\n"
        "Return ONLY a JSON array (no markdown fences, no commentary). One object per input, same order.\n"
        "Each object fields:\n"
        '  "n": <int same as input>,\n'
        '  "category": one of '
        + json.dumps(list(CATEGORIES))
        + ",\n"
        '  "merchant": short merchant or item name (or ""),\n'
        '  "amount": dollar amount string like "$12.34" or "" if none / unknown,\n'
        '  "plan_renewal": plan or renewal date string or "",\n'
        '  "confidence": "high" or "low",\n'
        '  "reason": short reason.\n'
        "Rules:\n"
        "- category=tax-form ONLY for real tax-document notices with a specific form type "
        "(1099-DIV/INT/B/MISC/NEC/K, W-2, 1098, 1098-T/E, K-1, 5498, 1095) OR a 1099 that is "
        "clearly 'available' / from an issuer (e.g. Coinbase 'Your 1099 will be available online'), "
        "ideally with a tax year. Bare '1099' or vague 'tax form' alone is NOT enough. "
        "Exclude promos, Halloween/sale emails, tax-relief marketing, insurance 'documents available', "
        "and generic 'tax' wording (Manning/retail must be none).\n"
        "- category=receipt for purchase receipts / invoices already paid.\n"
        "- category=payment for payment received / bill paid / Zelle sent / bursar payment / "
        "AND monthly statement-ready / billing-statement-available notices (e.g. mortgage statement ready).\n"
        "- category=renewal / subscription / trial for membership renewals, trials, expiry notices.\n"
        "- category=order for order confirmations / shipped / delivered / tracking tied to a purchase.\n"
        "- category=none for marketing, newsletters, pure chat, security alerts without a charge, "
        "API-key notices, spam, phishing.\n"
        "- Prefer none when unsure. Do not invent amounts.\n"
        "- When pre_extracted_total is present, copy it into amount unchanged.\n"
        "- When pre_extracted_total is absent, you MUST fill amount from the TOTAL / Amount Due / "
        "Order Total / Amount Charged / You paid line in total_area or the body when one is present "
        "(never Subtotal or a product line price; Apple: Order Total $2,428.40 not the $2,199 line). "
        "Also use an amount clearly stated in the subject (e.g. 'payment of $4,604.33'). "
        "Leave amount empty only when no total appears anywhere.\n"
        "- Keep merchant short (e.g. DoorDash, Amazon, Coinbase, Rocket Mortgage).\n"
        "- Set confidence=low when category is a guess or amount is uncertain.\n\n"
        "EXAMPLES (correct answers):\n"
        + json.dumps(few, ensure_ascii=False)
        + "\n\nINPUT:\n"
        + json.dumps(slim, ensure_ascii=False)
    )


def build_single_prompt(it: dict) -> str:
    return build_prompt([it])


def soft_map_category(cat: str) -> str:
    cat = (cat or "none").strip().lower()
    if cat in CATEGORIES:
        return cat
    if "tax" in cat or "1099" in cat or "w-2" in cat or "w2" in cat:
        return "tax-form"
    if cat in ("invoice", "charge", "statement"):
        return "payment" if cat == "statement" else "receipt"
    if cat in ("shipped", "delivered", "tracking"):
        return "order"
    return "none"


def strict_tax_form(cat: str, subject: str, body: str, reason: str) -> str:
    """Upgrade real tax-form notices; downgrade bogus tax-form classifications.

    v3r2 rule: bare '1099' or a vague 'tax form' mention is NOT enough.
    Require a specific form type (1099-DIV/INT/B/MISC/NEC/K, W-2, 1098, K-1,
    5498, 1095…) OR bare 1099, PLUS tax-year or issuer/'form available' wording.
    Coinbase "Your 1099 will be available online" still counts (bare 1099 + available).
    Manning / retail promo misfires must not.
    """
    blob = f"{subject}\n{body[:4000]}\n{reason}"
    if TAX_PROMO_RE.search(blob) and not (
        TAX_FORM_SPECIFIC_RE.search(blob) or TAX_FORM_BARE_1099_RE.search(blob)
    ):
        return "none" if cat == "tax-form" else cat

    has_specific = bool(TAX_FORM_SPECIFIC_RE.search(blob))
    has_bare_1099 = bool(TAX_FORM_BARE_1099_RE.search(blob))
    has_context = bool(TAX_FORM_CONTEXT_RE.search(blob))
    # Real tax-form iff (specific form OR bare 1099) AND context
    is_real = (has_specific or has_bare_1099) and has_context

    # Insurance policy noise without a real form token → not tax
    if re.search(r"(?i)\b(farmers|insurance|policy)\b", blob) and not (
        has_specific or has_bare_1099
    ):
        return "none" if cat == "tax-form" else cat

    if is_real:
        return "tax-form"
    if cat == "tax-form":
        return "none"
    return cat


def low_confidence(obj: dict) -> bool:
    """True only for parse-ish numeric low conf (<0.4) or category conflict — not amount disagreements.
    String confidence="low" alone does NOT trigger qwen (gemma often marks marketing as low)."""
    conf_raw = obj.get("confidence")
    if conf_raw is None or conf_raw == "":
        conf_s = ""
    else:
        conf_s = str(conf_raw).strip().lower()
    # Numeric only — string "low"/"high" ignored for fallback gate
    try:
        conf_f = float(conf_s)
        if conf_f < 0.4:
            return True
    except Exception:
        pass
    # category conflict: model emitted both a hit cat and none-like signals
    cat = soft_map_category(str(obj.get("category") or ""))
    reason = str(obj.get("reason") or "").lower()
    if cat != "none" and any(x in reason for x in ("not a receipt", "marketing", "newsletter", "unrelated")):
        return True
    if cat == "none" and any(
        x in reason
        for x in ("order total", "invoice total", "payment received", "charged", "receipt for")
    ):
        return True
    return False


def coerce_one(obj: dict, it: dict, model_used: str) -> dict:
    cat = soft_map_category(str(obj.get("category") or "none"))
    cat = strict_tax_form(cat, it.get("subject") or "", it.get("body") or "", str(obj.get("reason") or ""))
    merchant = mask_codes(str(obj.get("merchant") or "").strip())[:120]
    plan = mask_codes(str(obj.get("plan_renewal") or obj.get("plan") or "").strip())[:80]
    reason = mask_codes(str(obj.get("reason") or "").strip())[:160]
    conf = str(obj.get("confidence") or "").strip().lower() or "high"

    # Amount priority: regex-total → subject → model (body/total_area, verbatim only)
    amount_source = ""
    amount = ""
    body = it.get("body") or ""
    if it.get("regex_amount"):
        amount = it["regex_amount"]
        amount_source = "regex-total"
    else:
        subj_amt = it.get("subject_amount") or ""
        subj_src = it.get("subject_amount_source") or ""
        if not subj_amt:
            subj_amt, subj_src = find_subject_amount(it.get("subject") or "")
        if subj_amt:
            amount = subj_amt
            amount_source = subj_src or "subject"
        else:
            model_amt = mask_codes(str(obj.get("amount") or "").strip())[:80]
            # Model fill only when the amount appears verbatim in email text
            if model_amt and amount_appears_in_text(
                model_amt,
                it.get("subject") or "",
                body,
                it.get("total_area") or "",
            ):
                amount = model_amt
                amount_source = "model"
                # Detect likely line-item vs larger Order Total present in text
                if re.search(
                    r"(?i)\b(subtotal|line\s*item|item\s*price)\b.{0,40}"
                    + re.escape(model_amt.replace("$", r"\$")),
                    body,
                ):
                    amount_source = "line-item"
                m_all = list(MONEY_RE.finditer(body))
                if len(m_all) >= 2 and re.search(r"(?i)order\s*total|grand\s*total", body):
                    nums = []
                    for mm2 in m_all:
                        raw = mm2.group(1) or mm2.group(2)
                        try:
                            nums.append((float(raw.replace(",", "")), mm2.group(0)))
                        except Exception:
                            pass
                    try:
                        model_n = float(re.sub(r"[^\d.]", "", amount))
                    except Exception:
                        model_n = None
                    if nums and model_n is not None:
                        biggest = max(nums, key=lambda x: x[0])
                        if biggest[0] > model_n * 1.01:
                            raw = (re.search(r"[\d,]+(?:\.\d+)?", biggest[1]) or re.search(r".*", "")).group(0)
                            cand = f"HK${raw}" if "HK" in biggest[1].upper() else f"${raw}"
                            if amount_appears_in_text(cand, body):
                                amount = cand
                                amount_source = "regex-total"
                                reason = (reason + "; total recovered").strip("; ")
            elif model_amt:
                reason = (reason + "; model amount not in text").strip("; ")


    # Phishing check (v3: hard-drop vs review-sender)
    ph = phishing_check(
        it.get("from") or "",
        it.get("return_path") or "",
        merchant,
        it.get("subject") or "",
        it.get("body") or "",
    )
    suspected = bool(ph.get("suspected_phishing"))
    review_sender = bool(ph.get("review_sender"))
    phishing_action = ph.get("phishing_action") or "accepted"
    if suspected:
        # Drop clear impersonation from receipt/subscription hits
        if cat in RECEIPT_SUB_CATS or cat in TAX_CATS:
            reason = f"excluded phishing ({ph.get('phishing_reason')}); was {cat}"
            cat = "none"
    elif review_sender:
        # Keep in hits; annotate
        if ph.get("phishing_reason"):
            reason = (reason + f"; review-sender: {ph['phishing_reason']}").strip("; ")

    return {
        **{k: it[k] for k in ("n", "date", "folder", "from", "subject", "message_id")},
        "return_path": it.get("return_path") or "",
        "category": cat,
        "merchant": merchant,
        "amount": amount,
        "amount_source": amount_source,
        "plan_renewal": plan,
        "reason": reason,
        "confidence": conf,
        "model": model_used,
        "suspected_phishing": suspected,
        "review_sender": review_sender,
        "phishing_action": phishing_action,
        "phishing_reason": ph.get("phishing_reason") or "",
        "from_domain": ph.get("from_domain") or "",
    }


def coerce_results(parsed, batch: list[dict], model_used: str) -> list[dict]:
    if isinstance(parsed, dict):
        if isinstance(parsed.get("items"), list):
            parsed = parsed["items"]
        elif "n" in parsed or "category" in parsed:
            parsed = [parsed]
        else:
            vals = list(parsed.values())
            parsed = vals[0] if len(vals) == 1 and isinstance(vals[0], list) else vals
    if not isinstance(parsed, list):
        raise ValueError("expected JSON array from model")
    by_n = {}
    for obj in parsed:
        if not isinstance(obj, dict):
            continue
        try:
            n = int(obj.get("n"))
        except Exception:
            continue
        by_n[n] = obj
    return [coerce_one(by_n.get(it["n"], {}), it, model_used) for it in batch]


def scan_one_with_fallback(it: dict) -> tuple[dict, bool]:
    """Returns (result, used_fallback)."""
    prompt = build_single_prompt(it)
    # try primary
    try:
        raw = ollama_chat_retry(prompt, model=MODEL)
        parsed = extract_json(raw)
        results = coerce_results(parsed, [it], MODEL)
        r = results[0]
        # Only escalate when model itself reported low / numeric <0.4
        if low_confidence({"confidence": r.get("confidence"), "category": r.get("category"), "reason": r.get("reason")}):
            raise ValueError("low confidence")
        return r, False
    except Exception:
        pass
    # fallback model
    try:
        raw = ollama_chat_retry(prompt, model=FALLBACK_MODEL)
        parsed = extract_json(raw)
        results = coerce_results(parsed, [it], FALLBACK_MODEL)
        return results[0], True
    except Exception as e:
        return {
            **{k: it[k] for k in ("n", "date", "folder", "from", "subject", "message_id")},
            "return_path": it.get("return_path") or "",
            "category": "none",
            "merchant": "",
            "amount": it.get("regex_amount") or it.get("subject_amount") or "",
            "amount_source": it.get("regex_amount_source") or it.get("subject_amount_source") or "",
            "plan_renewal": "",
            "reason": f"(scan failed; {type(e).__name__})",
            "confidence": "low",
            "model": FALLBACK_MODEL,
            "suspected_phishing": False,
            "review_sender": False,
            "phishing_action": "accepted",
            "phishing_reason": "",
            "from_domain": "",
        }, True


def scan_batch(batch: list[dict]) -> tuple[list[dict], float, int]:
    """Returns results, elapsed, fallback_count for items re-run with qwen."""
    t0 = time.monotonic()
    prompt = build_prompt(batch)
    fallbacks = 0
    try:
        raw = ollama_chat_retry(prompt, model=MODEL)
        parsed = extract_json(raw)
        results = coerce_results(parsed, batch, MODEL)
        # per-item low-confidence → qwen fallback
        final = []
        # Need original model objects for confidence — re-check via results confidence field
        by_n_raw = {}
        if isinstance(parsed, list):
            for obj in parsed:
                if isinstance(obj, dict) and "n" in obj:
                    try:
                        by_n_raw[int(obj["n"])] = obj
                    except Exception:
                        pass
        for r, it in zip(results, batch):
            raw_obj = by_n_raw.get(it["n"], {})
            # v3: qwen only on parse-ish low conf or category conflict — NOT amount disagreements
            need_fb = low_confidence(raw_obj)
            if need_fb:
                r2, used = scan_one_with_fallback(it)
                final.append(r2)
                if used:
                    fallbacks += 1
            else:
                final.append(r)
        return final, time.monotonic() - t0, fallbacks
    except Exception:
        # whole batch failed to parse → fallback each item
        final = []
        for it in batch:
            r, used = scan_one_with_fallback(it)
            final.append(r)
            if used:
                fallbacks += 1
        return final, time.monotonic() - t0, fallbacks


def render_md(results: list[dict], meta: dict) -> str:
    # Hits exclude phishing-excluded (already category=none) and none
    hits = [r for r in results if r["category"] in HIT_CATS]
    tax = [r for r in results if r["category"] in TAX_CATS]
    other = [r for r in hits if r["category"] not in TAX_CATS]
    phish = [r for r in results if r.get("suspected_phishing") or r.get("phishing_action") == "dropped"]
    flagged = [r for r in results if r.get("review_sender") or r.get("phishing_action") == "flagged"]
    lines = [
        "# Local Gemma receipt scan (SHADOW) v3",
        "",
        f"Generated: {now_pt().strftime('%Y-%m-%d %H:%M:%S %Z')}",
        "Read-only input. No seen-mids touch. No secrets.",
        f"Primary model: {MODEL}; fallback: {FALLBACK_MODEL}; think=false temperature=0 (no format field).",
        "",
        "## Counts",
        "",
        f"- Input messages: {meta.get('input_count', len(results))}",
        f"- Batches: {meta.get('batches', '?')}",
        f"- Scan time_s: {meta.get('gemma_s', '?')}",
        f"- Hits (non-none): {len(hits)}",
        f"- Tax-form: {len(tax)}",
        f"- Receipt/payment/renewal/subscription/trial/order: {len(other)}",
        f"- Phishing dropped: {meta.get('phishing_dropped', len(phish))}",
        f"- Phishing flagged (review-sender, kept): {meta.get('phishing_flagged', len(flagged))}",
        f"- Phishing accepted: {meta.get('phishing_accepted', '?')}",
        f"- Qwen fallback items: {meta.get('fallback_count', 0)}",
        "",
    ]
    if meta.get("errors"):
        lines.append("## FAILURE")
        lines.append("")
        for e in meta["errors"]:
            lines.append(f"- {e}")
        lines.append("")
    lines += [
        "## Hits",
        "",
        "| Date | Folder | From | Category | Merchant | Amount | Src | Model | Plan/renewal | Subject |",
        "|---|---|---|---|---|---|---|---|---|---|",
    ]
    for r in hits:
        def cell(s: str) -> str:
            return (s or "—").replace("|", "/").replace("\n", " ")[:160]
        lines.append(
            "| {date} | {folder} | {frm} | {cat} | {merch} | {amt} | {src} | {model} | {plan} | {subj} |".format(
                date=cell(r["date"]),
                folder=cell(r["folder"]),
                frm=cell(r["from"])[:60],
                cat=cell(r["category"]),
                merch=cell(r["merchant"]) or "—",
                amt=cell(r["amount"]) or "—",
                src=cell(r.get("amount_source") or "—"),
                model=cell(r.get("model") or "—"),
                plan=cell(r["plan_renewal"]) or "—",
                subj=cell(r["subject"])[:80],
            )
        )
    if phish:
        lines += ["", "## Phishing dropped (excluded from hits)", ""]
        for r in phish[:50]:
            lines.append(
                f"- {r.get('date','')} | {(r.get('from') or '')[:50]} | "
                f"{(r.get('subject') or '')[:60]} | {r.get('phishing_reason','')}"
            )
    if flagged:
        lines += ["", "## Review-sender (kept in hits)", ""]
        for r in flagged[:40]:
            lines.append(
                f"- {r.get('date','')} | {(r.get('from') or '')[:50]} | "
                f"{(r.get('subject') or '')[:60]} | {r.get('phishing_reason','')}"
            )
        if len(flagged) > 40:
            lines.append(f"- … {len(flagged) - 40} more")
    lines.append("")
    lines.append("---")
    lines.append("shadow-only: do not leave the Mini")
    return "\n".join(lines) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description="SHADOW local Gemma receipt scan v3-wip-debug")
    ap.add_argument("--input", required=True, help="JSON array or JSONL of messages")
    ap.add_argument("--tag", default="", help="output name tag, e.g. gmail-v2 → YYYYMMDD-gmail-v2.md")
    ap.add_argument(
        "--resume",
        "--resume-safe",
        action="store_true",
        help="Resume-safe: load partial checkpoint for this tag (partial-batch skip + de-dupe)",
    )
    args = ap.parse_args()
    src = Path(args.input).expanduser()
    items_raw = load_items(src)
    items = [normalize_item(it, i + 1) for i, it in enumerate(items_raw)]
    tag = (args.tag or "").strip()
    day = now_pt().date()
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    ckpt_path = OUT_DIR / f"{day.strftime('%Y%m%d')}{('-' + tag) if tag else ''}.partial.json"

    results: list[dict] = []
    errors: list[str] = []
    timings: list[float] = []
    batches_ok = 0
    fallback_count = 0
    done_ns: set[int] = set()
    if args.resume and ckpt_path.exists():
        try:
            prev = json.loads(ckpt_path.read_text(encoding="utf-8"))
            results = list(prev.get("results") or [])
            errors = list((prev.get("meta") or {}).get("errors") or [])
            timings = list((prev.get("meta") or {}).get("timings") or [])
            batches_ok = int((prev.get("meta") or {}).get("batches") or 0)
            fallback_count = int((prev.get("meta") or {}).get("fallback_count") or 0)
            # de-dupe by n (keep last) so a crashed mid-batch can't duplicate
            by_n = {}
            for r in results:
                if r.get("n") is not None:
                    by_n[int(r["n"])] = r
            results = [by_n[k] for k in sorted(by_n)]
            done_ns = set(by_n)
            print(
                f"resume {ckpt_path.name}: {len(results)} results, next n>{max(done_ns) if done_ns else 0}",
                flush=True,
            )
        except Exception as e:
            print(f"resume load failed ({type(e).__name__}); starting fresh", flush=True)
            results, errors, timings, batches_ok, fallback_count, done_ns = [], [], [], 0, 0, set()

    t_gemma0 = time.monotonic()
    for start in range(0, len(items), BATCH):
        batch = items[start:start + BATCH]
        if done_ns and all(int(it["n"]) in done_ns for it in batch):
            print(
                f"batch {start + 1}-{start + len(batch)} skip (checkpoint)",
                flush=True,
            )
            continue
        # Partial-batch resume: drop items already checkpointed so we don't duplicate
        if done_ns:
            before = len(batch)
            batch = [it for it in batch if int(it["n"]) not in done_ns]
            if before != len(batch):
                print(
                    f"batch {start + 1}-{start + before} partial-resume keep {len(batch)}",
                    flush=True,
                )
            if not batch:
                continue
        try:
            batch_results, elapsed, fb = scan_batch(batch)
            results.extend(batch_results)
            timings.append(round(elapsed, 2))
            batches_ok += 1
            fallback_count += fb
            print(
                f"batch {start + 1}-{start + len(batch)} ok {elapsed:.1f}s fb={fb}",
                flush=True,
            )
        except Exception as e:
            detail = f"{type(e).__name__}: {e}"
            errors.append(
                f"batch {start + 1}-{start + len(batch)} failed after retries: {detail}"
            )
            print(f"FAIL batch {start + 1}: {detail}", flush=True)
            for it in batch:
                r, used = scan_one_with_fallback(it)
                results.append(r)
                if used:
                    fallback_count += 1
        # Checkpoint after every batch so a killed run is obvious + resumable
        try:
            partial_meta = {
                "partial": True,
                "input_count": len(items),
                "done_count": len(results),
                "batches": batches_ok,
                "fallback_count": fallback_count,
                "errors": errors,
                "timings": timings,
                "last_n": results[-1].get("n") if results else None,
                "updated_pt": now_pt().strftime("%Y-%m-%d %H:%M:%S %Z"),
            }
            ckpt_path.write_text(
                json.dumps({"meta": partial_meta, "results": results}, ensure_ascii=False)
                + "\n",
                encoding="utf-8",
            )
        except Exception as e:
            print(f"checkpoint write failed: {type(e).__name__}", flush=True)
    gemma_s = round(time.monotonic() - t_gemma0, 1)
    meta = {
        "input_count": len(items),
        "batches": batches_ok,
        "batches_attempted": (len(items) + BATCH - 1) // BATCH if items else 0,
        "gemma_s": gemma_s,
        "timings": timings,
        "errors": errors,
        "model": MODEL,
        "fallback_model": FALLBACK_MODEL,
        "fallback_count": fallback_count,
        "phishing_dropped": sum(1 for r in results if r.get("suspected_phishing") or r.get("phishing_action") == "dropped"),
        "phishing_flagged": sum(1 for r in results if r.get("review_sender") or r.get("phishing_action") == "flagged"),
        "phishing_accepted": sum(1 for r in results if (r.get("phishing_action") or "accepted") == "accepted"),
        "phishing_excluded": sum(1 for r in results if r.get("suspected_phishing") or r.get("phishing_action") == "dropped"),
        "amount_source_counts": {},
    }
    from collections import Counter
    meta["amount_source_counts"] = dict(Counter((r.get("amount_source") or "none") for r in results if r["category"] in HIT_CATS))
    day = now_pt().date()
    md_path, js_path = unique_paths(day, tag=(args.tag or "").strip())
    md_path.write_text(render_md(results, meta), encoding="utf-8")
    js_path.write_text(
        json.dumps({"meta": meta, "results": results}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    if ckpt_path.exists():
        try:
            ckpt_path.unlink()
            print(f"removed checkpoint {ckpt_path}", flush=True)
        except OSError:
            pass
    print(f"wrote {md_path}", flush=True)
    print(f"wrote {js_path}", flush=True)
    print(
        json.dumps({
            "input": len(items),
            "batches_ok": batches_ok,
            "gemma_s": gemma_s,
            "hits": sum(1 for r in results if r["category"] in HIT_CATS),
            "tax": sum(1 for r in results if r["category"] in TAX_CATS),
            "phishing_dropped": meta["phishing_dropped"],
            "phishing_flagged": meta["phishing_flagged"],
            "phishing_accepted": meta["phishing_accepted"],
            "phishing_excluded": meta["phishing_excluded"],
            "fallback_count": fallback_count,
            "errors": len(errors),
            "md": str(md_path),
            "json": str(js_path),
        }),
        flush=True,
    )
    return 1 if errors else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        try:
            OUT_DIR.mkdir(parents=True, exist_ok=True)
            md, js = unique_paths(now_pt().date(), tag="v2-error")
            md.write_text(
                f"# Local Gemma receipt scan ERROR\n\n## FAILURE\n\n{type(e).__name__}: {e}\n",
                encoding="utf-8",
            )
            print(md)
        except Exception:
            print(f"fatal: {type(e).__name__}", file=sys.stderr)
        # Ensure we signal failure; caller clears BUSY
        sys.exit(1)
