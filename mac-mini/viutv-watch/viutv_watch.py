#!/usr/bin/env python3
"""ViuTV StreamFab batch watcher (IT Lead, 16 Dec 2026). Separate from the myTV SUPER watcher
(/Users/process/Projects/streamfab-watch), which is untouched.

Runs on the Mac mini every 4 min via launchd (com.huicapital.viutv-watch), always loaded, idle when no
ViuTV batch is registered. Reads ViuTV-batch-status.json that the SWIFT scheduled task "ViuTV status"
(ViuTV-Status.ps1, every 4 min) writes to the NAS share Backup/TMP (mounted here at /Volumes/Backup/TMP).
Plain rules, no Gemma. Alerts (one JSON line each in alerts.jsonl) go to the webhook of the bot that
registered the batch, using the myTV SUPER watcher's routes.json and signing secrets (read-only).
  python3 viutv_watch.py            normal run (launchd)
  python3 viutv_watch.py --dry-run  evaluate and print what would be alerted; writes/sends nothing
  python3 viutv_watch.py --push     post unsent alert lines now
  python3 viutv_watch.py --test-alert  ONE combined alert labelled TEST with current states; marks current events alerted
"""
import hashlib, hmac, json, os, re, subprocess, sys, time, urllib.request, urllib.error
from datetime import datetime
from zoneinfo import ZoneInfo

HOME = "/Users/process/Projects/viutv-watch"
SFW = "/Users/process/Projects/streamfab-watch"      # routes + secrets reused read-only
ALERTS = os.path.join(HOME, "alerts.jsonl")
LOG = os.path.join(HOME, "watch.log")
STATE = os.path.join(HOME, "state.json")
SENT = os.path.join(HOME, "sent-markers.json")
STATUS_NAME = "ViuTV-batch-status.json"
SHARE_SUB = "TMP"
MOUNT_URL = "smb://angus@HuiNAS._smb._tcp.local/Backup"
PT = ZoneInfo("America/Los_Angeles")
STALL_MIN = 30
RUNNER_STALE_MIN = 12   # runner ticks every 2 min
STALE_MIN = 15          # SWIFT writes every 4 min
SF_GRACE_MIN = 6        # StreamFab not running: wait this long after batch start (it may not be open yet while queuing)

def now(): return datetime.now(PT)
def ts(): return now().strftime("%Y-%m-%d %H:%M:%S %Z")
def log(msg):
    with open(LOG, "a", encoding="utf-8") as f: f.write(f"{ts()}  {msg}\n")

def load_json(p, default):
    try:
        with open(p, encoding="utf-8-sig") as f: return json.load(f)
    except Exception: return default

def save_json(p, obj):
    tmp = p + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f: json.dump(obj, f, ensure_ascii=False, indent=1)
    os.replace(tmp, p)

def parse_t(s):
    if not s: return None
    try:
        d = datetime.fromisoformat(str(s))
        return d.astimezone(PT) if d.tzinfo else d.replace(tzinfo=PT)
    except Exception: return None

