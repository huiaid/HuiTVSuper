#!/usr/bin/env python3
"""StreamFab batch watcher (IT Lead, 10 Dec 2026). Runs on the Mac mini every 4 min via launchd
(com.huicapital.streamfab-watch) only while a batch is active.

Reads the status file that HKTV-Batch.ps1 on Angus-SWIFT mirrors to the NAS (\\HuiNAS\Backup\TMP,
mounted here at /Volumes/Backup/TMP), asks local Gemma (gemma4:e4b via Ollama) to read each new
download-dialog screenshot, and appends ONE JSON line per problem (and one DONE) to alerts.jsonl
for IT Lead. Otherwise silent: everything else goes to watch.log. Read-only on SWIFT/NAS.
Stdlib only; Ollama calls use think=false, temperature 0, no "format" field (format=json 501s).
"""
import base64, json, os, re, shutil, subprocess, sys, time, urllib.request
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

HOME = "/Users/process/Projects/streamfab-watch"
ALERTS = os.path.join(HOME, "alerts.jsonl")
ALERTS_DRY = os.path.join(HOME, "alerts-dryrun.jsonl")   # dry-run batches never touch the real file
LOG = os.path.join(HOME, "watch.log")
STATE = os.path.join(HOME, "state.json")
SHOTS = os.path.join(HOME, "shots")
SHARE_SUB = "TMP"                     # folder inside the Backup share
PREFIX = "HKTV-batch-"
MOUNT_URL = "smb://angus@HuiNAS._smb._tcp.local/Backup"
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


MODEL = _selected_local_model("vision", "qwen3-vl:8b")
PT = ZoneInfo("America/Los_Angeles")
STALE_MIN = 15          # runner ticks every 2 min; a start can take ~6 min
NAS_LATE_MIN = 30
ACTIVE = {"NEW", "RESUMED", "STARTING_EP", "DOWNLOADING", "WAITING_VPN", "NEEDS_HELP", "FINISHING", "WAITING_NAS"}

def now(): return datetime.now(PT)
def ts(): return now().strftime("%Y-%m-%d %H:%M:%S %Z")
def log(msg):
    with open(LOG, "a", encoding="utf-8") as f: f.write(f"{ts()}  {msg}\n")

def load_json(p, default):
    try:
        with open(p, encoding="utf-8-sig") as f: return json.load(f)
    except Exception: return default

def save_state(st):
    tmp = STATE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f: json.dump(st, f, ensure_ascii=False, indent=1)
    os.replace(tmp, STATE)

def parse_t(s):
    if not s: return None
    try: return datetime.fromisoformat(s).astimezone(PT)
    except Exception: return None

