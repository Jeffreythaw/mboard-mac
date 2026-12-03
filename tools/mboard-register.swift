import Carbon
import CoreFoundation
import Darwin

/// Tiny install-time helper: register MBoard, enable parent + modes once if needed, select Burmese.
/// Uses Carbon / Core Foundation only (no AppKit, no UserDefaults).
///
/// Usage:
///   mboard-register <path-to-MBoard.app>
///   mboard-register --probe <input-source-id>
///
/// Exit 0 on success; non-zero on hard failure. `--probe` exits 0 when the id exists
/// in the include-disabled TIS list, else 1.

private func sourceID(_ src: TISInputSource) -> String? {
    guard let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
}

private func enabledCount(for id: String) -> Int {
    let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    return enabled.filter { sourceID($0) == id }.count
}

private func firstSource(id: String) -> TISInputSource? {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
    return list.first
}

private func probe(id: String) -> Int32 {
    if firstSource(id: id) != nil {
        fputs("probe: found \(id)\n", stdout)
        return 0
    }
    fputs("probe: missing \(id)\n", stdout)
    return 1
}

private func registerAndEnable(appPath: String) -> Int32 {
    let appURL = CFURLCreateWithFileSystemPath(
        kCFAllocatorDefault,
        appPath as CFString,
        CFURLPathStyle.cfurlposixPathStyle,
        true
    )
    guard let appURL else {
        fputs("error: invalid app path \(appPath)\n", stderr)
        return 2
    }

    let regStatus = TISRegisterInputSource(appURL)
    fputs("TISRegisterInputSource status: \(regStatus)\n", stdout)

    let ids = [
        "com.jeffreythaw.inputmethod.MBoard",
        "com.jeffreythaw.inputmethod.MBoard.Burmese",
        "com.jeffreythaw.inputmethod.MBoard.English",
    ]

    var burmeseMode: TISInputSource?
    var missing = false

    for id in ids {
        let already = enabledCount(for: id)
        if already > 0 {
            fputs("TISEnableInputSource(\(id)) already enabled (count=\(already)) — skipped\n", stdout)
            if id.hasSuffix(".Burmese"), let src = firstSource(id: id) {
                burmeseMode = src
            }
            continue
        }
        guard let source = firstSource(id: id) else {
            fputs("TISEnableInputSource(\(id)) — source not found yet\n", stdout)
            missing = true
            continue
        }
        let st = TISEnableInputSource(source)
        fputs("TISEnableInputSource(\(id)) status: \(st) (enabledNow=\(enabledCount(for: id)))\n", stdout)
        if id.hasSuffix(".Burmese") {
            burmeseMode = source
        }
    }

    // Collapse accidental multi-enables: keep first enabled instance, disable extras.
    for id in ids where id.hasSuffix(".Burmese") || id.hasSuffix(".English") {
        let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        let matches = enabled.filter { sourceID($0) == id }
        if matches.count > 1 {
            for extra in matches.dropFirst() {
                let st = TISDisableInputSource(extra)
                fputs("TISDisableInputSource(extra \(id)) status: \(st)\n", stdout)
            }
            fputs("deduped \(id) → enabledCount=\(enabledCount(for: id))\n", stdout)
        }
    }

    if let burmeseMode {
        let st = TISSelectInputSource(burmeseMode)
        fputs("TISSelectInputSource(Burmese) status: \(st)\n", stdout)
    } else {
        fputs("TISSelectInputSource(Burmese) — mode unavailable\n", stdout)
        missing = true
    }

    return missing ? 3 : 0
}

private func usage() {
    fputs("usage: mboard-register <path-to-MBoard.app>\n", stderr)
    fputs("       mboard-register --probe <input-source-id>\n", stderr)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    usage()
    exit(64)
}

if args[1] == "--probe" {
    guard args.count >= 3 else {
        usage()
        exit(64)
    }
    exit(probe(id: args[2]))
}

exit(registerAndEnable(appPath: args[1]))
