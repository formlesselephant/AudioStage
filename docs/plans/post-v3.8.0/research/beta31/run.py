"""Run inside build.sh's fresh directory; pass the specifically authorized album directory."""
import sys,subprocess,concurrent.futures,time
from pathlib import Path
root=Path(sys.argv[1]).resolve(strict=True)
def run(cmd):
    return subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,check=True).stdout
if not Path('source').exists():
    Path('source').write_bytes(run(['./original',root]))
tracks=[s.split() for s in Path('source').read_text().splitlines()]
assert len(tracks)==24

def task(job):
    mode,row=job;idx=row[0];out=Path(mode+idx);start=time.monotonic()
    if not out.exists():
        data=run(['./music',root,idx,row[7],mode]);out.write_bytes(data)
    lines=out.read_text().splitlines()
    assert len(lines)==(36 if mode=='full' else 90) and all(l.split()[:2]==[mode,idx] for l in lines)
    print(mode,idx,round(time.monotonic()-start,2),flush=True)

with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    jobs=[(m,r) for m in ('short','full') for r in sorted(tracks,key=lambda v:-int(v[2])/int(v[1]))]
    list(pool.map(task,jobs))
