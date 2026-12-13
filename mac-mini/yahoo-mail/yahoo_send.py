#!/usr/bin/env python3
"""Send ONE email from a Yahoo account via SMTP (smtp.mail.yahoo.com:465 SSL). App password from Keychain.
ONLY run after Angus approved this exact draft in IT's chat. Sends exactly once.
Input: JSON file (--draft path) with keys: from_account, to[], cc[], bcc[], subject, body, html (opt),
attachments[] (paths, opt), in_reply_to (opt), references (opt).
--auth-test ACCOUNT : login then quit, sends nothing.
Output JSON: message_id, sent_at_pt, from, to, cc, bcc_count, subject."""
import argparse, json, smtplib, ssl, subprocess, sys, mimetypes, os, datetime, hashlib
from email.message import EmailMessage
from email.utils import make_msgid, formatdate
from zoneinfo import ZoneInfo
ACCTS = {"huiaid@yahoo.com","chunghui2000@yahoo.com"}
LOG = os.path.expanduser("~/Projects/yahoo-mail/sent_log.jsonl")
def pw(acct):
    return subprocess.check_output(["security","find-generic-password","-a",acct,"-s","yahoo-imap-"+acct.split("@")[0],"-w"]).decode().strip()
def conn(acct):
    s = smtplib.SMTP_SSL("smtp.mail.yahoo.com", 465, context=ssl.create_default_context(), timeout=30)
    s.login(acct, pw(acct)); return s
def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--draft"); ap.add_argument("--auth-test"); a = ap.parse_args()
    if a.auth_test:
        if a.auth_test not in ACCTS: sys.exit("unknown account")
        s = conn(a.auth_test); s.quit(); print(json.dumps({"auth_ok": a.auth_test})); return
    d = json.load(open(a.draft)); acct = d["from_account"]
    if acct not in ACCTS: sys.exit("unknown from_account")
    key = hashlib.sha256(json.dumps(d, sort_keys=True).encode()).hexdigest()
    if os.path.exists(LOG) and any(json.loads(l).get("draft_sha256")==key for l in open(LOG)):
        sys.exit("REFUSED: this exact draft was already sent once")
    m = EmailMessage(); m["From"] = acct; m["To"] = ", ".join(d.get("to",[]))
    if d.get("cc"): m["Cc"] = ", ".join(d["cc"])
    m["Subject"] = d.get("subject",""); m["Date"] = formatdate(localtime=True)
    m["Message-ID"] = make_msgid(domain="yahoo.com")
    if d.get("in_reply_to"): m["In-Reply-To"] = d["in_reply_to"]
    if d.get("references"): m["References"] = d["references"]
    m.set_content(d.get("body",""))
    if d.get("html"): m.add_alternative(d["html"], subtype="html")
    for p in d.get("attachments",[]) or []:
        ct,_ = mimetypes.guess_type(p); mt,st = (ct or "application/octet-stream").split("/",1)
        m.add_attachment(open(p,"rb").read(), maintype=mt, subtype=st, filename=os.path.basename(p))
    rcpts = list(d.get("to",[]))+list(d.get("cc",[]) or [])+list(d.get("bcc",[]) or [])
    if not rcpts: sys.exit("no recipients")
    s = conn(acct)
    try: s.send_message(m, from_addr=acct, to_addrs=rcpts)
    finally: s.quit()
    out = {"message_id": m["Message-ID"], "sent_at_pt": datetime.datetime.now(ZoneInfo("America/Los_Angeles")).strftime("%Y-%m-%d %H:%M:%S %Z"),
           "from": acct, "to": d.get("to"), "cc": d.get("cc"), "bcc_count": len(d.get("bcc") or []), "subject": d.get("subject"), "draft_sha256": key}
    open(LOG,"a").write(json.dumps(out)+"\n"); print(json.dumps(out))
if __name__=="__main__": main()
