import Foundation

// MARK: - Auto Grammar (opt-in, per-app)
//
// Foundation-only pieces of the Auto Grammar feature so Linux `./run_tests.sh` covers them.
// The AppKit side (`AutoGrammarController`) only wires these to IMK, the candidate panel
// and the network. Nothing here logs or persists sentence text.
//
// Flow: user types a sentence terminator in an allowed app → idle delay → read the last
// sentence before the caret from the host → gate (secure input, deny/allow, block reasons)
// → mask → one request → validate → show ONE suggestion row → Tab replaces only after the
// host range is re-read and still equals the original sentence. Any other key dismisses.

enum AutoGrammarSentence {
    /// Characters that end a sentence and arm the idle trigger.
    static let terminators: Set<Character> = ["။", ".", "?", "!", "…"]
    /// Closing marks allowed after a terminator (`Done."`, `(ok.)`).
    static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»"]

    /// Below this many letters there is nothing worth correcting (and it wastes quota).
    static let minLetters = 4

    static func isTerminator(_ text: String) -> Bool {
        guard text.count == 1, let c = text.first else { return false }
        return terminators.contains(c)
    }

    struct Extracted: Equatable {
        /// The sentence exactly as it appears in the host (terminator included, no leading space).
        let text: String
        /// UTF-16 offset of `text` inside the window it was extracted from.
        let utf16Offset: Int
        /// UTF-16 length of whitespace between the sentence and the caret (not replaced).
        var trailingUTF16: Int = 0
        /// True when the text has no sentence terminator yet (user paused mid-sentence).
        var unfinished: Bool = false
        /// True when a half-typed last word was left out (it stays in the host, untouched).
        var excludesTrailingWord: Bool = false
        var utf16Length: Int { (text as NSString).length }
    }

    /// An unfinished sentence needs more substance before it is worth a request.
    static let minLettersUnfinished = 8

    /// The sentence the caret sits at the end of, finished or not (idle trigger).
    /// Trailing spaces before the caret are allowed and kept out of the replaced text.
    /// Returns nil for text that is too short, or when the window is empty.
    static func extractCurrent(from window: String) -> Extracted? {
        if let finished = extractLast(from: window) { return finished }
        let chars = Array(window)
        var end = chars.count
        while end > 0, chars[end - 1] == " " || chars[end - 1] == "\u{00A0}" { end -= 1 }
        guard end > 0, !chars[end - 1].isNewline else { return nil }
        let trailing = String(chars[end..<chars.count])
        if let finished = extractLast(from: String(chars[0..<end])) {
            var e = finished
            e.trailingUTF16 = (trailing as NSString).length
            return e
        }
        var start = 0
        var j = end - 1
        while j >= 0 {
            let c = chars[j]
            if c.isNewline { start = j + 1; break }
            if terminators.contains(c) {
                let next = j + 1 < chars.count ? chars[j + 1] : " "
                if c == "။" || next.isWhitespace || closers.contains(next) { start = j + 1; break }
            }
            j -= 1
        }
        while start < end, chars[start].isWhitespace || closers.contains(chars[start]) { start += 1 }
        guard start < end else { return nil }
        // No space before the caret: the last word may still be half typed ("ကျေး", "quo").
        // Leave it out of what is read, sent and replaced; it is the user's, not the model's.
        if trailing.isEmpty {
            var cut = end
            while cut > start, !chars[cut - 1].isWhitespace { cut -= 1 }
            let kept = cut
            while cut > start, chars[cut - 1].isWhitespace { cut -= 1 }
            guard cut > start else { return nil }
            let text = String(chars[start..<cut])
            guard text.filter({ $0.isLetter }).count >= minLettersUnfinished else { return nil }
            return Extracted(
                text: text,
                utf16Offset: (String(chars[0..<start]) as NSString).length,
                trailingUTF16: (String(chars[cut..<chars.count]) as NSString).length,
                unfinished: true,
                excludesTrailingWord: kept < end
            )
        }
        let text = String(chars[start..<end])
        guard text.filter({ $0.isLetter }).count >= minLettersUnfinished else { return nil }
        let prefix = String(chars[0..<start])
        return Extracted(
            text: text,
            utf16Offset: (prefix as NSString).length,
            trailingUTF16: (trailing as NSString).length,
            unfinished: true
        )
    }

