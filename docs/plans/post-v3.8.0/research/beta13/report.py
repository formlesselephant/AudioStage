"""Reproduce aggregate metrics from the in-memory music comparison's numeric output."""
from statistics import mean
from pathlib import Path
import math,sys

source,measure={},{}
for line in Path(sys.argv[1]).read_text().splitlines():
    kind,song,start,group,field,*rest=line.split()
    vals=list(map(float,rest)); assert all(map(math.isfinite,vals))
    if kind=='source':
        assert len(vals)==3
        source[song,start,field]=vals
    else:
        assert kind=='out' and len(vals)==12
        measure[song,start,group,field]=vals
assert len(source)==40 and len(measure)==96
keys=[(str(i),t) for i in range(1,5) for t in ('45','95')]
for song,t in keys:
    src=source[song,t,'1']
    print('input',song,t,'S/M rho phase',*src,'Hall high delta 25/50/100',*[measure[song,t,'Hall',v][5] for v in ['25','50','100']])
for room in ('Hall','Wide'):
    print(room,'K RMS bass 1-2 2-4 4-6 S/M rho ILD peakMean peakAbsMax body')
    for tag in ('25','35','50','100','tilt','causal'):
        rows=[measure[i,t,room,tag] for i,t in keys]
        print(tag,*[f'{mean(col):.3f}' for col in zip(*rows)])
        print('  ranges RMS, high, peakAbsMax',*(f'{min(col):.3f}:{max(col):.3f}' for j,col in enumerate(zip(*rows)) if j in (1,5,10)))
    for tag in ('35','tilt','causal'):
        diffs=[]
        for i,t in keys:
            v=measure[i,t,room,tag]; q=measure[i,t,room,'50']
            diffs.append([v[1]-q[1],v[5]-q[5],v[6]-q[6],v[10]-q[10]])
        print(tag,'vs 50: max absolute changes in RMS, high, S/M, peakAbsMax',*[round(max(map(abs,x)),4) for x in zip(*diffs)],'lower RMS',sum(x[0]<0 for x in diffs))
