import Foundation

/// Only the current segment belongs to the keyboard. The caller discards
/// ownership at syllable boundaries and on external edits.
struct BurmeseComposition {
    private static let unboundE = "\u{200C}ေ"
    private(set) var text = ""

    var isEmpty: Bool { text.isEmpty }
    var isSingleBase: Bool {
        text.unicodeScalars.count == 1 && text.unicodeScalars.first.map(Self.isBase) == true
    }

    static func canCompose(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first else { return false }
        return (0x1000...0x103F).contains(first.value) || (0x1050...0x1059).contains(first.value)
    }

    func startsNewSegment(_ key: String) -> Bool {
        guard !text.isEmpty else { return false }
        if key == "ေ" { return text.unicodeScalars.last != "္" }
        guard key.unicodeScalars.first.map(Self.isBase) == true else { return false }
        return text != Self.unboundE && text.unicodeScalars.last != "္"
            && !text.unicodeScalars.suffix(2).elementsEqual("္ေ".unicodeScalars)
    }

    private static func isBase(_ scalar: Unicode.Scalar) -> Bool {
        return (0x1000...0x102A).contains(scalar.value) || scalar.value == 0x103F
    }

    mutating func append(_ key: String) {
        if key == "ေ" {
            if text.unicodeScalars.suffix(3).elementsEqual("င်္".unicodeScalars) {
                text += "ေ"
            } else if text.unicodeScalars.last == "္",
                      let base = text.unicodeScalars.dropLast().last, Self.isBase(base) {
                replaceSuffix(2, with: "\u{200C}ေ" + String(base) + "္")
            } else {
                text += Self.unboundE
            }
            return
        }
        if key.unicodeScalars.count > 1, text == Self.unboundE, key.unicodeScalars.first.map(Self.isBase) == true {
            text = key + "ေ"
            return
        }
        // A multi-scalar shortcut at a pending stack is a literal key. Only
        // tapping one base completes the prebase stack transformation.
        if key.unicodeScalars.count > 1, pendingStackBase != nil {
            text += key
            return
        }
        for scalar in key.unicodeScalars {
            append(scalar)
        }
    }

    private mutating func append(_ scalar: Unicode.Scalar) {
        let isBase = Self.isBase(scalar)
        if isBase && text == Self.unboundE {
            text = (scalar == "ဥ" ? "ဉ" : String(scalar)) + "ေ"
            return
        }
        if isBase, text.unicodeScalars.suffix(2).elementsEqual("္ေ".unicodeScalars) {
            replaceSuffix(1, with: String(scalar) + "ေ")
            return
        }
        if scalar == "္", text.unicodeScalars.last == "ေ",
           let base = text.unicodeScalars.dropLast().last, Self.isBase(base) {
            replaceSuffix(2, with: "\u{200C}ေ" + String(base) + "္")
            return
        }
        if isBase, let base = pendingStackBase {
            replaceSuffix(4, with: String(base) + "္" + String(scalar) + "ေ")
            return
        }
        if text == "ဥ" {
            if scalar == "ိ" || scalar == "ီ" { text = "ဦ"; return }
            if "ျြွှဲါာ္်".unicodeScalars.contains(scalar) { text = "ဉ" }
        }
        // An unbound sequence has no syllable to reorder.
        guard text.unicodeScalars.first.map(Self.isBase) == true else {
            text.unicodeScalars.append(scalar)
            return
        }
        let medial = (0x103B...0x103E).contains(scalar.value)
        let closed = text.unicodeScalars.contains("ါ") || text.unicodeScalars.contains("ာ")
            || text.range(of: "့်", options: .literal) != nil || text.range(of: "့့", options: .literal) != nil
        let endsSpelling = ["့်", "့့"].contains { text.unicodeScalars.suffix(2).elementsEqual($0.unicodeScalars) }
        if (closed && !medial) || endsSpelling {
            text.unicodeScalars.append(scalar)
        } else {
            if let conflicts = Self.replacedMarks(for: scalar) {
                var index = text.unicodeScalars.endIndex
                while index > text.unicodeScalars.startIndex {
                    let previous = text.unicodeScalars.index(before: index)
                    let mark = text.unicodeScalars[previous]
                    guard Self.editableMarks.contains(mark) else { break }
                    if conflicts.contains(mark) { text.unicodeScalars.remove(at: previous) }
                    index = previous
                }
            }
            var position = text.unicodeScalars.endIndex
            while position > text.unicodeScalars.startIndex {
                let previous = text.unicodeScalars.index(before: position)
                guard Self.movesBefore(scalar, text.unicodeScalars[previous]) else { break }
                position = previous
            }
            text.unicodeScalars.insert(scalar, at: position)
        }

        // These key sequences denote individual Myanmar letters in MyanSan.
        switch scalar.value {
        case 0x103B, 0x103C:
            let base: Unicode.Scalar = scalar == "ျ" ? "စ" : "သ"
            if let index = text.unicodeScalars.lastIndex(of: scalar), index > text.unicodeScalars.startIndex {
                let previous = text.unicodeScalars.index(before: index)
                if text.unicodeScalars[previous] == base {
                    let letter: Unicode.Scalar = scalar == "ျ" ? "ဈ" : "ဩ"
                    text.unicodeScalars.replaceSubrange(previous...index, with: [letter])
                }
            }
        case 0x103A where text.unicodeScalars.suffix(4).elementsEqual("ဩော်".unicodeScalars):
            replaceSuffix(4, with: "ဪ")
        default: break
        }
    }

