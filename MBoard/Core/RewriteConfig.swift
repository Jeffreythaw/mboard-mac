import Foundation

/// Power settings for AI Rewrite — shipped defaults live in `rewrite-config.json` (not a UI dashboard).
struct RewriteConfig: Codable, Equatable {
    var rewriteHotkey: String
    var undoRewriteHotkey: String
    var maxSourceScalars: Int
    var requestTimeoutSeconds: Double
    var maxTokens: Int
    /// Optional restrict list. **Empty = all apps** (ship default). Non-empty limits Rewrite
    /// to those bundle IDs only (power-user / future UI). Safety defaults stay elsewhere:
    /// digit/time masking, `@`/URL/path blocks, 500-scalar cap, browser confirm-every-session,
    /// first-use confirm for other apps, Tier A vs Tier B replace paths.
    var allowedBundleIDs: [String]
    /// Browser hosts require confirm-every-session in MVP-0.
    var browserBundleIDs: [String]
    /// Hosts where selection/substring replace is preferred Tier A (others still try A then B).
    var tierABundleIDs: [String]
    /// Optional Burmese register hint (MVP-1 polish; stored here for forward compat).
    var burmeseRegister: String?

    static let shippedDefault = RewriteConfig(
        rewriteHotkey: "ctrl+option+r",
        undoRewriteHotkey: "ctrl+option+z",
        maxSourceScalars: 500,
        requestTimeoutSeconds: 8,
        maxTokens: 400,
        allowedBundleIDs: [],
        browserBundleIDs: [
            "com.google.Chrome",
            "com.apple.Safari",
            "company.thebrowser.Browser",
            "com.brave.Browser",
            "com.microsoft.edgemac",
            "com.operasoftware.Opera",
        ],
        tierABundleIDs: [
            "net.whatsapp.WhatsApp",
            "com.apple.MobileSMS",
            "com.apple.Notes",
        ],
        burmeseRegister: nil
    )

    /// Empty allowlist ⇒ every app. Non-empty ⇒ only listed bundle IDs.
    func isAllowed(bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        if allowedBundleIDs.isEmpty { return true }
        return allowedBundleIDs.contains(bundleID)
    }

    func isBrowser(bundleID: String) -> Bool {
        browserBundleIDs.contains(bundleID)
    }

    func isTierA(bundleID: String) -> Bool {
        tierABundleIDs.contains(bundleID)
    }
}

/// Parsed hotkey binding from config strings like `ctrl+option+r`.
struct RewriteHotkeyBinding: Equatable {
    var control = false
    var option = false
    var shift = false
    var command = false
    /// Lowercased single Latin letter, or empty when unmatched.
    var key: String

    static func parse(_ spec: String) -> RewriteHotkeyBinding {
        var binding = RewriteHotkeyBinding(key: "")
        let parts = spec.lowercased().split(separator: "+").map(String.init)
        for part in parts {
            switch part {
            case "ctrl", "control", "⌃": binding.control = true
            case "option", "alt", "⌥": binding.option = true
            case "shift", "⇧": binding.shift = true
            case "cmd", "command", "⌘": binding.command = true
            default:
                if part.count == 1 { binding.key = part }
            }
        }
        return binding
    }

    func matches(flags: Set<String>, key: String) -> Bool {
        let wantControl = flags.contains("control")
        let wantOption = flags.contains("option")
        let wantShift = flags.contains("shift")
        let wantCommand = flags.contains("command")
        return control == wantControl
            && option == wantOption
            && shift == wantShift
            && command == wantCommand
            && self.key == key.lowercased()
    }

    var menuGlyph: String {
        var s = ""
        if control { s += "⌃" }
        if option { s += "⌥" }
        if shift { s += "⇧" }
        if command { s += "⌘" }
        s += key.uppercased()
        return s
    }
}

/// Pure range helper for Tier A caret-only snapshots (no IMK dependency).
enum RewriteDocumentSnapshot {
    /// Chat compose fields are short (full field). Long docs (Notes) take a window
    /// ending at the caret so the read stays within `maxScalars`.
    static func range(
        documentLength: Int,
        caretLocation: Int,
        maxScalars: Int
    ) -> NSRange {
        guard documentLength > 0, maxScalars > 0 else {
            return NSRange(location: 0, length: 0)
        }
        if documentLength <= maxScalars {
            return NSRange(location: 0, length: documentLength)
        }
        let caret = max(0, min(caretLocation, documentLength))
        let start = max(0, caret - maxScalars)
        return NSRange(location: start, length: min(maxScalars, documentLength - start))
    }
}

enum RewriteConfigLoader {
    static func decode(_ data: Data) -> RewriteConfig? {
        let dec = JSONDecoder()
        guard var cfg = try? dec.decode(RewriteConfig.self, from: data) else { return nil }
        if cfg.maxSourceScalars <= 0 { cfg.maxSourceScalars = RewriteConfig.shippedDefault.maxSourceScalars }
        if cfg.requestTimeoutSeconds <= 0 { cfg.requestTimeoutSeconds = RewriteConfig.shippedDefault.requestTimeoutSeconds }
        if cfg.maxTokens <= 0 { cfg.maxTokens = RewriteConfig.shippedDefault.maxTokens }
        // Empty allowlist means allow-all — do not refill from a legacy WhatsApp-only list.
        return cfg
    }

    static func encode(_ cfg: RewriteConfig) -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? enc.encode(cfg)
    }
}
