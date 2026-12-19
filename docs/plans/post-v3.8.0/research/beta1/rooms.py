"""Explore room-dependent strength without fitting a perceptual score.
Usage: python3 rooms.py /path/to/verified/Beta1/results-directory
"""
import sys
from pathlib import Path
from hashlib import sha256
from itertools import product
from statistics import mean

root = Path(sys.argv[1])
def read(file, digest):
    data = (root/file).read_bytes()
    if sha256(data).hexdigest() != digest:
        raise ValueError('Expected archived Beta 1 measurements: '+file)
    for line in data.decode().splitlines():
        n, rate, mode, t, *v = line.split()
        yield n,int(rate),int(mode),int(t),list(map(float,v))

sets = {}
for n,tail,m,t,v in read('early','180473302f4d8565cfe130e78ea32d08b3dec4e501513700829e3f9112adaa4f'):
    sets.setdefault(tail,{})[n,t] = (v[3],abs(v[1]),v[5],abs(v[0]))
for n,r,m,t,v in read('results','89667c8cf15375670985cabfb0149114bced0cfa0ea8b1fc667d5e9d4a23dab3'):
    if m==1:
        sets.setdefault(r,{})[n,t] = (v[19],abs(v[9]),v[12],None)
train = sets[220]
names = sorted({n for n,t in train})
assert len(names)==9
base = (50,)*9

def metrics(grid, profile):
    vals = [grid[n,t] for n,t in zip(names,profile)]
    shape,ild,ds,itd = zip(*vals)
    reduction = [grid[n,0][2]-x for n,x in zip(names,ds)]
    return (mean(shape),max(shape),mean(ild),max(ild),mean(reduction),max(reduction),mean(itd) if itd[0]!=None else 0)

def show(label,profile):
    print(label, *profile)
    for k in (220,1000,48000,96000,192000):
        print(k,*(f'{a:.4f}' for a in metrics(sets[k],profile)))

def layouts(levels):
    return [p for p in product(levels,repeat=9) if sum(p)==450]

print('order',*names)
print('tail ms or Hz: RMS mean/max, abs ILD mean/max, difference/sum reduction mean/max, abs ITD mean (0 if missing)')
show('uniform',base)
ref=metrics(train,base)
for levels in ((25,50,75),(25,50,75,100)):
    candidates=[(p,metrics(train,p)) for p in layouts(levels)]
    print('levels',levels,'count',len(candidates))
    # Keep center-balance errors and maximum contraction no worse, same mean t.
    safe=[(p,v) for p,v in candidates if all(v[i]<=ref[i]+1e-9 for i in (1,2,3,5,6))]
    print('nonworse constraints',len(safe))
    show('min RMS',min(candidates,key=lambda x:x[1][0])[0])
    show('min ILD',min(candidates,key=lambda x:x[1][2])[0])
    show('constrained RMS',min(safe,key=lambda x:x[1][0])[0])
    if len(levels)==3:
        # Three groups, selected only by 96 kHz Medium spectral change, no room-name rule.
        order = sorted(range(9),key=lambda i:train[names[i],50][0])
        p=list(base)
        for i in order[:3]: p[i]=75
        for i in order[-3:]: p[i]=25
        show('three tiers',p)
        for n,t in zip(names,p):
            print('tier',n,t,*[round(a-b,4) for a,b in zip(train[n,t],train[n,50])])
        show('only reduce high spectral change',tuple(min(50,t) for t in p))
        show('uniform 25', (25,)*9)
        # Relax the equal mean constraint too. Check all 512 reduction-only maps.
        maps = [(p,metrics(train,p)) for p in product((25,50), repeat=9)]
        for slack in (0,0.05,0.1):
            filtered = [(p,v) for p,v in maps if v[2]<=ref[2]+slack and v[3]<=ref[3]+slack and v[6]<=ref[6]]
            print('reduction-only abs ILD slack',slack,'count',len(filtered))
            show('best RMS within slack', min(filtered,key=lambda x:x[1][0])[0])
        print('strictly improved RMS with no worse abs ILD and ITD per room:')
        for n in names:
            print(n,[t for t in levels if train[n,t][0]<train[n,50][0] and all(train[n,t][i]<=train[n,50][i] for i in (1,3))])
