#!/bin/bash
# Called by run.sh after restoring the original convolution engine.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[[ -f earlyBase && -f control && ! -e .git ]]
python3 - "$here/Focus.swift" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().split('@main struct Focus')[0]
Path('Isolate.swift').write_text(s+'''@main struct Isolate {
    static func main() throws {
        try pathStudy(BRIRLibrary(directoryURL:URL(fileURLWithPath:"fixtures")))
    }
}
''')
PY
flags=(-D ORIGINAL -O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) Isolate.swift "$here/Paths.swift")
swiftc "${flags[@]}" "${sources[@]}" -o isolate
./isolate > paths
swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o isoCheck
./isoCheck > pathsASan; cmp paths pathsASan
