import AppKit
import CoreAudio
import Foundation

struct AudioProcessInfo: Sendable, Equatable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
}

struct SelectableAppInfo: Sendable, Equatable, Identifiable {
    var id: String { bundleID }
    let bundleID: String
    let displayName: String
    let isRunning: Bool
    let isPlayingAudio: Bool
    let isSelected: Bool
}

enum AudioSourceCatalog {
    static let appleMusicBundleID = "com.apple.Music"

    /// Known voice / video conferencing processes excluded when `Exclude Calls` is enabled.
    static let callAppBundleIDs: Set<String> = [
        "com.apple.FaceTime",
        "com.apple.TelephonyUtilities",
        "com.apple.avconferenced",
        "us.zoom.xos",
        "com.microsoft.teams",
        "com.microsoft.teams2",
        "com.tencent.meeting",
        "com.cisco.webexmeetingsapp",
        "Cisco-Systems.Spark",
        "com.hnc.Discord",
        "com.tinyspeck.slackmacgap",
        "com.skype.skype",
        "ru.keepcoder.Telegram",
        "com.larksuite.Lark",
        "com.electron.lark",
        "com.alibaba.DingTalkMac"
    ]

    /// Background macOS audio daemons / chimes that should not hijack sample-rate arbitration
    /// or prematurely wake AudioStage from standby.
    static let nonArbitratingSystemBundleIDs: Set<String> = [
        "systemsoundserverd",
        "com.apple.PowerChime",
        "com.apple.controlcenter",
        "com.apple.SiriNCService",
        "com.apple.assistantd",
        "com.apple.CoreSpeech",
        "com.apple.corespeechd_system",
        "com.apple.accessibility.heard",
        "com.apple.universalaccessd",
        "com.apple.audiomxd",
        "com.apple.mediaremoted",
        "com.apple.cloudpaird",
        "com.apple.cmio.ContinuityCaptureAgent"
    ]

    /// Media & browser apps prioritized at the top of the `Source ▸` submenu when running.
    static let preferredMediaBundleOrder: [String] = [
        "com.apple.Music",
        "com.firecore.infuse",
        "com.colliderli.iina",
        "com.apple.TV",
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "com.spotify.client",
        "com.apple.QuickTimePlayerX",
        "org.videolan.vlc"
    ]

    /// Fallback display names for saved bundle IDs that are not currently running.
    static let knownDisplayNames: [String: String] = [
        "com.apple.Music": "Music",
        "com.firecore.infuse": "Infuse",
        "com.colliderli.iina": "IINA",
        "com.apple.TV": "TV",
        "com.apple.Safari": "Safari",
        "com.google.Chrome": "Google Chrome",
        "company.thebrowser.Browser": "Arc",
        "org.mozilla.firefox": "Firefox",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.brave.Browser": "Brave Browser",
        "com.spotify.client": "Spotify",
        "com.apple.QuickTimePlayerX": "QuickTime Player",
        "org.videolan.vlc": "VLC"
    ]

    /// Maps a user-facing app bundle ID to any helper audio processes it spawns (e.g., Safari -> WebKit.GPU).
    static func processMatchesApp(processBundleID: String, appBundleID: String) -> Bool {
        guard !processBundleID.isEmpty, !appBundleID.isEmpty else { return false }
        if processBundleID == appBundleID {
            return true
        }
        if processBundleID.hasPrefix(appBundleID + ".") {
            return true
        }
        if appBundleID == "com.apple.Safari",
           (processBundleID == "com.apple.WebKit.GPU" || processBundleID.hasPrefix("com.apple.WebKit."))
        {
            return true
        }
        if appBundleID == "com.tencent.xinWeChat",
           processBundleID.hasPrefix("com.tencent.flue.WeChat")
        {
            return true
        }
        return false
    }

    static func isCallProcess(_ process: AudioProcessInfo) -> Bool {
        guard !process.bundleID.isEmpty else { return false }
        for callID in callAppBundleIDs {
            if process.bundleID == callID || process.bundleID.hasPrefix(callID + ".") {
                return true
            }
        }
        return false
    }

    static func isSelfProcess(_ process: AudioProcessInfo) -> Bool {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        if process.pid == selfPID {
            return true
        }
        if let selfBundleID = Bundle.main.bundleIdentifier,
           !selfBundleID.isEmpty,
           process.bundleID == selfBundleID
        {
            return true
        }
        return false
    }

    /// Resolves the exact list of Core Audio process ObjectIDs to exclude in `All System Audio` mode.
    /// CRITICAL: Must ALWAYS exclude AudioStage's own Core Audio process ObjectID!
    /// Otherwise `CATapMuteBehavior.muted` causes `coreaudiod` to add a muter to AudioStage itself,
    /// silencing our own Aggregate Device output.
    static func excludedProcessObjectIDs(
        excludeCalls: Bool,
        processes: [AudioProcessInfo]
    ) -> [AudioObjectID] {
        var excluded = Set<AudioObjectID>()
        let selfPID = ProcessInfo.processInfo.processIdentifier
        if let selfObj = CoreAudioHelpers.getProcessObjectID(forPID: selfPID) {
            excluded.insert(selfObj)
        }
        for proc in processes {
            if isSelfProcess(proc) {
                excluded.insert(proc.objectID)
            } else if excludeCalls && isCallProcess(proc) {
                excluded.insert(proc.objectID)
            }
        }
        return excluded.sorted()
    }

