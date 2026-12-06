import Foundation

enum AutoGrammarApplyMode: String, Codable, Equatable {
    /// Replace the sentence automatically; ⌃⌥Z (undo hotkey) restores the original.
    case auto
    /// Show one row; Tab applies.
    case suggest
}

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
    /// persisted first-use confirm for other apps, deny-list for password managers / Keychain,
    /// Tier A vs Tier B replace paths.
    var allowedBundleIDs: [String]
    /// Hard deny list — always refused, even when `allowedBundleIDs` is empty (allow-all)
    /// or explicitly includes the id. Missing JSON key → shipped defaults.
    var deniedBundleIDs: [String]
    /// Browser hosts require confirm-every-session in MVP-0.
    var browserBundleIDs: [String]
    /// Hosts where selection/substring replace is preferred Tier A (others still try A then B).
    var tierABundleIDs: [String]
    /// Optional Burmese register hint (MVP-1 polish; stored here for forward compat).
    var burmeseRegister: String?
    /// Professional-axis Burmese register: `polite` (ပါတယ်, default) or `formal` (ပါသည်).
    /// Missing JSON key → `.polite`.
    var professionalRegister: ProfessionalRegister
    /// Prompt builder version: `2` = grammar-fix v2; `1` = legacy WhatsApp-style prompt (rollback).
    /// Missing JSON key → `2`.
    var rewritePromptVersion: Int
    /// Extra whole-term strings masked to reversible `{C#}` before the model sees the draft
    /// (names, workplaces, …). Case-insensitive; Unicode letter/digit boundaries (no `\b`).
    /// Missing JSON key → `[]`.
    var customMaskTerms: [String]

    // MARK: Auto Grammar (opt-in; every default is "nothing is sent")

    /// Master switch. Missing JSON key → `false`.
    var autoGrammarEnabled: Bool
    /// Apps where Auto Grammar may run. **Empty = no app** (stricter than Rewrite's allow-all).
    /// `deniedBundleIDs` still wins. Missing JSON key → `[]`.
    var autoGrammarAllowedBundleIDs: [String]
    /// Idle delay after a sentence terminator before the sentence is read and sent.
    var autoGrammarIdleMs: Int
    /// Hard cap on Auto Grammar requests per rolling minute.
    var autoGrammarMaxPerMinute: Int
    /// `auto` = replace automatically (⌃⌥Z undoes), `suggest` = one row, Tab applies.
    var autoGrammarApply: AutoGrammarApplyMode

    static let defaultAutoGrammarIdleMs = 2000
    static let defaultAutoGrammarMaxPerMinute = 6

    /// Verified macOS password-manager / Keychain / Passwords bundle IDs (local Info.plist
    /// or vendor/brew quit identifiers — not guessed).
    static let defaultDeniedBundleIDs: [String] = [
        "com.apple.keychainaccess",       // Keychain Access.app Info.plist
        "com.apple.Passwords",            // Passwords.app Info.plist (Sequoia+)
        "com.1password.1password",        // 1Password deploy docs / brew quit
        "com.bitwarden.desktop",          // Bitwarden brew quit / Info.plist
        "org.keepassxc.keepassxc",        // KeePassXC CMake + brew quit
        "com.nordsec.nordpass",           // NordPass brew quit
        "me.proton.pass.electron",        // Proton Pass brew Preferences id
    ]

    /// Exact pre-allow-all shipped allowlist (9 ids at fe579e4 / pre-KEY-27).
    static let legacyShippedAllowlist: [String] = [
        "net.whatsapp.WhatsApp",
        "com.apple.MobileSMS",
        "com.apple.Notes",
        "ru.keepcoder.Telegram",
        "com.google.Chrome",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac",
    ]

    static let shippedDefault = RewriteConfig(
        rewriteHotkey: "ctrl+option+r",
        undoRewriteHotkey: "ctrl+option+z",
        maxSourceScalars: 500,
        requestTimeoutSeconds: 8,
        maxTokens: 400,
        allowedBundleIDs: [],
        deniedBundleIDs: defaultDeniedBundleIDs,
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
        burmeseRegister: nil,
        professionalRegister: .polite,
        rewritePromptVersion: RewritePrompt.version,
        customMaskTerms: [],
        autoGrammarEnabled: false,
        autoGrammarAllowedBundleIDs: [],
        autoGrammarIdleMs: defaultAutoGrammarIdleMs,
        autoGrammarMaxPerMinute: defaultAutoGrammarMaxPerMinute,
        autoGrammarApply: .auto
    )

    enum CodingKeys: String, CodingKey {
        case rewriteHotkey
        case undoRewriteHotkey
        case maxSourceScalars
        case requestTimeoutSeconds
        case maxTokens
        case allowedBundleIDs
        case deniedBundleIDs
        case browserBundleIDs
        case tierABundleIDs
        case burmeseRegister
        case professionalRegister
        case rewritePromptVersion
        case customMaskTerms
        case autoGrammarEnabled
        case autoGrammarAllowedBundleIDs
        case autoGrammarIdleMs
        case autoGrammarMaxPerMinute
        case autoGrammarApply
    }

    init(
        rewriteHotkey: String,
        undoRewriteHotkey: String,
        maxSourceScalars: Int,
        requestTimeoutSeconds: Double,
        maxTokens: Int,
        allowedBundleIDs: [String],
        deniedBundleIDs: [String],
        browserBundleIDs: [String],
        tierABundleIDs: [String],
        burmeseRegister: String?,
        professionalRegister: ProfessionalRegister,
        rewritePromptVersion: Int,
        customMaskTerms: [String],
        autoGrammarEnabled: Bool = false,
        autoGrammarAllowedBundleIDs: [String] = [],
        autoGrammarIdleMs: Int = RewriteConfig.defaultAutoGrammarIdleMs,
        autoGrammarMaxPerMinute: Int = RewriteConfig.defaultAutoGrammarMaxPerMinute,
        autoGrammarApply: AutoGrammarApplyMode = .auto
    ) {
        self.rewriteHotkey = rewriteHotkey
        self.undoRewriteHotkey = undoRewriteHotkey
        self.maxSourceScalars = maxSourceScalars
        self.requestTimeoutSeconds = requestTimeoutSeconds
        self.maxTokens = maxTokens
        self.allowedBundleIDs = allowedBundleIDs
        self.deniedBundleIDs = deniedBundleIDs
        self.browserBundleIDs = browserBundleIDs
        self.tierABundleIDs = tierABundleIDs
        self.burmeseRegister = burmeseRegister
        self.professionalRegister = professionalRegister
        self.rewritePromptVersion = rewritePromptVersion
        self.customMaskTerms = customMaskTerms
        self.autoGrammarEnabled = autoGrammarEnabled
        self.autoGrammarAllowedBundleIDs = autoGrammarAllowedBundleIDs
        self.autoGrammarIdleMs = autoGrammarIdleMs
        self.autoGrammarMaxPerMinute = autoGrammarMaxPerMinute
        self.autoGrammarApply = autoGrammarApply
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rewriteHotkey = try c.decode(String.self, forKey: .rewriteHotkey)
        undoRewriteHotkey = try c.decode(String.self, forKey: .undoRewriteHotkey)
        maxSourceScalars = try c.decode(Int.self, forKey: .maxSourceScalars)
        requestTimeoutSeconds = try c.decode(Double.self, forKey: .requestTimeoutSeconds)
        maxTokens = try c.decode(Int.self, forKey: .maxTokens)
        allowedBundleIDs = try c.decode([String].self, forKey: .allowedBundleIDs)
        // Missing key → shipped deny defaults (backward compatible with pre-KEY-30 JSON).
        deniedBundleIDs = try c.decodeIfPresent([String].self, forKey: .deniedBundleIDs)
            ?? Self.defaultDeniedBundleIDs
        browserBundleIDs = try c.decode([String].self, forKey: .browserBundleIDs)
        tierABundleIDs = try c.decode([String].self, forKey: .tierABundleIDs)
        burmeseRegister = try c.decodeIfPresent(String.self, forKey: .burmeseRegister)
        // Missing key → polite everyday chat register.
        if let raw = try c.decodeIfPresent(String.self, forKey: .professionalRegister),
           let parsed = ProfessionalRegister(rawValue: raw) {
            professionalRegister = parsed
        } else {
            professionalRegister = .polite
        }
        // Missing / invalid → current prompt version.
        let version = try c.decodeIfPresent(Int.self, forKey: .rewritePromptVersion) ?? RewritePrompt.version
        rewritePromptVersion = version > 0 ? version : RewritePrompt.version
        // Missing key → empty list (backward compatible with pre-customMaskTerms JSON).
        customMaskTerms = try c.decodeIfPresent([String].self, forKey: .customMaskTerms) ?? []
        // Auto Grammar: every missing key falls back to the safe, nothing-sent default.
        autoGrammarEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoGrammarEnabled) ?? false
        autoGrammarAllowedBundleIDs = try c.decodeIfPresent([String].self, forKey: .autoGrammarAllowedBundleIDs) ?? []
        let idle = try c.decodeIfPresent(Int.self, forKey: .autoGrammarIdleMs) ?? Self.defaultAutoGrammarIdleMs
        autoGrammarIdleMs = min(10_000, max(400, idle))
        let perMinute = try c.decodeIfPresent(Int.self, forKey: .autoGrammarMaxPerMinute) ?? Self.defaultAutoGrammarMaxPerMinute
        autoGrammarMaxPerMinute = min(30, max(0, perMinute))
        if let raw = try c.decodeIfPresent(String.self, forKey: .autoGrammarApply),
           let mode = AutoGrammarApplyMode(rawValue: raw) {
            autoGrammarApply = mode
        } else {
            autoGrammarApply = .auto
        }
    }

    /// Denied always wins. Empty allowlist ⇒ every non-denied app. Non-empty ⇒ only listed
    /// (and still not denied). Empty bundle id is never allowed.
    func isAllowed(bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        if deniedBundleIDs.contains(bundleID) { return false }
        if allowedBundleIDs.isEmpty { return true }
        return allowedBundleIDs.contains(bundleID)
    }

    /// Auto Grammar: enabled, not denied, and explicitly listed. Empty allowlist ⇒ nowhere.
    func isAutoGrammarAllowed(bundleID: String) -> Bool {
        guard autoGrammarEnabled, !bundleID.isEmpty else { return false }
        if deniedBundleIDs.contains(bundleID) { return false }
        return autoGrammarAllowedBundleIDs.contains(bundleID)
    }

    func isBrowser(bundleID: String) -> Bool {
        browserBundleIDs.contains(bundleID)
    }

    func isTierA(bundleID: String) -> Bool {
        tierABundleIDs.contains(bundleID)
    }
}

