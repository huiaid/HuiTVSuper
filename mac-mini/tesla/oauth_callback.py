import http.server, urllib.parse, urllib.request, json, subprocess, os, sys, threading, time
D="/Users/process/.config/tesla"; CID=open(D+"/client_id").read().strip(); STATE=sys.argv[1]
RED="http://localhost:8080/callback"
def secret(): return subprocess.run(["security","find-generic-password","-s","tesla-fleet","-a","client_secret","-w"],capture_output=True,text=True).stdout.strip()
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_GET(self):
        q=urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        if not self.path.startswith("/callback"): self.send_response(404); self.end_headers(); return
        if q.get("state",[""])[0]!=STATE or "code" not in q:
            msg="Error: "+str(q.get("error",["bad state"])); ok=False
        else:
            data=urllib.parse.urlencode({"grant_type":"authorization_code","client_id":CID,"client_secret":secret(),"code":q["code"][0],"redirect_uri":RED,"audience":"https://fleet-api.prd.na.vn.cloud.tesla.com"}).encode()
            try:
                r=json.load(urllib.request.urlopen(urllib.request.Request("https://fleet-auth.prd.vn.cloud.tesla.com/oauth2/v3/token",data=data,headers={"Content-Type":"application/x-www-form-urlencoded"})))
                r["obtained_at"]=int(time.time()); p=D+"/tokens.json"
                fd=os.open(p,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600); os.write(fd,json.dumps(r).encode()); os.close(fd); os.chmod(p,0o600)
                msg="Tesla sign-in done. You can close this tab."; ok=True
            except Exception as e: msg="Token exchange failed: "+str(e)[:200]; ok=False
        self.send_response(200); self.send_header("Content-Type","text/html"); self.end_headers(); self.wfile.write(("<h2>"+msg+"</h2>").encode())
        open(D+"/oauth_result.txt","w").write(("OK" if ok else msg)+"\n")
        threading.Thread(target=self.server.shutdown).start()
s=http.server.HTTPServer(("127.0.0.1",8080),H); threading.Timer(1200,s.shutdown).start(); s.serve_forever()
