#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS40.XXXXXXXX")
echo "$d"
git -C "$root" archive 6ee81f99cb6b44300d802ec23ad602a82f092f70 Sources docs/plans/post-v3.8.0/research/alpha30/Study.swift | tar -x -C "$d"
cd "$d"
touch .isolated
python3 "$here/variants.py"
swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage $(find Sources -name '*.swift' ! -name AudioStageApp.swift) Rig.swift "$here/Timeline.swift" -o timeline
./timeline | tee result
python3 "$here/transition.py" | tee transition