    /// A trailing sign outside the editable run seals the scalars before it.
    /// The virama and prebase vowel can still participate in stacking.
    var canStillChangeTail: Bool {
        guard let first = text.unicodeScalars.first, let last = text.unicodeScalars.last else { return false }
        if !Self.isBase(first), last != "ေ", last != "္", !Self.isBase(last) { return false }
        if Self.isBase(last) || last == "္" || pendingStackBase != nil { return true }
        return Self.editableMarks.contains(last) || last == "ါ" || last == "ာ"
    }

    private var pendingStackBase: Unicode.Scalar? {
        let tail = text.unicodeScalars.suffix(4)
        guard tail.count == 4, tail.starts(with: "\u{200C}ေ".unicodeScalars),
              tail.last == "္", let base = tail.dropLast().last, Self.isBase(base) else { return nil }
        return base
    }

    private mutating func replaceSuffix(_ count: Int, with replacement: String) {
        text.unicodeScalars.removeLast(count)
        text += replacement
    }

    // Only the marks in the current editable run can replace one another.
    private static let editableMarks = "ျြွှိီုူဲံ့ေ်".unicodeScalars

    private static func replacedMarks(for incoming: Unicode.Scalar) -> String.UnicodeScalarView? {
        switch incoming {
        case "ျ", "ြ", "ွ", "ှ": return String(incoming).unicodeScalars
        case "ိ", "ီ": return "ိီဲ်".unicodeScalars
        case "ု", "ူ": return "ုူ".unicodeScalars
        case "ဲ", "်": return "ိီဲံ်".unicodeScalars
        case "ံ": return "ဲံ်".unicodeScalars
        default: return nil
        }
    }

    private static func movesBefore(_ incoming: Unicode.Scalar, _ previous: Unicode.Scalar) -> Bool {
        switch incoming {
        case "ျ": return "ြွှေိီုူဲံ့ါာ".unicodeScalars.contains(previous)
        case "ြ": return "ွှေိီုူဲံ့ါာ".unicodeScalars.contains(previous)
        case "ွ": return "ှေိီုူဲံ့ါာ".unicodeScalars.contains(previous)
        case "ှ": return "ေိီုူဲံ့ါာ်".unicodeScalars.contains(previous)
        case "ိ", "ီ": return "ုူံ့".unicodeScalars.contains(previous)
        case "ု", "ူ": return "ဲံ့".unicodeScalars.contains(previous)
        case "ဲ", "ံ": return previous == "့"
        case "့": return previous == "်"
        case "်": return "ျြွေုူ".unicodeScalars.contains(previous)
        default: return false
        }
    }

    mutating func appendDesktopM() {
        let tallBases: Set<Unicode.Scalar> = ["ခ", "ဂ", "င", "ဒ", "ပ", "ဝ"]
        let s = Array(text.unicodeScalars)
        // ဒ္ဒ / ဒ္ဓ (+ optional ေ) take tall ါ (Pyidaungsu MM R41–R42)
        let checkSlice = (s.last == "ေ") ? Array(s.dropLast()) : s
        if checkSlice.count >= 3 {
            let tail3 = Array(checkSlice.suffix(3))
            if tail3[0] == "ဒ" && tail3[1] == "္" && (tail3[2] == "ဒ" || tail3[2] == "ဓ") {
                append("ါ")
                return
            }
        }
        if let base = checkSlice.last, tallBases.contains(base) {
            let n = checkSlice.count
            let prev = n >= 2 ? checkSlice[n - 2] : nil
            let prevPrev = n >= 3 ? checkSlice[n - 3] : nil
            // Subscripted under virama (e.g. က္ခာ) uses round ာ, whereas kinzi (င်္ဂါ) uses tall ါ
            let isSubscripted = (prev == "္" && prevPrev != "်")
            if !isSubscripted {
                append("ါ")
                return
            }
        }
        append("ာ")
    }

