import Foundation

/// Typing-data files are owner-only (0600) and the MBoard folder is 0700.
@main struct PrivateFilesTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("mboard-private-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try! fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let old = dir.appendingPathComponent("learned-words.json")
        try! Data("{}".utf8).write(to: old)
        try! fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.path)
        let models = dir.appendingPathComponent("LocalModels", isDirectory: true)
        try! fm.createDirectory(at: models, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let model = models.appendingPathComponent("model.bin")
        try! Data([1]).write(to: model)
        try! fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: model.path)

        let changed = PrivateFiles.lockDown(directory: dir)
        check("folder 0700", PrivateFiles.mode(at: dir) == 0o700, String(PrivateFiles.mode(at: dir) ?? 0, radix: 8))
        check("old 0644 file fixed to 0600", PrivateFiles.mode(at: old) == 0o600)
        check("subfolder 0700", PrivateFiles.mode(at: models) == 0o700)
        check("subfolder contents untouched", PrivateFiles.mode(at: model) == 0o644)
        check("reports what changed", Set(changed) == [dir.lastPathComponent, "learned-words.json", "LocalModels"], "\(changed)")
        check("second run changes nothing", PrivateFiles.lockDown(directory: dir).isEmpty)

        let fresh = dir.appendingPathComponent("learned-bigrams.json")
        try! PrivateFiles.write(Data("[]".utf8), to: fresh)
        check("new file written 0600", PrivateFiles.mode(at: fresh) == 0o600)
        try! PrivateFiles.write(Data("[1]".utf8), to: fresh)
        check("rewrite stays 0600", PrivateFiles.mode(at: fresh) == 0o600)
        check("missing folder is a no-op", PrivateFiles.lockDown(directory: dir.appendingPathComponent("nope")).isEmpty)

        print(fails == 0 ? "All private file tests passed" : "\(fails) private file test(s) failed")
        exit(fails == 0 ? 0 : 1)
    }
}
