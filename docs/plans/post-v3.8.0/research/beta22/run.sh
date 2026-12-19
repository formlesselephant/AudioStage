#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?isolated preset directory}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS22.XXXXXXXX"); echo "$d"; cd "$d"
git -C "$root" archive aea8146a92b2058feb44c074a16316978600001a Sources docs/plans/post-v3.8.0/research/{beta1/fixtures.sha256,beta21/variants.py} | tar -xf -
mkdir rooms; touch .study21
while IFS= read -r line; do
  f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms; shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) "$here/Study.swift")
python3 "$here/variants.py"
swiftc "${flags[@]}" "${sources[@]}" -o study
./study > result
if [[ ${VERIFY:-0} == 1 ]]; then
  ./study > repeat; cmp result repeat
  swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked
  ./checked > sanitized; cmp result sanitized
fi
./study timing > timing
python3 "$here/report.py" result
