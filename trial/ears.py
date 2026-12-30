# Level of each voice's tone in each ear, when it plays alone.
import sys, numpy as np
x=np.fromfile(sys.argv[1],np.int16).reshape(-1,2).astype(float)
for name,f in (("500 (left)",500),("1100 (middle)",1100),("2300 (right)",2300)):
    out=[]
    for ear in (0,1):
        n=np.arange(4800)
        ref=np.exp(-2j*np.pi*f*n/48000)*np.hanning(4800)
        out.append(max(abs(np.dot(x[i:i+4800,ear],ref))*4/4800 for i in range(0,len(x)-4800,2400)))
    print(name, "left %.0f right %.0f"%tuple(out))