    mutating func backspace() {
        guard !text.isEmpty else { return }
        if text == Self.unboundE || text == "၎င်း" {
            text = ""
            return
        }
        text.unicodeScalars.removeLast()
    }
}

enum BurmeseDeletion {
    static func removedSuffix(before: String, after: String) -> String? {
        guard let last = before.last else { return nil }
        let old = before.unicodeScalars, new = after.unicodeScalars
        guard !old.elementsEqual(new) else { return nil }
        let count = old.count - new.count
        if count > 0, count <= last.unicodeScalars.count, old.dropLast(count).elementsEqual(new) {
            return String(old.suffix(count))
        }
        // A bounded proxy window can reveal more preceding text after deletion.
        // Accept only an unambiguous scalar or grapheme deletion at that boundary.
        let candidates = Set([1, last.unicodeScalars.count]).filter { length in
            let prefix = old.dropLast(length)
            return !prefix.isEmpty && new.count > prefix.count && new.suffix(prefix.count).elementsEqual(prefix)
        }
        guard candidates.count == 1, let length = candidates.first else { return nil }
        return String(old.suffix(length))
    }
    static func retainedScalars(before: String, afterHostDelete: String?) -> String? {
        guard let afterHostDelete, let removed = removedSuffix(before: before, after: afterHostDelete),
              removed.unicodeScalars.count > 1,
              let last = removed.unicodeScalars.last,
              (0x1000...0x109F).contains(last.value) || last.value == 0x200C
        else { return nil }
        return String(removed.unicodeScalars.dropLast())
    }
}

struct HostContext: Equatable {
    let document: UUID?
    let before: String?
    let after: String?
    let selection: String?
}

@MainActor
protocol BurmeseEditHost {
    var context: HostContext { get }
    var hasText: Bool { get }
    func insert(_ text: String)
    func mark(_ text: String)
    func unmark()
    func deleteBackward()
    func moveCaret(byUTF16 offset: Int)
}

/// Keep one active syllable. A native marked range protects input when the
/// host hides or truncates the text needed to verify an ordinary replacement.
@MainActor
struct BurmeseHostEditor {
    private var pending = BurmeseComposition()
    private(set) var isMarked = false
    private var hostOmitsMark = false
    private var filteredPrebase = false
    private var plainText: String { filteredPrebase ? "ေ" : pending.text }
    // A single base is immediately selectable. Its following marks can reorder in WebKit.
    private var committedPrefix = ""
    private var markedText: String {
        String(pending.text.unicodeScalars.dropFirst(committedPrefix.unicodeScalars.count))
    }
    private var owner: HostContext?
    private var intermediateContexts: [HostContext] = []
    private var plainAnchor: String?
    private var emptyBoundary = false
    private var markBoundary: String?
    private var boundary: String? { markBoundary ?? (emptyBoundary ? "" : nil) }

    mutating func finish(in host: BurmeseEditHost) {
        defer { self = BurmeseHostEditor() }
        guard isMarked else { return }
        let context = host.context
        guard owner?.document == context.document else { return }
        if owns(context), context.selection?.isEmpty != false, excludesMark(context) {
            host.insert(markedText)
        } else {
            host.unmark()
        }
    }

    private func owns(_ context: HostContext) -> Bool {
        guard let owner else { return false }
        if owner == context { return true }
        guard owner.document == context.document, sameRightBoundary(owner.after, context.after),
              owner.selection?.isEmpty != false, context.selection?.isEmpty != false,
              sameLeftBoundary(owner.before, context.before) else { return false }
        if isMarked { return hostOmitsMark ? excludesMark(context) : endsWith(context.before, markedText) }
        return endsWith(context.before, plainText)
    }

    private func sameLeftBoundary(_ original: String?, _ current: String?) -> Bool {
        if original == current { return true }
        guard let original, !original.isEmpty, let current, !current.isEmpty else { return false }
        return endsWith(original, current) || endsWith(current, original)
    }

    private func sameRightBoundary(_ original: String?, _ current: String?) -> Bool {
        if original == current { return true }
        guard let original, !original.isEmpty, let current, !current.isEmpty else { return false }
        return original.utf8.starts(with: current.utf8) || current.utf8.starts(with: original.utf8)
    }

    /// The proxy can report a transient cursor position until UIKit delivers
    /// the edit. A matching notification may wait. A new key must verify the
    /// predicted position before writing anything else.
    private mutating func expectPlain(_ left: String?, at original: HostContext, in host: BurmeseEditHost,
                                      passing intermediate: [HostContext] = []) {
        filteredPrebase = false
        owner = HostContext(document: original.document, before: left, after: original.after, selection: nil)
        let observed = host.context
        intermediateContexts = (intermediate + [observed]).filter {
            $0.document == original.document && $0.selection?.isEmpty != false && !owns($0)
        }
    }

