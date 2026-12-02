import AppKit
import Foundation

/// Loads / persists `rewrite-config.json` (Application Support), seeding from bundled shipped defaults.
@MainActor
final class RewriteStore {
    static let shared = RewriteStore()

    let configURL: URL
    private(set) var config: RewriteConfig = .shippedDefault
    /// Bundle IDs confirmed this process session (browsers: every launch; others: first-use).
    private var sessionConfirmed = Set<String>()

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("rewrite-config.json")
        load()
    }

    func load() {
        ensureSeededFromBundle()
        guard let data = try? Data(contentsOf: configURL),
              let decoded = RewriteConfigLoader.decode(data) else {
            config = .shippedDefault
            return
        }
        config = decoded
        // One-shot migration: legacy WhatsApp/Notes allowlist → allow-all (empty list).
        if migrateLegacyAllowlistIfNeeded() {
            save(config)
        }
        AIUserLearner.ensurePrivateFilePermissions(at: configURL)
    }

    /// Pre-KEY-27 configs shipped a fixed host allowlist. Clear it so Rewrite works in all apps.
    @discardableResult
    private func migrateLegacyAllowlistIfNeeded() -> Bool {
        let key = "rewriteAllowAllAppsMigrated"
        if UserDefaults.standard.bool(forKey: key) { return false }
        UserDefaults.standard.set(true, forKey: key)
        guard !config.allowedBundleIDs.isEmpty else { return false }
        config.allowedBundleIDs = []
        return true
    }

    func save(_ cfg: RewriteConfig) {
        config = cfg
        guard let data = RewriteConfigLoader.encode(cfg) else { return }
        do {
            try data.write(to: configURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: configURL.path
            )
        } catch {
            try? data.write(to: configURL)
        }
    }

    private func ensureSeededFromBundle() {
        guard !FileManager.default.fileExists(atPath: configURL.path) else {
            AIUserLearner.ensurePrivateFilePermissions(at: configURL)
            return
        }
        if let url = Bundle.main.url(forResource: "rewrite-config", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           RewriteConfigLoader.decode(data) != nil {
            try? data.write(to: configURL, options: .atomic)
            AIUserLearner.ensurePrivateFilePermissions(at: configURL)
            return
        }
        if let data = RewriteConfigLoader.encode(RewriteConfig.shippedDefault) {
            try? data.write(to: configURL, options: .atomic)
            AIUserLearner.ensurePrivateFilePermissions(at: configURL)
        }
    }

    func rewriteBinding() -> RewriteHotkeyBinding {
        RewriteHotkeyBinding.parse(config.rewriteHotkey)
    }

    func undoBinding() -> RewriteHotkeyBinding {
        RewriteHotkeyBinding.parse(config.undoRewriteHotkey)
    }

    func needsConfirm(bundleID: String) -> Bool {
        if config.isBrowser(bundleID: bundleID) {
            return !sessionConfirmed.contains(bundleID)
        }
        // Non-browser apps: first-use confirm once per session (safety default).
        return !sessionConfirmed.contains(bundleID)
    }

    func markConfirmed(bundleID: String) {
        sessionConfirmed.insert(bundleID)
    }

    func clearSessionConfirmsForTesting() {
        sessionConfirmed.removeAll()
    }
}
