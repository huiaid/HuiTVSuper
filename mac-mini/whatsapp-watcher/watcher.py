#!/usr/bin/python3
# READ-ONLY WhatsApp watcher. Never writes to WhatsApp; reads a temp copy of the DB, copies media read-only.
# v2 2026-10-20: every attachment type from her (photo/voice/video/doc/file), size_bytes, duration_s,
# 4h pending retry + immediate alert for media not yet downloaded on the Mini. Texts unchanged.
AUTH_HEADER = "Authorization"
CHAT_NAME = "許有朋租客"          # group only
SENDER_NAMES = ("楊小姐", "杨小姐", "楊秀玉", "杨秀玉")
FILE_LABEL = "楊小姐"
# From the monthly routine's box marker /workspace/whatsapp-rent/last-run.json (last_image_time_pt). Update if the marker moves.
MARKER_CUTOFF_PT = "2026-10-08T23:59:59-07:00"
PENDING_HOURS = 4
# ZMESSAGETYPE: 0 text, 1 photo, 2 video, 3 voice/audio, 8 document, 11 GIF (mp4).
# Not captured: 7 link preview, 14 revoked, 15 sticker, 66 poll, system types.
MEDIA_MTYPES = (1, 2, 3, 8, 11)
DOC_EXT = {".pdf", ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".txt", ".rtf", ".odt", ".ods", ".odp",
           ".csv", ".pages", ".numbers", ".key", ".hwp"}
ITEM_TYPE = {"photo": "image", "voice": "audio", "video": "video", "doc": "doc", "file": "file"}  # 'image' kept for relay compat
MIME_EXT = {"application/pdf": ".pdf", "video/mp4": ".mp4", "image/jpeg": ".jpg", "audio/ogg": ".opus", "image/webp": ".webp"}
import os, sys, json, time, shutil, sqlite3, subprocess, tempfile, urllib.request, urllib.error, datetime
from zoneinfo import ZoneInfo
PTZ = ZoneInfo("America/Los_Angeles")
HOME = os.path.expanduser("~")
SRC = os.path.join(HOME, "Library/Group Containers/group.net.whatsapp.WhatsApp.shared")
MEDIA = os.path.join(SRC, "Message")
DIR = os.path.join(HOME, "Projects/whatsapp-watcher"); OUTBOX = os.path.join(DIR, "outbox")
STATE = os.path.join(DIR, "state.json"); LOG = os.path.join(DIR, "watcher.log")
EPOCH = datetime.datetime(2001, 1, 1, tzinfo=datetime.timezone.utc)
CUTOFF = (datetime.datetime.fromisoformat(MARKER_CUTOFF_PT) - EPOCH).total_seconds()
def log(m):
    with open(LOG, "a") as f: f.write(f"{datetime.datetime.now().isoformat(timespec='seconds')} {m}\n")
