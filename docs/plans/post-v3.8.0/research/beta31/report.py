import statistics as st, sys, math
from pathlib import Path
from collections import Counter

def rows(name):return [x.split() for x in Path(name).read_text().splitlines()]
def pct(v,p=.95):return sorted(v)[math.ceil(p*len(v))-1]
src=rows('source'); assert len(src)==24
print('source seconds',sum(int(x[2])/int(x[1]) for x in src))
for i in range(3,7):
    v=[float(x[i]) for x in src];print('source',i,min(v),st.median(v),max(v),'positive',sum(x>0 for x in v))

def read(mode):
    data={}
    for i in range(1,25):
        for v in rows(mode+str(i)):
            assert v[0]==mode and i==int(v[1]) and len(v)==19
            key=(i,int(v[2]),v[3],float(v[4]),int(v[5]));assert key not in data
            y=list(map(float,v[6:]));assert all(map(math.isfinite,y)) and y[3]<=-0.99998
            if mode=='short':assert y[0]==12*key[1]
            else: assert abs(y[0]-int(src[i-1][2])*96000/int(src[i-1][1]))<3
            data[key]=y
    assert len(data)==(2160 if mode=='short' else 864)
    return data

def select(data,h=3.5,policy=0,hz=96000):
    a={(i,r):v for (i,f,r,g,k),v in data.items() if (g,k,f)==(h,policy,hz)}
    assert len(a)==216
    return a

def summary(tag,v):
    n=sum(x[0] for x in v);print(tag,'events/min,peak-in-max,GR median max,weighted over/active/deep,median active,p95 active, max active,mean loss,worst loss,longest sec,active rows,deep rows',*[round(z,5) for z in [sum(x[1] for x in v)*60*96000/n,max(x[2] for x in v),st.median(x[5] for x in v),max(x[5] for x in v),*[sum(x[j]*x[0] for x in v)/n for j in [6,7,8]],st.median(x[7] for x in v),pct([x[7] for x in v]),max(x[7] for x in v),st.mean(x[9] for x in v),min(x[9] for x in v),max(x[10] for x in v),sum(x[7]>0 for x in v),sum(x[8]>0 for x in v)]])

def compare(data):
    for h in [3.5,4.5,5,6]:
        a=select(data,h);summary(str(h),list(a.values()))
        if h!=3.5:
            base=select(data);assert all(x[7]<=base[k][7]+1e-5 for k,x in a.items())
        print('tracks',h,'mean active >1/5/10/20/50%',*[sum(st.mean(v[7] for (i,r),v in a.items() if i==j)>q for j in range(1,25)) for q in [1,5,10,20,50]])
    base=select(data)
    for r in sorted({k[1] for k in base}):
        summary(r,[x for (i,room),x in base.items() if room==r])

if Path('interpolated').exists() and len(rows('interpolated'))==24:
    other=rows('interpolated');assert all(a[:4]==b[:4] and a[5:]==b[5:] for a,b in zip(src,other))
    print('16x >0/min/median/max/max deviation',sum(float(v[4])>0 for v in other),min(float(v[4]) for v in other),st.median(float(v[4]) for v in other),max(float(v[4]) for v in other),max(abs(float(x[4])-float(y[4])) for x,y in zip(src,other)))
short=read('short');print('SHORT');compare(short)
for k in [0,1,2]:
    v=list(select(short,policy=k).values());summary('release'+str(k),v)
    print('release err, step',k,*[round(st.mean(x[j] for x in v),9) for j in [11,12]])
for h in [3.5,4.5,5,6]:
    a,b=select(short,h),select(short,h,hz=192000)
    for j in [5,7,9]:
        v=[abs(a[k][j]-b[k][j]) for k in a];print('rate abs (median p95 max)',h,j,st.median(v),pct(v),max(v))
if '--short' not in sys.argv:
    full=read('full');print('FULL');compare(full)
    for h in [3.5,4.5,5,6]:
        b=select(full,h);base=select(full)
        net=[-(h-3.5)+x[9]-base[k][9] for k,x in b.items()]
        print('net level change min/median/max',h,min(net),st.median(net),max(net))
        print('frames',sum(x[0] for x in b.values()),'max GR >3',sum(x[5]>3 for x in b.values()),'SP max',max(x[3] for x in b.values()))
        print('events',h,sum(x[1] for x in b.values()),'mean of max GR',st.mean(x[5] for x in b.values()),'p95 max GR',pct([x[5] for x in b.values()]))
        for room in sorted({r for i,r in b}):
            a=[v for (i,r),v in b.items() if r==room];print('by-room',room,h,*[round(sum(v[0]*v[j] for v in a)/sum(v[0] for v in a),4) for j in (7,8)])
    b=select(full);v=[x[4] for x in b.values()]
    print('ISP max/positive/above -1',max(v),sum(x>0 for x in v),sum(x>-1 for x in v))
    print('per song active sorted',sorted(round(st.mean(v[7] for (i,r),v in b.items() if i==j),3) for j in range(1,25)))
    print('by track weighting',*[st.mean(v[7] for v in select(full,h).values()) for h in [3.5,4.5,5,6]])