/// Pure allowlist migration helper (Foundation-only — covered by `RewriteTests`).
enum RewriteAllowlistMigration {
    /// Clear only when the list is **exactly** the 9 pre-allow-all shipped ids (order-insensitive).
    /// Custom lists and already-empty allow-all are preserved.
    static func shouldClearLegacyAllowlist(_ allowedBundleIDs: [String]) -> Bool {
        Set(allowedBundleIDs) == Set(RewriteConfig.legacyShippedAllowlist)
    }
}

/// Short app label for Rewrite confirm rows (fallback: last bundle-id component).
enum RewriteAppNaming {
    static func shortAppName(_ bundleID: String) -> String {
        switch bundleID {
        case "net.whatsapp.WhatsApp": return "WhatsApp"
        case "com.apple.MobileSMS": return "Messages"
        case "com.apple.Notes": return "Notes"
        case "ru.keepcoder.Telegram": return "Telegram"
        case "com.google.Chrome": return "Chrome"
        case "com.apple.Safari": return "Safari"
        case "company.thebrowser.Browser": return "Arc"
        case "com.brave.Browser": return "Brave"
        case "com.microsoft.edgemac": return "Edge"
        case "com.operasoftware.Opera": return "Opera"
        case "com.apple.mail": return "Mail"
        case "com.apple.TextEdit": return "TextEdit"
        case "com.anthropic.claudefordesktop": return "Claude"
        case "com.tinyspeck.slackmacgap": return "Slack"
        case "com.microsoft.Word": return "Word"
        case "org.mozilla.thunderbird": return "Thunderbird"
        case "com.apple.keychainaccess": return "Keychain Access"
        case "com.apple.Passwords": return "Passwords"
        case "com.1password.1password": return "1Password"
        case "com.bitwarden.desktop": return "Bitwarden"
        case "org.keepassxc.keepassxc": return "KeePassXC"
        case "com.nordsec.nordpass": return "NordPass"
        case "me.proton.pass.electron": return "Proton Pass"
        default:
            return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        }
    }
}

/// Pure confirm-policy helper (session vs persisted). AppKit `RewriteStore` owns storage.
enum RewriteConfirmPolicy {
    /// Browsers: every process session. Non-browsers: once persisted (survives relaunch).
    static func needsConfirm(
        bundleID: String,
        isBrowser: Bool,
        sessionConfirmed: Set<String>,
        persistedConfirmed: Set<String>
    ) -> Bool {
        guard !bundleID.isEmpty else { return true }
        if isBrowser {
            return !sessionConfirmed.contains(bundleID)
        }
        return !persistedConfirmed.contains(bundleID)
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
        // Missing deniedBundleIDs / customMaskTerms already filled by Decode (decodeIfPresent → defaults).
        return cfg
    }

    static func encode(_ cfg: RewriteConfig) -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? enc.encode(cfg)
    }
}
