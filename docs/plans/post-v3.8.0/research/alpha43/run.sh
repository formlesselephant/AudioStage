#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS43.XXXXXXXX")
echo "$d"
git -C "$root" archive 99422ee84f4dcec3d5b74e38a6ad799a819ca312 Sources Tests/AudioStageTests/RenderLifetimeTests.swift docs/plans/post-v3.8.0/research/alpha30/Study.swift | tar -x -C "$d"
cd "$d"
touch .isolated
python3 "$here/variants.py"
swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage $(find Sources -name '*.swift' ! -name AudioStageApp.swift) Rig.swift "$here/Study.swift" -o study
./study | tee result
if [[ ${VERIFY:-0} == 1 ]]; then
    ./study > repeat
    cmp result repeat
    swiftc -O -sanitize=address -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage $(find Sources -name '*.swift' ! -name AudioStageApp.swift) Rig.swift "$here/Study.swift" -o asan
    ./asan > sanitized
    cmp result sanitized
    # Recompile with the byte-original renderer, retaining only the virtual coordinator clock.
    git -C "$root" show 99422ee84f4dcec3d5b74e38a6ad799a819ca312:Sources/AudioStage/Audio/RealtimeRenderEngine.swift > Original.swift
    python3 - "$here/Study.swift" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().replace('for mode in 0...5','for mode in 0...0')
s='\n'.join(line for line in s.splitlines() if 'r.rt.studyMode' not in line)
s=s[:s.index('        for error in')] + s[s.index('        for dry in [false,true] { for lead'):]
Path('Baseline.swift').write_text(s)
rows=Path('result').read_text().splitlines(True)
Path('control').write_text(''.join(x for x in rows if x.startswith(('route ','lead ','pulse 0 ')) or (x.startswith('tone ') and x.split()[2]=='0')))
PY
    swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage $(find Sources -name '*.swift' ! -name AudioStageApp.swift ! -name RealtimeRenderEngine.swift) Original.swift Rig.swift Baseline.swift -o baseline
    ./baseline > original
    cmp original control
fi