def share_dir(try_mount=True):
    out = subprocess.run(["mount"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        m = re.match(r"^//\S*HuiNAS\S*/Backup on (.+?) \(smbfs", line)
        if m: return os.path.join(m.group(1), SHARE_SUB)
    if try_mount:
        try: subprocess.run(["osascript", "-e", f'mount volume "{MOUNT_URL}"'], capture_output=True, text=True, timeout=60)
        except Exception: pass
        return share_dir(False)
    return None

def mins_since(d):
    return None if not d else (now() - d).total_seconds() / 60.0

def item_line(items):
    return "; ".join(f"{i.get('label')}: {i.get('state')}" + (f" ({i.get('reason')})" if i.get("reason") else "") for i in items)

def evaluate(s):
    """Return list of (key, level, kind, summary) for status s. Pure: no writes."""
    out = []
    if not s.get("active"):
        return out
    bid = s.get("batchId") or s.get("batch")
    items = s.get("items") or []
    c = s.get("counts") or {}
    remaining = c.get("remaining", sum(1 for i in items if i.get("state") not in ("done", "failed")))
    started = parse_t(s.get("startedAt"))
    upd = parse_t(s.get("updatedAt"))
    last = parse_t(s.get("lastLogActivity")) or started
    age = mins_since(upd)
    if age is not None and age > STALE_MIN:
        out.append((f"{bid}:stale:{s.get('updatedAt')}", "ALERT", "status_stale",
                    f"ViuTV status file not updated for {int(age)} min (SWIFT task 'ViuTV status' or NAS share problem). Last state {s.get('state')}."))
    for i in items:
        if i.get("state") == "failed":
            out.append((f"{bid}:failed:{i.get('label')}:{i.get('finishedAt')}", "ALERT", "item_failed",
                        f"{i.get('label')} failed: {i.get('reason') or 'no reason in log'}"))
    if remaining > 0:
        idle = mins_since(last)
        rn = s.get("runner") or None
        if rn is not None:
            # one-at-a-time runner (16 Dec 2026): episodes not started yet are normal while the runner works.
            # Stalled only if the runner stopped ticking (heartbeat old), or the runner says an episode is downloading
            # but StreamFab shows no download progress for STALL_MIN.
            hb = parse_t(rn.get("heartbeat"))
            hb_age = mins_since(hb)
            if rn.get("state") == "RUNNING" and hb_age is not None and hb_age > RUNNER_STALE_MIN:
                out.append((f"{bid}:runnerstall:{rn.get('heartbeat')}", "ALERT", "stalled",
                            f"ViuTV runner heartbeat is {int(hb_age)} min old (runner stuck or its scheduled task not running); current item {rn.get('current')}, {remaining} item(s) remain."))
            elif rn.get("state") == "RUNNING" and idle is not None and idle > STALL_MIN and any(i.get("runnerState") == "downloading" for i in items):
                out.append((f"{bid}:stall:{s.get('lastLogActivity')}", "ALERT", "stalled",
                            f"No StreamFab download progress for {int(idle)} min on {rn.get('current')} while {remaining} item(s) remain."))
            elif rn.get("state") in ("FINISHED", "STOPPED") and (mins_since(hb) or 0) > 10:
                out.append((f"{bid}:runnerended:{rn.get('heartbeat')}", "ALERT", "stalled",
                            f"ViuTV runner is {rn.get('state')} but {remaining} item(s) are still not done or failed."))
        elif idle is not None and idle > STALL_MIN:
            out.append((f"{bid}:stall:{s.get('lastLogActivity')}", "ALERT", "stalled",
                        f"No StreamFab download progress for {int(idle)} min while {remaining} item(s) remain."))
        if not s.get("streamfabRunning") and (mins_since(started) or 0) > SF_GRACE_MIN:
            out.append((f"{bid}:sfnotrunning", "ALERT", "streamfab_not_running",
                        f"StreamFab is not running on SWIFT but {remaining} item(s) remain."))
        if not s.get("logReadable", True):
            out.append((f"{bid}:logunreadable", "ALERT", "log_unreadable", f"StreamFab.log could not be read: {s.get('logError')}"))
    if remaining == 0 and items:
        d, f = c.get("done", 0), c.get("failed", 0)
        out.append((f"{bid}:done", "DONE", "done",
                    f"ViuTV batch finished: {d} done, {f} failed of {len(items)}. " + item_line(items) +
                    ". StreamFab is " + ("still running (quit it per the 7:27 AM rule)" if s.get("streamfabRunning") else "not running") + "."))
    return out

def make_rec(level, kind, s, summary, test=False):
    rec = {"time_pt": ts(), "level": level, "source": "viutv-watch", "batch": s.get("batch"), "batchId": s.get("batchId"),
           "initiator": s.get("initiator") or "IT Lead", "kind": kind, "summary": ("TEST: " if test else "") + summary,
           "counts": s.get("counts"), "dry_run": False}
    if test: rec["test"] = True
    return rec

# ---- webhook push, same format/signing/routing as streamfab-watch (routes.json + secrets read from there) ----
ROUTES_FILE = os.path.join(SFW, "routes.json")
def load_routes():
    r = load_json(ROUTES_FILE, None)
    if not r or "routes" not in r:
        r = {"default": "IT Lead", "routes": {"IT Lead": {"url": "<REDACTED - see credential-locations.md>", "secret_file": ".webhook-secret"}}}
    return r
def pick_route(rec, routes):
    default = routes.get("default") or "IT Lead"
    who = (rec.get("initiator") or default) if isinstance(rec, dict) else default
    rt = routes["routes"].get(who)
    if rt and rt.get("url") and os.path.exists(os.path.join(SFW, rt.get("secret_file") or "")):
        return who, rt, None
    drt = routes["routes"].get(default)
    note = None if who == default else "initiator '%s' has no webhook set up yet (routes.json); sent to %s instead: please handle it or pass it to %s" % (who, default, who)
    return default, drt, note
def line_id(line): return hashlib.sha256(line.encode("utf-8")).hexdigest()
def post_line(line, route):
    try:
        with open(os.path.join(SFW, route["secret_file"]), encoding="utf-8") as f: secret = f.read().strip().encode("utf-8")
    except Exception as ex:
        return False, "secret unreadable (%s)" % ex.__class__.__name__
    body = line.encode("utf-8")
    t = str(int(time.time()))
    sig = hmac.new(secret, (t + ".").encode() + body, hashlib.sha256).hexdigest()
    req = urllib.request.Request(route["url"], data=body, method="POST",
                                 headers={"Content-Type": "application/json", "X-Signature": "t=%s,v1=%s" % (t, sig),
                                          "User-Agent": "viutv-watch/1"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return 200 <= r.status < 300, "HTTP %d" % r.status
    except urllib.error.HTTPError as ex:
        return False, "HTTP %d" % ex.code
    except Exception as ex:
        return False, "%s: %s" % (ex.__class__.__name__, str(ex)[:120])

def push_pending():
    sent = load_json(SENT, {}); sent.setdefault("sent", [])
    if not os.path.exists(ALERTS): return
    changed = False
    with open(ALERTS, encoding="utf-8") as f: lines = [l.rstrip("\n") for l in f if l.strip()]
    for i, line in enumerate(lines):
        lid = line_id(line)
        if lid in sent["sent"]: continue
        try: rec = json.loads(line)
        except Exception: sent["sent"].append(lid); changed = True; continue
        who, route, note = pick_route(rec, load_routes())
        if route is None: log("webhook: no route for %s; will retry next run" % who); continue
        body_line = line
        if note:
            rec["routed_to"] = who; rec["routing_note"] = note
            body_line = json.dumps(rec, ensure_ascii=False)
        ok, info = False, ""
        for attempt in range(4):
            ok, info = post_line(body_line, route)
            if ok: break
            if attempt < 3: time.sleep((2, 4, 8)[attempt])
        if ok:
            sent["sent"].append(lid); changed = True
            log("webhook: posted alerts.jsonl line %d to %s -> %s%s" % (i + 1, who, info, (" [fallback: " + (rec.get("initiator") or "?") + " has no webhook]") if note else ""))
        else:
            log("webhook: FAILED alerts.jsonl line %d -> %s; will retry next run" % (i + 1, info))
    if changed:
        sent["sent"] = sent["sent"][-2000:]
        save_json(SENT, sent)

def get_status():
    sdir = share_dir()
    if not sdir: return None, None
    p = os.path.join(sdir, STATUS_NAME)
    return load_json(p, None), p

def run(dry=False):
    st = load_json(STATE, {}); st.setdefault("alerted", [])
    s, p = get_status()
    if p is None:
        if dry: print("NAS Backup share not mounted")
        else: log("NAS Backup share not mounted; skipping run")
        return
    if not s:
        if dry: print("no %s" % p)
        else: log("idle: no %s" % STATUS_NAME)
        return
    ev = evaluate(s)
    new = [e for e in ev if e[0] not in st["alerted"]]
    if dry:
        print(json.dumps({"batch": s.get("batch"), "batchId": s.get("batchId"), "active": s.get("active"), "state": s.get("state"), "counts": s.get("counts"), "updatedAt": s.get("updatedAt"),
                          "would_alert": [{"level": e[1], "kind": e[2], "summary": e[3]} for e in new],
                          "already_alerted": len(ev) - len(new)}, ensure_ascii=False, indent=1))
        return
    recs = []
    for key, level, kind, summary in new:
        st["alerted"].append(key)
        recs.append(make_rec(level, kind, s, summary))
        log(f"{level} {kind}: {summary}")
    if recs:
        with open(ALERTS, "a", encoding="utf-8") as f:
            for r in recs: f.write(json.dumps(r, ensure_ascii=False) + "\n")
    st["alerted"] = st["alerted"][-3000:]
    st["last_run"] = ts(); st["last_batch"] = s.get("batchId"); st["last_state"] = s.get("state")
    save_json(STATE, st)
    log(f"run ok: batch={s.get('batch')} active={s.get('active')} state={s.get('state')} counts={json.dumps(s.get('counts'))} new_alerts={len(recs)}")
    try: push_pending()
    except Exception as ex: log("webhook: push error %s" % ex.__class__.__name__)

def test_alert():
    s, p = get_status()
    if not s: print("no status file"); return
    st = load_json(STATE, {}); st.setdefault("alerted", [])
    ev = evaluate(s)
    summ = "ViuTV watcher test (separate Mac mini watcher for ViuTV). Current state %s, counts %s. " % (s.get("state"), json.dumps(s.get("counts"))) + item_line(s.get("items") or [])
    rec = make_rec("DONE" if s.get("state") == "DONE" else "ALERT", "test", s, summ, test=True)
    with open(ALERTS, "a", encoding="utf-8") as f: f.write(json.dumps(rec, ensure_ascii=False) + "\n")
    for e in ev:
        if e[0] not in st["alerted"]: st["alerted"].append(e[0])
    save_json(STATE, st)
    log("TEST alert written (covers %d current event(s), marked alerted)" % len(ev))
    push_pending()
    print("test alert written; covered events:", [e[2] for e in ev])

if __name__ == "__main__":
    if "--push" in sys.argv: push_pending()
    elif "--test-alert" in sys.argv: test_alert()
    else:
        try: run(dry="--dry-run" in sys.argv)
        except Exception as ex:
            log(f"WATCHER EXCEPTION: {ex!r}"); raise
