import Foundation

/// Typing data (learned words, bigrams, AI profile, config) must be readable only by the
/// user who typed it. Writes go through `write(_:to:)`; launch runs `lockDown(directory:)`
/// to fix files written by older versions with the default 0644 mode.
enum PrivateFiles {
    static let fileMode: Int16 = 0o600
    static let directoryMode: Int16 = 0o700

    /// Atomic write, then owner-only permissions. The parent folder is 0700 after launch,
    /// so the brief default-mode moment of the temporary file is not readable by others.
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try setMode(fileMode, at: url)
    }

    /// Folder → 0700; every regular file directly inside → 0600 when it is more open.
    /// Subfolders (e.g. LocalModels) are set to 0700 but their contents are left alone.
    @discardableResult
    static func lockDown(directory: URL) -> [String] {
        let fm = FileManager.default
        var changed: [String] = []
        guard fm.fileExists(atPath: directory.path) else { return changed }
        if mode(at: directory).map({ $0 & 0o077 != 0 }) ?? false {
            try? setMode(directoryMode, at: directory)
            changed.append(directory.lastPathComponent)
        }
        let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            let target: Int16 = values?.isDirectory == true ? directoryMode : fileMode
            guard let current = mode(at: item), current & 0o077 != 0 else { continue }
            try? setMode(target, at: item)
            changed.append(item.lastPathComponent)
        }
        return changed
    }

    static func mode(at url: URL) -> Int16? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.int16Value
    }

    private static func setMode(_ mode: Int16, at url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: url.path)
    }

    /// ~/Library/Application Support/MBoard
    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MBoard", isDirectory: true)
    }
}