def share_dir(try_mount=True):
    out = subprocess.run(["mount"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        m = re.match(r"^//\S*HuiNAS\S*/Backup on (.+?) \(smbfs", line)
        if m: return os.path.join(m.group(1), SHARE_SUB)
    if try_mount:
        subprocess.run(["osascript", "-e", f'mount volume "{MOUNT_URL}"'], capture_output=True, text=True, timeout=60)
        return share_dir(False)
    return None

def check_pending(st, sdir):
    """NAS-offline catch-up (13 Dec 2026): HKTV-Batch.ps1 -FilePending mirrors its manifest to HKTV-batch-pending.json. One alert per entry outcome:
    filed -> DONE; held-duplicate / warning -> ALERT (never silent). Pending/downloading entries are not alarms (files simply wait for the NAS)."""
    pend = load_json(os.path.join(sdir, PREFIX + "pending.json"), None)
    if not pend: return
    for en in pend.get("entries") or []:
        stt = en.get("status")
        if stt not in ("filed", "held-duplicate", "warning"): continue
        fake = {"batch": en.get("batch"), "initiator": en.get("initiator") or "IT Lead"}
        key = f"pend:{en.get('id')}:{stt}:{en.get('statusAt')}"
        lvl = "DONE" if stt == "filed" else "ALERT"
        kind = {"filed": "pending_filed", "held-duplicate": "pending_held_duplicate", "warning": "pending_warning"}[stt]
        alert(st, key, lvl, fake, None, f"NAS-offline batch {en.get('title')} ({en.get('id')}): {stt}: {en.get('message')}", "", None, kind, show=en.get("show"))

def all_eps(status):
    """Every episode of every show (multi-show lists keep them under status['shows'])."""
    if status.get("shows"):
        return [e for sh in status["shows"] for e in (sh.get("episodes") or [])]
    return status.get("episodes") or []

def alert(st, key, level, status, ep, summary, excerpt="", shot=None, kind="", show=None):
    if key in st["alerted"]: return
    st["alerted"].append(key)
    keep = None
    if shot and os.path.exists(shot):
        os.makedirs(SHOTS, exist_ok=True)
        keep = os.path.join(SHOTS, f"{status.get('batch','x')}-s{show}-ep{ep}-{int(time.time())}.png")
        shutil.copy2(shot, keep)
    rec = {"time_pt": ts(), "level": level, "batch": status.get("batch"), "initiator": status.get("initiator") or "IT Lead", "show": show, "episode": ep, "kind": kind,
           "summary": summary, "log_excerpt": (excerpt or "")[-1500:], "screenshot": keep,
           "dry_run": bool(status.get("dryRun"))}
    path = ALERTS_DRY if status.get("dryRun") else ALERTS
    with open(path, "a", encoding="utf-8") as f: f.write(json.dumps(rec, ensure_ascii=False) + "\n")
    log(f"{level} written to {os.path.basename(path)}: ep {ep} {kind} {summary}")

# ---- webhook push, routed to whoever started the batch (10 Dec 2026; routing by initiator 12 Dec 2026) ----
import hashlib, hmac, urllib.error
ROUTES_FILE = os.path.join(HOME, "routes.json")   # {"default": "IT Lead", "routes": {"<initiator>": {"url": "...", "secret_file": ".name"}}}
def load_routes():
    r = load_json(ROUTES_FILE, None)
    if not r or "routes" not in r:      # built-in fallback = the original IT Lead webhook
        r = {"default": "IT Lead", "routes": {"IT Lead": {"url": "<REDACTED - see credential-locations.md>", "secret_file": ".webhook-secret"}}}
    return r
def pick_route(rec, routes):
    """(name, route, fallback_note). The initiator's own endpoint if it has a url + readable secret file, else the default (IT Lead) with a note."""
    default = routes.get("default") or "IT Lead"
    who = (rec.get("initiator") or default) if isinstance(rec, dict) else default
    rt = routes["routes"].get(who)
    if rt and rt.get("url") and os.path.exists(os.path.join(HOME, rt.get("secret_file") or "")):
        return who, rt, None
    drt = routes["routes"].get(default)
    note = None if who == default else "initiator '%s' has no webhook set up yet (routes.json); sent to %s instead: please handle it or pass it to %s" % (who, default, who)
    return default, drt, note
SENT = os.path.join(HOME, "sent-markers.json")   # sha256 of each alert line already posted; failed lines are retried next run

def line_id(line): return hashlib.sha256(line.encode("utf-8")).hexdigest()

def post_line(line, route):
    """POST one alert line (the exact JSON object) signed Stripe-style to the route's webhook. Returns (ok, info). Never logs the secret."""
    WEBHOOK_URL = route["url"]; SECRET_FILE = os.path.join(HOME, route["secret_file"])
    try:
        with open(SECRET_FILE, encoding="utf-8") as f: secret = f.read().strip().encode("utf-8")
    except Exception as ex:
        return False, "secret unreadable (%s)" % ex.__class__.__name__
    body = line.encode("utf-8")
    t = str(int(time.time()))
    sig = hmac.new(secret, (t + ".").encode() + body, hashlib.sha256).hexdigest()
    req = urllib.request.Request(WEBHOOK_URL, data=body, method="POST",
                                 headers={"Content-Type": "application/json", "X-Signature": "t=%s,v1=%s" % (t, sig),
                                          "User-Agent": "streamfab-watch/1"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return 200 <= r.status < 300, "HTTP %d" % r.status
    except urllib.error.HTTPError as ex:
        return False, "HTTP %d" % ex.code
    except Exception as ex:
        return False, "%s: %s" % (ex.__class__.__name__, str(ex)[:120])

def push_pending():
    """Post every alert line not yet marked sent, in alerts.jsonl and alerts-dryrun.jsonl. 1 try + 3 retries with backoff (2s, 4s, 8s)."""
    sent = load_json(SENT, {})
    sent.setdefault("sent", [])
    changed = False
    for path in (ALERTS, ALERTS_DRY):
        if not os.path.exists(path): continue
        with open(path, encoding="utf-8") as f: lines = [l.strip() for l in f if l.strip()]
        for i, line in enumerate(lines, 1):
            lid = line_id(line)
            if lid in sent["sent"]: continue
            try: json.loads(line)
            except Exception: log("webhook: %s line %d is not JSON, skipped" % (os.path.basename(path), i)); sent["sent"].append(lid); changed = True; continue
            ok, info, attempt = False, "", 0
            rec = json.loads(line); routes = load_routes()
            who, route, note = pick_route(rec, routes)
            if route is None: log("webhook: no route for %s; will retry next run" % who); continue
            body_line = line
            if note:
                rec["routed_to"] = who; rec["routing_note"] = note
                body_line = json.dumps(rec, ensure_ascii=False)
            for attempt in range(4):
                if attempt: time.sleep(2 ** attempt)
                ok, info = post_line(body_line, route)
                if ok: break
            if ok:
                sent["sent"].append(lid); changed = True
                log("webhook: posted %s line %d to %s -> %s%s%s" % (os.path.basename(path), i, who, info, (" (attempt %d)" % (attempt+1)) if attempt else "", " [fallback: " + (rec.get("initiator") or "?") + " has no webhook]" if note else ""))
            else:
                log("webhook: FAILED %s line %d -> %s; will retry next run" % (os.path.basename(path), i, info))
    if changed:
        sent["sent"] = sent["sent"][-2000:]
        tmp = SENT + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f: json.dump(sent, f)
        os.replace(tmp, SENT)

PROMPT = """You are checking a screenshot of StreamFab's download options dialog on a Windows laptop.
Read only what is visible. Reply with exactly these 5 lines and nothing else:
SCREEN: DIALOG if this shows download options (video quality, audio, subtitle), otherwise OTHER
RESOLUTION: the selected video resolution as WIDTHxHEIGHT, or UNREADABLE
AUDIO: the selected audio languages exactly as shown, separated by commas, or NONE, or UNREADABLE
SUBTITLE: the selected subtitle tracks exactly as shown (a track may be named Unknown), or NONE, or UNREADABLE
NOTE: one short sentence about anything unusual"""

def ask_gemma(png_path, timeout=240):
    with open(png_path, "rb") as f: b64 = base64.b64encode(f.read()).decode()
    body = {"model": MODEL, "stream": False, "think": False, "options": {"temperature": 0},
            "messages": [{"role": "user", "content": PROMPT, "images": [b64]}]}
    req = urllib.request.Request(OLLAMA, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())["message"]["content"]

def parse_reply(text):
    out = {}
    for k in ("SCREEN", "RESOLUTION", "AUDIO", "SUBTITLE", "NOTE"):
        m = re.search(rf"^\W*{k}\W*:\s*(.+)$", text, re.M | re.I)
        out[k.lower()] = m.group(1).strip().strip("*").strip() if m else "UNKNOWN"
    m = re.search(r"(\d{3,4})\s*[xX×]\s*(\d{3,4})", out["resolution"])
    out["height"] = int(m.group(2)) if m else None
    def langs(v):
        if re.fullmatch(r"(?i)none|no(ne)? selected|off", v): return []
        if re.fullmatch(r"(?i)unreadable|n/?a|unclear", v): return None
        return [x.strip() for x in re.split(r"[,/、;]| and ", v) if x.strip()]
    out["audio_list"] = langs(out["audio"]); out["sub_list"] = langs(out["subtitle"])
    out["screen_ok"] = out["screen"].upper().startswith("DIALOG")
    return out

def judge(g, expect_h, expect_audio, no_sub_offered=False):
    """Simple rules on Gemma's reading. UNKNOWN fields never alert by themselves."""
    p = []
    if not g["screen_ok"]: p.append("screenshot does not look like the download dialog")
    else:
        if g["height"] and expect_h and g["height"] < expect_h: p.append(f"resolution reads {g['resolution']} (expected {expect_h}p)")
        if g["audio_list"] == []: p.append("no audio language selected")
        elif g["audio_list"] and expect_audio and len(g["audio_list"]) < expect_audio: p.append(f"audio reads '{g['audio']}' (expected {expect_audio} languages)")
        if g["sub_list"] == [] and not no_sub_offered: p.append("no subtitle selected")  # IT Lead 10 Dec 2026: skip when the site offers no subtitles
    return p

def check_shots(st, status, sdir):
    eps_all = all_eps(status)
    best_h = st.get("best_h", {}).get(status.get("title", ""), 0)
    best_a = st.get("best_a", {}).get(status.get("title", ""), 0)
    for e in eps_all:
        for src in ("settings",):
            s = e.get(src) or {}
            if s.get("maxHeightOffered"): best_h = max(best_h, int(s["maxHeightOffered"]))
            if s.get("audioOffered"): best_a = max(best_a, len(s["audioOffered"]))
    st.setdefault("best_h", {})[status.get("title", "")] = best_h
    st.setdefault("best_a", {})[status.get("title", "")] = best_a
    for e in eps_all:
        if not e.get("shotShared"): continue
        p = os.path.join(sdir, os.path.basename(e["shotShared"].replace("\\", "/")))
        if not os.path.exists(p): continue
        key = f"shot:{status.get('batch')}:s{e.get('show', 1)}:{e['ep']}:{int(os.path.getmtime(p))}"
        if key in st["checked"]: continue
        ss = e.get("settingsStart") or {}
        exp_h = max(best_h, int(ss.get("height") or 0)) or None
        exp_a = max(best_a, len(ss.get("audio") or [])) or None
        try:
            t0 = time.time(); reply = ask_gemma(p); g = parse_reply(reply)
        except Exception as ex:
            log(f"gemma failed on ep {e['ep']}: {ex}"); continue   # retried next run; never an alert by itself
        st["checked"].append(key)
        probs = judge(g, exp_h, exp_a, ss.get("subtitleOffered") == 0)
        log(f"gemma ep {e['ep']} ({time.time()-t0:.0f}s): screen={g['screen']} res={g['resolution']} audio={g['audio']} sub={g['subtitle']} note={g['note']!r} -> {'OK' if not probs else probs}")
        st.setdefault("gemma", {})[f"{status.get('batch')}:{e['ep']}"] = {k: g[k] for k in ("screen", "resolution", "audio", "subtitle", "note")}
        if probs:
            alert(st, key, "ALERT", status, e["ep"], "Dialog check (Gemma): " + "; ".join(probs),
                  "Gemma reply:\n" + reply + "\nLog says: " + json.dumps(ss, ensure_ascii=False), p, "wrong_settings_dialog", show=e.get("show", 1))

def run():
    os.makedirs(HOME, exist_ok=True)
    st = load_json(STATE, {}); st.setdefault("alerted", []); st.setdefault("checked", [])
    sdir = share_dir()
    if not sdir or not os.path.isdir(sdir):
        st["share_fail"] = st.get("share_fail", 0) + 1
        log(f"status share not reachable (fail #{st['share_fail']})")
        if st["share_fail"] == 3:
            alert(st, f"share:{int(time.time())}", "ALERT", {"batch": st.get("last_batch")}, None,
                  "Mac mini cannot reach \\\\HuiNAS\\Backup\\TMP (status share) for 3 runs", "", None, "share_unreachable")
        save_state(st); push_pending(); return
    st["share_fail"] = 0
    try: check_pending(st, sdir)
    except Exception as ex: log(f"check_pending error: {ex!r}")
    status = load_json(os.path.join(sdir, PREFIX + "status.json"), None)
    if not status:
        log("no status file"); save_state(st); return
    b = status.get("batch"); st["last_batch"] = b; state = status.get("state")
    # always-on (Angus 11 Dec 2026 1:52 PM PT): idle after a finished batch -> quiet no-op until a new batch starts
    if state in ("DONE", "STOPPED") and st.get("idle_batch") == b:
        save_state(st)
        try: push_pending()
        except Exception: pass
        return
    # 1. every runner error becomes one ALERT
    for er in status.get("errors") or []:
        key = f"err:{b}:{er.get('at')}:{er.get('kind')}:{er.get('ep')}"
        ep = er.get("ep"); shot = None
        sh = er.get("show") or 1
        if er.get("kind") == "overlay_blocking":
            shot = os.path.join(sdir, f"{PREFIX}overlay-s{sh}-ep{ep}.png")
        elif ep is not None and er.get("kind") in ("wrong_settings", "start_failed"):
            shot = os.path.join(sdir, f"{PREFIX}dlg-s{sh}-ep{ep}.png")
            if not os.path.exists(shot): shot = os.path.join(sdir, f"{PREFIX}dlg-ep{ep}.png")
        alert(st, key, "ALERT", status, ep, f"show {sh}: {er.get('kind')}: {er.get('msg')}", er.get("log") or "\n".join(status.get("logTail") or []), shot, er.get("kind"), show=sh)
    # 2. runner silent too long
    up = parse_t(status.get("updatedAt"))
    if state in ACTIVE and state != "NEEDS_HELP" and up and now() - up > timedelta(minutes=STALE_MIN):
        alert(st, f"stale:{b}:{status.get('updatedAt')}", "ALERT", status, status.get("currentEp"),
              f"runner status not updated since {up.strftime('%H:%M %Z')} (laptop asleep/off, task disabled or StreamFab hung)",
              "\n".join(status.get("logTail") or []), None, "runner_stale")
    # 3. file not on NAS 30 min after finishing
    for e in all_eps(status):
        fin = parse_t(e.get("finishedAt"))
        if e.get("result") == "done" and fin and now() - fin > timedelta(minutes=NAS_LATE_MIN) and not (e.get("nas") or {}).get("found") and not status.get("localOnly") and not (e.get("nas") or {}).get("pendingFiling"):   # local-only batch (NAS offline, 13 Dec 2026): files wait on the laptop, not an alarm
            alert(st, f"nas:{b}:s{e.get('show', 1)}:{e['ep']}", "ALERT", status, e["ep"], f"show {e.get('show', 1)} ep {e['ep']} finished {fin.strftime('%H:%M %Z')} but is not on \\\\HuiNAS\\Movies\\HKTV\\DRM MPD yet", "", None, "nas_missing", show=e.get("show", 1))
    # 4. Gemma reads new dialog screenshots
    check_shots(st, status, sdir)
    # 5. exactly once, only when the WHOLE list ends (state DONE is set by the runner only after the last show's last episode + wrap-up)
    if state == "DONE" and any(e.get("result") in ("pending", "starting", "downloading") for e in all_eps(status)):
        log("state DONE but some episodes are still pending: not treating as done")
        state = "INCONSISTENT"
    if state == "DONE":
        eps = all_eps(status)
        okn = sum(1 for e in eps if e.get("result") == "done")
        shows = status.get("shows") or [{"index": 1, "title": status.get("title"), "episodes": eps}]
        parts = []
        for sh in shows:
            se = sh.get("episodes") or []
            d = sum(1 for e in se if e.get("result") == "done"); n = sum(1 for e in se if (e.get("nas") or {}).get("found"))
            bad = [str(e["ep"]) for e in se if e.get("result") != "done" or e.get("settingsOk") is False or (not (e.get("nas") or {}).get("found") and not (e.get("nas") or {}).get("pendingFiling"))]
            loc = sum(1 for e in se if (e.get("nas") or {}).get("pendingFiling"))
            fl = sh.get("filing") or {}
            parts.append(f"show {sh.get('index')} {sh.get('title') or ''}: {d}/{len(se)} episodes done, " + (f"{loc}/{len(se)} saved on the laptop (NAS was offline; filed by task 'HKTV file pending' when home)" if loc else f"{n}/{len(se)} on NAS") + (f" (check ep {', '.join(bad)})" if bad else "") + (f" [filing: {fl.get('result')}]" if fl.get("result") else ""))
        summ = f"List done ({len(shows)} show(s)): {okn}/{len(eps)} episodes downloaded. " + "; ".join(parts) + "."
        summ += (" (dry run: wrap-up simulated)." if status.get("dryRun") else ". StreamFab quit, laptop unmuted at 30%.") + (" FlyVPN still connected: needs Angus to disconnect." if status.get("vpnNeedsDisconnect") else "")
        alert(st, f"done:{b}", "DONE", status, None, summ, "\n".join(status.get("logTail") or []), None, "done")
    log(f"run ok: batch={b} state={state} ep={status.get('currentEp')}")
    save_state(st)
    try: push_pending()
    except Exception as ex: log("webhook: push error %s" % ex.__class__.__name__)
    if state in ("DONE", "STOPPED"):
        st["idle_batch"] = b; save_state(st)
        log("batch ended: watcher stays on and goes idle until the next batch starts (always-on, 11 Dec 2026)")

if __name__ == "__main__":
    if len(sys.argv) > 2 and sys.argv[1] == "--gemma-test":     # python3 watch.py --gemma-test file.png [expect_h] [expect_audio]
        r = ask_gemma(sys.argv[2]); g = parse_reply(r)
        eh = int(sys.argv[3]) if len(sys.argv) > 3 else None; ea = int(sys.argv[4]) if len(sys.argv) > 4 else None
        print(r); print("PARSED:", json.dumps({k: g[k] for k in ("screen","height","audio_list","sub_list")}, ensure_ascii=False)); print("PROBLEMS:", judge(g, eh, ea))
    elif len(sys.argv) > 1 and sys.argv[1] == "--push":   # post any unsent alert lines now
        push_pending()
    else:
        try: run()
        except Exception as ex:
            log(f"WATCHER EXCEPTION: {ex!r}")
            raise
