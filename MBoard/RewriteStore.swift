import AppKit
import Foundation

/// Loads / persists `rewrite-config.json` (Application Support), seeding from bundled shipped defaults.
@MainActor
final class RewriteStore {
    static let shared = RewriteStore()

    static let allowAllMigrationKey = "rewriteAllowAllAppsMigrated"
    static let confirmedBundleIDsKey = "rewriteConfirmedBundleIDs"

    let configURL: URL
    private(set) var config: RewriteConfig = .shippedDefault
    /// Bundle IDs confirmed this process session (browsers: every launch).
    private var sessionConfirmed = Set<String>()
    /// Non-browser apps confirmed across launches.
    private var persistedConfirmed = Set<String>()

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("rewrite-config.json")
        loadPersistedConfirms()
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
        // One-shot migration: legacy 9-id allowlist → allow-all (empty list). Custom lists kept.
        if migrateLegacyAllowlistIfNeeded() {
            save(config)
        }
        AIUserLearner.ensurePrivateFilePermissions(at: configURL)
    }

    /// Pre-KEY-27 configs shipped a fixed 9-id host allowlist. Clear **only** that exact set
    /// so Rewrite works in all apps; leave any custom restrict list alone.
    @discardableResult
    func migrateLegacyAllowlistIfNeeded() -> Bool {
        let key = Self.allowAllMigrationKey
        if UserDefaults.standard.bool(forKey: key) { return false }
        UserDefaults.standard.set(true, forKey: key)
        guard RewriteAllowlistMigration.shouldClearLegacyAllowlist(config.allowedBundleIDs) else {
            return false
        }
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
        RewriteConfirmPolicy.needsConfirm(
            bundleID: bundleID,
            isBrowser: config.isBrowser(bundleID: bundleID),
            sessionConfirmed: sessionConfirmed,
            persistedConfirmed: persistedConfirmed
        )
    }

    func markConfirmed(bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if config.isBrowser(bundleID: bundleID) {
            sessionConfirmed.insert(bundleID)
            return
        }
        persistedConfirmed.insert(bundleID)
        persistConfirmedBundleIDs()
    }

    /// Menu: **Reset Rewrite App Permissions** — clears persisted non-browser confirms
    /// (and this-session browser confirms).
    func resetAppPermissions() {
        sessionConfirmed.removeAll()
        persistedConfirmed.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.confirmedBundleIDsKey)
    }

    func clearSessionConfirmsForTesting() {
        sessionConfirmed.removeAll()
    }

    func clearPersistedConfirmsForTesting() {
        persistedConfirmed.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.confirmedBundleIDsKey)
    }

    private func loadPersistedConfirms() {
        let raw = UserDefaults.standard.stringArray(forKey: Self.confirmedBundleIDsKey) ?? []
        persistedConfirmed = Set(raw)
    }

    private func persistConfirmedBundleIDs() {
        UserDefaults.standard.set(Array(persistedConfirmed).sorted(), forKey: Self.confirmedBundleIDsKey)
    }
}
