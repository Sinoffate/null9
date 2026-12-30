import sys,numpy as np
x=np.fromfile(sys.argv[1],np.int16).reshape(-1,2).astype(float)[:,0]
u=np.arange(960)/48000; ref=np.sin(np.pi*u/.02)*np.sin(2*np.pi*(500*u+75000*u*u))
import numpy.fft as F
n=1<<int(np.ceil(np.log2(len(x)+960))); c=F.irfft(F.rfft(x,n)*np.conj(F.rfft(ref,n)),n)[:len(x)]
c=abs(c); hits=[]
i=0
while i<len(c)-6000:
    w=c[i:i+12000]
    j=i+int(np.argmax(w))
    if c[j]>.3*c.max(): hits.append((j,c[j]))
    i+=12000
t=[(j/48,(j%12000)/48,round(a/c.max(),2)) for j,a in hits]
for a in t: print("%.0f ms: phase %.2f ms, strength %.2f"%a)