    private func isIntermediate(_ context: HostContext) -> Bool {
        // WebKit trims the far end of a long window when it delivers the
        // notification, even if the synchronous proxy exposed one more letter.
        intermediateContexts.contains {
            context.matchesCaret(in: $0, before: $0.before ?? "", after: $0.after ?? "")
        }
    }

    mutating func check(_ context: HostContext, in host: BurmeseEditHost) {
        // Some fields strip the ZWNJ from a committed vowel-first placeholder.
        // Only adopt that exact projection at the original, unchanged caret.
        if !isMarked, !filteredPrebase, pending.text == "\u{200C}ေ", let anchor = plainAnchor,
           owner?.document == context.document, context.selection?.isEmpty != false,
           sameRightBoundary(owner?.after, context.after), context.before == anchor + "ေ" {
            filteredPrebase = true
            owner = context
        }
        if isIntermediate(context) { return }
        intermediateContexts.removeAll()
        if owner != nil, !owns(context) { finish(in: host) }
    }

    /// UIKit omits the marked suffix from documentContextBeforeInput. Some
    /// hosts already include it, so compare against the captured boundary.
    func contextForSuggestions(_ raw: HostContext) -> HostContext {
        if isIntermediate(raw), let owner { return owner }
        guard owns(raw) else { return raw }
        let left: String
        if !committedPrefix.isEmpty, raw.before?.isEmpty != false {
            // A sealed prefix can still belong to this syllable after the host
            // stops exposing it. Count it once when suggesting the next mark.
            left = (plainAnchor ?? "") + committedPrefix
        } else {
            guard isMarked, excludesMark(raw) else { return raw }
            left = raw.before ?? ""
        }
        return HostContext(document: raw.document, before: left + (isMarked ? markedText : ""),
                           after: raw.after, selection: raw.selection)
    }

    private func excludesMark(_ context: HostContext) -> Bool {
        guard hostOmitsMark, sameLeftBoundary(markBoundary, context.before) else { return false }
        if markBoundary == context.before { return true }
        // If the host confirmed a mark, the left context can now include it.
        return !sameLeftBoundary((markBoundary ?? "") + markedText, context.before)
    }

    private func endsWith(_ left: String?, _ suffix: String) -> Bool {
        left?.unicodeScalars.suffix(suffix.unicodeScalars.count).elementsEqual(suffix.unicodeScalars) == true
    }

    /// A single-letter conversion can stage the new base before deleting the
    /// original. Both caret steps cross a standalone letter in either model.
    private mutating func replaceBase(_ next: BurmeseComposition, in host: BurmeseEditHost) {
        let original = host.context
        let left = original.before ?? "", right = original.after ?? ""
        // Staging after the old base makes acceptance observable even when the
        // entire left window is one character and the preceding letter repeats.
        host.insert(next.text)
        if host.context == original, confirmsRejectedInsert(next.text, at: original, in: host) {
            self = Self()
            return
        }
        let staged = host.context
        guard staged != original, endsWith(staged.before, next.text),
              staged.matchesCaret(in: original, before: left + next.text, after: right)
        else { self = Self(); return }
        host.moveCaret(byUTF16: -1)
        let between = host.context
        guard endsWith(between.before, plainText), between.after?.hasPrefix(next.text) == true,
              between.matchesCaret(in: original, before: left, after: next.text + right)
        else { self = Self(); return }
        host.deleteBackward()
        let deleted = host.context
        guard deleted.document == original.document, deleted.selection?.isEmpty != false,
              sameRightBoundary(between.after, deleted.after) else { self = Self(); return }
        host.moveCaret(byUTF16: 1)
        pending = next
        let prefix = String(left.unicodeScalars.dropLast())
        expectPlain(prefix + next.text, at: original, in: host)
    }

    /// When a deletion hides the left window, a reversible one-position move
    /// can expose the surviving scalar or grapheme on the right. Include a
    /// rejected delete among the possibilities. Require a unique observation.
    private func hiddenDeletion(before: String, at caret: HostContext, in host: BurmeseEditHost) -> String? {
        guard let cluster = before.last else { return nil }
        let right = caret.after ?? ""
        host.moveCaret(byUTF16: -1)
        let probe = host.context
        guard probe.document == caret.document, probe.selection?.isEmpty != false,
              let shifted = probe.after, shifted != right else { return nil }
        let counts = (0...cluster.unicodeScalars.count).filter { count in
            let survivor = before.unicodeScalars.dropLast(count)
            let edges = [survivor.last.map(String.init), String(survivor).last.map(String.init)]
            return edges.compactMap { $0 }.contains { edge in
                // Moving left can push the far end out of a bounded window.
                shifted.utf8.starts(with: edge.utf8) && sameRightBoundary(edge + right, shifted)
            }
        }
        host.moveCaret(byUTF16: 1)
        let restored = host.context
        guard counts.count == 1, let count = counts.first, count > 0,
              restored.document == caret.document, restored.selection?.isEmpty != false,
              restored.after == caret.after else { return nil }
        return String(before.unicodeScalars.suffix(count))
    }

