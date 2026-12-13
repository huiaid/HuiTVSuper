#!/usr/bin/env python3
"""Monthly home remote-access health check (IT Worker).

Read-only except a standing-authorized RS700 DynDNS force-update when
DynDNS and egress IPs differ AND a clearly labeled refresh control is
present. Never prints or writes passwords, Plex tokens, or cookie jars
to the report. One login attempt per router, no retry on router logins.
"""
from __future__ import annotations

import base64
import datetime
import http.cookiejar
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path
from zoneinfo import ZoneInfo

PT = ZoneInfo("America/Los_Angeles")
EXPECTED_LAN = "192.168.1.108"
NAS_IP = "192.168.1.88"
RS700_IP = "192.168.1.1"
ORBI6_IP = "192.168.1.65"
DYNDNS_HOST = "angushui.dyndns.org"
PLEX_BASE = "http://192.168.1.88:32400"
PLEX_TOKEN_PATH = Path.home() / ".config" / "plex" / "token"
TIMEOUT = 15
OUT_DIR = Path("/tmp/remote-access-monthly-20261130")
ROWS: list[dict] = []


def now_pt() -> datetime.datetime:
    return datetime.datetime.now(PT)


def add(check: str, status: str, detail: str, http_status: int | None = None) -> None:
    rec = {"check": check, "status": status, "detail": detail}
    if http_status is not None:
        rec["http_status"] = http_status
    ROWS.append(rec)
    print(f"{status}\t{check}\t{detail}", flush=True)


def retry_once(fn, wait_s: float = 5.0):
    try:
        return fn()
    except Exception:
        time.sleep(wait_s)
        return fn()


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
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect((RS700_IP, 80))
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
            req = urllib.request.Request(url, headers={"User-Agent": "remote-access-monthly/1.0"})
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


def ipv4(s: str) -> bool:
    return bool(re.match(r"^\d+\.\d+\.\d+\.\d+$", s or ""))


def keychain_password(service: str, account: str = "admin") -> str:
    r = subprocess.run(
        ["security", "find-generic-password", "-s", service, "-a", account, "-w"],
        capture_output=True,
    )
    if r.returncode != 0:
        err = (r.stderr or b"").decode("utf-8", "replace").strip()
        # Never include secret material; keychain errors are safe
        raise RuntimeError(f"keychain {service} read failed rc={r.returncode}")
    return r.stdout.decode("utf-8", "replace").strip("\n")


def read_plex_token() -> str:
    raw = PLEX_TOKEN_PATH.read_text(encoding="utf-8").strip()
    if not raw:
        raise RuntimeError("plex token file empty")
    return raw


