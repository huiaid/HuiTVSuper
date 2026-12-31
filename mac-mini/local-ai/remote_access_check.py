#!/usr/bin/env python3
"""1-week local remote-access health check (SHADOW / Mini-only).

Read-only. Never writes secrets to files, logs, or stdout. No DynDNS refresh,
no router/NAS changes. Exit quietly after 2026-11-07 PT. On 2026-11-07, after
writing the digest, unload+remove this job's LaunchAgent (detached).

Usage (launchd or manual):
  /usr/bin/python3 ~/Projects/local-ai/remote_access_check.py
  /usr/bin/python3 ~/Projects/local-ai/remote_access_check.py --summarize-only <digest.md> [out.md]
"""
from __future__ import annotations

import base64
import datetime
import http.cookiejar
import json
import os
import re
import socket
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path
from zoneinfo import ZoneInfo

PT = ZoneInfo("America/Los_Angeles")
END_DATE = datetime.date(2026, 11, 7)  # inclusive; after this → no work
EXPECTED_LAN = "192.168.1.108"
NAS_IP = "192.168.1.88"
ROUTER_IP = "192.168.1.1"
DYNDNS_HOST = "angushui.dyndns.org"
PLEX_BASE = "http://192.168.1.88:32400"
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
DIR = Path.home() / "Projects" / "local-ai"
OUT_DIR = DIR / "beta" / "remote-access"
LOG_DIR = OUT_DIR / "logs"
PLEX_TOKEN_PATH = Path.home() / ".config" / "plex" / "token"
PLIST_LABEL = "com.angus.remote-access-local"
PLIST_PATH = Path.home() / "Library" / "LaunchAgents" / f"{PLIST_LABEL}.plist"
TIMEOUT = 15


def now_pt() -> datetime.datetime:
    return datetime.datetime.now(PT)


def log_safe(msg: str) -> None:
    """Print to stdout (launchd log). Never include secrets."""
    print(msg, flush=True)


def unique_out_path(day: datetime.date) -> Path:
    """YYYYMMDD.md, or -1/-2... if present. Never overwrite."""
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    base = OUT_DIR / day.strftime("%Y%m%d.md")
    if not base.exists():
        return base
    n = 1
    while True:
        cand = OUT_DIR / f"{day.strftime('%Y%m%d')}-{n}.md"
        if not cand.exists():
            return cand
        n += 1


def get_lan_ip() -> str:
    for iface in ("en0", "en1", "en2"):
        try:
            out = subprocess.check_output(
                ["ipconfig", "getifaddr", iface], stderr=subprocess.DEVNULL
            ).decode().strip()
            if out.startswith("192.168."):
                return out
        except Exception:
            continue
    # fallback: UDP connect trick
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("192.168.1.1", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return ""


def resolve_host(host: str) -> str:
    try:
        return socket.gethostbyname(host)
    except Exception as e:
        return f"ERROR:{type(e).__name__}"


def get_egress_ip() -> str:
    for url in (
        "https://api.ipify.org",
        "https://ifconfig.me/ip",
        "https://icanhazip.com",
    ):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "remote-access-check/1.0"})
            with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
                ip = resp.read().decode("utf-8", "replace").strip()
                if re.match(r"^\d+\.\d+\.\d+\.\d+$", ip):
                    return ip
        except Exception:
            continue
    return "ERROR"


def check_tcp(host: str, port: int, timeout: float = 3.0) -> str:
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return "open"
    except Exception as e:
        return f"closed ({type(e).__name__})"


def ping_host(ip: str) -> str:
    try:
        r = subprocess.run(
            ["ping", "-c", "2", "-W", "2000", ip],
            capture_output=True, text=True, timeout=10,
        )
        if r.returncode == 0:
            return "ok"
        return f"fail (rc={r.returncode})"
    except Exception as e:
        return f"ERROR:{type(e).__name__}"


