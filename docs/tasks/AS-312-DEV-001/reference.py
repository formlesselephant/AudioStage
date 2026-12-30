"""Run with the approved -B interpreter from the task root. No music is exported."""
from pathlib import Path
import hashlib,sys
import numpy as np
root=Path.home()/'Developer/experiments/AudioStage-Research/studies'
sys.path.insert(0,str(root/'UpmixRT-R9'))
from base import FS,r6,r8,cbase,near,stereo,ears,ROOT
from voice9 import process
import subprocess
assert hashlib.sha256(r6['ROOM'].read_bytes()).hexdigest()=='670215380486d2197e740286928245cc50d99bdf742228068b877b3a4e9254b9'

def level(x):return r6['lufs'](ears(x))

def song(i):
    if i==5:
        p=ROOT/'Random Access Memories/10. Daft Punk - Motherboard.m4a'
        x=np.frombuffer(subprocess.check_output(['/opt/homebrew/bin/ffmpeg','-nostdin','-v','error','-ss','258','-i',str(p),'-map','0:a:0','-ar','48000','-t','48','-f','f32le','pipe:1']),'<f4').reshape(-1,2)
    else:x=stereo([1,3,4,5][i-1])
    cut=slice(2*FS,47*FS)
    n=level(near(x[cut]));c=cbase(x)
    return n-level(c[cut]),n-level(process(c,'D')[cut])

def whole(name):
    x=r8.decode(name);n=level(near(x));c=cbase(x);a=n-level(c)
    # No discontinuities at block boundaries: the D filter needs 256 neighbors.
    d=np.empty_like(c)
    for i in range(0,len(c),FS*30):
        b=max(0,i-256);end=min(i+FS*30,len(c))
        d[i:end]=process(c[b:end+256],'D')[i-b:end-b]
    return a,n-level(d)

def synthetic():
    n=8192; rng=np.random.default_rng(312)
    x=rng.normal(0,.08,(n,2)).astype('<f4');x[:1024,1]=x[:1024,0];x[1024:2048,1]=0
    x[2048:3072,1]=-x[2048:3072,0];x[3072:4096,:]=0
    x[4096:4800,:]=0;x[4096]=[.7,-.3];x[-1024:]=0
    # Preserve causal startup and both FIR tails, including filter pre-ringing.
    z=np.pad(x,((1024,1024),(0,0))); c=cbase(z);d=process(c,'D')
    out=np.column_stack([z]+[v[:,r8.ORDER] for v in [c,d]]).astype('<f4')
    out.tofile('Tests/AudioStageTests/UpmixReference.f32')

if __name__=='__main__':
    synthetic();rows=[]
    for i in range(1,6):rows.append(song(i));print('R10',i,rows[-1],flush=True)
    for name in r8.FILES:rows.append(whole(name));print('R8',name,rows[-1],flush=True)
    avg=np.mean(rows,axis=0);print('C D mean:',avg,'linear:',10**(avg/20),'remaining:',avg-rows)