def kc(acct):
    r = subprocess.run(["security", "find-generic-password", "-s", "grok-whatsapp-webhook", "-a", acct, "-w"], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 and r.stdout.strip() else None
SQL = """
SELECT m.Z_PK, m.ZMESSAGEDATE, m.ZTEXT, m.ZMESSAGETYPE, i.ZMEDIALOCALPATH, i.ZTITLE,
  COALESCE(NULLIF(g.ZCONTACTNAME,''), (SELECT c.ZPARTNERNAME FROM ZWACHATSESSION c WHERE c.ZCONTACTJID=g.ZMEMBERJID LIMIT 1),
           (SELECT p.ZPUSHNAME FROM ZWAPROFILEPUSHNAME p WHERE p.ZJID=g.ZMEMBERJID LIMIT 1)) AS name,
  i.ZFILESIZE, i.ZMOVIEDURATION, i.ZVCARDSTRING
FROM ZWAMESSAGE m JOIN ZWACHATSESSION s ON s.Z_PK=m.ZCHATSESSION
LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK=m.ZGROUPMEMBER
LEFT JOIN ZWAMEDIAITEM i ON i.ZMESSAGE=m.Z_PK
WHERE s.ZPARTNERNAME=? AND s.ZCONTACTJID LIKE '%@g.us' AND m.ZISFROMME=0
  AND ((m.ZMESSAGETYPE=0 AND m.ZTEXT IS NOT NULL) OR m.ZMESSAGETYPE IN (1,2,3,8,11)) AND {cond}
ORDER BY m.Z_PK"""
def query(after=0, pks=None):
    tmp = tempfile.mkdtemp(prefix="wawatch-")
    try:
        for suf in ("", "-wal", "-shm"):
            p = os.path.join(SRC, "ChatStorage.sqlite" + suf)
            if os.path.exists(p): shutil.copy2(p, tmp)
        db = sqlite3.connect("file:" + os.path.join(tmp, "ChatStorage.sqlite") + "?mode=ro", uri=True)
        try:
            maxpk = db.execute("SELECT MAX(Z_PK) FROM ZWAMESSAGE").fetchone()[0] or 0
            if pks is not None:
                pks = [int(x) for x in pks] or [-1]
                q = SQL.format(cond="m.Z_PK IN (%s)" % ",".join("?" * len(pks))); args = (CHAT_NAME, *pks)
            else:
                q = SQL.format(cond="m.Z_PK>?"); args = (CHAT_NAME, after)
            rows = []
            for r in db.execute(q, args).fetchall():
                if r[6] not in SENDER_NAMES: continue
                d = dict(pk=r[0], date=r[1], text=r[2], mtype=r[3], path=r[4], title=r[5], name=r[6],
                         size=r[7] or 0, dur=r[8] or 0, mime=(r[9] if r[9] and "/" in str(r[9]) else ""))
                d["kind"] = kind_of(d); rows.append(d)
        finally: db.close()
        return maxpk, rows
    finally: shutil.rmtree(tmp, ignore_errors=True)
def ext_of(r):
    for cand in (r["path"], r["title"]):
        if cand:
            e = os.path.splitext(str(cand))[1].lower()
            if 1 < len(e) <= 6: return e
    return MIME_EXT.get(r["mime"], ".bin")
def kind_of(r):
    t = r["mtype"]
    if t == 0: return "text"
    if t == 1: return "photo"
    if t == 2: return "video"
    if t == 3: return "voice"
    if t == 8:
        m = r["mime"]
        if ext_of(r) in DOC_EXT or m.startswith("text/") or m == "application/pdf" or "officedocument" in m or "msword" in m or "ms-excel" in m:
            return "doc"
        return "file"
    return "file"   # 11 GIF and anything else in MEDIA_MTYPES
def ptdt(sec): return (EPOCH + datetime.timedelta(seconds=sec)).astimezone(PTZ)
def load_state():
    st = json.load(open(STATE)) if os.path.exists(STATE) else {}
    for k in ("images", "media", "date_counts", "pending"): st.setdefault(k, {})
    st.setdefault("seen_media", []); st.setdefault("seen_media_upto_pk", 0); return st
def save_state(st):
    tmp = STATE + ".tmp"; json.dump(st, open(tmp, "w"), ensure_ascii=False, indent=1); os.replace(tmp, STATE)
def rec_of(st, pk): return st["media"].get(str(pk)) or st["images"].get(str(pk))
def src_of(r):
    s = os.path.join(MEDIA, r["path"]) if r["path"] else None
    return s if s and os.path.isfile(s) else None
def prepare_media(r, st, n_override=None):
    """Returns (payload fields, downloaded). Copies the WhatsApp file (read-only) into OUTBOX. Never modifies WhatsApp media."""
    d = ptdt(r["date"]); ds = d.strftime("%Y%m%d"); kind = r["kind"]; key = str(r["pk"])
    f = dict(type=ITEM_TYPE[kind], file_name="", drive_folder=f"FileDrop/{d.year}", drive_link="",
             caption=r["title"] or r["text"] or "", staged_path="", note="", size_bytes=int(r["size"] or 0), mime=r["mime"])
    if kind in ("voice", "video"): f["duration_s"] = int(round(r["dur"] or 0))
    src = src_of(r)
    if not src:
        f["note"] = "not downloaded on Mini"; f["pending"] = True; return f, False
    rec = rec_of(st, r["pk"])
    if rec and rec.get("file_name"): name = rec["file_name"]
    else:
        ck = f"{ds}:{kind}"
        n = n_override or st["date_counts"].get(ck, 0) + 1
        st["date_counts"][ck] = max(st["date_counts"].get(ck, 0), n)
        name = f"{ds}_{FILE_LABEL}_{kind}_{n}{ext_of(r)}"
    os.makedirs(OUTBOX, exist_ok=True); dst = os.path.join(OUTBOX, name)
    shutil.copyfile(src, dst)
    f.update(file_name=name, staged_path=dst, size_bytes=os.path.getsize(dst), pending=False)
    st["media"][key] = dict(kind=kind, file_name=name, time=d.isoformat(timespec="seconds"), status="staged")
    return f, True

def enrich_item_media(it):
    """Fill transcript/summary_en/summary_zh_hant/media_model/media_error before POST.
    Failures must never block the upload — set media_error and continue.
    """
    if not it or it.get("pending") or not it.get("staged_path"):
        return it
    typ = (it.get("type") or "").lower()
    if typ not in ("audio", "image", "video", "doc", "file"):
        return it
    try:
        _lai = os.path.expanduser("~/Projects/local-ai")
        if _lai not in sys.path:
            sys.path.insert(0, _lai)
        from wa_media import enrich_media_fields
        enrich_media_fields(it)
    except Exception as e:
        it["media_error"] = "import_or_enrich_%s: %s" % (type(e).__name__, e)
        it.setdefault("transcript", "")
        it.setdefault("summary_en", "")
        it.setdefault("summary_zh_hant", "")
        it.setdefault("media_model", "")
        log(f"media enrich skip {type(e).__name__}")
    return it

def item_for(r, extra):
    payload = {"sender": r["name"], "chat": CHAT_NAME, "time": ptdt(r["date"]).isoformat(timespec="seconds"),
               "text": r["text"] if r["mtype"] == 0 else (r["title"] or r["text"] or ""), "type": "text",
               "drive_link": "", "file_name": "", "caption": ""}
    payload.update(extra); return payload
def post_body(url, key, payload):
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(url, data=body, method="POST", headers={"Content-Type": "application/json; charset=utf-8", AUTH_HEADER: "Bearer " + key})
    try:
        with urllib.request.urlopen(req, timeout=20) as resp: return resp.status
    except urllib.error.HTTPError as e: return e.code
    except Exception as e: log(f"post error {type(e).__name__}"); return 0
def build_item(r, st, now, ignore_seen=False):
    """Per-item payload, or None if skipped. Stages media (read-only copy)."""
    if r["mtype"] == 0: return item_for(r, {})
    key = str(r["pk"])
    if not ignore_seen:
        if key not in st["pending"] and (r["pk"] <= st["seen_media_upto_pk"] or r["pk"] in st["seen_media"]):
            log(f"skip media pk={key} (historical, marked seen)"); return None
        rec = rec_of(st, r["pk"])
        if rec and rec.get("status") in ("posted", "uploaded", "gave_up"):
            log(f"skip media pk={key} already {rec['status']}"); return None
        if r["mtype"] == 1 and r["date"] <= CUTOFF:
            log(f"skip image pk={key} (at/before monthly marker)"); return None
    extra, ok = prepare_media(r, st)
    if not ok:
        p = st["pending"].setdefault(key, dict(first_seen=now, kind=r["kind"], time=ptdt(r["date"]).isoformat(timespec="seconds")))
        extra["note"] = f"not downloaded on Mini; retrying every poll for up to {PENDING_HOURS}h"
        extra["pending_since"] = datetime.datetime.fromtimestamp(p["first_seen"], PTZ).isoformat(timespec="seconds")
        st["media"][key] = dict(kind=r["kind"], file_name="", time=p["time"], status="pending")
        return item_for(r, extra)
    it = item_for(r, extra)
    return enrich_item_media(it)
def collect(rows, st, now, ignore_seen=False):
    pairs = [(r, build_item(r, st, now, ignore_seen)) for r in rows]
    pairs = [(r, it) for r, it in pairs if it is not None]
    pairs.sort(key=lambda x: (x[0]["date"], x[0]["pk"]))
    return pairs
def retry_pending(st, now, skip_pks):
    """Re-check pending media. Returns [(r, item, outcome)] with outcome 'done' or 'gave_up'."""
    keys = [k for k in st["pending"] if int(k) not in skip_pks]
    if not keys: return []
    _, rows = query(pks=keys); found = {str(r["pk"]): r for r in rows}; out = []
    for k in keys:
        p = st["pending"][k]; r = found.get(k)
        if r is None:
            log(f"pending pk={k} no longer in DB (deleted/revoked); dropped"); st["pending"].pop(k, None)
            st["media"].setdefault(k, {})["status"] = "gone"; continue
        since = datetime.datetime.fromtimestamp(p["first_seen"], PTZ).isoformat(timespec="seconds")
        if src_of(r):
            extra, _ = prepare_media(r, st); extra.update(note=f"downloaded late (first alerted {since})", retry=True)
            it = enrich_item_media(item_for(r, extra))
            out.append((r, it, "done"))
        elif now - p["first_seen"] > PENDING_HOURS * 3600:
            extra, _ = prepare_media(r, st)
            extra.update(note=f"still not downloaded on Mini after {PENDING_HOURS}h (first alerted {since}); gave up. Open it in WhatsApp on the Mini or ask her to resend.",
                         pending=False, gave_up=True, pending_since=since, retry=True)
            out.append((r, item_for(r, extra), "gave_up"))
    return out
def arg(a, flag):
    return a[a.index(flag) + 1] if flag in a else None
def mark_posted(st, r, it):
    if r["mtype"] != 0 and it.get("staged_path") is not None:
        rec = st["media"].setdefault(str(r["pk"]), {})
        if it.get("file_name"): rec["status"] = "uploaded" if it.get("drive_link") else "posted"
def main():
    global OUTBOX
    os.makedirs(DIR, exist_ok=True); a = sys.argv[1:]; now = time.time()
    if "--dry-run" in a:
        _, rows = query(0); c = {}
        for r in rows: c[r["kind"]] = c.get(r["kind"], 0) + 1
        print(" ".join(f"{k}={v}" for k, v in sorted(c.items())))
        for r in [r for r in rows if r["mtype"] != 0][-5:]:
            print(f"{r['kind']} pk={r['pk']} time={ptdt(r['date']).isoformat()} local={'yes' if src_of(r) else 'no'}")
        return
    if "--dry-run-batch" in a:   # no POST, no state write, stages to temp dir then deletes it
        import copy; st = copy.deepcopy(load_state()); OUTBOX = tempfile.mkdtemp(prefix="wadry-")
        try:
            ig = "--ignore-seen" in a
            if "--pks" in a: _, rows = query(pks=arg(a, "--pks").split(","))
            else: _, rows = query(int(arg(a, "--after")) if "--after" in a else st.get("last_pk", 0))
            pairs = collect(rows, st, now, ig)
            retry = [] if ig else retry_pending(st, now, {r["pk"] for r in rows})
            items = [it for _, it in pairs] + [it for _, it, _ in retry]
            for it in items:
                if it.get("staged_path"): it["staged_path"] = it["staged_path"].replace(OUTBOX, "<outbox>")
            print("nothing to send (no POST)" if not items else json.dumps({"messages": items}, ensure_ascii=False, indent=1))
        finally: shutil.rmtree(OUTBOX, ignore_errors=True)
        return
    if "--mark-seen" in a:       # mark every historical media item from her as seen (no POST)
        st = load_state(); _, rows = query(0); med = [r for r in rows if r["mtype"] != 0]
        st["seen_media"] = sorted(set(st["seen_media"]) | {r["pk"] for r in med})
        st["seen_media_upto_pk"] = max([st["seen_media_upto_pk"]] + [r["pk"] for r in med])
        c = {}
        for r in med: c[r["kind"]] = c.get(r["kind"], 0) + 1
        save_state(st); log(f"mark-seen {len(med)} media {c} upto_pk={st['seen_media_upto_pk']}")
        print(json.dumps(dict(count=len(med), by_kind=c, upto_pk=st["seen_media_upto_pk"]), ensure_ascii=False)); return
    if "--stage-image" in a or "--stage-media" in a:   # stage only, no POST (manual upload tests)
        st = load_state(); _, rows = query(pks=[arg(a, "--stage-media") or arg(a, "--stage-image")])
        rows = [r for r in rows if r["mtype"] != 0]
        if not rows: print("no such matching media"); return
        n = int(arg(a, "--n")) if "--n" in a else None
        f, _ = prepare_media(rows[0], st, n); save_state(st)
        print(json.dumps({k: f.get(k) for k in ("type", "file_name", "staged_path", "size_bytes", "duration_s", "note")}, ensure_ascii=False)); return
    if "--cleanup" in a:       # delete one confirmed-uploaded outbox file
        name = arg(a, "--cleanup"); p = os.path.join(OUTBOX, os.path.basename(name))
        if os.path.isfile(p): os.remove(p); log(f"outbox cleaned {os.path.basename(p)}")
        return
    url, key = kc("url"), kc("key")
    if not url or not key: log("keys missing"); return
    st = load_state()
    if "last_pk" not in st:
        maxpk, _ = query(1 << 62); st["last_pk"] = maxpk; save_state(st); log(f"init state last_pk={maxpk}"); return
    last = st["last_pk"]; maxpk, rows = query(last); newlast = last
    pairs = collect(rows, st, now)
    retry = retry_pending(st, now, {r["pk"] for r in rows})
    items = [it for _, it in pairs] + [it for _, it, _ in retry]
    if not items: newlast = max(last, maxpk)
    else:
        code = post_body(url, key, {"messages": items})
        log(f"posted bundle items={len(items)} pks={[r['pk'] for r, _ in pairs]} retry={[(r['pk'], o) for r, _, o in retry]} status={code}")
        # SHADOW local-AI beta: after POST only; never alters payload; must not block poll
        try:
            _lai = os.path.expanduser("~/Projects/local-ai")
            if _lai not in sys.path:
                sys.path.insert(0, _lai)
            from wa_shadow import schedule_after_post
            schedule_after_post(items)
        except Exception as e:
            log(f"localai shadow skip {type(e).__name__}")
        if 200 <= code < 300:
            for r, it in pairs: mark_posted(st, r, it)
            for r, it, o in retry:
                st["pending"].pop(str(r["pk"]), None)
                if o == "done": mark_posted(st, r, it)
                else: st["media"].setdefault(str(r["pk"]), {})["status"] = "gave_up"
            newlast = max(last, maxpk)
        else: log(f"bundle post failed status={code}; last_pk stays {last}; will retry")
    st["last_pk"] = newlast; save_state(st)
    left = len(os.listdir(OUTBOX)) if os.path.isdir(OUTBOX) else 0
    log(f"poll ok new={len(rows)} last_pk={newlast} pending={len(st['pending'])} outbox={left}")
if __name__ == "__main__":
    try: main()
    except Exception as e: log(f"error {type(e).__name__}: {e}"); sys.exit(1)
