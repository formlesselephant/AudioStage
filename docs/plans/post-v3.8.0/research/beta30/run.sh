#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?pass isolated official preset copies}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS30.XXXXXXXX"); echo "$d"; cd "$d"
git -C "$root" archive c6fdce35f7b2e249c1a9059e8c33c07931233af6 Sources docs/plans/post-v3.8.0/research/beta1/fixtures.sha256 | tar -xf -
mkdir rooms
while IFS= read -r line; do
  f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms; shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
# Keep the production class intact. Only the separate comparison type has a variable window.
python3 - <<'PY'
from pathlib import Path
s=Path('Sources/AudioStage/Audio/LookaheadPeakLimiter.swift').read_text()
s=s.replace('LookaheadPeakLimiter','WindowProbe').replace('static let lookaheadSeconds: Double = 0.002','let lookaheadSeconds: Double').replace('Self.lookaheadSeconds','lookaheadSeconds').replace('init(ceiling:','init(ms: Int, ceiling:').replace('        self.ceiling =','        self.lookaheadSeconds = Double(ms)/1000\n        self.ceiling =').replace('maxWindowCapacity: Int = 1024','maxWindowCapacity: Int = 2048')
Path('WindowProbe.swift').write_text(s)
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) WindowProbe.swift "$here/Probe.swift")
swiftc "${flags[@]}" "${sources[@]}" -o study
./study > result
if [[ ${VERIFY:-0} == 1 ]];then
  ./study > repeat; cmp result repeat
  swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked
  ./checked > sanitized; cmp result sanitized
fi
python3 "$here/report.py" result