    /// An unchanged proxy read after insertion can mean either rejection or
    /// lag. Move across one neighbor to distinguish those cases before
    /// restoring anything. A bounded, ambiguous observation proves neither.
    private func confirmsRejectedInsert(_ inserted: String, at caret: HostContext, in host: BurmeseEditHost) -> Bool {
        let left = caret.before ?? "", right = caret.after ?? ""
        if !host.hasText { return left.isEmpty && right.isEmpty }
        let forward = !right.isEmpty
        let edge = forward ? right.first : left.last
        guard let edge, let scalar = forward ? edge.unicodeScalars.first : edge.unicodeScalars.last,
              scalar.utf16.count == 1 else { return false }

        host.moveCaret(byUTF16: forward ? 1 : -1)
        let probe = host.context
        guard probe.document == caret.document, probe.selection?.isEmpty != false else { return false }
        let moved = probe != caret && [String(scalar), String(edge)].contains { step in
            let count = step.unicodeScalars.count
            let before = forward ? left + step : String(left.unicodeScalars.dropLast(count))
            let after = forward ? String(right.unicodeScalars.dropFirst(count)) : step + right
            return sameLeftBoundary(before, probe.before ?? "") && sameRightBoundary(after, probe.after ?? "")
        }
        host.moveCaret(byUTF16: forward ? -1 : 1)
        let restored = host.context
        return moved && restored == caret && !sameLeftBoundary(left + inserted, restored.before ?? "")
    }

    /// WebKit can report an entire insertion even after HTML maxlength clipped
    /// it. Reserve the space freed by the retained marks with standalone keys,
    /// insert only the new marks, then put the retained marks back. Moving over
    /// the stand-ins works in both grapheme and UTF-16 caret models.
    private mutating func insertBeforeRetainedMarks(_ addition: String, tail: String, slots: String, removed: String,
                                                    left: String, at insertion: HostContext, in host: BurmeseEditHost) {
        let count = slots.count
        let shared = String(removed.unicodeScalars.dropLast(tail.unicodeScalars.count))
        let prefix = left + shared, right = insertion.after ?? ""
        var intermediate = [insertion]
        let staged = shared + slots
        host.insert(staged)
        if host.context == insertion, confirmsRejectedInsert(staged, at: insertion, in: host) {
            host.insert(removed)
            self = Self()
            return
        }
        guard host.context.matchesCaret(in: insertion, before: prefix + slots, after: right),
              endsWith(host.context.before, slots) else { self = Self(); return }
        intermediate.append(host.context)
        host.moveCaret(byUTF16: -count)
        guard host.context.matchesCaret(in: insertion, before: prefix, after: slots + right),
              host.context.after?.hasPrefix(slots) == true else { self = Self(); return }
        intermediate.append(host.context)
        host.insert(addition)
        intermediate.append(host.context)
        let beforeSlots = host.context.before
        host.moveCaret(byUTF16: count)
        // A clipped addition can change the left prefix. The verified slots
        // and fixed right boundary still identify exactly what to remove.
        for remaining in stride(from: count, through: 1, by: -1) {
            let atSlot = host.context
            intermediate.append(atSlot)
            guard atSlot.document == insertion.document, atSlot.selection?.isEmpty != false,
                  sameRightBoundary(insertion.after, atSlot.after),
                  endsWith(atSlot.before, String(slots.prefix(remaining))) else { self = Self(); return }
            host.deleteBackward()
            let afterDelete = host.context
            let rest = String(slots.prefix(remaining - 1))
            let confirmed = atSlot.before.flatMap { before in
                afterDelete.before.flatMap { BurmeseDeletion.removedSuffix(before: before, after: $0) }
            }
            guard confirmed == slots.first.map(String.init)
                    || beforeSlots.map({ afterDelete.matchesCaret(in: insertion, before: $0 + rest, after: right) }) == true
            else { self = Self(); return }
        }
        let atTail = host.context
        guard atTail.document == insertion.document, atTail.selection?.isEmpty != false,
              sameRightBoundary(insertion.after, atTail.after) else { self = Self(); return }
        intermediate.append(atTail)
        host.insert(tail)
        expectPlain(prefix + addition + tail, at: insertion, in: host, passing: intermediate)
    }

