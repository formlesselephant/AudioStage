#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?pass the isolated nine-preset directory}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/ASBeta1.XXXXXXXX")
echo "$d"
cd "$d"
mkdir fixtures
while IFS= read -r row; do
    name=${row:66}
    [[ $name == *.wav && $name != */* && ! -L "$src/$name" ]]
    cp "$src/$name" fixtures/
done < "$here/fixtures.sha256"
(cd fixtures && shasum -a 256 -c "$here/fixtures.sha256")
git -C "$root" archive 99422ee84f4dcec3d5b74e38a6ad799a819ca312 Sources | tar -xf -
# Add only an experimental gain selector in the archive. Keep production OFF and ON.
python3 - <<'PY'
from pathlib import Path
p=Path('Sources/AudioStage/Audio/MIMOConvolverEngine.swift')
s=p.read_text()
for a,b in [('    func renderStereo(', '    var studyMix: Float = 1\n    func renderStereo('),('useCenter ? 0.780 : 1.0','useCenter ? (studyMix == 1 ? 0.780 : 1 - 0.220 * studyMix) : 1.0'),('useCenter ? 0.468 : 0.0','useCenter ? 0.468 * studyMix : 0.0')]:
    assert s.count(a)==1
    s=s.replace(a,b)
p.write_text(s)
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) "$here/Direct.swift")
swiftc "${flags[@]}" "${sources[@]}" "$here/Focus.swift" -o focus
./focus direct > early
./focus > results
python3 "$here/report.py" results early > report
if [[ ${VERIFY:-0} == 1 ]]; then
    ./focus direct > early2; cmp early early2
    ./focus > repeat; cmp results repeat
    swiftc -sanitize=address "${flags[@]}" "${sources[@]}" "$here/Focus.swift" -o checked
    ./checked direct > earlyASan; cmp early earlyASan
    ./checked > sanitized; cmp results sanitized
    git -C "$root" show 99422ee84f4dcec3d5b74e38a6ad799a819ca312:Sources/AudioStage/Audio/MIMOConvolverEngine.swift > Sources/AudioStage/Audio/MIMOConvolverEngine.swift
    swiftc -D ORIGINAL "${flags[@]}" "${sources[@]}" "$here/Focus.swift" -o original
    ./original direct > earlyBase
    awk '$4 == 0 || $4 == 100' early > earlyControl; cmp earlyBase earlyControl
    ./original > baseline
    awk '$4 == 0 || $4 == 100' results > control; cmp baseline control
    bash "$here/paths.sh"
fi
