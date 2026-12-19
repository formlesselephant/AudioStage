#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?isolated official presets}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS33.XXXXXXXX"); echo "$d"; cd "$d"
git -C "$root" archive b0328120baa13c75eeaec10404a1d2589f2531b5 Sources docs/plans/post-v3.8.0/research/{beta1/fixtures.sha256,beta31/Input.swift,beta31/Music.swift} | tar -xf -
mkdir rooms
while IFS= read -r line; do
  f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms; shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
python3 - <<'PY'
from pathlib import Path
p=Path('docs/plans/post-v3.8.0/research/beta31/Music.swift');s=p.read_text().split('@main struct Music')[0]
s=s.replace(',alt=ReleaseProbe(policy:policy,sampleRate:Double(hz))','')
a=s.index('        if policy==0 {');b=s.index('        let j=i-d',a)
s=s[:a]+s[s.index('            limiter.processSample',a):s.index('        } else {',a)]+s[b:]
assert 'ReleaseProbe' not in s and s.count('limiter.processSample')==1
p.write_text(s)
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=(docs/plans/post-v3.8.0/research/beta31/*.swift "$here/EQ.swift")
while IFS= read -r -d '' f; do sources+=("$f"); done < <(find Sources -name '*.swift' ! -name AudioStageApp.swift -print0)
swiftc "${flags[@]}" "${sources[@]}" -o eq
if [[ ${VERIFY:-0} == 1 ]];then swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked;fi
