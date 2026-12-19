#!/bin/bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
fixtures=$(cd "${1:?pass isolated BRIR copies}" && pwd); shift
out=$(mktemp -d "$PWD/.build/FocusAB.XXXXXXXX")
echo "$out"
app="$out/Focus ABC.app"; contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Rooms"
while IFS= read -r row; do
    file=${row:66}
    [[ $file == *.wav && $file != */* && ! -L "$fixtures/$file" ]]
    cp "$fixtures/$file" "$contents/Resources/Rooms/"
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
manifest="$PWD/docs/plans/post-v3.8.0/research/beta1/fixtures.sha256"
(cd "$contents/Resources/Rooms" && shasum -a 256 -c "$manifest")
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
# This historical comparison interpolates from the original full-strength On endpoint.
# Building against Beta 1.5's 25% matrix would silently apply the reduction twice.
git archive edf410020e40f9076937ada96427f5df462e48f6 Sources | tar -x -C "$out"
sources=(Tools/FocusAB/Render.swift)
for file in "$out"/Sources/AudioStage/*/*.swift; do
    if [[ ${file##*/} != AudioStageApp.swift ]]; then sources+=("$file"); fi
done
printf '%s\n' 'import Foundation' '@main struct Test {static func main() throws { try check(URL(fileURLWithPath:CommandLine.arguments[1])) }}' > "$out/Entry.swift"
for mode in normal address; do
    extra=(-O); if [[ $mode == address ]]; then extra=(-sanitize=address); fi
    swiftc "${flags[@]}" "${extra[@]}" "${sources[@]}" Tools/FocusAB/Checks.swift "$out/Entry.swift" -o "$out/$mode"
    "$out/$mode" "$contents/Resources/Rooms" "$@" > "$out/$mode.log"
done
cmp "$out/normal.log" "$out/address.log"
if [[ ${CHECK_ONLY:-0} == 1 ]]; then exit 0; fi
swiftc "${flags[@]}" "${sources[@]}" Tools/FocusAB/Window.swift -o "$contents/MacOS/FocusABC"
cp Tools/FocusAB/Info.plist "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
