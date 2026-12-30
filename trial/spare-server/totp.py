import sys; sys.path.insert(0,"/tmp/t/trial")
from api import *
import hmac, hashlib, struct, base64
S=json.load(open("/tmp/t/state.json")); step=sys.argv[1]
def code(key, at): 
    h=hmac.new(base64.b32decode(key+"="*(-len(key)%8)),struct.pack(">Q",int(at)//30),hashlib.sha1).digest(); o=h[-1]&15
    return f"{(struct.unpack('>I',h[o:o+4])[0]&0x7fffffff)%10**6:06}"
if step=="on":
    k=ok(call(2,"POST","/me/two-factor",{"password":PW},S["w5"]))["key"]; ok(call(2,"POST","/me/two-factor/confirm",{"code":code(k,time.time()-30)},S["w5"])); json.dump(k,open("/tmp/t/totp.json","w")); print("two-factor on")
else:
    k=json.load(open("/tmp/t/totp.json"))
    r=call(1,"POST","/sign-in",{"username":"w5","password":PW,"device_name":"x","code":code(k,time.time()+(30 if step=="b" else 0))}); print("sign-in with a code:", r[0], "" if r[0]==200 else r[1])
    r=call(1,"POST","/me/two-factor/security-keys",{"password":PW},S["cat"]); print("security keys are asked for:", r[1]["publicKey"]["rp"]["id"] if r[0]==200 else r)
