#!/usr/bin/python3
# WhatsApp stale check for the 楊小姐 relay (IT Worker, 17 Nov 2026, Angus ask via IT Lead).
# Read-only on WhatsApp data. If the main app isn't running, reopens it in the background (open -g -j).
# Alerts once per incident (re-alert every 24h if still bad) by POSTing {"health_alert": {...}} to the relay webhook.
# Silent when healthy. --dry-run prints what it would do and never posts.
import os, sys, json, time, subprocess, datetime, urllib.request, urllib.error
STALE_H = 6; WATCHER_STALE_MIN = 20; REALERT_H = 24
HOME = os.path.expanduser("~")
SRC = os.path.join(HOME, "Library/Group Containers/group.net.whatsapp.WhatsApp.shared")
DBS = [os.path.join(SRC, "ChatStorage.sqlite"), os.path.join(SRC, "ChatStorage.sqlite-wal")]
WLOG = os.path.join(HOME, "Projects/whatsapp-watcher/watcher.log")
DIR = os.path.join(HOME, "Projects/whatsapp-health"); STATE = os.path.join(DIR, "state.json"); LOG = os.path.join(DIR, "health.log")
MAIN = "/Applications/WhatsApp.app/Contents/MacOS/WhatsApp"
DRY = "--dry-run" in sys.argv
def log(m):
    with open(LOG, "a") as f: f.write(f"{datetime.datetime.now().isoformat(timespec='seconds')} {m}\n")
def running(): return subprocess.run(["pgrep", "-f", "-x", MAIN], capture_output=True).returncode == 0
def kc(a):
    r = subprocess.run(["security", "find-generic-password", "-s", "grok-whatsapp-webhook", "-a", a, "-w"], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 and r.stdout.strip() else None
def fmt(ts): return datetime.datetime.fromtimestamp(ts).strftime("%Y-%m-%d %H:%M PT") if ts else "missing"
def main():
    now = time.time(); problems = []; actions = []
    if not running():
        problems.append("WhatsApp main app was not running")
        if not DRY:
            subprocess.run(["open", "-g", "-j", "-a", "WhatsApp"]); time.sleep(30)
            actions.append("reopened WhatsApp in background: " + ("now running" if running() else "STILL NOT RUNNING"))
    newest = max([os.path.getmtime(p) for p in DBS if os.path.exists(p)] or [0])
    if now - newest > STALE_H * 3600:
        problems.append(f"ChatStorage.sqlite/-wal unchanged for {(now-newest)/3600:.1f} h (last change {fmt(newest)})")
    wl = os.path.getmtime(WLOG) if os.path.exists(WLOG) else 0
    if now - wl > WATCHER_STALE_MIN * 60:
        problems.append(f"watcher.log not updated for {(now-wl)/60:.0f} min (watcher may be stopped)")
    try: st = json.load(open(STATE))
    except Exception: st = {}
    if not problems:
        if st.get("incident"): log("healthy again; incident cleared"); st = {}
        if not DRY: json.dump(st, open(STATE, "w"))
        return
    last = st.get("alerted_at", 0)
    if st.get("incident") and now - last < REALERT_H * 3600:
        log("still unhealthy (already alerted): " + "; ".join(problems + actions)); return
    alert = {"health_alert": {"source": "WhatsApp stale check (Mac mini)", "time": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S PT"),
             "problems": problems, "actions": actions, "db_last_change": fmt(newest), "watcher_log_last": fmt(wl),
             "repeat": bool(st.get("incident"))}}
    if DRY: print(json.dumps(alert, ensure_ascii=False, indent=1)); return
    url, key = kc("url"), kc("key"); status = 0
    if url and key:
        req = urllib.request.Request(url, data=json.dumps(alert, ensure_ascii=False).encode(), method="POST",
              headers={"Content-Type": "application/json; charset=utf-8", "Authorization": "Bearer " + key})
        try:
            with urllib.request.urlopen(req, timeout=20) as r: status = r.status
        except urllib.error.HTTPError as e: status = e.code
        except Exception as e: log(f"post error {type(e).__name__}")
    log(f"ALERT status={status}: " + "; ".join(problems + actions))
    if 200 <= status < 300: st = {"incident": True, "alerted_at": now}
    json.dump(st, open(STATE, "w"))
if __name__ == "__main__":
    try: main()
    except Exception as e: log(f"error {type(e).__name__}: {e}")