    /// A length-limited field can accept only the beginning of a replacement.
    /// Undo exactly that observed prefix, retaining any neighboring scalars
    /// swallowed by a whole-grapheme delete, then restore the original tail.
    private func restorePartialInsert(_ replacement: String, deleted: [String], left: String,
                                      at insertion: HostContext, in host: BurmeseEditHost) -> Bool {
        let result = host.context
        let right = insertion.after ?? ""
        guard result != insertion, let visible = result.before,
              !result.matchesCaret(in: insertion, before: left + replacement, after: right) else { return false }
        // A bounded window can scroll as the prefix is inserted. Only one
        // proper prefix may account for both sides of the resulting caret.
        let scalars = replacement.unicodeScalars
        var acceptedCount: Int?
        for end in scalars.indices.dropFirst() {
            let prefix = String(scalars[..<end])
            if endsWith(visible, prefix), result.matchesCaret(in: insertion, before: left + prefix, after: right) {
                guard acceptedCount == nil else { return false }
                acceptedCount = prefix.unicodeScalars.count
            }
        }
        guard var remaining = acceptedCount else { return false }
        var before = visible
        var restore = deleted.reversed().joined()
        while remaining > 0 {
            host.deleteBackward()
            let current = host.context
            guard current.document == insertion.document, current.selection?.isEmpty != false,
                  sameRightBoundary(insertion.after, current.after),
                  let after = current.before ?? (!host.hasText ? "" : nil),
                  let removed = BurmeseDeletion.removedSuffix(before: before, after: after)
            else { return true }
            if removed.unicodeScalars.count > remaining {
                restore = String(removed.unicodeScalars.dropLast(remaining)) + restore
            }
            remaining -= removed.unicodeScalars.count
            before = current.before ?? ""
        }
        host.insert(restore)
        return true
    }

    /// The proxy may move a caret by graphemes even when it accepts a scalar
    /// Backspace. Rewrite from the end and account for each observed deletion.
    private mutating func writeFromEnd(_ next: BurmeseComposition, keepMarked: Bool = false, in host: BurmeseEditHost) {
        let original = host.context
        guard let before = original.before, endsWith(before, plainText) else { return }
        let old = plainText.unicodeScalars, new = next.text.unicodeScalars
        let shared = zip(old, new).prefix { $0 == $1 }.count
        var remaining = old.count - shared
        // If the proxy can prove an insertion point immediately before the
        // final mark, this order needs no deletion, even in fields that stop
        // reporting left context after Backspace. A one-step round trip is
        // reversible for both scalar and grapheme cursor movement. In UIKit
        // the move before ေ can fail verification after င်. When the boundary
        // is readable, replace that vowel directly from the end.
        if remaining == 1, new.count > old.count, old.last == new.last,
           let last = old.last, (last != "ေ" || keepMarked), let cluster = before.last, cluster.unicodeScalars.count > 1 {
            let suffix = String(last)
            let target = String(before.unicodeScalars.dropLast())
            host.moveCaret(byUTF16: -suffix.utf16.count)
            let position = host.context
            if position.document == original.document, position.selection?.isEmpty != false,
               sameLeftBoundary(target, position.before ?? ""),
               position.after?.utf8.starts(with: suffix.utf8) == true,
               sameRightBoundary(suffix + (original.after ?? ""), position.after) {
                let addition = String(new.dropFirst(shared).dropLast())
                host.insert(addition)
                host.moveCaret(byUTF16: suffix.utf16.count)
                pending = next
                expectPlain(target + addition + suffix, at: original, in: host)
                return
            }
            guard position.document == original.document, position.selection?.isEmpty != false,
                  position.after?.utf8.starts(with: String(cluster).utf8) == true else {
                self = Self(); return
            }
            host.moveCaret(byUTF16: suffix.utf16.count)
            guard owns(host.context) else { self = Self(); return }
        }
        var left = before
        var replacement = String(new.dropFirst(shared))
        var deleted: [String] = []
        var insertionPoint: HostContext?
        var lostLeftWindow = false
        while remaining > 0 {
            host.deleteBackward()
            let read = host.context
            guard read.document == original.document, read.selection?.isEmpty != false,
                  sameRightBoundary(original.after, read.after) else { self = Self(); return }
            let atStart = plainAnchor == "" && left.unicodeScalars.count == 1
            let removed: String
            if let observed = read.before ?? (!host.hasText || atStart && read.after?.isEmpty == false ? "" : nil),
               let suffix = BurmeseDeletion.removedSuffix(before: left, after: observed) {
                removed = suffix
                left = observed
            } else if read.before == nil, let suffix = hiddenDeletion(before: left, at: read, in: host) {
                removed = suffix
                left.unicodeScalars.removeLast(suffix.unicodeScalars.count)
                lostLeftWindow = true
            } else {
                self = Self()
                return
            }
            let count = removed.unicodeScalars.count
            if count > remaining {
                replacement = String(removed.unicodeScalars.dropLast(remaining)) + replacement
            }
            deleted.append(removed)
            insertionPoint = read
            remaining -= count
        }
        pending = next
        filteredPrebase = false
        if (lostLeftWindow || keepMarked) && !replacement.isEmpty {
            // Resume with an owned native range after the confirmed removal.
            // A grapheme delete may also have swallowed a preceding neighbor.
            let owned = min(new.count, replacement.unicodeScalars.count)
            let neighbor = String(replacement.unicodeScalars.dropLast(owned))
            if !neighbor.isEmpty { host.insert(neighbor) }
            committedPrefix = String(new.dropLast(owned))
            markBoundary = host.context.before
            host.mark(markedText)
            owner = host.context
            hostOmitsMark = owner?.before == markBoundary
            isMarked = true
            return
        }
        let retained = old.dropFirst(shared)
        if let insertionPoint, !retained.isEmpty, new.count > old.count,
           new.suffix(retained.count).elementsEqual(retained),
           let base = old.first, base.properties.generalCategory == .otherLetter, base.utf16.count == 1 {
            let addition = String(new.dropFirst(shared).dropLast(retained.count))
            let slots = String(repeating: String(base), count: retained.count)
            insertBeforeRetainedMarks(addition, tail: String(retained), slots: slots, removed: deleted.reversed().joined(),
                                      left: left, at: insertionPoint, in: host)
            return
        }
        if !replacement.isEmpty {
            host.insert(replacement)
            if let insertionPoint, host.context == insertionPoint,
               confirmsRejectedInsert(replacement, at: insertionPoint, in: host) {
                host.insert(deleted.reversed().joined())
                self = Self()
                return
            }
            if let insertionPoint, restorePartialInsert(replacement, deleted: deleted, left: left,
                                                       at: insertionPoint, in: host) {
                self = Self()
                return
            }
        }
        expectPlain(left + replacement, at: original, in: host)
        // A proxy can deliver an intermediate window until the next key. The
        // next ownership check verifies this prediction before any more edits.
    }

