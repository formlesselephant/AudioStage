#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
rooms=$(cd "${1:?isolated official BRIR directory}" && pwd)
work=$(mktemp -d "$root/.build/endurance.XXXXXXXX"); echo "$work"; cd "$work"
git -C "$root" archive c7f11ea Sources | tar -xf -
mkdir rooms
while IFS= read -r row; do
  f=${row:66}; [[ $f == *.wav && $f != */* && ! -L "$rooms/$f" ]]; cp "$rooms/$f" rooms/
done < "$here/../beta1/fixtures.sha256"
(cd rooms; shasum -a 256 -c "$here/../beta1/fixtures.sha256")
sources=(); while IFS= read -r -d '' f; do sources+=("$f"); done < <(find Sources -name '*.swift' ! -name AudioStageApp.swift -print0)
swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage "${sources[@]}" "$here/Soak.swift" -o soak
./soak "${2:-full}"
