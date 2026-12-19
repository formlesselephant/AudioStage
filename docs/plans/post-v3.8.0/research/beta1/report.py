"""Summarize the renderer rows without third-party packages."""
from pathlib import Path
from statistics import mean
import sys

rows = {}
fields = 'bass low mid b1 b2 b3 b4 b5 air ild left right ds ms corr fold peak early null rms worst interpolation side'.split()
for line in Path(sys.argv[1]).read_text().splitlines():
    name, rate, mode, amount, *values = line.split()
    assert len(values) == len(fields)
    rows[name,int(rate),int(mode),int(amount)] = dict(zip(fields,map(float,values)))
names = sorted({k[0] for k in rows})
assert len(names) == 9 and len(rows) == 270

def at(n,t,rate=96000,mode=1):
    return rows[n,rate,mode,t]

def delta(n,t,key,rate=96000,mode=1):
    return at(n,t,rate,mode)[key]-at(n,0,rate,mode)[key]

def stats(vals):
    return ' '.join(f'{f(vals):.3f}' for f in (min,mean,max))

for t in (25,50,75,100):
    print('mix',t,'min avg max across 9 presets')
    for key in 'bass low mid b1 b2 b3 b4 b5 air ds corr fold peak early'.split():
        print('delta',key,stats([delta(n,t,key) for n in names]))
    for key in ['null','rms','worst']:
        print(key,stats([at(n,t)[key] for n in names]))
    print('abs ild',stats([abs(at(n,t)['ild']) for n in names]))
    print('hard-pan delta',stats([delta(n,t,key) for n in names for key in ['left','right']]))
    print('max rate divergence in mid delta',max(abs(delta(n,t,'mid',r)-delta(n,t,'mid')) for n in names for r in [48000,192000]))
    print('max mode divergence in mid delta',max(abs(delta(n,t,'mid',mode=m)-delta(n,t,'mid')) for n in names for m in [2,3,4]))
print('name mid100 mid50 ILD0 ILD50 ILD100 RMS50 RMS100 Worst100 dSideSum100 dHardL100 dHardR100 low100 b4100 b5100')
for n in names:
    vals = [delta(n,t,'mid') for t in [100,50]]+[at(n,t)['ild'] for t in [0,50,100]]
    vals += [at(n,t)['rms'] for t in [50,100]]+[at(n,100)['worst']]
    vals += [delta(n,100,k) for k in ['ds','left','right','low','b4','b5']]
    print(n,*[f'{v:+.2f}' for v in vals])
for k in ['interpolation','side']:
    print(k,max(r[k] for r in rows.values()))
print('abs ILD off',stats([abs(at(n,0)['ild']) for n in names]))
if len(sys.argv)>2:
    from math import log10
    early = {}
    for line in Path(sys.argv[2]).read_text().splitlines():
        n,tail,_,t,*v = line.split()
        early[n,int(t),int(tail)] = list(map(float,v))
    assert len(early)==90
    for tail in (220,1000):
        for t in (0,25,50,75,100):
            values = [early[n,t,tail] for n in names]
            print('early',tail,t,'abs ITD',stats([abs(v[0]) for v in values]),'abs ILD',stats([abs(v[1]) for v in values]),'RMS',stats([v[3] for v in values]))
            if tail==1000:
                for n in names:
                    assert early[n,t,tail][1:]==[at(n,t)[k] for k in ('ild','mid','rms','worst','ds','ms')]
    print('max tail divergence RMS',max(abs(early[n,t,220][3]-early[n,t,1000][3]) for n in names for t in (25,50,75,100)))
    print('default: ITD 0/50/100, ILD 0/50/100, RMS 50/100')
    for n in names:
        print(n,*[round(early[n,t,220][j],2) for j in (0,1,3) for t in (0,50,100) if j!=3 or t!=0])
    for rho in (-1,-0.5,0,0.5,1):
        for t in (50,100):
            changes = []
            for n in names:
                def level(f):
                    v=early[n,f,220]
                    return 10*log10((1+rho)*10**(v[2]/10)+(1-rho)*10**((v[2]-v[6])/10))
                changes.append(level(t)-level(0))
            print('rho',rho,t,stats(changes))
print('max hard pan change, all modes',max((abs(delta(n,100,k,mode=m)),n,k,m) for n in names for k in ['left','right'] for m in [1,2,3,4]))
