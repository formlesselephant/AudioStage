#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
rooms=$(cd "${1:?isolated official BRIR copies}" && pwd); shift
[[ $# == 4 ]] || { echo 'Pass four authorized absolute file paths after the BRIR directory.'; exit 1; }
for f in "$@"; do [[ $f = /* && -f $f && ! -L $f ]]; done
d=$(mktemp -d "${TMPDIR:-/tmp}/ASmusic.XXXXXXXX")
echo "$d"
git -C "$root" archive e8c9b2bf558e775de221cd3935cae9ba927ddfe7 Sources Tools/FocusAB/Render.swift docs/plans/post-v3.8.0/research/beta1 | tar -xf - -C "$d"
cd "$d"
mkdir rooms
for name in 'Cinema - ASH Hall.wav' 'Cinema - ASH Wide.wav'; do
    test ! -L "$rooms/$name"; cp "$rooms/$name" rooms/
done
(cd rooms; grep -E 'Cinema - ASH (Hall|Wide)\.wav$' ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256 | shasum -a 256 -c -)
python3 - <<'PY'
from pathlib import Path
p=Path('Tools/FocusAB/Render.swift')
s=p.read_text()
# Keep the original tool entry for a byte-for-byte control, expose unscaled endpoints alongside it.
a=s.index('func prepare('); b=s.index('    let file =',a); c=s.index('    return try match(on,off,rate,order)',b)
body=s[b:c].replace('    var on =', '    let source=(0..<count).map{ Stereo(p[0][$0+pre],p[1][$0+pre]) }\n    var on =')
p.write_text(s+'\nfunc endpoints(_ url:URL,_ dir:URL,_ room:String,_ second:Int) throws -> ([Stereo],[Stereo],[Stereo],Int) {\n'+body+'    return (source,off,on,rate)\n}\n')
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) Tools/FocusAB/Render.swift "$here/Music.swift")
swiftc "${flags[@]}" "${sources[@]}" -o study
./study "$@" > measurements
if [[ ${VERIFY:-0} == 1 ]]; then
    ./study "$@" > repeat; cmp measurements repeat
    swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked
    ./checked "$@" > sanitized; cmp measurements sanitized
fi
