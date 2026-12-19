#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=${1:?authorized folder only}
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
[[ -f source && -f ReleaseProbe.swift ]]
python3 - "$here/Original.swift" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text(); assert s.count('let isp=ISP()')==1
Path('Native16.swift').write_text(s.replace('let isp=ISP()', 'let isp=ISP(16,48)'))
PY
swiftc "${flags[@]}" "$here/Input.swift" Native16.swift -o native16
./native16 "$root" > interpolated
swiftc -sanitize=address "${flags[@]}" $(find Sources -name '*.swift' ! -name AudioStageApp.swift) ReleaseProbe.swift "$here/Input.swift" "$here/Music.swift" -o checked
for i in 1 2 3; do
    start=$(awk -v i="$i" '$1==i {print $8}' source)
    ./checked "$root" "$i" "$start" short > "check$i"
    cmp "check$i" "short$i"
done
