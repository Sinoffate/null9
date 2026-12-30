import sys; sys.path.insert(0,"/tmp/t/trial")
from api import *
S=json.load(open("/tmp/t/state.json"))
for n in (1,2):
    s,b=call(n,"POST",f"/channels/{S['text']}/messages",{"body":f"on {n}","nonce":str(uuid.uuid4())},S["cat"]); print(f"machine {n}: write {s}, seq {b.get('seq') if s==201 else b}")
s,_=call(1,"PUT",f"/servers/{S['server']}/bans/{S['w19_id']}",{"reason":"x"},S["ann"]); print("ban on 1:",s,"| w19 on 1:",call(1,"GET",f"/channels/{S['text']}/messages",token=S["w19"])[0],"on 2:",call(2,"GET",f"/channels/{S['text']}/messages",token=S["w19"])[0])
