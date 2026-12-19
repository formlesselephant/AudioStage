import sys,math
from collections import Counter

def rows(path):
    result={}
    for line in open(path):
        v=line.split()
        if v[0]=='D':continue
        n={'C':4,'S':6,'R':4,'P':4}[v[0]];k=tuple(v[:n]);assert k not in result
        result[k]=v[n:]
    return result
old,new=map(rows,sys.argv[1:]);assert old.keys()==new.keys()
for tag in ['C','S','R','P']:
    keys=[k for k in old if k[0]==tag]; changed=[k for k in keys if old[k]!=new[k]]
    print(tag,len(keys),'changed',len(changed),changed[:4])
    if tag=='R': print('layouts',Counter(old[k][0] for k in keys))
for kind in sorted({k[3] for k in old if k[0]=='C'}):
    keys=[k for k in old if k[0]=='C' and k[3]==kind]
    print(kind,len(keys),end=' ')
    for data in [old,new]:
        good=sum(abs(float(data[k][0])-1)<0.01 and abs(float(data[k][1])-1)<0.01 and data[k][2]=='1' for k in keys)
        raw=sum(float(data[k][3])==0 for k in keys)
        print('single/raw',good,raw,end=' ')
    print()
for data in [old,new]:
    errors=[]; mismatch=0; diff=[]; mono=[]; full=[]; maskErrors=0
    for k,v in data.items():
        if k[0]!='S': continue
        _,hz,mask,signal,mode,wide=k; m=int(mask)
        side=mode=='3' and (m&3)==3
        rear=mode!='1' and (m&12)==12
        maskErrors+=int(v[0])!=3+24*side+96*rear
        ref=data[('S',hz,mask,signal,'1','0')]
        if not side and not rear: mismatch+=v[-1]!=ref[-1]
        if m==15:full.append(v==old[k])
        if signal=='1':mono.append(v[-1]==old[k][-1])
        if signal=='0':
            errors.append(abs(10*math.log10(float(v[1])/float(ref[1]))))
            if m==0 and hz=='96000':diff.append(round(20*math.log10(float(v[2])/float(ref[2])),5))
    print('max mono error',max(float(v[4]) for k,v in data.items() if k[0]=='S' and k[3]=='1'))
    print('max speaker power error dB',max(errors),'front only dB',diff,'wrong masks',maskErrors,'PCM not nearfield without pairs',mismatch,'complete identical',sum(full),len(full),'mono identical',sum(mono),len(mono))