    /// Resolves all matching Core Audio process ObjectIDs for `Selected Apps` mode.
    static func includedProcessObjectIDs(
        selectedBundleIDs: Set<String>,
        processes: [AudioProcessInfo]
    ) -> [AudioObjectID] {
        guard !selectedBundleIDs.isEmpty else { return [] }
        var included = Set<AudioObjectID>()
        for proc in processes {
            if isSelfProcess(proc) { continue }
            if selectedBundleIDs.contains(where: { processMatchesApp(processBundleID: proc.bundleID, appBundleID: $0) }) {
                included.insert(proc.objectID)
            }
        }
        return included.sorted()
    }

    /// Returns true if Apple Music is part of the user's current audio source scope.
    static func includesAppleMusic(
        sourceMode: AudioSourceMode,
        selectedBundleIDs: Set<String>
    ) -> Bool {
        switch sourceMode {
        case .allSystemAudio:
            return true
        case .selectedApps:
            return selectedBundleIDs.contains(appleMusicBundleID)
        case .atmos714:
            return true
        }
    }

    /// Returns whether any targeted user audio process is actively outputting audio right now,
    /// along with whether Apple Music specifically is outputting audio.
    static func evaluateAudioActivity(
        sourceMode: AudioSourceMode,
        excludeCalls: Bool,
        selectedBundleIDs: Set<String>,
        processes: [AudioProcessInfo]
    ) -> (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool) {
        var anyTarget = false
        var musicActive = false
        var otherActive = false

        for proc in processes {
            guard proc.isRunningOutput else { continue }
            if isSelfProcess(proc) { continue }

            switch sourceMode {
            case .allSystemAudio:
                if excludeCalls && isCallProcess(proc) { continue }
                if nonArbitratingSystemBundleIDs.contains(proc.bundleID) { continue }
                anyTarget = true
                if proc.bundleID == appleMusicBundleID {
                    musicActive = true
                } else {
                    otherActive = true
                }

            case .selectedApps:
                let matched = selectedBundleIDs.contains {
                    processMatchesApp(processBundleID: proc.bundleID, appBundleID: $0)
                }
                guard matched else { continue }
                anyTarget = true
                if proc.bundleID == appleMusicBundleID {
                    musicActive = true
                } else {
                    otherActive = true
                }

            case .atmos714:
                if nonArbitratingSystemBundleIDs.contains(proc.bundleID) { continue }
                anyTarget = true
                if proc.bundleID == appleMusicBundleID {
                    musicActive = true
                } else {
                    otherActive = true
                }
            }
        }

        return (anyTarget, musicActive, otherActive)
    }

    /// Builds a clean, sorted list of user-facing apps for the `Source ▸` submenu.
    @MainActor
    static func selectableApps(
        selectedBundleIDs: Set<String>,
        processes: [AudioProcessInfo]
    ) -> [SelectableAppInfo] {
        let selfBundleID = Bundle.main.bundleIdentifier
        let runningRegularApps = NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  !bid.isEmpty,
                  bid != selfBundleID
            else {
                return false
            }
            return true
        }

        var runningByBundleID: [String: NSRunningApplication] = [:]
        for app in runningRegularApps {
            if let bid = app.bundleIdentifier {
                runningByBundleID[bid] = app
            }
        }

        var candidateBundleIDs = Set<String>()
        // Always include currently selected apps so users can uncheck them even if closed.
        candidateBundleIDs.formUnion(selectedBundleIDs)
        // Always include running media/browser apps from our preferred list.
        for preferredID in preferredMediaBundleOrder where runningByBundleID[preferredID] != nil {
            candidateBundleIDs.insert(preferredID)
        }
        // Include any other running regular app that currently has a Core Audio process.
        for (bid, _) in runningByBundleID {
            let hasAudioProc = processes.contains { processMatchesApp(processBundleID: $0.bundleID, appBundleID: bid) }
            if hasAudioProc {
                candidateBundleIDs.insert(bid)
            }
        }

        var items: [SelectableAppInfo] = candidateBundleIDs.map { bid in
            let runningApp = runningByBundleID[bid]
            let displayName = runningApp?.localizedName
                ?? knownDisplayNames[bid]
                ?? bid.split(separator: ".").last.map(String.init)
                ?? bid
            let isPlaying = processes.contains {
                $0.isRunningOutput && processMatchesApp(processBundleID: $0.bundleID, appBundleID: bid)
            }
            return SelectableAppInfo(
                bundleID: bid,
                displayName: displayName,
                isRunning: runningApp != nil,
                isPlayingAudio: isPlaying,
                isSelected: selectedBundleIDs.contains(bid)
            )
        }

        items.sort { lhs, rhs in
            if lhs.isPlayingAudio != rhs.isPlayingAudio {
                return lhs.isPlayingAudio
            }
            let lhsIdx = preferredMediaBundleOrder.firstIndex(of: lhs.bundleID) ?? Int.max
            let rhsIdx = preferredMediaBundleOrder.firstIndex(of: rhs.bundleID) ?? Int.max
            if lhsIdx != rhsIdx {
                return lhsIdx < rhsIdx
            }
            if lhs.isRunning != rhs.isRunning {
                return lhs.isRunning
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        return items
    }
}
