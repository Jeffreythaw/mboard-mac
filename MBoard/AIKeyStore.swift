import Foundation
import Security

/// Keeps AI API keys in the user's login Keychain instead of plaintext `ai-config.json`.
///
/// Flow: the user still pastes keys into `ai-config.json` ("Configure AI Key…"). The next
/// `loadConfig()` moves them into the Keychain and blanks them in the file. Keys are read
/// from the Keychain once and cached in memory, so typing never touches the Keychain.
///
/// MBoard is ad-hoc signed, so macOS may ask once after each update whether MBoard may
/// read the item ("Always Allow" stops it until the next update).
enum AIKeyStore {
    private static let service = "com.jeffreythaw.inputmethod.MBoard.ai-keys"
    private static let account = "apiKeys"
    private static let lock = NSLock()
    private static var cached: [String]?

    /// Bare test binaries have no bundle id; keep them off the real Keychain.
    static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    /// Keys stored in the Keychain (cached after the first read). Empty when none.
    static func load() -> [String] {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        guard isAvailable else { cached = []; return [] }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let keys = try? JSONDecoder().decode([String].self, from: data) else {
            if status != errSecItemNotFound {
                NSLog("MBoard AIKeyStore: Keychain read status \(status)")
            }
            // Don't cache a transient failure (e.g. user clicked Deny); retry next time.
            if status == errSecItemNotFound { cached = [] }
            return []
        }
        cached = keys
        return keys
    }

    /// Replaces the stored keys. Returns false if the Keychain write failed.
    @discardableResult
    static func save(_ keys: [String]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard isAvailable, let data = try? JSONEncoder().encode(keys) else { return false }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        var status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "MBoard AI API keys"
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            NSLog("MBoard AIKeyStore: Keychain write status \(status)")
            return false
        }
        cached = keys
        return true
    }

    /// Deletes the stored keys.
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        cached = []
        guard isAvailable else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
