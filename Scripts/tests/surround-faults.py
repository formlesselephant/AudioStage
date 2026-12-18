"""Compile just the real mixer lifecycle against fake AU entry points. No HAL device or mixer is opened."""
from pathlib import Path
import subprocess
import tempfile

source = Path(__file__).resolve().parents[2] / 'Sources/AudioStage/Audio/SurroundHRTFEngine.swift'
text = source.read_text()
for name in ('AudioComponentFindNext', 'AudioComponentInstanceNew', 'AudioUnitSetProperty',
             'AudioUnitInitialize', 'AudioUnitSetParameter', 'AudioUnitUninitialize', 'AudioComponentInstanceDispose'):
    text = text.replace(name + '(', 'fake' + name + '(')
# Trap the regression as a failed count instead of actually freeing a pointer twice.
entry = 'private func cleanupResources() {'
assert text.count(entry) == 1
text = text.replace(entry, entry + '\n        cleanups += 1; if cleanups > 1 { return }')
fixture = r'''
enum RealtimeRenderEngine { static let maxFrames = 512 }
enum CoreAudioError: Error { case missingProperty(String), osStatus(Int32, String) }
nonisolated(unsafe) var fail = 0, calls = 0, created = 0, disposed = 0, cleanups = 0
func step() -> OSStatus { calls += 1; return calls == fail ? -1 : 0 }
func fakeAudioComponentFindNext(_ last: AudioComponent?, _ d: inout AudioComponentDescription) -> AudioComponent? {
    step() == 0 ? OpaquePointer(bitPattern: 1) : nil
}
func fakeAudioComponentInstanceNew(_ c: AudioComponent, _ u: inout AudioUnit?) -> OSStatus {
    guard step() == 0 else { return -1 }; created += 1; u = AudioUnit(bitPattern: 2); return 0
}
func fakeAudioUnitSetProperty<T>(_ u: AudioUnit, _ id: UInt32, _ s: UInt32, _ e: UInt32, _ data: inout T, _ size: UInt32) -> OSStatus { step() }
func fakeAudioUnitInitialize(_ u: AudioUnit) -> OSStatus { step() }
func fakeAudioUnitUninitialize(_ u: AudioUnit) {}
func fakeAudioComponentInstanceDispose(_ u: AudioUnit) { disposed += 1 }
func fakeAudioUnitSetParameter(_ u: AudioUnit, _ id: UInt32, _ s: UInt32, _ e: UInt32, _ v: Float, _ off: UInt32) {}
func run(_ index: Int) -> Bool {
    fail = index; calls = 0; created = 0; disposed = 0; cleanups = 0
    do { _ = try SurroundHRTFEngine(sampleRate: 48000); return true } catch { return false }
}
var failures = 0
for index in 0...23 { // success, component lookup, creation, 4 global + 4 x 4 bus properties, initialize
    let success = run(index)
    if success != (index == 0) || calls != (index == 0 ? 23 : index) || cleanups != 1 || created != disposed {
        failures += 1; print("step", index, "calls", calls, "cleanups", cleanups, "created/disposed", created, disposed)
    }
}
print("Surround lifecycle:", failures, "failures / 24 cases")
exit(failures == 0 ? 0 : 1)
'''
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / 'main.swift'
    main.write_text(text + '\n' + fixture)
    binary = Path(tmp) / 'faults'
    subprocess.run(['swiftc', '-O', '-swift-version', '6', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
