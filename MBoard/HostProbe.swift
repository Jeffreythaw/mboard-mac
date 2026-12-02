import AppKit
import InputMethodKit

/// Week-1 AI Rewrite host-matrix spike. Trigger with ⌃⌥P while MBoard is active.
/// Writes JSONL to ~/Library/Logs/MBoard/host-probe.jsonl — no network, no API keys.
@MainActor
enum HostProbe {
    private static let logDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MBoard", isDirectory: true)
    private static let logURL = logDir.appendingPathComponent("host-probe.jsonl")
    private static let marker = "⟦MBPROBE⟧"
    private static let replaced = "⟦MBOK⟧"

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

        // attributedSubstring / string around selection
        if sel.location != NSNotFound {
            let attr = client.attributedSubstring(from: sel)
            let plain = attr?.string
            row["attrSubstringNil"] = attr == nil
            row["attrSubstringUTF16"] = (plain as NSString?)?.length ?? -1
            row["attrSubstringPreview"] = preview(plain)
            row["attrSubstringEqualsMarker"] = plain == marker || plain?.contains(marker) == true

            // Slightly wider neighborhood for undo verify experiments
            let neighborhoodLoc = max(0, Int(sel.location) - 8)
            let neighborhoodLen = min(Int(docLen > 0 ? docLen : 64), Int(sel.length) + 16)
            let neighRange = NSRange(location: neighborhoodLoc, length: max(0, neighborhoodLen))
            let neigh = client.attributedSubstring(from: neighRange)?.string
            row["neighborhoodPreview"] = preview(neigh)

            // Chromium often reports caret (len=0) + length()==0; probe before-caret window anyway.
            if sel.length == 0 {
                let beforeLoc = max(0, Int(sel.location) - 32)
                let beforeLen = Int(sel.location) - beforeLoc
                if beforeLen > 0 {
                    let beforeRange = NSRange(location: beforeLoc, length: beforeLen)
                    let before = client.attributedSubstring(from: beforeRange)?.string
                    row["beforeCaretNil"] = before == nil
                    row["beforeCaretPreview"] = preview(before)
                }
                let afterRange = NSRange(location: Int(sel.location), length: 32)
                let after = client.attributedSubstring(from: afterRange)?.string
                row["afterCaretNil"] = after == nil
                row["afterCaretPreview"] = preview(after)
            }
        } else {
            row["attrSubstringNil"] = true
            row["attrSubstringUTF16"] = -1
        }

        // Marked-text ownership (what MBoard already tracks)
        row["imeOwnsMarked"] = compositionMarkedLength > 0
        row["imeOwnsEnglishPrefix"] = !englishWord.isEmpty

        // Clipboard changeCount baseline (Tier B readiness — no pasteboard read of contents here)
        let pb = NSPasteboard.general
        row["pasteboardChangeCount"] = pb.changeCount

        // Replace reliability probe — only when selection exactly equals our marker.
        // Avoids mangling arbitrary drafts (UnimeType rule: no blind destructive write).
        var replaceResult = "skipped"
        var undoReadBack = "skipped"
        if sel.location != NSNotFound,
           let plain = client.attributedSubstring(from: sel)?.string,
           plain == marker {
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
            row["afterReplacePreview"] = preview(afterText)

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
                // Try document-wide? Too risky. Record fail.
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

    private static func preview(_ s: String?) -> String {
        guard let s else { return "" }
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
