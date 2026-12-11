import Carbon
import Foundation

/// After the in-app updater replaces MBoard.app, macOS can drop the input source from
/// System Settings → Keyboard → Input Sources (the updater used to leave users to re-enable
/// it by hand). The updater sets `pendingKey`; the next launch of the new build registers
/// itself and enables only the MBoard ids that are not already enabled, mirroring
/// `tools/mboard-register.swift`. It never selects a source and never re-enables an id that
/// is already on, so a user who turned a mode off on purpose before updating is not
/// overridden unless macOS dropped it during the update.
enum PostUpdateRegistrar {
    static let pendingKey = "postUpdateRegisterPending"

    static let ids = [
        "com.jeffreythaw.inputmethod.MBoard",
        "com.jeffreythaw.inputmethod.MBoard.Burmese",
        "com.jeffreythaw.inputmethod.MBoard.English",
    ]

    /// Called by the updater just before it hands off to the detached install script.
    /// Records which ids were enabled so the new build restores exactly those.
    static func markPending() {
        let enabled = ids.filter { enabledCount(for: $0) > 0 }
        UserDefaults.standard.set(enabled, forKey: pendingKey)
    }

    /// Called once at launch. No-op unless the updater asked for it.
    static func runIfPending(bundleURL: URL = Bundle.main.bundleURL) {
        let defaults = UserDefaults.standard
        guard let wanted = defaults.stringArray(forKey: pendingKey) else { return }
        defaults.removeObject(forKey: pendingKey)

        let status = TISRegisterInputSource(bundleURL as CFURL)
        NSLog("MBoard post-update: TISRegisterInputSource status \(status)")

        // Retry briefly: TIS can take a moment to list a freshly registered bundle.
        restore(wanted: wanted, attemptsLeft: 10)
    }

    private static func restore(wanted: [String], attemptsLeft: Int) {
        var missing: [String] = []
        for id in wanted where enabledCount(for: id) == 0 {
            guard let source = firstSource(id: id) else {
                missing.append(id)
                continue
            }
            let st = TISEnableInputSource(source)
            NSLog("MBoard post-update: TISEnableInputSource(\(id)) status \(st)")
        }
        guard !missing.isEmpty, attemptsLeft > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            restore(wanted: missing, attemptsLeft: attemptsLeft - 1)
        }
    }

    private static func sourceID(_ src: TISInputSource) -> String? {
        guard let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private static func enabledCount(for id: String) -> Int {
        let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return enabled.filter { sourceID($0) == id }.count
    }

    private static func firstSource(id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.first
    }
}