    /// Last complete sentence at the end of `window` (text immediately before the caret).
    /// Returns nil unless `window` ends with a terminator (optionally followed by closers),
    /// or when the sentence is too short to be worth sending.
    static func extractLast(from window: String) -> Extracted? {
        let chars = Array(window)
        guard !chars.isEmpty else { return nil }

        var end = chars.count
        while end > 0, closers.contains(chars[end - 1]) { end -= 1 }
        guard end > 0, terminators.contains(chars[end - 1]) else { return nil }

        // Skip the run of terminators at the end ("?!", "...") before looking backwards.
        var i = end - 1
        while i > 0, terminators.contains(chars[i - 1]) { i -= 1 }

        // Walk back to the previous sentence boundary: newline, or a terminator that is
        // followed by whitespace / closer (so "3.5" and "e.g" do not split a sentence).
        var start = 0
        var j = i - 1
        while j >= 0 {
            let c = chars[j]
            if c.isNewline {
                start = j + 1
                break
            }
            if terminators.contains(c) {
                let next = j + 1 < chars.count ? chars[j + 1] : " "
                if c == "။" || next.isWhitespace || closers.contains(next) {
                    start = j + 1
                    break
                }
            }
            j -= 1
        }

        while start < chars.count, chars[start].isWhitespace || closers.contains(chars[start]) {
            start += 1
        }
        guard start < chars.count else { return nil }

        let text = String(chars[start..<chars.count])
        let letters = text.filter { $0.isLetter }.count
        guard letters >= minLetters else { return nil }

        let prefix = String(chars[0..<start])
        return Extracted(text: text, utf16Offset: (prefix as NSString).length)
    }

    /// Latin-only text that looks like Romanized Burmese. Auto mode never converts script,
    /// so these are skipped before any request (saves quota; prompt also returns changed:false).
    static func looksRomanizedBurmese(_ text: String) -> Bool {
        let myanmar = text.unicodeScalars.filter { (0x1000...0x109F).contains($0.value) }.count
        guard myanmar == 0 else { return false }
        let tokens = text.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
        guard !tokens.isEmpty else { return false }
        let hits = tokens.filter { romanizedTokens.contains($0) }.count
        // Two distinctive tokens and at least a third of the words: "ma net pyan ma lar nai bu".
        return hits >= 2 && hits * 3 >= tokens.count
    }

    /// Whole-token Romanized Burmese cues that are not ordinary English words.
    static let romanizedTokens: Set<String> = [
        "lar", "nai", "bu", "pyan", "kyay", "zu", "pyu", "thwe", "tal", "mal", "yin", "naw",
        "hma", "par", "nay", "bal", "lal", "kwa", "gyi", "lay", "khin", "myo", "ywar", "sar",
        "thar", "nya", "sone", "kaung", "tae", "phyit", "pee", "shi", "ma", "net", "ko", "ar",
    ]
}

// MARK: - Gate

enum AutoGrammarGate {
    enum Skip: String, Equatable, CaseIterable {
        case disabled
        case secureInput
        case appNotAllowed
        case aiNotReady
        case blocked          // empty / too long / @ / URL / path / secret
        case romanized
        case rateLimited
    }

    enum Outcome: Equatable {
        case send
        case skip(Skip)
    }

    /// Checks that need no text. Must pass BEFORE the host document is read at all
    /// (Secure Input means we may not even look).
    static func preRead(
        config: RewriteConfig,
        bundleID: String,
        secureInput: Bool,
        aiReady: Bool
    ) -> Skip? {
        guard config.autoGrammarEnabled else { return .disabled }
        if secureInput { return .secureInput }
        guard config.isAutoGrammarAllowed(bundleID: bundleID) else { return .appNotAllowed }
        guard aiReady else { return .aiNotReady }
        return nil
    }

    /// Order matters: cheapest and most privacy-relevant checks first; nothing that reads
    /// or sends text runs after a `.skip`.
    static func evaluate(
        config: RewriteConfig,
        bundleID: String,
        secureInput: Bool,
        aiReady: Bool,
        sentence: String
    ) -> Outcome {
        if let skip = preRead(config: config, bundleID: bundleID, secureInput: secureInput, aiReady: aiReady) {
            return .skip(skip)
        }
        if RewriteMasking.blockReason(for: sentence, maxScalars: config.maxSourceScalars) != nil {
            return .skip(.blocked)
        }
        if AutoGrammarSentence.looksRomanizedBurmese(sentence) { return .skip(.romanized) }
        return .send
    }
}

// MARK: - Rate limiter

/// Sliding one-minute window. Pure; the caller passes `now`.
struct AutoGrammarRateLimiter {
    var maxPerMinute: Int
    private(set) var sent: [Date] = []

    init(maxPerMinute: Int) {
        self.maxPerMinute = maxPerMinute
    }

