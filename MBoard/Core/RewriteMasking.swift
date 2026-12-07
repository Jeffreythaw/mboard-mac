import Foundation

/// Privacy pipeline for AI Rewrite drafts (design §5).
/// Mask digits/times to reversible `{N#}` / `{T#}`, optional custom whole-terms to `{C#}`;
/// block `@` / URLs / paths.
enum RewriteMasking {
    static let maxSourceScalars = 500

    enum BlockReason: Equatable {
        case empty
        case tooLong
        case handleOrURL
        case path
        /// Card / API key / password-like draft — refuse send (see `RewriteSecretGuard`).
        case secret
    }

    enum TimeDisplayStyle: Equatable {
        case twentyFourHour
        case twelveHour(isPM: Bool)
    }

    struct PlaceholderValue: Equatable {
        enum Kind: Equatable {
            case digits(normalizedArabic: String)
            case time(hour: Int, minute: Int, style: TimeDisplayStyle)
            /// Surface form from the source draft (casing preserved on restore).
            case custom(original: String)
        }
        let kind: Kind
    }

    struct MaskResult: Equatable {
        let masked: String
        let map: [String: PlaceholderValue]
    }

    /// Words that must remain unmasked (relative day / day-part).
    static let keepWords: Set<String> = [
        " tomorrow", " today", " tonight", " morning", " evening", " afternoon",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        " mon", " tue", " wed", " thu", " fri", " sat", " sun",
        "Tomorrow", "Today", "Tonight", "Morning", "Evening", "Afternoon",
        "မနက်ဖြန်", "ဒီနေ့က", "ဒီနေ့", "ဒီည", "ညနေ", "မနက်", "မနက်ခင်း",
        "တနင်္လာ", "အင်္ဂါ", "ဗုဒ္ဓဟူး", "ကြာသပတေး", "သောကြာ", "စနေ", "တနင်္ဂနွေ",
        "တနင်္လာနေ့", "အင်္ဂါနေ့", "ဗုဒ္ဓဟူးနေ့", "ကြာသပတေးနေ့", "သောကြာနေ့", "စနေနေ့", "တနင်္ဂနွေနေ့",
    ]

    // MARK: - Gate

