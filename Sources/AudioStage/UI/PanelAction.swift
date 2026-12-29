import Foundation

/// The one step that helps in the current situation. The panel shows at most one.
enum PanelAction: Equatable {
    case enableDevice
    case playOn(OutputDeviceInfo)
    case openPrivacySettings
    case reloadPlugin
    case useNoPlugin
    case chooseRoom
    case retrySave
    case useStereo
    case reconnect

    var title: String {
        switch self {
        case .enableDevice: return "Enable on This Device"
        case .playOn(let output): return "Play on \(output.name)"
        case .openPrivacySettings: return "Open Privacy Settings"
        case .reloadPlugin: return "Reload Plugin"
        case .useNoPlugin: return "Use No Plugin"
        case .chooseRoom: return "Choose Room"
        case .retrySave: return "Try Again"
        case .useStereo: return "Use Stereo"
        case .reconnect: return "Reconnect"
        }
    }
}
