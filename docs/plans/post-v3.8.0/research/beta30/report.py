from collections import Counter
import sys,statistics
rows=[v.split() for v in open(sys.argv[1])]
print(Counter(v[0] for v in rows))
rooms=[v for v in rows if v[0]=='room']
assert len(rooms)==522 and all(float(v[6])<=-0.99998 and int(v[11])==0 for v in rooms)
for kind in ['stereo','mono','side','dense','focus','atmos']+['drive'+str(n) for n in range(1,7)]:
    for ms in ['1','2','4']:
        v=[x for x in rows if x[0]=='drive' and x[2]==kind and x[3]==ms]
        assert len(v)==9
        print('dynamic',kind,ms,*[round(statistics.mean(float(x[i]) for x in v),6) for i in range(4,10)])
    p=[x for x in rows if x[0]=='wetISP' and x[2]==kind]
    if p:print('wetISP',kind,max(float(x[4]) for x in p),sum(float(x[4])>0 for x in p))
    for delta in [-2.5,0,1.5,3]:
        r=[v for v in rooms if v[2]=='96000' and v[3]==kind and float(v[4])==delta]
        assert len(r)==9
        print(kind,delta,'active',sum(float(v[7])>0.1 for v in r),'max in/GR, mean over%,mean GR time%,min energy dB',*[round(f(float(v[i]) for v in r),4) for f,i in [(max,5),(max,7),(statistics.mean,8),(statistics.mean,9),(min,10)]])
for kind in ['stereo','dense']:
    r=[v for v in rooms if v[3]==kind and float(v[4])==0]
    print(kind,'six rates',len(r),sum(float(v[7])>0.1 for v in r),max(float(v[7]) for v in r))
for k in [-1,-2]:
    r=[v for v in rows if v[0]=='isp' and float(v[4])==k]
    print('isp',k,max(float(v[8]) for v in r),'4/16 diff',max(abs(float(v[8])-float(v[7])) for v in r))