    /// Records and returns true when another request fits in the window.
    mutating func tryAcquire(now: Date) -> Bool {
        sent.removeAll { now.timeIntervalSince($0) >= 60 }
        guard maxPerMinute > 0, sent.count < maxPerMinute else { return false }
        sent.append(now)
        return true
    }
}

// MARK: - Generation token (stale-response guard)

/// Every keystroke, focus change or mode switch bumps the generation. A response is only
/// used if it carries the generation that was current when the request started.
struct AutoGrammarGeneration {
    private(set) var value: UInt64 = 0

    mutating func invalidate() { value &+= 1 }

    func isCurrent(_ token: UInt64) -> Bool { token == value }
}

// MARK: - Response

struct AutoGrammarResult: Equatable {
    var corrected: String
    var changed: Bool
    var sourceLang: String
}

enum AutoGrammarResponseParser {
    private struct Payload: Decodable {
        var corrected: String?
        var changed: Bool?
        var source_lang: String?
        var sourceLang: String?
    }

    /// Strict, fail-closed parse of `{"corrected":…, "changed":…, "source_lang":…}`.
    static func parse(_ raw: String) -> AutoGrammarResult? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: Payload?
        if let data = trimmed.data(using: .utf8) {
            payload = try? JSONDecoder().decode(Payload.self, from: data)
        }
        if payload == nil,
           let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           start < end,
           let data = String(trimmed[start...end]).data(using: .utf8) {
            payload = try? JSONDecoder().decode(Payload.self, from: data)
        }
        guard let payload,
              let changed = payload.changed,
              let corrected = payload.corrected?.trimmingCharacters(in: .whitespacesAndNewlines),
              !corrected.isEmpty else { return nil }
        let lang = (payload.source_lang ?? payload.sourceLang ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lang.isEmpty else { return nil }
        return AutoGrammarResult(corrected: corrected, changed: changed, sourceLang: lang)
    }
}

// MARK: - Decide, restore, replace

enum AutoGrammarDecision {
    /// If the user's text had no final terminator, do not let the model add one
    /// (the user may still be typing the sentence).
    static func keepTrailingPunctuation(original: String, corrected: String) -> String {
        let o = original.trimmingCharacters(in: .whitespaces)
        guard let lastO = o.last, !AutoGrammarSentence.terminators.contains(lastO) else { return corrected }
        var c = corrected
        while let last = c.last, AutoGrammarSentence.terminators.contains(last) { c.removeLast() }
        return c.isEmpty ? corrected : c
    }

    /// Auto-apply is silent, so be stricter: refuse results that drop a lot of text.
    static func isSafeForAutoApply(original: String, corrected: String) -> Bool {
        let o = original.unicodeScalars.count
        let c = corrected.unicodeScalars.count
        guard o > 0 else { return false }
        return Double(c) >= Double(o) * 0.6
    }

