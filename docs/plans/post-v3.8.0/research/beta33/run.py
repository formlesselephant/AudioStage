"""Pass only the authorized state and an explicitly approved 24-track directory."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import hashlib, json, plistlib, subprocess, sys, xml.etree.ElementTree as ET

def extract(path, digest):
    assert path.resolve()==path and path.is_file()
    data=path.read_bytes()
    if hashlib.sha256(data).hexdigest()!=digest: raise ValueError('State changed')
    d=plistlib.loads(data)
    assert [d[k].to_bytes(4,'big') for k in ('type','subtype','manufacturer')]==[b'aufx',b'Equ2',b'Zliu']
    x=ET.fromstring(d['jucePluginState'][8:].rstrip(b'\0'))
    p={i.get('id'):float(i.get('value')) for i in x.find('Para')}
    for key in ['bypass','external_side','auto_gain','static_gain','phase_flip','output_stereo','lookahead','filter_structure']:
        assert p['total_'+key]==0
    assert p['total_gain_scale']==100 and len(p)==658
    bands=[]
    for j in range(24):
        def v(k): return p[k+str(j)]
        if v('filter_status')==0: continue
        assert v('filter_status')==2 and v('order')==1 and not any(v(k) for k in ('dynamic_on','lr_mode','pass_scale_on'))
        assert v('filter_type') in (0,1,3)
        bands.append(dict(type=int(v('filter_type')),hz=v('freq'),gain=v('gain'),q=v('q')))
    assert len(bands)==9
    return json.dumps(dict(trim=p['total_output_gain'],bands=bands)).encode()

def run(work, root, source, params, mode):
    def call(exe,args,output):
        with (work/output).open('xb') as f:
            subprocess.run([str(work/exe),*args],input=params,cwd=work,stdout=f,check=True)
    def job(i):
        args=[str(root),str(i),source[i-1][-1],mode]
        call('eq',args,mode+str(i))
        if mode=='short' and i<=3:
            call('checked',args,'san'+str(i))
            assert (work/('san'+str(i))).read_bytes()==(work/('short'+str(i))).read_bytes()
        print(mode,i,flush=True)
    if mode=='check':
        for exe in ('eq','checked'): call(exe,[],exe+'.tones')
        assert (work/'eq.tones').read_bytes()==(work/'checked.tones').read_bytes()
        return
    assert mode in ('short','full') and len(source)==24 and [int(r[0]) for r in source]==list(range(1,25))
    with ThreadPoolExecutor(3) as workers: list(workers.map(job,range(1,25)))

if __name__=='__main__':
    _,work,root,source,state,digest,mode=sys.argv
    run(Path(work).resolve(),Path(root).resolve(),[s.split() for s in Path(source).read_text().splitlines()],extract(Path(state),digest),mode)
