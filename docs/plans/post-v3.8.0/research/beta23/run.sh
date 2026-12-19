#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?isolated official preset copies required}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS23.XXXXXXXX"); echo "$d"; cd "$d"
git -C "$root" archive c6fdce35f7b2e249c1a9059e8c33c07931233af6 Sources docs/plans/post-v3.8.0/research/beta1/fixtures.sha256 | tar -xf -
mkdir rooms
while IFS= read -r line; do
  f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms; shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
python3 - <<'PY'
from pathlib import Path
p=Path('Sources/AudioStage/Audio/BRIRLibrary.swift');s=p.read_text();a='        var preparedChannels = [[Float]](repeating: [], count: 22)';assert s.count(a)==1
p.write_text(s.replace(a,'''        let cap = Int((roomTail.maxSeconds * sourceSR).rounded())
        let extra = rawChannels.flatMap { $0.dropFirst(cap) }
        let peak = extra.reduce(Float.zero) { max($0,abs($1)) }
        print("R",preset.filename.replacingOccurrences(of:" ",with:""),Int(sourceSR),Int(roomTail.maxSeconds*1000),framesRead-cap,peak)
'''+a))
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) "$here/Tail.swift")
swiftc "${flags[@]}" "${sources[@]}" -o study
./study > result
./study > repeat; cmp result repeat
if [[ ${VERIFY:-0} == 1 ]];then
  swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked
  ./checked > sanitized; cmp result sanitized
fi
