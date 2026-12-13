#!/usr/bin/env python3
"""Read-only Yahoo mail fetch for huiaid@yahoo.com (IMAP, EXAMINE + BODY.PEEK: never changes flags).
Usage: yahoo_new_mail.py [--account huiaid@yahoo.com|chunghui2000@yahoo.com] --since "2026-10-10 08:00" [--folder INBOX] [--folder Reservation] [--max 50] [--list-folders]
Times are PT. Outputs JSON lines: date, folder, from, to, subject, message_id, list_unsubscribe, body (text, trimmed)."""
import argparse, imaplib, email, json, subprocess, sys, datetime, re
from email.header import decode_header, make_header
from email.utils import parsedate_to_datetime
from zoneinfo import ZoneInfo
PT = ZoneInfo("America/Los_Angeles")
def pw(acct):
    return subprocess.check_output(["security","find-generic-password","-a",acct,"-s","yahoo-imap-"+acct.split("@")[0],"-w"]).decode().strip()
def dh(v):
    try: return str(make_header(decode_header(v or "")))
    except Exception: return v or ""
def clean(f):
    """Accept a plain name or a raw LIST line like '(\\HasNoChildren) "/" "Inbox"'."""
    f = f.strip(); mm = re.match(r'^\(.*?\)\s+(?:"[^"]*"|NIL)\s+(.*)$', f)
    if mm: f = mm.group(1)
    return f.strip('"')
def folders(m):
    return [clean(l.decode()) for l in m.list()[1]]
def body_text(msg, limit):
    txt, html = None, None
    for part in msg.walk():
        if part.get_content_maintype()=="multipart" or part.get("Content-Disposition","").startswith("attachment"): continue
        ct = part.get_content_type()
        try: s = part.get_payload(decode=True).decode(part.get_content_charset() or "utf-8", "replace")
        except Exception: continue
        if ct=="text/plain" and txt is None: txt = s
        elif ct=="text/html" and html is None: html = s
    if txt is None and html:
        txt = re.sub(r"(?is)<(script|style).*?</\1>", " ", html); txt = re.sub(r"<[^>]+>", " ", txt)
        import html as H; txt = H.unescape(txt)
    txt = re.sub(r"[ \t\r\f\v]+", " ", txt or ""); txt = re.sub(r"\n\s*\n+", "\n", txt).strip()
    return txt[:limit]
def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--account", default="huiaid@yahoo.com"); ap.add_argument("--since"); ap.add_argument("--folder", action="append")
    ap.add_argument("--max", type=int, default=50); ap.add_argument("--body-chars", type=int, default=4000)
    ap.add_argument("--list-folders", action="store_true"); ap.add_argument("--all-folders", action="store_true", help="loop every folder")
    ap.add_argument("--with-trash", action="store_true", help="also scan Trash + Bulk (mail deleted/moved on phone)")
    ap.add_argument("--search", action="append", help='server-side IMAP criteria, e.g. --search FROM paggie / --search TEXT 75528231 (repeat = AND)')
    a = ap.parse_args()
    m = imaplib.IMAP4_SSL("imap.mail.yahoo.com", 993, timeout=30); m.login(a.account, pw(a.account))
    try:
        if a.list_folders:
            for f in folders(m): print(f)   # clean names only (safe for `while read f`)
            return
        since = datetime.datetime.strptime(a.since, "%Y-%m-%d %H:%M").replace(tzinfo=PT) if a.since else datetime.datetime.now(PT)-datetime.timedelta(days=1)
        out = []
        flist = folders(m) if a.all_folders else [clean(f) for f in (a.folder or ["INBOX"])]
        if a.with_trash: flist += [x for x in ("Trash","Bulk") if x not in flist]
        for f in flist:
            typ,_ = m.select('"%s"' % f, readonly=True)   # EXAMINE: read-only
            if typ!="OK": print("ERROR cannot open folder %r" % f, file=sys.stderr); continue
            day = (since - datetime.timedelta(days=1)).strftime("%d-%b-%Y")
            crit = ["SINCE", day]
            for c in (a.search or []): crit += c.split(None, 1) if " " in c else [c]
            crit = [('"%s"' % x if (" " in x and not x.startswith('"')) else x) for x in crit]
            ids = m.uid("SEARCH", None, *crit)[1][0].split()
            for i in ids:
                r = m.uid("FETCH", i, "(INTERNALDATE BODY.PEEK[])")[1]   # PEEK: does not set \Seen
                d = r[0][1]; msg = email.message_from_bytes(d)
                # received time = server INTERNALDATE (reliable); header Date only as fallback.
                # (Header '-0000' parses as naive -> was misread as PT, giving future times.)
                dt = None
                try: dt = datetime.datetime(*imaplib.Internaldate2tuple(r[0][0])[:6]).astimezone(PT)
                except Exception: pass
                if dt is None:
                    try:
                        dt = parsedate_to_datetime(msg["Date"])
                        if dt.tzinfo is None: dt = dt.replace(tzinfo=datetime.timezone.utc)
                        dt = dt.astimezone(PT)
                    except Exception: print("WARN no date uid %s in %s" % (i.decode(), f), file=sys.stderr); dt = datetime.datetime.now(PT)
                if dt < since: continue
                out.append({"account": a.account, "date": dt.strftime("%Y-%m-%d %H:%M %Z"), "folder": f, "from": dh(msg["From"]), "to": dh(msg["To"]),
                            "subject": dh(msg["Subject"]), "message_id": dh(msg.get("Message-ID") or ""),
                            "list_unsubscribe": dh(msg.get("List-Unsubscribe") or ""),
                            "body": body_text(msg, a.body_chars)})
        out.sort(key=lambda x: x["date"])
        if len(out) > a.max: print("WARN --max %d hit: %d matches, showing newest %d" % (a.max, len(out), a.max), file=sys.stderr)
        for r in out[-a.max:]: print(json.dumps(r, ensure_ascii=False))
    finally:
        try: m.logout()
        except Exception: pass
if __name__=="__main__": main()
