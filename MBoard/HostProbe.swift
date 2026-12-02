import AppKit
import InputMethodKit

/// Week-1 AI Rewrite host-matrix spike. Trigger with ⌃⌥P while MBoard is active.
/// Writes JSONL to ~/Library/Logs/MBoard/host-probe.jsonl — no network, no API keys.
///
/// Privacy: text previews are logged only when the selection is exactly the probe
/// marker (`⟦MBPROBE⟧`). Neighbor/caret window host reads are skipped otherwise,
/// so private drafts are not written to disk (Codex P2 / discussion_r4766369411).
@MainActor
enum HostProbe {
    private static let logDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MBoard", isDirectory: true)
    private static let logURL = logDir.appendingPathComponent("host-probe.jsonl")
    private static let marker = "⟦MBPROBE⟧"
    private static let replaced = "⟦MBOK⟧"
    private static let redacted = "[redacted]"

    static func run(
        client: IMKTextInput & NSObjectProtocol,
        compositionMarkedLength: Int,
        englishWord: String
    ) {
        var row: [String: Any] = [
            "ts": ISO8601DateFormatter().string(from: Date()),
            "bundleId": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown",
            "appName": NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown",
            "compositionMarkedLength": compositionMarkedLength,
            "englishWordUTF16": (englishWord as NSString).length,
            "englishWordScalars": englishWord.unicodeScalars.count
        ]

        let sel = client.selectedRange()
        row["selectedRange"] = rangeDict(sel)
        row["selectedRangeValid"] = sel.location != NSNotFound

        // length() — some hosts lie; still record.
        let docLen = client.length()
        row["documentLength"] = docLen

        // attributedSubstring — lengths / nil / marker equality always; previews only for marker.
        var isProbeSelection = false
        if sel.location != NSNotFound {
            let attr = client.attributedSubstring(from: sel)
            let plain = attr?.string
            isProbeSelection = (plain == marker)
            row["attrSubstringNil"] = attr == nil
            row["attrSubstringUTF16"] = (plain as NSString?)?.length ?? -1
            row["attrSubstringEqualsMarker"] = isProbeSelection
            row["attrSubstringPreview"] = safePreview(plain, allowPlain: isProbeSelection)

            // Neighbor / caret windows can contain private drafts — only read when
            // selection is exactly the probe marker (same gate as replace).
            if isProbeSelection {
                let neighborhoodLoc = max(0, Int(sel.location) - 8)
                let neighborhoodLen = min(Int(docLen > 0 ? docLen : 64), Int(sel.length) + 16)
                let neighRange = NSRange(location: neighborhoodLoc, length: max(0, neighborhoodLen))
                let neigh = client.attributedSubstring(from: neighRange)?.string
                row["neighborhoodPreview"] = safePreview(neigh, allowPlain: true)
            } else {
                row["neighborhoodPreview"] = redacted
                row["neighborHostReadSkipped"] = true
            }

            if sel.length == 0 {
                // Caret-only: do not scrape before/after text unless somehow marker
                // (impossible for len=0); record capability flags only.
                row["beforeCaretPreview"] = redacted
                row["afterCaretPreview"] = redacted
                row["caretWindowHostReadSkipped"] = true
            }
        } else {
            row["attrSubstringNil"] = true
            row["attrSubstringUTF16"] = -1
            row["attrSubstringPreview"] = ""
            row["attrSubstringEqualsMarker"] = false
        }

        // Marked-text ownership (what MBoard already tracks) — lengths only, no englishWord text.
        row["imeOwnsMarked"] = compositionMarkedLength > 0
        row["imeOwnsEnglishPrefix"] = !englishWord.isEmpty

        // Clipboard changeCount baseline (Tier B readiness — no pasteboard read of contents here)
        let pb = NSPasteboard.general
        row["pasteboardChangeCount"] = pb.changeCount

        // Replace reliability probe — only when selection exactly equals our marker.
        // Avoids mangling arbitrary drafts (UnimeType rule: no blind destructive write).
        var replaceResult = "skipped"
        var undoReadBack = "skipped"
        if isProbeSelection, sel.location != NSNotFound {
            client.insertText(replaced, replacementRange: sel)
            // Allow host to settle
            Thread.sleep(forTimeInterval: 0.05)
            let afterSel = client.selectedRange()
            row["afterReplaceSelectedRange"] = rangeDict(afterSel)

            // Prefer reading the original span length of `replaced`
            let checkRange: NSRange
            if afterSel.location != NSNotFound && afterSel.length > 0 {
                checkRange = afterSel
            } else if sel.location != NSNotFound {
                checkRange = NSRange(location: sel.location, length: (replaced as NSString).length)
            } else {
                checkRange = NSRange(location: NSNotFound, length: 0)
            }

            let afterText: String?
            if checkRange.location != NSNotFound {
                afterText = client.attributedSubstring(from: checkRange)?.string
            } else {
                afterText = nil
            }
            // After-replace preview: allow only known probe tokens; otherwise redact.
            let afterIsProbeToken = (afterText == replaced || afterText == marker)
            row["afterReplacePreview"] = safePreview(afterText, allowPlain: afterIsProbeToken)

            if afterText == replaced {
                replaceResult = "tierA_replace_ok"
                undoReadBack = "readable"
            } else if afterText?.contains(replaced) == true && afterText?.contains(marker) == true {
                replaceResult = "append_not_replace"
                undoReadBack = "partial"
            } else if afterText?.contains(replaced) == true {
                replaceResult = "inserted_range_uncertain"
                undoReadBack = "partial"
            } else {
                replaceResult = "replace_unverified"
                undoReadBack = "unreadable"
            }

            // Best-effort restore marker so the field is reusable
            if afterSel.location != NSNotFound, afterSel.length > 0 {
                client.insertText(marker, replacementRange: afterSel)
            } else if checkRange.location != NSNotFound, afterText == replaced {
                client.insertText(marker, replacementRange: checkRange)
            }
        } else if compositionMarkedLength > 0 {
            replaceResult = "use_marked_buffer_path"
            undoReadBack = "ime_owned_buffer"
        } else if !englishWord.isEmpty {
            replaceResult = "use_tracked_english_prefix"
            undoReadBack = "ime_owned_buffer"
        }

        row["replaceResult"] = replaceResult
        row["undoReadBack"] = undoReadBack
        row["tierHint"] = tierHint(
            selectedValid: sel.location != NSNotFound,
            attrOK: (row["attrSubstringUTF16"] as? Int ?? -1) >= 0 && row["attrSubstringNil"] as? Bool != true,
            replace: replaceResult,
            ownsMarked: compositionMarkedLength > 0 || !englishWord.isEmpty
        )
        row["probeSelectionOnlyLogging"] = true

        append(row)
        NSLog("[MBoard HostProbe] wrote row for %@", row["bundleId"] as? String ?? "?")
    }

