"""Run with the approved Python -B from the task tree after copying reference-live into .build/ref."""
from pathlib import Path
import ctypes as c
import numpy as np
from scipy.signal import resample_poly
from math import gcd
import sys
root=Path('.build/ref'); render=Path('.build/render');render.mkdir(exist_ok=True)
def load(name,channels):return np.fromfile(root/(name+'.f32'),'<f4').reshape(-1,channels)
lib=c.CDLL('.build/move.dylib');ptr=c.c_void_p
lib.ASMovableCreate.restype=ptr
head=np.fromfile('Resources/MovableDSP/Ideal.f32','<f4')
def address(a):return ptr(a.ctypes.data)
if sys.argv[1:]==['--prepare-cpu']:
    resample_poly(load('mix-in',11).astype(float),2,1,axis=0,window=('kaiser',10)).astype('<f4').tofile(root/'mix-96000-in.f32')
    raise SystemExit(0)

def run(x,rate):
    p=ptr(lib.ASMovableCreate(rate,address(head),c.c_size_t(head.nbytes),c.c_double(.8472610190781418)));assert p
    lib.ASMovableStart(p);n=len(x);lag=lib.ASMovableLatency(p)
    y=np.zeros((n+lag,2),'f');d=np.zeros_like(y)
    lib.ASMovableProcess(p,address(x),address(y),address(d),c.c_size_t(n))
    lib.ASMovableProcess(p,None,address(y[n:]),address(d[n:]),c.c_size_t(lag));lib.ASMovableDestroy(p)
    return d[lag:].astype(float),y[lag:].astype(float)
def bands(a):
    rate=48000;N=1024;w=np.sin(np.pi*np.arange(N)/N)
    z=np.lib.stride_tricks.sliding_window_view(np.pad(a,((N,N),(0,0))),N,axis=0)[::N//4]
    power=(abs(np.fft.rfft(z*w))**2).sum((0,1))/(N*N*len(z));freq=np.fft.rfftfreq(N,1/rate)
    return np.array([power[(freq>=f/2**(1/6))&(freq<f*2**(1/6))].sum() for f in 600*2**(np.arange(14)/3)])
def db(a,b):return 10*np.log10(max(1e-300,np.sum(a*a)/np.sum(b*b)))
def convert(a,src,dst):
    g=gcd(src,dst)
    return resample_poly(a.astype(float),dst//g,src//g,axis=0,window=('kaiser',10))

cases=['mix','steps','song-G11','song-B01']
for rate in map(int,sys.argv[1:] or [44100,96000,192000]):
  for name in (cases+['single'] if rate==48000 else cases):
    key=name if rate==48000 else f'{name}-{rate}'
    x=load(name+'-in',11);z=load(name+'-direct',2).astype(float);ref=load(name+'-out',2).astype(float)
    if rate!=48000:
        x=np.ascontiguousarray(convert(x,48000,rate),dtype='f')
    d,delta=run(x,rate);out=d+delta
    out.astype('<f4').tofile(render/(key+'-out.f32'))
    if rate!=48000:
        out=convert(out,rate,48000)[:len(ref)];d=convert(d,rate,48000)[:len(z)]
    diff=10*np.log10(bands(out)/bands(ref))
    direct=10*np.log10(bands(d)/bands(z))
    err=db(delta if name=='single' else out-ref,ref) if rate==48000 else None
    print(key,'direct max',abs(direct).max(),'residual',err,'max',abs(diff).max(),'bands',np.round(diff,7),flush=True)
    if not np.isfinite(diff).all() or not np.isfinite(direct).all():raise SystemExit('non-finite')
    if rate==48000:
        if err>(-100 if name=='single' else -50 if name.startswith('song') else -60) or max(abs(diff))>.05:raise SystemExit(key)
    elif not name.startswith('song') and (max(abs(diff))>.3 or max(abs(direct))>.01):raise SystemExit(key)
