import sys; sys.path.insert(0,'tests/noise')
import numpy as np
from scipy.signal import resample_poly,welch
from noisebench import sounds as S
R=48000; B=[50,80,120,180,300,600,1200,2500,5000,7000,7800,12000,16000]
def raw(sp):
    n=f'{sp}/rainbow_01_regular.wav'; x=S._samples(S.pinned(n.replace('/','-'),S.VOICE_SUMS[n],lambda:S._from_archive(f'{S.VOICES}{sp}.zip',n)))
    return S.at_level(x,-24)
def pink(s):
    n=R*s; f=np.fft.rfftfreq(n,1/R); X=np.fft.rfft(np.random.default_rng(1).normal(size=n)); X[1:]/=np.sqrt(f[1:]); X[f<30]=0; x=np.fft.irfft(X,n); return x/np.std(x)*.06
C={'voice100Hz':raw('p004'),'voice184Hz':raw('p002'),'pink':pink(20)}
def bands(x,r):
    f,p=welch(x,r,nperseg=r//5); return np.array([10*np.log10(p[(f>=a)&(f<b)].sum()+1e-15) for a,b in zip(B,B[1:])])
if sys.argv[1]=='make':
    for k,x in C.items(): (np.clip(x,-1,1)*32767).astype('<i2').tofile(k+'.in')
else:
    print(' '*12+' '.join('%6d'%b for b in B[:-1]))
    for k,x in C.items():
        y=np.fromfile(k+'.out','<i2')/32768; y=resample_poly(y,3,1); s=len(x)//4 # let it settle
        d=bands(y[s:],R)-bands(x[s:],R); print('%-12s'%k+' '.join('%+6.1f'%v for v in d-d[5]),'mid %+.1f'%d[5])