    private static func tierHint(
        selectedValid: Bool,
        attrOK: Bool,
        replace: String,
        ownsMarked: Bool
    ) -> String {
        if replace == "tierA_replace_ok" { return "A_candidate" }
        if ownsMarked { return "A_via_marked_or_buffer" }
        if selectedValid && attrOK { return "A_if_replace_works_else_B" }
        if selectedValid { return "B_likely_selection_opaque" }
        return "B_or_fail_needs_clipboard"
    }

    private static func rangeDict(_ r: NSRange) -> [String: Any] {
        [
            "location": r.location == NSNotFound ? -1 : Int(r.location),
            "length": r.length == NSNotFound ? -1 : Int(r.length)
        ]
    }

    /// Log plaintext only for the explicit probe-marker path; otherwise redact.
    private static func safePreview(_ s: String?, allowPlain: Bool) -> String {
        guard let s else { return "" }
        guard allowPlain else { return redacted }
        let trimmed = s.replacingOccurrences(of: "\n", with: "\\n")
        if trimmed.count <= 48 { return trimmed }
        return String(trimmed.prefix(48)) + "…"
    }

    private static func append(_ row: [String: Any]) {
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        guard JSONSerialization.isValidJSONObject(row),
              let data = try? JSONSerialization.data(withJSONObject: row, options: []),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        if FileManager.default.fileExists(atPath: logURL.path) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            }
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}