def plex_get(path: str, token: str) -> tuple[int, str]:
    url = PLEX_BASE + path
    req = urllib.request.Request(
        url,
        headers={
            "X-Plex-Token": token,
            "Accept": "application/xml, application/json, */*",
            "User-Agent": "remote-access-monthly/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace") if e.fp else ""
        return e.code, body
    except Exception as e:
        return 0, f"{type(e).__name__}: {e}"


def parse_myplex(xml_or_text: str) -> dict:
    out = {}
    for key in ("mappingState", "publicPort", "publicAddress", "username", "signInState"):
        m = re.search(rf'\b{key}="([^"]*)"', xml_or_text)
        if m:
            out[key] = m.group(1)
    if out.get("username"):
        out["signedIn"] = "yes"
    elif re.search(r'signInState="(ok|signedIn|loggedIn)"', xml_or_text, re.I):
        out["signedIn"] = "yes"
    elif "mappingState" in out:
        out["signedIn"] = "likely" if out.get("mappingState") else "unknown"
    else:
        out["signedIn"] = "unknown"
    return out


def redact_html(html: str) -> dict:
    """Extract safe fields only. Drop password/token/secret values."""
    text = re.sub(r"(?is)<(script|style)[^>]*>.*?</\1>", " ", html)
    text_plain = re.sub(r"(?s)<[^>]+>", " ", text)
    text_plain = re.sub(r"\s+", " ", text_plain).strip()
    # Strip anything that looks like a password field value
    pw_names = []
    for m in re.finditer(r'(?is)<input[^>]+>', html):
        tag = m.group(0)
        typ = re.search(r'type=["\']([^"\']+)["\']', tag, re.I)
        name = re.search(r'name=["\']([^"\']+)["\']', tag, re.I)
        val = re.search(r'value=["\']([^"\']*)["\']', tag, re.I)
        typ_s = typ.group(1).lower() if typ else ""
        name_s = name.group(1) if name else ""
        if typ_s == "password" or re.search(r"pass|secret|token|pwd|key", name_s, re.I):
            pw_names.append(name_s or typ_s)
            continue
    buttons = []
    for m in re.finditer(
        r'(?is)<(input|button)[^>]+(type=["\'](submit|button)["\']|name=|value=)[^>]*>',
        html,
    ):
        tag = m.group(0)
        name = re.search(r'name=["\']([^"\']+)["\']', tag, re.I)
        val = re.search(r'value=["\']([^"\']*)["\']', tag, re.I)
        typ = re.search(r'type=["\']([^"\']+)["\']', tag, re.I)
        label = (val.group(1) if val else "") or (name.group(1) if name else "") or (typ.group(1) if typ else "")
        if label and not re.search(r"pass|secret|token|pwd", label, re.I):
            buttons.append(label[:80])
    # Common status-ish values
    fields = {}
    for key in (
        "wan_ip", "wanip", "wanIP", "IPAddress", "ip_address", "hostname",
        "host_name", "ddns", "status", "last_update", "lastupdate",
        "provider", "service", "username", "host",
    ):
        m = re.search(rf'(?i)\b{key}["\'=?\s:]+([^<"\']{{1,80}})', html)
        if m:
            val = re.sub(r"\s+", " ", m.group(1)).strip()
            if not re.search(r"pass|secret|token", key, re.I):
                fields[key] = val[:80]
    ips = sorted(set(re.findall(r"\b(?:\d{{1,3}}\.){{3}}\d{{1,3}}\b", html)))
    hostish = re.findall(r"\b[a-zA-Z0-9.-]+\.dyndns\.org\b", html, re.I)
    return {
        "buttons": buttons[:20],
        "password_fields_present": bool(pw_names),
        "password_field_names": pw_names[:10],
        "fields": fields,
        "ips_in_page": ips[:20],
        "dyndns_hosts": hostish[:5],
        "plain_excerpt": text_plain[:400],
    }


def router_session(ip: str, service: str, pages: list[tuple[str, str]], label_prefix: str):
    """One cookie-jar login, Basic auth on every authed request, logout, delete jar.
    One attempt, no retry. Returns dict with steps and optional bodies for named pages.
    """
    result = {"steps": [], "bodies": {}, "error": None}
    jar_path = None
    token_b64 = None
    try:
        password = keychain_password(service)
        token_b64 = base64.b64encode(f"admin:{password}".encode("utf-8")).decode("ascii")
        del password

        fd, jar_path = tempfile.mkstemp(prefix=f"{label_prefix.lower()}-jar-", suffix=".txt", dir="/tmp")
        os.close(fd)
        os.chmod(jar_path, 0o600)
        # Persist cookies to the jar file and reload so -c/-b semantics are real
        jar = http.cookiejar.MozillaCookieJar(jar_path)
        opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))

        def do(path: str, with_auth: bool, method: str = "GET", data: bytes | None = None) -> tuple[int, str]:
            url = f"http://{ip}{path}"
            headers = {"User-Agent": "remote-access-monthly/1.0"}
            if with_auth:
                headers["Authorization"] = f"Basic {token_b64}"
            if data is not None and method == "POST":
                headers["Content-Type"] = "application/x-www-form-urlencoded"
            req = urllib.request.Request(url, data=data, headers=headers, method=method)
            try:
                with opener.open(req, timeout=TIMEOUT) as resp:
                    body = resp.read().decode("utf-8", "replace")
                    code = resp.status
            except urllib.error.HTTPError as e:
                try:
                    body = e.read().decode("utf-8", "replace")
                except Exception:
                    body = ""
                code = e.code
            except Exception as e:
                return 0, f"{type(e).__name__}: {e}"
            try:
                jar.save(ignore_discard=True, ignore_expires=True)
            except Exception:
                pass
            try:
                jar.load(ignore_discard=True, ignore_expires=True)
            except Exception:
                pass
            return code, body

        code, _ = do("/start.htm", with_auth=False)
        try:
            jar.save(ignore_discard=True, ignore_expires=True)
            jar.load(ignore_discard=True, ignore_expires=True)
        except Exception:
            pass
        cookie_names = sorted({c.name for c in jar})
        xsrf = "yes" if any("XSRF" in c.name.upper() for c in jar) else "no"
        result["steps"].append({
            "label": f"{label_prefix} GET /start.htm (no auth)",
            "code": code,
            "note": f"expected 401; XSRF_TOKEN cookie={xsrf}; cookies={cookie_names or 'none'}",
        })

        code2, _ = do("/start.htm", with_auth=True)
        result["steps"].append({
            "label": f"{label_prefix} GET /start.htm (Basic+cookie)",
            "code": code2,
            "note": "login attempt",
        })

        for path, key in pages:
            c, body = do(path, with_auth=True)
            result["steps"].append({
                "label": f"{label_prefix} GET {path}",
                "code": c,
                "note": "Basic+cookie",
            })
            if c == 200:
                result["bodies"][key] = body

        return result
    except Exception as e:
        result["error"] = type(e).__name__
        result["steps"].append({
            "label": f"{label_prefix}",
            "code": 0,
            "note": f"ERROR:{type(e).__name__}",
        })
        return result
    finally:
        token_b64 = None
        if jar_path and os.path.exists(jar_path):
            try:
                os.remove(jar_path)
            except Exception:
                pass


