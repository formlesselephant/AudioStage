#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?isolated official presets}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS31.XXXXXXXX");echo "$d";cd "$d"
git -C "$root" archive c6fdce35f7b2e249c1a9059e8c33c07931233af6 Sources docs/plans/post-v3.8.0/research/beta1/fixtures.sha256 | tar -xf -
mkdir rooms
while IFS= read -r line; do
  f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms; shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
python3 - <<'PY'
from pathlib import Path
s=Path('Sources/AudioStage/Audio/LookaheadPeakLimiter.swift').read_text().replace('LookaheadPeakLimiter','ReleaseProbe')
s=s.replace('    let ceiling: Float','    let policy: Int\n    let ceiling: Float').replace('init(ceiling:', 'init(policy: Int, ceiling:').replace('        self.ceiling =','        self.policy = policy\n        self.ceiling =')
s=s.replace('let relCoeff = fastReleaseCoeff + (slowReleaseCoeff - fastReleaseCoeff) * loadFactor','let relCoeff = policy == 1 ? fastReleaseCoeff : (policy == 2 ? slowReleaseCoeff : fastReleaseCoeff + (slowReleaseCoeff - fastReleaseCoeff) * loadFactor)')
Path('ReleaseProbe.swift').write_text(s)
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
swiftc "${flags[@]}" "$here/Input.swift" "$here/Original.swift" -o original
swiftc "${flags[@]}" $(find Sources -name '*.swift' ! -name AudioStageApp.swift) ReleaseProbe.swift "$here/Input.swift" "$here/Music.swift" -o music
