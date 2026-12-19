import sys,collections
rows=[x.split() for x in open(sys.argv[1])]
print(collections.Counter(x[0] for x in rows))
for name in sorted({v[3] for v in rows if v[0]=='C'}):
    print(name,end=' ')
    for i in range(7 if name=='odd' else 4):
        a=[v for v in rows if v[0]=='C' and v[3]==name and int(v[5])==i]
        print((len(a),sum(float(v[6])==0 for v in a),sum(max(abs(float(v[7])-1),abs(float(v[8])-1))<.01 for v in a),sum(float(v[7])<0 for v in a)),end=' ')
    print()
for i in range(4,10):
    a=[v for v in rows if v[0]=='R' and float(v[i])!=0]
    print('room changes',i,len(a),collections.Counter(v[1] for v in a),max([float(v[i]) for v in a],default=0))
assert collections.Counter(x[0] for x in rows)==dict(C=5348,R=270,A=270,S=120,T=90,G=24,F=20)
assert all(float(v[i])==0 for v in rows if v[0]=='R' for i in [4,5])
assert all(float(v[4])<1e-6 for v in rows if v[0]=='F' and v[3]=='1')
assert all(max(abs(float(v[7])-1),abs(float(v[8])-1))<0.01 for v in rows if v[0]=='C' and v[3]=='odd' and v[5]=='6')
print('level',max((abs(float(x[6])),x[:4]) for x in rows if x[0]=='A'))
for i in [4,5]:
    for upper in [6000,20000]:
        print('src',i,upper,max((abs(float(x[i])),x[1:4]) for x in rows if x[0]=='S' and int(x[3])<=upper))
