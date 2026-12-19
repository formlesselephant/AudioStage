from pathlib import Path
import hashlib, math, statistics, sys

work=Path(sys.argv[1]);source=Path(sys.argv[2]).read_text().splitlines()
ref=Path(sys.argv[3]) if len(sys.argv)>3 else None
assert len(source)==24 and (work/'eq.tones').read_bytes()==(work/'checked.tones').read_bytes()
summary=hashlib.sha256(); before={}; measurements={}; direct=0; paired=0
for mode in ['full','short']:
    for i in range(1,25):
        data=(work/(mode+str(i))).read_bytes();summary.update(data)
        if mode=='short' and i<=3: assert data==(work/('san'+str(i))).read_bytes()
        orig=source[i-1].split();assert int(orig[0])==i
        for line in data.decode().splitlines():
            kind,j,hz,room,*fields=line.split();hz=int(hz)
            assert int(j)==i and hz in ([96000] if mode=='full' else [96000,192000])
            key=(mode,i,hz,room)
            if kind=='before':
                assert key not in before and math.isfinite(float(fields[0]))
                before[key]=float(fields[0]);continue
            assert key in before
            m=int(fields[0]);h=float(fields[1]);idx=(*key,m,h)
            assert idx not in measurements and m in (0,1)
            assert h in ([3.5] if room=='off' else [3.5,4.5,5,6])
            if kind=='unity':
                assert h!=3.5
                base=measurements[(*key,m,3.5)];peak=base[2]+3.5-h
                assert peak < -1
                stats=[base[0],0,peak,peak,-240]+[0]*8
            else:
                assert kind=='eq';stats=list(map(float,fields[2:]));direct+=1
                assert len(stats)==13 and all(map(math.isfinite,stats))
                expect=12*hz if mode=='short' else int(orig[2])*hz/int(orig[1])
                assert abs(stats[0]-expect)<=3 and stats[3]<=-0.99998
                assert 0<=stats[8]<=stats[7]<=100 and stats[9]<=1e-6
                if h!=3.5:assert abs(measurements[(*key,m,3.5)][2]-stats[2]-(h-3.5))<1e-5
            measurements[idx]=stats
        if ref:
            for l in (ref/(mode+str(i))).read_text().splitlines():
                a=l.split()
                if a[4:6]!=['3.5','0']:continue
                assert float(a[8])==before[(mode,i,int(a[2]),a[3])];paired+=1
assert len(before)==720 and len(measurements)==5328 and (not ref or paired==648)
rooms=sorted({k[3] for k in before if k[3]!='off'});assert len(rooms)==9
print('digest',summary.hexdigest(),'direct',direct,'inferred',len(measurements)-direct,'paired',paired)
for mode,hz in [('full',96000),('short',96000),('short',192000)]:
    for m in (0,1):
        for label,group in [('off',['off']),('all',rooms)]+([(r,[r]) for r in rooms] if mode=='full' else []):
            for h in ([3.5,4.5,5,6] if label=='all' else [3.5]):
                keys=[(mode,i,hz,r,m,h) for i in range(1,25) for r in group]
                rows=[measurements[k] for k in keys];n=sum(r[0] for r in rows)
                def mean(col):return sum(r[0]*r[col] for r in rows)/n
                delta=[r[2]-before[k[:4]] for k,r in zip(keys,rows)]
                print(mode,hz,m,label,h,'pairs',len(rows),'over',sum(r[2]>-1 for r in rows),'events',int(sum(r[1] for r in rows)),
                    'peak/ISP/GR',*[round(max(r[c] for r in rows),6) for c in (2,4,5)],
                    'active/deep/energy',*[round(mean(c),8) for c in (7,8,9)],'time_s',round(mean(7)*n/hz/100,5),
                    'delta',*[round(f(delta),4) for f in (min,statistics.median,max)])
