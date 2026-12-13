#!/usr/bin/env python3
# Read-only Messages pull from temp copy. Usage: messages_pull.py "YYYY-MM-DD HH:MM" OUTFILE  (PT local)
import sys,os,shutil,tempfile,sqlite3,re,glob
from datetime import datetime
since=datetime.strptime(sys.argv[1],"%Y-%m-%d %H:%M").timestamp(); out=sys.argv[2]
# masking keywords widened 2026-10-20; old version in messages_pull.py.bak-20261020
CODE_RE=re.compile(r"code|\bOTP\b|one[ -]time password|passcode|verification|\bPIN\b|驗證碼|验证码|密碼",re.I)
def decode(b):
    if not b: return None
    i=b.find(b"NSString")
    if i<0: return None
    j=b.find(b"\x2b",i)
    if j<0: return None
    j+=1; n=b[j]; j+=1
    if n==0x81: n=int.from_bytes(b[j:j+2],"little"); j+=2
    elif n==0x82: n=int.from_bytes(b[j:j+4],"little"); j+=4
    return b[j:j+n].decode("utf-8","replace")
T=tempfile.mkdtemp(prefix="msgs.")
try:
    for f in glob.glob(os.path.expanduser("~/Library/Messages/chat.db*")): shutil.copy2(f,T)
    db=sqlite3.connect(f"file:{T}/chat.db?mode=ro",uri=True)
    rows=db.execute("""SELECT m.date/1000000000+978307200, m.is_from_me, h.id, m.text, m.attributedBody, COALESCE(m.is_spam,0), m.cache_has_attachments
      FROM message m LEFT JOIN handle h ON h.ROWID=m.handle_id
      WHERE m.date/1000000000+978307200 >= ? ORDER BY m.date""",(int(since),)).fetchall()
    und=0; L=[]
    for ts,me,hid,txt,ab,spam,att in rows:
        t=txt if txt else decode(ab)
        t=(t or "").replace("\ufffc","").replace("\n"," ").strip()
        if not t:
            if att: t="[attachment]"
            else: t="[undecoded]"; und+=1
        if CODE_RE.search(t) and re.search(r"\d{4,}",t): t="[sign-in code skipped]"
        elif spam: t="[SPAM] "+t[:120]
        else: t=t[:120]
        L.append(f"{datetime.fromtimestamp(ts):%Y-%m-%d %H:%M:%S} PT | {'me' if me else (hid or '?')} | {t}")
    open(out,"w").write("\n".join(L)+("\n" if L else ""))
    print(len(L),"undecoded",und)
finally: shutil.rmtree(T,ignore_errors=True)