    mutating func type(_ key: String, in host: BurmeseEditHost) {
        intermediateContexts.removeAll()
        check(host.context, in: host)
        if pending.startsNewSegment(key) { finish(in: host) }
        let context = host.context
        guard context.document != nil else { host.insert(key); return }

        var next = pending
        next.append(key)
        if isMarked, !next.text.unicodeScalars.starts(with: committedPrefix.unicodeScalars) {
            // A compound can replace the base itself. Finish the mark before editing that base.
            let active = pending
            let anchor = plainAnchor
            finish(in: host)
            guard endsWith(host.context.before, active.text) else { host.insert(key); return }
            pending = active
            plainAnchor = anchor
            writeFromEnd(next, keepMarked: true, in: host)
            return
        }
        if !isMarked, !committedPrefix.isEmpty, committedPrefix == pending.text,
           next.text.unicodeScalars.starts(with: committedPrefix.unicodeScalars) {
            markBoundary = context.before
            isMarked = true
        }
        if !isMarked, plainAnchor != nil, context.selection?.isEmpty != false, endsWith(context.before, plainText) {
            guard next.text != pending.text else { return }
            let visibleAnchor = String((context.before ?? "").unicodeScalars.dropLast(plainText.unicodeScalars.count))
            let readable = sameLeftBoundary(plainAnchor, visibleAnchor)
            // In a one-letter window deletion can reveal an identical neighbor.
            // Stage the replacement there. At a readable boundary, remove the
            // owned letter first so the substitution fits a full web field.
            if !readable, pending.isSingleBase, next.isSingleBase,
               context.before?.last?.unicodeScalars.count == 1 {
                replaceBase(next, in: host)
                return
            }
            if readable || !next.text.unicodeScalars.starts(with: pending.text.unicodeScalars) {
                writeFromEnd(next, keepMarked: !readable, in: host)
                return
            }
            // The window contains only the committed syllable. Keep the new
            // editable suffix native in case the next key needs to reorder it.
            committedPrefix = pending.text
            markBoundary = context.before
            isMarked = true
        }
        if !isMarked && !pending.isEmpty {
            // The proxy lost its anchor. This tap can only own a new range.
            finish(in: host)
            next = BurmeseComposition()
            next.append(key)
        }
        if pending.isEmpty {
            markBoundary = context.before
            emptyBoundary = context.before == nil && (!host.hasText || context.selection?.isEmpty == false)
        }
        if isMarked, excludesMark(context) { markBoundary = context.before }
        pending = next
        isMarked = true
        // A bounded window can look identical before and after a repeated
        // syllable is confirmed. Replace the previous mark in one host edit
        // while we still know which range is active.
        if hostOmitsMark, committedPrefix.isEmpty, let anchor = markBoundary,
           !anchor.isEmpty, endsWith(anchor + markedText, anchor) {
            host.insert(markedText)
            plainAnchor = anchor
            isMarked = false
            expectPlain(anchor + pending.text, at: context, in: host)
            return
        }
        host.mark(markedText)
        let updated = host.context
        guard updated.document == context.document else { self = BurmeseHostEditor(); return }
        hostOmitsMark = updated.before == markBoundary
        if !pending.canStillChangeTail {
            let confirmed = markedText
            plainAnchor = plainAnchor ?? boundary
            host.unmark()
            isMarked = false
            committedPrefix = pending.text
            let left = hostOmitsMark ? updated.before.map { $0 + confirmed } : updated.before
            expectPlain(left, at: context, in: host)
            return
        }
        if owner != nil {
            owner = updated
            return
        }
        // Finish a readable native mark within this key event. A later host
        // selection or Backspace must operate on ordinary selectable text.
        if let boundary {
            let full = boundary + next.text
            let exposesRange = updated.before?.unicodeScalars.elementsEqual(full.unicodeScalars) == true
            let separateBoundary = boundary.isEmpty || full.count > 1
            // A single visible grapheme that absorbs the joiner cannot establish
            // a left boundary for replacement. Keep that provisional range.
            guard (hostOmitsMark || (exposesRange && separateBoundary)) && (key != "ေ" || separateBoundary) else {
                owner = updated
                return
            }
            host.unmark()
            plainAnchor = boundary
            isMarked = false
            // The proxy can report its old window until the next key event.
            // Verify the predicted caret against the next live context.
            expectPlain(full, at: context, in: host)
            return
        }
        owner = host.context
    }

