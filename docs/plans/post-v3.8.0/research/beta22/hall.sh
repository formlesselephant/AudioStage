#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:?pass completed run.sh output directory}"
[[ -f .study21 && -f result && ! -e hall ]]
mkdir hall; cp -R Sources hall/
python3 - <<'PY'
from pathlib import Path
p=Path('hall/Sources/AudioStage/Audio/BRIRLibrary.swift'); s=p.read_text()
s=s.replace('            let candidates=compare(preparedChannels,targetSR)+split(preparedChannels,targetSR)', '''            let h=split(preparedChannels,targetSR)[2]
            let count=Int(targetSR*0.01)
            func peak(_ x:[Float])->Int {Self.indexOfAbsMax(Array(x.prefix(count)))}
            let fl=preparedChannels[0],fr=preparedChannels[2]
            let phantom=(0..<count).map {fl[$0]+fr[$0]}
            print("peak",Int(targetSR),maxLen,peak(phantom),peak(calibrated.0),peak(h.0))
            if roomTail == .full {
                let shorter=try loadAndPrepare(preset:preset,targetSampleRate:targetSR,roomTail:.control,autoLevel:false)
                for (id,pair) in [calibrated,h].enumerated() {
                    var e=0.0,ref=0.0
                    for (x,y) in [(pair.0,shorter.speakerIRs[4]),(pair.1,shorter.speakerIRs[5])] {
                        for i in 0..<count { e+=Double(x[i]-y[i])*Double(x[i]-y[i]);ref+=Double(y[i])*Double(y[i]) }
                    }
                    print("relative",Int(targetSR),id,10*log10(max(1e-20,e/ref)))
                }
            }
            let candidates=[h]''')
p.write_text(s)
PY
python3 - "$here/Study.swift" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().split('@main struct Study')[0]
Path('hall/Inspect.swift').write_text(s+'''@main struct Inspect {
 static func main() throws {
    let lib=L(directoryURL:URL(fileURLWithPath:"rooms"))
    for hz in [48000,96000,176400,192000] {
        _=try lib.loadAndPrepare(preset:lib.preset(forFilename:"Hall - WDR.wav")!,targetSampleRate:Double(hz),roomTail:.full,autoLevel:false)
    }
 }
}''')
PY
swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macosx26.0 -sdk "$(xcrun --show-sdk-path)" -parse-as-library -module-name AudioStage $(find hall -name '*.swift' ! -name AudioStageApp.swift) -o hall/inspect
hall/inspect > hall/a; hall/inspect > hall/b; cmp hall/a hall/b
grep -E '^(peak|relative)' hall/a
