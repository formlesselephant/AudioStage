import AppKit

@main
@MainActor
final class MusicAUHostApp: NSObject, NSApplicationDelegate {
    private static let sharedDelegate = MusicAUHostApp()

    private let appController = AppController()
    private var signalSources: [DispatchSourceSignal] = []
    private var isPrimaryInstance = false

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = sharedDelegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if hasAnotherRunningInstance() {
            NSApplication.shared.terminate(nil)
            return
        }

        isPrimaryInstance = true
        installTerminationSignalHandlers()
        appController.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard isPrimaryInstance else { return }
        appController.shutdown()
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
    }

    private func hasAnotherRunningInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != currentPID }
    }

    private func installTerminationSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                NSApplication.shared.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