def read_plex_token() -> str:
    """Read token from ~/.config/plex/token. Never log it."""
    raw = PLEX_TOKEN_PATH.read_text(encoding="utf-8").strip()
    if not raw:
        raise RuntimeError("plex token file empty")
    return raw


def plex_get(path: str, token: str) -> tuple[int, str]:
    """GET Plex path with X-Plex-Token header (not on cmdline / not logged)."""
    url = PLEX_BASE + path
    req = urllib.request.Request(
        url,
        headers={
            "X-Plex-Token": token,
            "Accept": "application/xml, application/json, */*",
            "User-Agent": "remote-access-check/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
            body = resp.read().decode("utf-8", "replace")
            return resp.status, body
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace") if e.fp else ""
        return e.code, body
    except Exception as e:
        return 0, f"{type(e).__name__}: {e}"


def parse_myplex(xml_or_text: str) -> dict:
    """Pull mappingState / publicPort / username-ish from myplex XML. No token."""
    out = {}
    for key in ("mappingState", "publicPort", "publicAddress", "username", "signInState"):
        m = re.search(rf'\b{key}="([^"]*)"', xml_or_text)
        if m:
            out[key] = m.group(1)
    # signed-in heuristic
    if "username" in out and out["username"]:
        out["signedIn"] = "yes"
    elif re.search(r'signInState="(ok|signedIn|loggedIn)"', xml_or_text, re.I):
        out["signedIn"] = "yes"
    elif "mappingState" in out:
        out["signedIn"] = "likely" if out.get("mappingState") else "unknown"
    else:
        out["signedIn"] = "unknown"
    return out


def keychain_router_password() -> str:
    """Read RS700 admin password from login keychain. Never print."""
    r = subprocess.run(
        ["security", "find-generic-password", "-s", "router-rs700", "-a", "admin", "-w"],
        capture_output=True,
    )
    if r.returncode != 0:
        raise RuntimeError("keychain router-rs700 read failed")
    return r.stdout.decode("utf-8", "replace").strip("\n")


def rs700_checks() -> list[tuple[str, int, str]]:
    """One login attempt, shared cookie jar, Basic auth on every authed request.
    Returns list of (step, http_status, note). Deletes jar after.
    """
    steps: list[tuple[str, int, str]] = []
    jar_path = None
    try:
        password = keychain_router_password()
        user = "admin"
        token_b64 = base64.b64encode(f"{user}:{password}".encode("utf-8")).decode("ascii")
        # Forget password string promptly where possible
        del password

        fd, jar_path = tempfile.mkstemp(prefix="rs700-jar-", suffix=".txt", dir="/tmp")
        os.close(fd)
        os.chmod(jar_path, 0o600)
        jar = http.cookiejar.MozillaCookieJar(jar_path)
        # Use CookieJar in-memory + save; HTTPCookieProcessor shares it
        jar_mem = http.cookiejar.CookieJar()
        opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(jar_mem),
        )

        def do(method_note: str, path: str, with_auth: bool) -> tuple[int, str]:
            url = f"http://{ROUTER_IP}{path}"
            headers = {"User-Agent": "remote-access-check/1.0"}
            if with_auth:
                headers["Authorization"] = f"Basic {token_b64}"
            req = urllib.request.Request(url, headers=headers, method="GET")
            try:
                with opener.open(req, timeout=TIMEOUT) as resp:
                    body = resp.read(4096).decode("utf-8", "replace")
                    return resp.status, body
            except urllib.error.HTTPError as e:
                body = ""
                try:
                    body = e.read(4096).decode("utf-8", "replace")
                except Exception:
                    pass
                return e.code, body
            except Exception as e:
                return 0, f"{type(e).__name__}: {e}"

        # Step 1: GET /start.htm no auth — expect 401; capture cookies (XSRF_TOKEN)
        code, body = do("step1_noauth", "/start.htm", with_auth=False)
        xsrf = "no"
        for c in jar_mem:
            if c.name.upper() == "XSRF_TOKEN" or "XSRF" in c.name.upper():
                xsrf = "yes"
                break
        # Also check Set-Cookie residue via jar names
        cookie_names = sorted({c.name for c in jar_mem})
        note = f"expected 401; XSRF_TOKEN cookie={xsrf}; cookies={cookie_names or 'none'}"
        steps.append(("RS700 GET /start.htm (no auth)", code, note))

        # Step 2: GET /start.htm with Basic + cookie (same jar) — one attempt, no retry
        code2, _ = do("step2_auth", "/start.htm", with_auth=True)
        steps.append(("RS700 GET /start.htm (Basic+cookie)", code2, "login attempt"))

        # Status pages + logout — same Basic + cookie every time
        for path, label in (
            ("/RST_status.htm", "RS700 GET /RST_status.htm"),
            ("/DNS_ddns.htm", "RS700 GET /DNS_ddns.htm"),
            ("/LGO_logout.htm", "RS700 GET /LGO_logout.htm"),
        ):
            c, _ = do(label, path, with_auth=True)
            steps.append((label, c, "Basic+cookie"))

        # Persist jar briefly then always delete (task: delete jar every run)
        try:
            # MozillaCookieJar needs extract from jar_mem — just write a marker-free empty wipe
            Path(jar_path).write_text("# deleted\n", encoding="utf-8")
        except Exception:
            pass
        return steps
    except Exception as e:
        steps.append(("RS700", 0, f"ERROR:{type(e).__name__}"))
        return steps
    finally:
        # scrub auth header material
        token_b64 = None  # noqa: F841
        if jar_path and os.path.exists(jar_path):
            try:
                os.remove(jar_path)
            except Exception:
                pass


# Canonical seven checks for Gemma summary (order fixed).
CHECK_KEYS = (
    "IP",
    "DynDNS",
    "VNC",
    "NAS",
    "Plex identity",
    "Plex account",
    "RS700",
)

PROMPT_BASE = (
    "You summarize a READ-ONLY home remote-access health check.\n"
    "Output EXACTLY 8 lines, nothing else (no intro, no markdown, no blank lines).\n"
    "Lines 1-7: one line per check, IN THIS EXACT ORDER and using these labels:\n"
    "IP: STATUS reason\n"
    "DynDNS: STATUS reason\n"
    "VNC: STATUS reason\n"
    "NAS: STATUS reason\n"
    "Plex identity: STATUS reason\n"
    "Plex account: STATUS reason\n"
    "RS700: STATUS reason\n"
    "Line 8: Overall: STATUS reason\n"
    "STATUS must be PASS, NOTE, or FAIL (uppercase).\n"
    "Copy each check's STATUS from RAW RESULTS — do not invent or upgrade/downgrade.\n"
    "For RS700, use the aggregate STATUS given in RAW RESULTS (one line covering all RS700 steps).\n"
    "Overall is FAIL if ANY of the seven checks is FAIL; NOTE alone does NOT make Overall FAIL; "
    "otherwise Overall is PASS (if any NOTE and no FAIL, Overall may be PASS).\n"
    "Keep each reason short. Do not invent numbers.\n\n"
    "RAW RESULTS:\n"
)

PROMPT_STRICT = (
    "STRICT RETRY. Your previous summary was incomplete or disagreed with the raw statuses.\n"
    "Output EXACTLY 8 lines again. Same labels and order. STATUS must match RAW RESULTS exactly.\n"
    "Overall: FAIL only if any check is FAIL; otherwise Overall: PASS.\n"
    "No other text.\n\n"
    "RAW RESULTS:\n"
)


def aggregate_seven(rows: list[tuple[str, str, str]]) -> list[tuple[str, str, str]]:
    """Collapse raw rows into the seven canonical checks + statuses from raw."""
    by_label = {c: (s, d) for c, s, d in rows}
    seven: list[tuple[str, str, str]] = []

    def pick(raw_name: str, key: str) -> None:
        if raw_name in by_label:
            s, d = by_label[raw_name]
            seven.append((key, s, d))
        else:
            seven.append((key, "FAIL", f"missing raw row {raw_name}"))

    pick("Mini LAN IP", "IP")
    pick("DynDNS vs egress", "DynDNS")
    pick("VNC :5900", "VNC")
    pick("NAS ping", "NAS")
    pick("Plex /identity", "Plex identity")
    pick("Plex /myplex/account", "Plex account")

    rs = [(s, d) for c, s, d in rows if c.startswith("RS700") or c == "RS700"]
    if not rs and "Plex" in by_label:
        # plex error path may have collapsed; ignore
        pass
    if rs:
        if any(s == "FAIL" for s, _ in rs):
            st = "FAIL"
        elif any(s == "NOTE" for s, _ in rs):
            st = "NOTE"
        else:
            st = "PASS"
        detail = "; ".join(f"{s}:{d}" for s, d in rs)
        seven.append(("RS700", st, detail))
    else:
        # single Plex-style error or missing
        if any(c == "RS700" for c, _, _ in rows):
            s, d = by_label.get("RS700", ("FAIL", "missing"))
            seven.append(("RS700", s, d))
        else:
            seven.append(("RS700", "FAIL", "no RS700 rows"))

    return seven


def expected_overall(seven: list[tuple[str, str, str]]) -> str:
    if any(s == "FAIL" for _, s, _ in seven):
        return "FAIL"
    return "PASS"


def seven_raw_lines(seven: list[tuple[str, str, str]]) -> list[str]:
    return [f"{k}: {s} — {d}" for k, s, d in seven]


def call_gemma(prompt: str) -> tuple[str, str]:
    """Single Ollama call. Return (text, ok|fail). No format field."""
    body = {
        "model": MODEL,
        "messages": [{"role": "user", "content": prompt}],
        "stream": False,
        "think": False,
        "options": {"temperature": 0},
    }
    try:
        req = urllib.request.Request(
            OLLAMA,
            data=json.dumps(body).encode("utf-8"),
            method="POST",
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=120) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        msg = ((data.get("message") or {}).get("content") or "").strip()
        if msg:
            return msg, "ok"
        return "empty content", "fail"
    except Exception as e:
        return f"{type(e).__name__}: {e}", "fail"


def parse_gemma_summary(text: str) -> tuple[dict[str, str], str | None]:
    """Map check label -> STATUS; and Overall STATUS if found."""
    statuses: dict[str, str] = {}
    overall = None
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        # strip leading bullets / numbers
        line = re.sub(r"^[\-\*\d\.\)\s]+", "", line).strip()
        m = re.match(
            r"^(IP|DynDNS|VNC|NAS|Plex identity|Plex account|RS700)\s*:\s*(PASS|NOTE|FAIL)\b",
            line,
            re.I,
        )
        if m:
            statuses[m.group(1) if m.group(1) in CHECK_KEYS else _norm_key(m.group(1))] = (
                m.group(2).upper()
            )
            # normalize key casing to canonical
            for k in CHECK_KEYS:
                if k.lower() == m.group(1).lower():
                    statuses[k] = m.group(2).upper()
                    break
            continue
        m2 = re.match(r"^Overall\s*:\s*(PASS|NOTE|FAIL)\b", line, re.I)
        if m2:
            overall = m2.group(1).upper()
    return statuses, overall


def _norm_key(k: str) -> str:
    for c in CHECK_KEYS:
        if c.lower() == k.lower():
            return c
    return k


def validate_gemma(text: str, seven: list[tuple[str, str, str]]) -> list[str]:
    """Return list of mismatch descriptions (empty = OK)."""
    problems: list[str] = []
    got, overall = parse_gemma_summary(text)
    for key, exp_st, _ in seven:
        if key not in got:
            problems.append(f"missing check line: {key}")
        elif got[key] != exp_st:
            problems.append(f"{key}: Gemma={got[key]} raw={exp_st}")
    exp_ov = expected_overall(seven)
    if overall is None:
        problems.append("missing Overall line")
    elif overall != exp_ov:
        # NOTE on Overall is also wrong if we expect PASS/FAIL
        problems.append(f"Overall: Gemma={overall} expected={exp_ov}")
    return problems


def gemma_summarize(raw_lines: list[str], seven: list[tuple[str, str, str]] | None = None) -> tuple[str, str, list[str], float]:
    """Return (summary_text, status, mismatch_notes, elapsed_sec).
    status=ok|fail|mismatch. Retries once on transport error OR validation fail (stricter prompt).
    """
    if seven is None:
        # build minimal seven from raw_lines labels if caller skipped (legacy)
        seven = []
    raw_block = "\n".join(raw_lines)
    t0 = time.monotonic()
    text, st = call_gemma(PROMPT_BASE + raw_block)
    if st != "ok":
        time.sleep(1.5)
        text2, st2 = call_gemma(PROMPT_BASE + raw_block)
        elapsed = time.monotonic() - t0
        if st2 != "ok":
            return text2, "fail", [], elapsed
        text, st = text2, st2

    problems = validate_gemma(text, seven) if seven else []
    if problems:
        text2, st2 = call_gemma(PROMPT_STRICT + raw_block)
        elapsed = time.monotonic() - t0
        if st2 != "ok":
            return text, "mismatch", problems, elapsed
        problems2 = validate_gemma(text2, seven) if seven else []
        if problems2:
            return text2, "mismatch", problems2, elapsed
        return text2, "ok", [], elapsed
    elapsed = time.monotonic() - t0
    return text, "ok", [], elapsed


def parse_raw_table(md_text: str) -> list[tuple[str, str, str]]:
    """Parse '| Check | Status | Detail |' rows from a prior digest."""
    rows: list[tuple[str, str, str]] = []
    for line in md_text.splitlines():
        line = line.strip()
        if not line.startswith("|"):
            continue
        parts = [p.strip() for p in line.strip("|").split("|")]
        if len(parts) < 3:
            continue
        check, status, detail = parts[0], parts[1], parts[2]
        if check.lower() == "check" or set(check) <= set("-: "):
            continue
        if status not in ("PASS", "NOTE", "FAIL"):
            continue
        rows.append((check, status, detail))
    return rows


def schedule_self_unload() -> None:
    """Detach: bootout + rm plist after this process can exit. No secrets."""
    uid = os.getuid()
    script = (
        "#!/bin/bash\n"
        "sleep 3\n"
        f"launchctl bootout gui/{uid}/{PLIST_LABEL} >/dev/null 2>&1 || true\n"
        f"rm -f '{PLIST_PATH}'\n"
    )
    fd, path = tempfile.mkstemp(prefix="ra-unload-", suffix=".sh", dir="/tmp")
    os.write(fd, script.encode())
    os.close(fd)
    os.chmod(path, 0o700)
    subprocess.Popen(
        ["/bin/bash", path],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    # best-effort: remover deletes itself
    subprocess.Popen(
        ["/bin/bash", "-c", f"sleep 8; rm -f '{path}'"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def main() -> int:
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    today = now_pt().date()
    if today > END_DATE:
        log_safe(f"date-guard: {today.isoformat()} after {END_DATE.isoformat()} — exit no work")
        return 0

    rows: list[tuple[str, str, str]] = []  # check, status, detail
    raw_for_gemma: list[str] = []

    # LAN IP
    lan = get_lan_ip()
    if lan == EXPECTED_LAN:
        st, detail = "PASS", f"LAN {lan} (expected {EXPECTED_LAN})"
    elif lan:
        st, detail = "NOTE", f"LAN {lan} (expected fixed {EXPECTED_LAN}; not a fail)"
    else:
        st, detail = "FAIL", "LAN IP unknown"
    rows.append(("Mini LAN IP", st, detail))
    raw_for_gemma.append(f"Mini LAN IP: {st} — {detail}")

    # DynDNS vs egress (report only, no refresh)
    dyn = resolve_host(DYNDNS_HOST)
    egress = get_egress_ip()
    if dyn.startswith("ERROR") or egress.startswith("ERROR"):
        st = "FAIL"
        detail = f"dyndns={dyn} egress={egress} (report only; no refresh)"
    elif dyn == egress:
        st = "PASS"
        detail = f"{DYNDNS_HOST}={dyn} = egress; no refresh needed"
    else:
        st = "NOTE"
        detail = f"{DYNDNS_HOST}={dyn} vs egress={egress} (report only; no refresh)"
    rows.append(("DynDNS vs egress", st, detail))
    raw_for_gemma.append(f"DynDNS vs egress: {st} — {detail}")

    # VNC on live Mini IP
    vnc_host = lan if lan.startswith("192.168.") else EXPECTED_LAN
    vnc = check_tcp(vnc_host, 5900)
    st = "PASS" if vnc == "open" else "FAIL"
    detail = f"{vnc_host}:5900 {vnc}"
    rows.append(("VNC :5900", st, detail))
    raw_for_gemma.append(f"VNC: {st} — {detail}")

    # NAS ping
    nas = ping_host(NAS_IP)
    st = "PASS" if nas == "ok" else "FAIL"
    rows.append(("NAS ping", st, f"{NAS_IP} {nas}"))
    raw_for_gemma.append(f"NAS ping: {st} — {NAS_IP} {nas}")

    # Plex
    plex_token = None
    try:
        plex_token = read_plex_token()
        code_id, body_id = plex_get("/identity", plex_token)
        st = "PASS" if code_id == 200 else "FAIL"
        detail = f"HTTP {code_id}"
        rows.append(("Plex /identity", st, detail))
        raw_for_gemma.append(f"Plex /identity: {st} — {detail}")

        code_mp, body_mp = plex_get("/myplex/account", plex_token)
        parsed = parse_myplex(body_mp) if code_mp == 200 else {}
        mapping = parsed.get("mappingState", "")
        pub_port = parsed.get("publicPort", "")
        pub_addr = parsed.get("publicAddress", "")
        signed = parsed.get("signedIn", "unknown")
        ok = code_mp == 200 and mapping.lower() == "mapped"
        st = "PASS" if ok else "FAIL"
        detail = (
            f"HTTP {code_mp}; mappingState={mapping or '?'}; "
            f"publicPort={pub_port or '?'}; public={pub_addr or '?'}; signedIn={signed}"
        )
        rows.append(("Plex /myplex/account", st, detail))
        raw_for_gemma.append(f"Plex /myplex/account: {st} — {detail}")
    except Exception as e:
        rows.append(("Plex", "FAIL", f"ERROR:{type(e).__name__}"))
        raw_for_gemma.append(f"Plex: FAIL — ERROR:{type(e).__name__}")
    finally:
        plex_token = None

    # RS700 — one login, shared jar semantics
    rs_steps = rs700_checks()
    for label, code, note in rs_steps:
        if "no auth" in label:
            st = "PASS" if code == 401 else ("FAIL" if code else "FAIL")
        elif "start.htm (Basic" in label:
            st = "PASS" if code == 200 else "FAIL"
        elif "LGO_logout" in label:
            # logout succeeding or 200 preferred; 401 is a note (seen in monthly)
            st = "PASS" if code in (200, 204) else ("NOTE" if code == 401 else "FAIL")
        else:
            st = "PASS" if code == 200 else ("NOTE" if code == 401 else "FAIL")
        detail = f"HTTP {code}; {note}"
        rows.append((label, st, detail))
        raw_for_gemma.append(f"{label}: {st} — {detail}")

    # Gemma summary (seven-check prompt + deterministic validation)
    seven = aggregate_seven(rows)
    gemma_input = seven_raw_lines(seven)
    summary, g_status, mismatches, gemma_sec = gemma_summarize(gemma_input, seven)
    log_safe(f"gemma status={g_status} elapsed_sec={gemma_sec:.1f}")

    # Write digest (never overwrite)
    out_path = unique_out_path(today)
    write_digest(out_path, rows, summary, g_status, mismatches, gemma_sec, today)
    log_safe(f"wrote {out_path}")

    # End-of-window: unload self AFTER output written
    if today == END_DATE:
        log_safe("end date: scheduling detached LaunchAgent unload+rm")
        schedule_self_unload()

    return 0


def write_digest(
    out_path: Path,
    rows: list[tuple[str, str, str]],
    summary: str,
    g_status: str,
    mismatches: list[str],
    gemma_sec: float,
    today: datetime.date,
) -> None:
    lines = [
        "# Remote access local check (SHADOW)",
        "",
        f"Generated: {now_pt().strftime('%Y-%m-%d %H:%M:%S %Z')}",
        f"Host: {socket.gethostname()}",
        "Read-only. No DynDNS refresh. No secrets in this file.",
        "",
        "## Raw results",
        "",
        "| Check | Status | Detail |",
        "|---|---|---|",
    ]
    for check, st, detail in rows:
        detail_safe = detail.replace("|", "/")
        lines.append(f"| {check} | {st} | {detail_safe} |")
    lines.append("")
    if g_status == "fail":
        lines.append("## GEMMA FAILURE")
        lines.append("")
        lines.append(f"Gemma failed after retry: {summary}")
        lines.append("")
        lines.append("Raw results remain authoritative.")
        lines.append("")
    else:
        lines.append("## Gemma summary")
        lines.append("")
        lines.append(summary)
        lines.append("")
        lines.append(f"(Gemma elapsed: {gemma_sec:.1f}s)")
        lines.append("")
        if g_status == "mismatch":
            lines.append("## GEMMA CHECK MISMATCH")
            lines.append("")
            lines.append("Raw table is authoritative. Gemma disagreed or omitted checks:")
            for p in mismatches:
                lines.append(f"- {p}")
            lines.append("")
    lines.append("---")
    lines.append(f"date-guard end={END_DATE.isoformat()} today={today.isoformat()}")
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def summarize_only(src: Path, dest: Path) -> int:
    """Re-run Gemma summary on an existing digest's raw table. No network checks."""
    if not src.is_file():
        log_safe(f"summarize-only: missing {src}")
        return 1
    if dest.exists():
        log_safe(f"summarize-only: refuse overwrite {dest}")
        return 1
    md = src.read_text(encoding="utf-8")
    rows = parse_raw_table(md)
    if not rows:
        log_safe("summarize-only: no raw table rows parsed")
        return 1
    seven = aggregate_seven(rows)
    gemma_input = seven_raw_lines(seven)
    summary, g_status, mismatches, gemma_sec = gemma_summarize(gemma_input, seven)
    log_safe(f"gemma status={g_status} elapsed_sec={gemma_sec:.1f}")
    today = now_pt().date()
    write_digest(dest, rows, summary, g_status, mismatches, gemma_sec, today)
    log_safe(f"wrote {dest}")
    return 0


if __name__ == "__main__":
    try:
        if len(sys.argv) >= 3 and sys.argv[1] == "--summarize-only":
            src = Path(sys.argv[2]).expanduser()
            if len(sys.argv) >= 4:
                dest = Path(sys.argv[3]).expanduser()
            else:
                dest = OUT_DIR / "20261031-summary-test.md"
            sys.exit(summarize_only(src, dest))
        sys.exit(main())
    except Exception as e:
        # last resort — no secrets
        try:
            OUT_DIR.mkdir(parents=True, exist_ok=True)
            p = unique_out_path(now_pt().date())
            p.write_text(
                f"# Remote access local check ERROR\n\n{type(e).__name__}\n",
                encoding="utf-8",
            )
            print(p)
        except Exception:
            print(f"fatal: {type(e).__name__}", file=sys.stderr)
        sys.exit(1)