    mutating func backspace(in host: BurmeseEditHost) {
        let raw = host.context
        // WebKit excludes the active mark from its surrounding text. An
        // ordinary delete followed by a repair can then insert the base twice.
        if isMarked, owns(raw), excludesMark(raw),
           raw.selection?.isEmpty != false {
            pending.backspace()
            host.mark(markedText)
            if markedText.isEmpty {
                host.unmark()
                isMarked = false
                committedPrefix = ""
                if pending.isEmpty { self = BurmeseHostEditor(); return }
            }
            owner = host.context
            return
        }
        // Leave real selections and edits outside the owned mark to the host.
        let owned = owns(raw)
        if isMarked, owner?.document == raw.document { host.unmark() }
        let active = pending
        let omitsMark = hostOmitsMark
        let expectedAnchor = plainAnchor ?? boundary
        let before = host.context
        self = BurmeseHostEditor()
        host.deleteBackward()
        let after = host.context
        guard before.document != nil, before.document == after.document, before.after == after.after,
              before.selection?.isEmpty != false, after.selection?.isEmpty != false,
              let previous = before.before else { return }
        let ownsSuffix = owned && !active.isEmpty && expectedAnchor != nil && endsWith(previous, active.text)
        let deletedAtStart = ownsSuffix && expectedAnchor == "" && after.after?.isEmpty == false
        let left = after.before ?? (!host.hasText || deletedAtStart ? "" : nil)
        if ownsSuffix, let left, let removed = BurmeseDeletion.removedSuffix(before: previous, after: left) {
            // A joiner can make the preceding space or Latin letter part of
            // the same grapheme. Preserve that neighbor on a verified delete.
            let retained = removed.unicodeScalars.dropLast()
            if !retained.isEmpty { host.insert(String(retained)) }
        } else if let restore = BurmeseDeletion.retainedScalars(before: previous, afterHostDelete: left) {
            host.insert(restore)
        }
        // Continue composing only the surviving part of our own segment.
        // Pasted text, selections and moved carets are never adopted.
        guard ownsSuffix, let anchor = expectedAnchor else { return }
        var survivor = active
        survivor.backspace()
        guard !survivor.isEmpty, let finalLeft = host.context.before,
              endsWith(finalLeft, survivor.text) else { return }
        pending = survivor
        hostOmitsMark = omitsMark
        plainAnchor = anchor
        owner = host.context
    }
}
