#!/bin/bash
# Frozen Alpha 2 study. No app entry point, hardware IO or live AU.
set -euo pipefail
fixture=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$fixture" rev-parse --show-toplevel)
work=$(mktemp -d "${TMPDIR:-/tmp}/AS-alpha30.XXXXXXXX")
echo "Synthetic study directory: $work"
git -C "$root" archive 122c989de11109d54b3544ed00c88b4f9228b333 Sources/AudioStage | tar -x -C "$work"
cd "$work"
touch .isolated-study
cp "$fixture"/{Study.swift,Limits.swift,variants.py} .
flags=(-swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --sdk macosx --show-sdk-path)" -O -whole-module-optimization -parse-as-library)
files=()
for f in Sources/AudioStage/*/*.swift; do
    case ${f##*/} in AudioStageApp.swift|RealtimeRenderEngine.swift|Discrete71HRTFEngine.swift) continue;; esac
    files+=("$f")
done
for m in base A B C plus; do
    python3 variants.py "$m"
    swiftc "${flags[@]}" -module-name AudioStage "${files[@]}" "${m}HRTF.swift" "$m.swift" Study.swift -o "$m"
done
for m in base A B C plus; do
    "./$m" "$m" bench > "$m.txt"
    cmp base.wet "$m.wet"
done
python3 - <<'PY'
from pathlib import Path
s=Path('Sources/AudioStage/Audio/LookaheadPeakLimiter.swift').read_text()
assert s.count('Self.backstopCeilingLinear / outPk')==1
Path('Linked.swift').write_text(s.replace('if outPk > Self.backstopCeilingLinear {','if outPk > ceiling + 0.000001 {').replace('Self.backstopCeilingLinear / outPk','ceiling / outPk'))
PY
swiftc "${flags[@]}" Sources/AudioStage/Audio/LookaheadPeakLimiter.swift Limits.swift -o limits
swiftc "${flags[@]}" Linked.swift Limits.swift -o linked
./limits > limits.txt
./linked > linked.txt
shasum -a 256 *.wet
python3 - <<'PY'
from pathlib import Path
for mode in ['base','A','B','C','plus']:
    rows=[line.split() for line in Path(mode+'.txt').read_text().splitlines()]
    peaks=[max(map(float,r[3:])) for r in rows if r[0]=='peak']
    assert len(peaks)==12 and (max(peaks)>4 if mode=='base' else max(peaks)<0.89126)
    print(mode,'peak',max(peaks),'overruns',sum(int(r[-1]) for r in rows if r[0]=='bench'))
PY
