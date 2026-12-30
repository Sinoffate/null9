import sys; sys.path.insert(0, "/tmp/t/trial")
from api import *
S = json.load(open("/tmp/t/state.json")); t = S["bob"]
P = [("GET","/about",None),("GET","/me",None),("GET","/servers",None),("GET",f"/servers/{S['server']}",None),("GET",f"/channels/{S['text']}/messages",None),("GET",f"/files/{S['file']}",None),("GET",f"/servers/{S['server']}/members",None),("GET","/me/sessions",None),("GET","/me/notifications",None),("POST",f"/servers/{S['server']}/search",{"query":"file"}),
 ("POST","/sign-in",{"username":"bob","password":PW,"device_name":"x"}),("POST","/sign-in",{"username":"bob","password":"wrong wrong wrong","device_name":"x"}),("POST",f"/channels/{S['text']}/messages",{"body":"x","nonce":str(uuid.uuid4())}),("PUT",f"/channels/{S['text']}/read",{"seq":1}),("POST",f"/channels/{S['voice']}/call",{}),("POST","/sign-out",None)]
for m,p,b in P:
    s,a = call(2,m,p,b,None if p=="/sign-in" else t)
    print(s, m, p.replace(S["server"],"{server}").replace(S["text"],"{text}").replace(S["voice"],"{voice}").replace(S["file"],"{file}"), "" if s and s<400 else str(a)[:110])