    /// Whitespace-only normalisation: punctuation and particle fixes ARE changes here.
    static func normalizeWhitespace(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Show a suggestion only for a real, validated change.
    static func shouldShow(original: String, corrected: String, changed: Bool) -> Bool {
        guard changed else { return false }
        return normalizeWhitespace(original) != normalizeWhitespace(corrected)
    }

    /// Grammar fixes only: refuse a result that continues the text (completes the last word,
    /// adds words at the end) or brings in content words the writer never used. Seen live:
    /// "မင်္ဂလာပါ ကျေး" came back as "မင်္ဂလာပါ ကျေးဇူးတင်ပါတယ်".
    static func addsContent(original: String, corrected: String) -> Bool {
        func core(_ s: String) -> String {
            var t = normalizeWhitespace(s)
            while let last = t.last, AutoGrammarSentence.terminators.contains(last)
                    || AutoGrammarSentence.closers.contains(last) || last == "," || last == "၊" {
                t.removeLast()
            }
            return t.trimmingCharacters(in: .whitespaces)
        }
        let o = core(original), c = core(corrected)
        guard !o.isEmpty else { return true }
        // Pure continuation: same text with more after it.
        if c.count > o.count, c.lowercased().hasPrefix(o.lowercased()) { return true }
        // Myanmar has no spaces between words, so count Myanmar letters instead of words.
        func myanmarLetters(_ s: String) -> Int {
            s.unicodeScalars.filter { (0x1000...0x102A).contains($0.value) || (0x103F...0x104F).contains($0.value) }.count
        }
        let mo = myanmarLetters(o), mc = myanmarLetters(c)
        if mc > mo + max(2, mo / 5) { return true }
        // English: content words that are not spelling fixes or word forms of the writer's own.
        return !LocalEditCheck.addedWords(source: o, result: c).isEmpty
    }

    /// Placeholder / Zawgyi / runaway checks shared with Rewrite.
    static func isAcceptable(corrected: String, masked: String) -> Bool {
        RewriteMasking.isAcceptableVariant(corrected, sourceMasked: masked)
    }
}

enum AutoGrammarSurface {
    /// Exact surface text for each placeholder, recovered by aligning `masked` with `original`.
    /// Returns nil when alignment is ambiguous (e.g. two placeholders with nothing between them).
    static func surfaceMap(original: String, masked: String) -> [String: String]? {
        guard let regex = try? NSRegularExpression(pattern: #"\{([NTC]\d+)\}"#) else { return nil }
        let ns = masked as NSString
        let matches = regex.matches(in: masked, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return [:] }

        var literals: [String] = []
        var ids: [String] = []
        var cursor = 0
        for m in matches {
            literals.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            ids.append(ns.substring(with: m.range(at: 1)))
            cursor = m.range.location + m.range.length
        }
        literals.append(ns.substring(from: cursor))

        var map: [String: String] = [:]
        var rest = Substring(original)
        guard rest.hasPrefix(literals[0]) else { return nil }
        rest = rest.dropFirst(literals[0].count)
        for (k, id) in ids.enumerated() {
            let nextLiteral = literals[k + 1]
            let isLast = k == ids.count - 1
            let surface: Substring
            if isLast {
                guard rest.hasSuffix(nextLiteral) else { return nil }
                surface = rest.dropLast(nextLiteral.count)
                rest = rest.suffix(0)
            } else {
                guard !nextLiteral.isEmpty, let r = rest.range(of: nextLiteral) else { return nil }
                surface = rest[rest.startIndex..<r.lowerBound]
                rest = rest[r.upperBound...]
            }
            guard !surface.isEmpty else { return nil }
            if let existing = map[id], existing != String(surface) { return nil }
            map[id] = String(surface)
        }
        return map
    }

    /// Put the user's own digits/times/terms back exactly as typed (no re-rendering).
    /// Falls back to `RewriteMasking.unmask` when the surface map cannot be built.
    static func restore(
        corrected: String,
        original: String,
        mask: RewriteMasking.MaskResult
    ) -> String? {
        if let surface = surfaceMap(original: original, masked: mask.masked),
           surfaceIsConsistent(surface, with: mask) {
            var result = corrected
            let keys = surface.keys.sorted { a, b in a.count != b.count ? a.count > b.count : a > b }
            for key in keys {
                result = result.replacingOccurrences(of: "{\(key)}", with: surface[key] ?? "")
            }
            if result.range(of: #"\{[NTC]\d+\}"#, options: .regularExpression) != nil { return nil }
            return result
        }
        let myanmarSource = original.unicodeScalars.contains { (0x1000...0x109F).contains($0.value) }
        return RewriteMasking.unmask(corrected, map: mask.map, targetEnglish: !myanmarSource)
    }

    /// Each recovered surface must be what the masker would have replaced with that id:
    /// `{N#}`/`{T#}` surfaces re-mask to exactly one placeholder of the same kind; `{C#}`
    /// surfaces equal the stored original term.
    static func surfaceIsConsistent(_ surface: [String: String], with mask: RewriteMasking.MaskResult) -> Bool {
        guard Set(surface.keys) == Set(mask.map.keys) else { return false }
        for (id, text) in surface {
            guard let value = mask.map[id] else { return false }
            switch value.kind {
            case .custom(let original):
                guard text == original else { return false }
            case .digits, .time:
                let remasked = RewriteMasking.mask(text).masked
                let kind = id.hasPrefix("T") ? "T" : "N"
                guard remasked == "{\(kind)1}" else { return false }
            }
        }
        return true
    }
}

enum AutoGrammarReplace {
    /// The only way a suggestion may be applied. All of these must hold, else the caller
    /// inserts NOTHING (never a blind insert at the caret — the sentence is already committed,
    /// so a blind insert would duplicate it):
    /// - no selection, caret still exactly at the end of the original sentence
    /// - the host text read back at the recorded range equals the original sentence
    static func verifiedRange(
        sentence: String,
        sentenceRange: NSRange,
        caretLocation: Int,
        selectionLength: Int,
        hostTextAtRange: String?,
        trailingLength: Int = 0
    ) -> NSRange? {
        guard sentenceRange.location != NSNotFound, sentenceRange.length > 0 else { return nil }
        guard caretLocation != NSNotFound, selectionLength == 0 else { return nil }
        guard caretLocation == sentenceRange.location + sentenceRange.length + trailingLength else { return nil }
        guard let hostTextAtRange, hostTextAtRange == sentence else { return nil }
        guard (sentence as NSString).length == sentenceRange.length else { return nil }
        return sentenceRange
    }
}

// MARK: - Recent sentences (session only, hashes)

/// Avoid re-sending a sentence that was just checked (or just produced by a correction).
/// Stores hash values only, never text; cleared when MBoard quits.
struct AutoGrammarRecent {
    var capacity = 64
    private(set) var hashes: [Int] = []

    private static func key(_ s: String) -> Int {
        AutoGrammarDecision.normalizeWhitespace(s).hashValue
    }

    func contains(_ s: String) -> Bool { hashes.contains(Self.key(s)) }

    mutating func insert(_ s: String) {
        let k = Self.key(s)
        hashes.removeAll { $0 == k }
        hashes.append(k)
        if hashes.count > capacity { hashes.removeFirst(hashes.count - capacity) }
    }
}

/// What ⌃⌥Z needs to put the user's own text back after an auto-apply.
struct AutoGrammarUndoSlot: Equatable {
    let original: String
    let corrected: String
    /// Range the corrected text occupies in the host right after the replace.
    let range: NSRange
    let bundleID: String

    /// Undo only when the corrected text is still there, untouched, and nothing is selected.
    func verifiedRange(hostTextAtRange: String?, caretLocation: Int, selectionLength: Int) -> NSRange? {
        guard range.location != NSNotFound, caretLocation != NSNotFound, selectionLength == 0 else { return nil }
        guard caretLocation >= range.location + range.length else { return nil }
        guard let hostTextAtRange, hostTextAtRange == corrected else { return nil }
        return range
    }
}

// MARK: - Per-app health (session only)

/// After `limit` consecutive read/replace aborts in one app this session, stop sending there
/// (the host probably does not expose its text reliably). Never persisted.
struct AutoGrammarAppHealth {
    var limit = 3
    private(set) var consecutiveAborts: [String: Int] = [:]

    mutating func recordAbort(bundleID: String) {
        consecutiveAborts[bundleID, default: 0] += 1
    }

    mutating func recordSuccess(bundleID: String) {
        consecutiveAborts[bundleID] = 0
    }

    func isSuppressed(bundleID: String) -> Bool {
        (consecutiveAborts[bundleID] ?? 0) >= limit
    }
}

// MARK: - Counters (numbers only — never text)

enum AutoGrammarCounters {
    private static let prefix = "autoGrammarCounter."

    enum Key: String, CaseIterable {
        case sent
        case accepted
        case dismissed
        case skippedGuard
        case badResponse
        case noChange
        case abortedRead
        case abortedReplace
        case requestFailed
        // Stage counters (numbers only) so a silent failure can be located:
        case armed            // terminator seen in an allowed app, idle timer started
        case fired            // idle timer reached the read step
        case staleIdle        // a key / focus change cancelled the idle timer
        case shown            // suggestion row presented
        case skipDisabled, skipSecureInput, skipAppNotAllowed, skipAiNotReady
        case skipBlocked, skipRomanized, skipRateLimited, skipBusy
        case skipRecent       // same sentence already checked this session
        case applied          // auto mode replaced the sentence
        case undone           // ⌃⌥Z restored the original
        case skipMidText      // text after the caret on the same line (mid-text edit)
        case skipShort        // nothing (or too little) typed on this line to check
        case skipTyping       // a word is still being typed (composition / word suggestions)
        case addedContent     // result completed or extended the text: not applied
    }

    static func skipKey(_ skip: AutoGrammarGate.Skip) -> Key {
        switch skip {
        case .disabled: return .skipDisabled
        case .secureInput: return .skipSecureInput
        case .appNotAllowed: return .skipAppNotAllowed
        case .aiNotReady: return .skipAiNotReady
        case .blocked: return .skipBlocked
        case .romanized: return .skipRomanized
        case .rateLimited: return .skipRateLimited
        }
    }

    static func increment(_ key: Key) {
        let defaults = UserDefaults.standard
        let name = prefix + key.rawValue
        defaults.set(defaults.integer(forKey: name) + 1, forKey: name)
    }

    static func value(_ key: Key) -> Int {
        UserDefaults.standard.integer(forKey: prefix + key.rawValue)
    }

    static func resetAllForTesting() {
        for key in Key.allCases {
            UserDefaults.standard.removeObject(forKey: prefix + key.rawValue)
        }
    }
}
