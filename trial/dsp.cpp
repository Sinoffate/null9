#include <windows.h>
#include <objbase.h>
#include <dmo.h>
#include <mediaobj.h>
#include <uuids.h>
#include <propsys.h>
#include <wmcodecdsp.h>
#include <mfapi.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <vector>
#define CHECK(x) do { HRESULT h=(x); if (FAILED(h)) { printf("%s failed %08lx\n", #x, h); return 1; } } while(0)
struct Buf : IMediaBuffer { std::vector<BYTE> d; DWORD n=0; std::atomic<ULONG> r{1}; Buf(size_t s):d(s){}
 HRESULT __stdcall QueryInterface(REFIID i,void**o) override { if(i==IID_IUnknown||i==IID_IMediaBuffer){*o=this;AddRef();return S_OK;} *o=0; return E_NOINTERFACE; }
 ULONG __stdcall AddRef() override {return ++r;} ULONG __stdcall Release() override {ULONG x=--r; if(!x) delete this; return x;}
 HRESULT __stdcall SetLength(DWORD l) override {n=l;return S_OK;} HRESULT __stdcall GetMaxLength(DWORD*l) override {*l=(DWORD)d.size();return S_OK;}
 HRESULT __stdcall GetBufferAndLength(BYTE**b,DWORD*l) override { if(b)*b=d.data(); if(l)*l=n; return S_OK; } };
static HRESULT type(IMediaObject* o,bool in,int s,int rate){ DMO_MEDIA_TYPE m={}; HRESULT h=MoInitMediaType(&m,sizeof(WAVEFORMATEX)); if(FAILED(h))return h; m.majortype=MEDIATYPE_Audio;m.subtype=MEDIASUBTYPE_PCM;m.formattype=FORMAT_WaveFormatEx;m.bFixedSizeSamples=TRUE;
 auto*w=(WAVEFORMATEX*)m.pbFormat; w->wFormatTag=1;w->nChannels=1;w->nSamplesPerSec=rate;w->nAvgBytesPerSec=rate*2;w->nBlockAlign=2;w->wBitsPerSample=16;w->cbSize=0; h= in? o->SetInputType(s,&m,0):o->SetOutputType(s,&m,0); MoFreeMediaType(&m); return h; }
static HRESULT setb(IPropertyStore*p,REFPROPERTYKEY k,bool v){PROPVARIANT x;PropVariantInit(&x);x.vt=VT_BOOL;x.boolVal=v?VARIANT_TRUE:VARIANT_FALSE;return p->SetValue(k,x);}
static HRESULT seti(IPropertyStore*p,REFPROPERTYKEY k,int v){PROPVARIANT x;PropVariantInit(&x);x.vt=VT_I4;x.lVal=v;return p->SetValue(k,x);}
int main(int,char**a){ // in.raw out.raw  (48 kHz mono in, 16 kHz out)
 CHECK(CoInitializeEx(0,COINIT_MULTITHREADED)); IMediaObject*o=0; CHECK(CoCreateInstance(__uuidof(CWMAudioAEC),0,CLSCTX_INPROC_SERVER,IID_IMediaObject,(void**)&o));
 IPropertyStore*p=0; CHECK(o->QueryInterface(__uuidof(IPropertyStore),(void**)&p));
 CHECK(seti(p,MFPKEY_WMAAECMA_SYSTEM_MODE,0)); CHECK(setb(p,MFPKEY_WMAAECMA_DMO_SOURCE_MODE,false)); CHECK(setb(p,MFPKEY_WMAAECMA_FEATURE_MODE,true)); CHECK(setb(p,MFPKEY_WMAAECMA_MIC_GAIN_BOUNDER,false)); CHECK(seti(p,MFPKEY_WMAAECMA_FEATR_NS,0));
 CHECK(type(o,true,0,48000)); CHECK(type(o,true,1,48000)); CHECK(type(o,false,0,16000)); CHECK(o->AllocateStreamingResources());
 FILE*f=fopen(a[1],"rb"),*g=fopen(a[2],"wb"); LONGLONG t=0; size_t total=0; const int B=960;
 for(;;){ Buf*m=new Buf(B),*s=new Buf(B); size_t n=fread(m->d.data(),1,B,f); if(n<B)break; m->n=s->n=B;
  // A hair of noise, since the far end is never digital silence.
  for(int i=0;i<B/2;i++) ((short*)s->d.data())[i]=(short)(rand()%3-1);
  HRESULT h=o->ProcessInput(0,m,DMO_INPUT_DATA_BUFFERF_TIME|DMO_INPUT_DATA_BUFFERF_TIMELENGTH,t,100000); if(FAILED(h)){printf("mic in %08lx\n",h);return 1;}
  h=o->ProcessInput(1,s,DMO_INPUT_DATA_BUFFERF_TIME|DMO_INPUT_DATA_BUFFERF_TIMELENGTH,t,100000); if(FAILED(h)){printf("spk in %08lx\n",h);return 1;}
  m->Release(); s->Release(); t+=100000;
  DMO_OUTPUT_DATA_BUFFER q={}; do { Buf*r=new Buf(6400); q.pBuffer=r; q.dwStatus=0; DWORD st; h=o->ProcessOutput(0,1,&q,&st); if(FAILED(h)){printf("out %08lx\n",h);return 1;} fwrite(r->d.data(),1,r->n,g); total+=r->n; r->Release(); } while(q.dwStatus&DMO_OUTPUT_DATA_BUFFERF_INCOMPLETE); }
 fclose(g); printf("%zu bytes out\n",total); return 0; }