def score_router_step(label: str, code: int) -> str:
    if "no auth" in label:
        return "PASS" if code == 401 else "FAIL"
    if "LGO_logout" in label:
        return "PASS" if code in (200, 204) else ("NOTE" if code == 401 else "FAIL")
    return "PASS" if code == 200 else ("NOTE" if code == 401 else "FAIL")


def maybe_refresh_ddns(html: str, dyn: str, egress: str) -> dict:
    """Return a plan. Only execute a refresh when a clearly labeled control exists.
    This function is analysis-only; caller decides execution.
    """
    info = redact_html(html)
    buttons = info.get("buttons") or []
    refreshish = [
        b for b in buttons
        if re.search(r"refresh|force\s*update|update\s*now|manual\s*update", b, re.I)
        and not re.search(r"save|apply|delete|disable|enable|edit", b, re.I)
    ]
    return {
        "needed": True,
        "dyn": dyn,
        "egress": egress,
        "safe_fields": info,
        "refresh_buttons": refreshish,
        "can_safe_refresh": bool(refreshish),
    }


def write_outputs() -> Path:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(OUT_DIR, 0o700)
    ts = now_pt().strftime("%Y-%m-%d %H:%M:%S %Z")
    md_lines = [
        "# Remote access monthly check",
        "",
        f"Generated: {ts}",
        f"Host: {socket.gethostname()}",
        "No secrets in this file.",
        "",
        "| Check | Status | Detail |",
        "|---|---|---|",
    ]
    fails = 0
    notes = 0
    for r in ROWS:
        detail = str(r["detail"]).replace("|", "/")
        md_lines.append(f"| {r['check']} | {r['status']} | {detail} |")
        if r["status"] == "FAIL":
            fails += 1
        elif r["status"] == "NOTE":
            notes += 1
    overall = "FAIL" if fails else "PASS"
    md_lines.append("")
    md_lines.append(f"Overall: {overall} (fails={fails}, notes={notes})")
    md_lines.append("")
    md_path = OUT_DIR / "results.md"
    json_path = OUT_DIR / "results.json"
    md_path.write_text("\n".join(md_lines) + "\n", encoding="utf-8")
    payload = {
        "generated": ts,
        "host": socket.gethostname(),
        "overall": overall,
        "fails": fails,
        "notes": notes,
        "rows": ROWS,
    }
    json_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    os.chmod(md_path, 0o600)
    os.chmod(json_path, 0o600)
    return md_path


