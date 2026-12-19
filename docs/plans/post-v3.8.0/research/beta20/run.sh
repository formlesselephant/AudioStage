#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
src=$(cd "${1:?pass the isolated official preset copies}" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/AS20.XXXXXXXX")
echo "$d"; cd "$d"
git -C "$root" archive 9428771d10a5792df34e87c2dc106b9095e8131e Sources docs/plans/post-v3.8.0/research/beta1/fixtures.sha256 | tar -xf -
mkdir rooms
while IFS= read -r line; do
    f=${line:66}; [[ $f == *.wav && $f != */* && ! -L "$src/$f" ]]; cp "$src/$f" rooms/
done < docs/plans/post-v3.8.0/research/beta1/fixtures.sha256
(cd rooms && shasum -a 256 -c ../docs/plans/post-v3.8.0/research/beta1/fixtures.sha256)
# Derive experimental methods alongside unmodified production methods only in this archive.
python3 - <<'PY'
from pathlib import Path
p=Path('Sources/AudioStage/Audio/BRIRLibrary.swift');s=p.read_text()
a=s.index('    static func computeFrontBroadbandAutoLevelGain('); b=s.index('    // MARK: - Canonical',a)
gain=s[a:b].replace('computeFrontBroadbandAutoLevelGain','wholeGain').replace('65_536','524_288')
c=s.index('    static func calibrateCenterChannel('); d=s.index('    private static func indexOfAbsMax',c)
cal=s[c:d].replace('calibrateCenterChannel','alternative').replace('crossCorrelationLagAndPolarity','anchored')
e=s.index('    private static func crossCorrelationLagAndPolarity(');f=s.index('    /// Fractional-sample time shift',e)
lag=s[e:f].replace('crossCorrelationLagAndPolarity','anchored')
lag=lag.replace('        let baseFFT = 4096','''        let span = min(winLen,4096)
        let anchor = min(indexOfAbsMax(ref), indexOfAbsMax(target))
        let offset = anchor < span ? 0 : max(0,anchor-Int(sampleRate*0.003))
        guard offset+span <= min(ref.count,target.count) else { return (0,1) }
        let baseFFT = 4096''').replace('time[i] = src[i]','time[i] = src[offset+i]').replace('        let polarity: Float =','        if bestVal <= 0 { return (0,1) }\n        let polarity: Float =')
start=s.index('            let calibrated = Self.calibrateCenterChannel(')
end=s.index('            preparedChannels[4] = calibrated.cToL',start)
probe=s[start:end].replace('let calibrated = Self.calibrateCenterChannel','let comparison = Self.alternative')
probe+='''            precondition(comparison.0 == calibrated.0 && comparison.1 == calibrated.1)
            if roomTail == .full {
                try measureEdges(canonicalRaw,sourceSR,targetSR,preset.filename)
            }
'''
s=s[:end]+probe+s[end:]
p.write_text(s+'\nextension BRIRLibrary {\n'+gain+cal+lag+'\n}\n')
PY
flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage)
sources=($(find Sources -name '*.swift' ! -name AudioStageApp.swift) "$here/Boundaries.swift")
swiftc "${flags[@]}" "${sources[@]}" -o study
./study > measurements
if [[ ${VERIFY:-0} == 1 ]]; then
    ./study > repeat; cmp measurements repeat
    swiftc -sanitize=address "${flags[@]}" "${sources[@]}" -o checked
    ./checked > sanitized; cmp measurements sanitized
fi
