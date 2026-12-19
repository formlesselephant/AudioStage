#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "${1:?isolated official WAV copies required}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS21.XXXXXXXX")
echo "$d"; cd "$d"
git -C "$(git -C "$here" rev-parse --show-toplevel)" archive 9428771d10a5792df34e87c2dc106b9095e8131e Sources docs/plans/post-v3.8.0/research/beta1/fixtures.sha256 | tar -xf -
mkdir rooms; touch .study21
while IFS= read -r line; do
  f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms; shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) "$here/Probe.swift")
swiftc "${flags[@]}" "${sources[@]}" -o base
./base > original
cp -R Sources pristine
python3 "$here/variants.py" A
swiftc "${flags[@]}" "${sources[@]}" -o strict
./strict > first
mv Sources variantA; mv pristine Sources
python3 "$here/variants.py" B
swiftc "${flags[@]}" "${sources[@]}" -o candidate
./candidate > result
if [[ ${VERIFY:-0} == 1 ]]; then
  ./candidate > repeat; cmp result repeat
  swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked
  ./checked > sanitized; cmp result sanitized
fi
python3 "$here/report.py" original first
python3 "$here/report.py" original result