    static func blockReason(for text: String, maxScalars: Int = maxSourceScalars) -> BlockReason? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed.unicodeScalars.count > maxScalars { return .tooLong }
        if containsHandleOrURL(trimmed) { return .handleOrURL }
        if containsPath(trimmed) { return .path }
        if RewriteSecretGuard.refuses(trimmed) { return .secret }
        return nil
    }

    static func containsHandleOrURL(_ text: String) -> Bool {
        if text.contains("@") { return true }
        let lower = text.lowercased()
        if lower.contains("://") { return true }
        if lower.range(of: #"\bhttps?\b"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\bwww\."#, options: .regularExpression) != nil { return true }
        // Scheme-less host + path/query, e.g. example.com/private (avoid bare file.txt false positives).
        if lower.range(
            of: #"\b(?:[a-z0-9-]+\.)+[a-z]{2,}(?:/[^\s]+|\?[^\s]+)"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        return false
    }

    static func containsPath(_ text: String) -> Bool {
        // Any POSIX absolute path (incl. /tmp, /etc, /var, /Users, …) or home-relative ~/…
        // Require a path segment after the leading slash so lone "/" / chat punctuation is ignored.
        if text.range(of: #"(^|[\s])(/[A-Za-z0-9._~-]+(?:/[^\s]*)?|~/[^\s]+)"#, options: .regularExpression) != nil {
            return true
        }
        // Windows drive path e.g. C:\Users\...
        if text.range(of: #"\b[A-Za-z]:\\[^\\/ ]"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    // MARK: - Mask

    static func mask(_ text: String, customTerms: [String] = []) -> MaskResult {
        var map: [String: PlaceholderValue] = [:]
        var nIndex = 0
        var tIndex = 0
        var cIndex = 0
        var output = ""
        let chars = Array(text)
        let preparedTerms = prepareCustomTerms(customTerms)
        var i = 0

        while i < chars.count {
            // Prefer time tokens before bare digit runs.
            if let (len, value) = matchTime(chars, at: i) {
                tIndex += 1
                let key = "T\(tIndex)"
                map[key] = value
                output += "{\(key)}"
                i += len
                continue
            }
            if let (len, digits) = matchDigitRun(chars, at: i) {
                nIndex += 1
                let key = "N\(nIndex)"
                map[key] = PlaceholderValue(kind: .digits(normalizedArabic: digits))
                output += "{\(key)}"
                i += len
                continue
            }
            if let (len, original) = matchCustomTerm(chars, at: i, terms: preparedTerms) {
                cIndex += 1
                let key = "C\(cIndex)"
                map[key] = PlaceholderValue(kind: .custom(original: original))
                output += "{\(key)}"
                i += len
                continue
            }
            output.append(chars[i])
            i += 1
        }
        return MaskResult(masked: output, map: map)
    }

    // MARK: - Unmask + bidirectional

    /// Count `{N#}` / `{T#}` / `{C#}` occurrences in text.
    static func placeholderCounts(in text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        let pattern = #"\{([NTC]\d+)\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        for match in regex.matches(in: text, range: range) {
            guard match.numberOfRanges >= 2,
                  let r = Range(match.range(at: 1), in: text) else { continue }
            let id = String(text[r])
            counts[id, default: 0] += 1
        }
        return counts
    }

    /// Bidirectional check: `{N#}`/`{T#}` must match source counts exactly; `{C#}` may appear ≥ source
    /// count (custom terms can safely repeat). No invented ids.
    static func passesBidirectionalCheck(variant: String, sourceMasked: String) -> Bool {
        let sourceCounts = placeholderCounts(in: sourceMasked)
        let variantCounts = placeholderCounts(in: variant)
        for (id, need) in sourceCounts {
            let got = variantCounts[id] ?? 0
            if id.hasPrefix("C") {
                guard got >= need else { return false }
            } else {
                // N# / T#: exact count — duplicates of amounts/times are real send errors.
                guard got == need else { return false }
            }
        }
        for id in variantCounts.keys where sourceCounts[id] == nil {
            return false
        }
        return true
    }

    /// Zawgyi-looking Myanmar Extended-A/B scalars (U+1060…U+1097). Shan/Karen also trip this —
    /// acceptable for MBoard's Burmese Unicode path.
    static func looksLikeZawgyi(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v >= 0x1060 && v <= 0x1097 { return true }
        }
        return false
    }

    /// Reject runaway model output (> 3× source scalar count). Empty source never accepts non-empty.
    static func exceedsRunawayLength(_ variant: String, sourceMasked: String) -> Bool {
        let sourceCount = max(1, sourceMasked.unicodeScalars.count)
        return variant.unicodeScalars.count > sourceCount * 3
    }

    // MARK: Key-term preservation

    /// Groups of interchangeable words. If the source contains any member of a group,
    /// a variant must contain at least one member too (e.g. "yesterday" may not vanish,
    /// "tmrw" may become "tomorrow", "asap" may become "as soon as possible").
    /// English members match whole words, case-insensitively; Myanmar members match as substrings.
    static let keyTermGroups: [[String]] = [
        ["yesterday", "ystd", "မနေ့က", "မနေ့"],
        ["today", "tdy", "ဒီနေ့", "ယနေ့"],
        ["tomorrow", "tmr", "tmrw", "tmw", "tomoro", "မနက်ဖြန်", "နက်ဖြန်"],
        ["tonight", "tonite", "ဒီည", "ယနေ့ည"],
        ["morning", "morn", "မနက်", "နံနက်"],
        ["afternoon", "arvo", "နေ့လည်"],
        ["evening", "ညနေ"],
        ["week", "weekend", "wk", "ပတ်"],
        ["month", "လ"],
        ["asap", "as soon as possible", "soon", "immediately", "urgently", "အမြန်", "မြန်မြန်"],
        ["monday", "mon"], ["tuesday", "tue", "tues"], ["wednesday", "wed"], ["thursday", "thu", "thur", "thurs"],
        ["friday", "fri"], ["saturday", "sat"], ["sunday", "sun"],
        ["january", "jan"], ["february", "feb"], ["march", "mar"], ["april", "apr"], ["june", "jun"],
        ["july", "jul"], ["august", "aug"], ["september", "sep", "sept"], ["october", "oct"],
        ["november", "nov"], ["december", "dec"],
        // English negation must survive a rewrite (meaning flips otherwise).
        ["not", "n't", "never", "no", "cannot", "unable", "without", "none", "nothing", "nobody", "neither", "nor",
         "cant", "dont", "didnt", "doesnt", "wont", "isnt", "wasnt", "arent", "werent", "couldnt", "shouldnt", "wouldnt", "havent", "hasnt", "hadnt"],
    ]

    /// Myanmar-group members that are too short to match safely as substrings on their own.
    private static let ambiguousMyanmarMembers: Set<String> = ["လ", "ပတ်", "မနက်"]

    private static func isMyanmar(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x1000...0x109F).contains($0.value) }
    }

    private static func contains(_ text: String, member: String, lowercased: String) -> Bool {
        if isMyanmar(member) { return text.contains(member) }
        if member == "n't" { return lowercased.contains("n't") || lowercased.contains("n’t") }
        let escaped = NSRegularExpression.escapedPattern(for: member)
        return lowercased.range(of: "(?<![a-z])\(escaped)(?![a-z])", options: .regularExpression) != nil
    }

    /// Groups the source uses (ignoring ambiguous short Myanmar members as triggers).
    static func keyTermGroupsPresent(in source: String) -> [Int] {
        let lower = source.lowercased()
        var hits: [Int] = []
        for (i, group) in keyTermGroups.enumerated() {
            let triggered = group.contains { member in
                if ambiguousMyanmarMembers.contains(member) { return false }
                return contains(source, member: member, lowercased: lower)
            }
            if triggered { hits.append(i) }
        }
        return hits
    }

    /// True when every key-term group in the source is still represented in the variant.
    static func keepsKeyTerms(_ variant: String, source: String) -> Bool {
        let lower = variant.lowercased()
        for i in keyTermGroupsPresent(in: source) {
            let ok = keyTermGroups[i].contains { contains(variant, member: $0, lowercased: lower) }
            if !ok { return false }
        }
        return true
    }

    /// Combined accept gate used before unmask/insert.
    static func isAcceptableVariant(_ variant: String, sourceMasked: String) -> Bool {
        guard passesBidirectionalCheck(variant: variant, sourceMasked: sourceMasked) else { return false }
        guard !looksLikeZawgyi(variant) else { return false }
        guard !exceedsRunawayLength(variant, sourceMasked: sourceMasked) else { return false }
        guard keepsKeyTerms(variant, source: sourceMasked) else { return false }
        return true
    }

    /// Format placeholders for target language and reject leftovers.
    static func unmask(
        _ variant: String,
        map: [String: PlaceholderValue],
        targetEnglish: Bool
    ) -> String? {
        var result = variant
        // Replace longer keys first so N10 isn't partially eaten by N1.
        let keys = map.keys.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return a > b
        }
        for key in keys {
            guard let value = map[key] else { continue }
            let rendered = render(value, targetEnglish: targetEnglish)
            result = result.replacingOccurrences(of: "{\(key)}", with: rendered)
        }
        // No raw placeholders may remain.
        if result.range(of: #"\{[NTC]\d+\}"#, options: .regularExpression) != nil {
            return nil
        }
        return result
    }

    static func render(_ value: PlaceholderValue, targetEnglish: Bool) -> String {
        switch value.kind {
        case .digits(let arabic):
            if targetEnglish {
                return arabic
            }
            return myanmarDigits(fromArabic: arabic)
        case .time(let hour, let minute, let style):
            switch style {
            case .twentyFourHour:
                let h = String(format: "%02d", hour)
                let m = String(format: "%02d", minute)
                let base = "\(h):\(m)"
                return targetEnglish ? base : myanmarDigits(fromArabic: base)
            case .twelveHour(let isPM):
                let displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
                let suffix = isPM ? " pm" : " am"
                if minute == 0 {
                    return "\(displayHour)\(suffix)"
                }
                let m = String(format: "%02d", minute)
                return "\(displayHour):\(m)\(suffix)"
            }
        case .custom(let original):
            return original
        }
    }

    // MARK: - Custom terms

    /// Non-empty terms sorted longest-first (stable for equal length).
    private static func prepareCustomTerms(_ terms: [String]) -> [String] {
        terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a < b
            }
    }

    /// Case-insensitive whole-term match with Unicode letter/digit boundaries (no `\b`).
    private static func matchCustomTerm(
        _ chars: [Character],
        at i: Int,
        terms: [String]
    ) -> (Int, String)? {
        guard i < chars.count, !terms.isEmpty else { return nil }
        // Whole-term: previous char must not be a letter/digit (Unicode-aware; no `\b`).
        if i > 0, isTermChar(chars[i - 1]) { return nil }

        for term in terms {
            let termChars = Array(term)
            let len = termChars.count
            guard len > 0, i + len <= chars.count else { continue }
            let end = i + len
            if end < chars.count, isTermChar(chars[end]) { continue }

            let slice = String(chars[i..<end])
            if slice.compare(term, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                return (len, slice)
            }
        }
        return nil
    }

    /// Characters that continue a term for Unicode-aware boundaries (letters + Arabic/Myanmar digits).
    private static func isTermChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || isDigit(c)
    }

    // MARK: - Tokenizers

    private static func matchTime(_ chars: [Character], at i: Int) -> (Int, PlaceholderValue)? {
        // Patterns: H:MM / HH:MM (Arabic or Myanmar digits), optional am/pm; or H am/pm / Ham/pm
        guard i < chars.count else { return nil }

        // H:MM[+am/pm]
        if let colon = matchClockWithColon(chars, at: i) {
            return colon
        }
        // H am / Hpm (no colon)
        if let ampm = matchHourAmPm(chars, at: i) {
            return ampm
        }
        return nil
    }

    private static func matchClockWithColon(_ chars: [Character], at i: Int) -> (Int, PlaceholderValue)? {
        var j = i
        guard let (hourLen, hourRaw) = takeDigitChunk(chars, at: j, maxDigits: 2) else { return nil }
        j += hourLen
        guard j < chars.count, chars[j] == ":" else { return nil }
        j += 1
        guard let (minLen, minRaw) = takeDigitChunk(chars, at: j, maxDigits: 2), minLen == 2 else { return nil }
        j += minLen

        let hourArabic = normalizeDigits(hourRaw)
        let minArabic = normalizeDigits(minRaw)
        guard let hour = Int(hourArabic), let minute = Int(minArabic),
              hour >= 0, hour <= 23, minute >= 0, minute <= 59 else { return nil }

        if let (ampmLen, isPM) = takeAmPm(chars, at: j) {
            j += ampmLen
            // Prefer twelve-hour lossless form when source had am/pm.
            let normalizedHour: Int
            if hour == 12 {
                normalizedHour = isPM ? 12 : 0
            } else if hour > 12 {
                // Unusual "15:00 pm" — keep written 24h hour.
                return (j - i, PlaceholderValue(kind: .time(hour: hour, minute: minute, style: .twentyFourHour)))
            } else {
                normalizedHour = isPM ? hour + 12 : hour
            }
            return (j - i, PlaceholderValue(kind: .time(
                hour: normalizedHour,
                minute: minute,
                style: .twelveHour(isPM: isPM)
            )))
        }

        // Bare clock without am/pm → keep as 24h display of the written numbers.
        return (j - i, PlaceholderValue(kind: .time(hour: hour, minute: minute, style: .twentyFourHour)))
    }

    private static func matchHourAmPm(_ chars: [Character], at i: Int) -> (Int, PlaceholderValue)? {
        guard let (hourLen, hourRaw) = takeDigitChunk(chars, at: i, maxDigits: 2) else { return nil }
        var j = i + hourLen
        guard let (ampmLen, isPM) = takeAmPm(chars, at: j) else { return nil }
        j += ampmLen
        let hourArabic = normalizeDigits(hourRaw)
        guard let hour = Int(hourArabic), hour >= 1, hour <= 12 else { return nil }
        let normalized = (hour == 12) ? (isPM ? 12 : 0) : (isPM ? hour + 12 : hour)
        return (j - i, PlaceholderValue(kind: .time(hour: normalized, minute: 0, style: .twelveHour(isPM: isPM))))
    }

    private static func takeAmPm(_ chars: [Character], at i: Int) -> (Int, Bool)? {
        var j = i
        // optional space
        var consumedSpace = 0
        while j < chars.count, chars[j] == " " || chars[j] == "\u{00A0}" {
            j += 1
            consumedSpace += 1
        }
        guard j < chars.count else { return nil }
        let rest = String(chars[j...]).lowercased()
        if rest.hasPrefix("pm") {
            let after = j + 2
            if after < chars.count, chars[after].isLetter { return nil }
            return (after - i, true)
        }
        if rest.hasPrefix("am") {
            let after = j + 2
            if after < chars.count, chars[after].isLetter { return nil }
            return (after - i, false)
        }
        _ = consumedSpace
        return nil
    }

    /// Digit run including common phone separators (hyphen, space, thin space). Currency symbols stay outside.
    private static func matchDigitRun(_ chars: [Character], at i: Int) -> (Int, String)? {
        guard i < chars.count, isDigit(chars[i]) else { return nil }
        var j = i
        var arabic = ""
        var lastWasDigit = false
        while j < chars.count {
            let c = chars[j]
            if isDigit(c) {
                arabic.append(normalizeDigit(c))
                lastWasDigit = true
                j += 1
                continue
            }
            // Separators only between digits (e.g. 09-123-4567)
            if lastWasDigit, isDigitSeparator(c), j + 1 < chars.count, isDigit(chars[j + 1]) {
                // Keep separator out of normalized id (digits only) but consume it.
                j += 1
                lastWasDigit = false
                continue
            }
            break
        }
        guard !arabic.isEmpty else { return nil }
        return (j - i, arabic)
    }

    private static func takeDigitChunk(_ chars: [Character], at i: Int, maxDigits: Int) -> (Int, String)? {
        guard i < chars.count, isDigit(chars[i]) else { return nil }
        var j = i
        var raw = ""
        while j < chars.count, isDigit(chars[j]), raw.count < maxDigits {
            raw.append(chars[j])
            j += 1
        }
        return (j - i, raw)
    }

    static func isDigit(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x0030...0x0039).contains(v) || (0x1040...0x1049).contains(v)
    }

    private static func isDigitSeparator(_ c: Character) -> Bool {
        c == "-" || c == " " || c == "\u{00A0}" || c == "\u{2009}" || c == "."
    }

    static func normalizeDigit(_ c: Character) -> Character {
        guard let v = c.unicodeScalars.first?.value else { return c }
        if (0x1040...0x1049).contains(v) {
            let ascii = 0x0030 + (v - 0x1040)
            return Character(UnicodeScalar(ascii)!)
        }
        return c
    }

    static func normalizeDigits(_ s: String) -> String {
        String(s.map(normalizeDigit))
    }

    static func myanmarDigits(fromArabic s: String) -> String {
        String(s.map { c in
            guard let v = c.unicodeScalars.first?.value, (0x0030...0x0039).contains(v) else { return c }
            return Character(UnicodeScalar(0x1040 + (v - 0x0030))!)
        })
    }

    // MARK: - Language heuristic (hint only)

    /// Prefer English target when source looks primarily Myanmar / Romanized Burmese.
    static func prefersEnglishTarget(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        let myanmar = scalars.filter { (0x1000...0x109F).contains($0.value) }.count
        if myanmar >= 2 { return true }
        // Light Romanized Burmese cues (not authoritative).
        let lower = text.lowercased()
        let cues = ["lar", "kya", "nay", "bae", "par", "lay", "mald", "shin"]
        let hits = cues.filter { lower.contains($0) }.count
        let latinLetters = text.filter { $0.isLetter && $0.isASCII }.count
        if hits >= 2 && myanmar == 0 && latinLetters > 0 { return true }
        return false
    }

    // MARK: - Runtime duplicate collapse

    /// Exact or trivial whitespace/punctuation-only difference.
    static func areTriviallySame(_ a: String, _ b: String) -> Bool {
        normalizeForDup(a) == normalizeForDup(b)
    }

    static func normalizeForDup(_ s: String) -> String {
        let folded = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stripped = folded.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.punctuationCharacters.contains(scalar)
        }
        return String(String.UnicodeScalarView(stripped))
    }
}
