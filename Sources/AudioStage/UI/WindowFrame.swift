import AppKit

/// Keeps a window's place across launches. AppKit's own autosave also stores how the window was
/// tiled, and after a relaunch the system tiles it anew without its neighbours, over the whole
/// screen. Only the frame is kept here, under the name the autosave used.
@MainActor
struct WindowFrame {
    let key: String
    var defaults = UserDefaults.standard

    init(_ name: String, defaults: UserDefaults = .standard) {
        key = "NSWindow Frame " + name
        self.defaults = defaults
    }

    /// To be called before the window goes: a tiled one changes once it or its neighbour is gone.
    func save(_ window: NSWindow?) {
        guard let window, window.isVisible || window.isMiniaturized else { return }
        store(window)
    }

    func store(_ window: NSWindow) {
        defaults.set(Self.plain(window.frameDescriptor), forKey: key)
    }

    /// False when nothing was saved yet.
    @discardableResult
    func restore(_ window: NSWindow) -> Bool {
        guard let saved = defaults.string(forKey: key) else { return false }
        window.setFrame(from: Self.plain(saved))
        return true
    }

    /// The numbers of a frame descriptor, without the tiling that may follow them.
    private static func plain(_ descriptor: String) -> String {
        String(descriptor.prefix { $0 != "{" })
    }
}