def main() -> int:
    # Mini LAN IP — mismatch with .108 is a NOTE, not a FAIL (IT Lead, 31 Oct)
    def lan_step():
        ip = get_lan_ip()
        if not ip:
            raise RuntimeError("no LAN IP")
        return ip

    try:
        lan = retry_once(lan_step)
        if lan == EXPECTED_LAN:
            add("Mini LAN IP", "PASS", f"LAN {lan} (fixed/static expected {EXPECTED_LAN})")
        else:
            add(
                "Mini LAN IP",
                "NOTE",
                f"LAN {lan} (expected fixed/static {EXPECTED_LAN}; not a fail / not an alarm)",
            )
    except Exception as e:
        lan = ""
        add("Mini LAN IP", "FAIL", f"ERROR:{type(e).__name__}")

    # DynDNS vs egress (retry once on resolve/egress errors)
    def dns_step():
        dyn = resolve_host(DYNDNS_HOST)
        egress = get_egress_ip()
        if not ipv4(dyn) or not ipv4(egress):
            raise RuntimeError(f"dyn={dyn} egress={egress}")
        return dyn, egress

    dyn = "ERROR"
    egress = "ERROR"
    try:
        dyn, egress = retry_once(dns_step)
        if dyn == egress:
            add("DynDNS vs egress", "PASS", f"{DYNDNS_HOST}={dyn} = egress; no refresh needed")
        else:
            add(
                "DynDNS vs egress",
                "FAIL",
                f"{DYNDNS_HOST}={dyn} vs egress={egress}; refresh authorized if safe control found",
            )
    except Exception as e:
        add("DynDNS vs egress", "FAIL", f"ERROR:{type(e).__name__}: dyn/egress not both valid IPv4")

    # VNC
    vnc_host = lan or EXPECTED_LAN
    def vnc_step():
        return check_tcp(vnc_host, 5900)

    try:
        vnc = retry_once(vnc_step)
        st = "PASS" if vnc == "open" else "FAIL"
        add("VNC :5900", st, f"{vnc_host}:5900 {vnc}")
        # Also note .108/.27 companions, no retry needed
        for extra in ("192.168.1.108", "192.168.1.27", "192.168.1.10"):
            if extra != vnc_host:
                ev = check_tcp(extra, 5900)
                if ev == "open":
                    add(f"VNC :5900 also open on {extra}", "NOTE", ev)
    except Exception as e:
        add("VNC :5900", "FAIL", f"ERROR:{type(e).__name__}")

    # NAS
    def nas_step():
        p = ping_host(NAS_IP)
        if p != "ok":
            raise RuntimeError(p)
        return p

    try:
        nas = retry_once(nas_step)
        add("NAS ping", "PASS", f"{NAS_IP} {nas}")
    except Exception as e:
        add("NAS ping", "FAIL", f"{NAS_IP} ERROR:{type(e).__name__}")

    plex_tcp = check_tcp(NAS_IP, 32400)
    add(
        "Plex TCP :32400",
        "PASS" if plex_tcp == "open" else "FAIL",
        f"{NAS_IP}:32400 {plex_tcp}",
    )

    # Plex HTTP
    token = None
    try:
        token = read_plex_token()

        def ident():
            code, body = plex_get("/identity", token)
            if code == 0:
                raise RuntimeError(body)
            return code, body

        code_id, _ = retry_once(ident)
        add("Plex /identity", "PASS" if code_id == 200 else "FAIL", f"HTTP {code_id}")

        def acct():
            code, body = plex_get("/myplex/account", token)
            if code == 0:
                raise RuntimeError(body)
            return code, body

        code_mp, body_mp = retry_once(acct)
        parsed = parse_myplex(body_mp) if code_mp == 200 else {}
        mapping = parsed.get("mappingState", "")
        pub_port = parsed.get("publicPort", "")
        pub_addr = parsed.get("publicAddress", "")
        signed = parsed.get("signedIn", "unknown")
        ok = code_mp == 200 and mapping.lower() == "mapped"
        detail = (
            f"HTTP {code_mp}; mappingState={mapping or '?'}; "
            f"publicPort={pub_port or '?'}; public={pub_addr or '?'}; signedIn={signed}"
        )
        add("Plex /myplex/account", "PASS" if ok else "FAIL", detail)
    except Exception as e:
        add("Plex", "FAIL", f"ERROR:{type(e).__name__}")
    finally:
        token = None

    # RS700 — one attempt, no retry
    refresh_meta = None
    rs = router_session(
        RS700_IP,
        "router-rs700",
        [
            ("/RST_status.htm", "status"),
            ("/DNS_ddns.htm", "ddns"),
            ("/LGO_logout.htm", "logout"),
        ],
        "RS700",
    )
    for step in rs["steps"]:
        st = score_router_step(step["label"], step["code"])
        add(step["label"], st, f"HTTP {step['code']}; {step['note']}", http_status=step["code"])

    if "status" in rs["bodies"]:
        safe_status = redact_html(rs["bodies"]["status"])
        add(
            "RS700 RST_status.htm parse",
            "NOTE",
            f"ips={safe_status.get('ips_in_page')}; excerpt={safe_status.get('plain_excerpt')[:200]}",
        )
    if "ddns" in rs["bodies"]:
        safe_ddns = redact_html(rs["bodies"]["ddns"])
        add(
            "RS700 DNS_ddns.htm parse",
            "NOTE",
            "hosts={hosts}; ips={ips}; buttons={btns}; pw_fields={pw}; excerpt={ex}".format(
                hosts=safe_ddns.get("dyndns_hosts"),
                ips=safe_ddns.get("ips_in_page"),
                btns=safe_ddns.get("buttons"),
                pw=safe_ddns.get("password_field_names"),
                ex=(safe_ddns.get("plain_excerpt") or "")[:200],
            ),
        )
        if ipv4(dyn) and ipv4(egress) and dyn != egress:
            refresh_meta = maybe_refresh_ddns(rs["bodies"]["ddns"], dyn, egress)
            if refresh_meta["can_safe_refresh"]:
                add(
                    "DynDNS refresh",
                    "NOTE",
                    f"mismatch and labeled refresh control found {refresh_meta['refresh_buttons']}; NOT auto-POSTed in this script pass — see runner",
                )
            else:
                add(
                    "DynDNS refresh",
                    "NOTE",
                    "mismatch but no clearly labeled refresh-only control; refresh not attempted",
                )

    if rs.get("error") and not rs["steps"]:
        add("RS700", "FAIL", f"ERROR:{rs['error']}")

    # Orbi 6 — login/logout only, one attempt, no retry, no changes
    ob = router_session(
        ORBI6_IP,
        "router-orbi-wifi6",
        [("/LGO_logout.htm", "logout")],
        "Orbi6",
    )
    for step in ob["steps"]:
        st = score_router_step(step["label"], step["code"])
        add(step["label"], st, f"HTTP {step['code']}; {step['note']}", http_status=step["code"])

    path = write_outputs()
    print(f"WROTE {path}", flush=True)
    return 0 if not any(r["status"] == "FAIL" for r in ROWS) else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        print(f"fatal: {type(e).__name__}", file=sys.stderr)
        try:
            add("fatal", "FAIL", type(e).__name__)
            write_outputs()
        except Exception:
            pass
        sys.exit(1)
