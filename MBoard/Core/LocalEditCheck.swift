import Foundation

/// Safety checks for Local Translate / Local Grammar / Local Rewrite previews (no network).
enum LocalEditCheck {
    enum Verdict: Equatable {
        case ok
        /// Shown under the preview; the user still decides with Tab.
        case warn([String])
        /// Nothing is shown to insert.
        case block(String)
    }

    static let changedFactMessage = "A number, reference code or weekday changed. Nothing was replaced."
    static let changedQualifierMessage = "The edit may have changed a fact or qualifier. Nothing was replaced."

    /// Numbers (Myanmar digits folded to ASCII) and reference codes such as "AHU-3/B".
    static func protectedFacts(_ text: String) -> [String] {
        let ascii = text.unicodeScalars.map { u -> String in
            if (0x1040...0x1049).contains(u.value) { return String(u.value - 0x1040) }
            return String(u)
        }.joined()
        let pattern = #"[A-Z][A-Z0-9]*(?:[-/][A-Z0-9]+)+|[0-9]+(?:[.,:/-][0-9]+)*"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: ascii, range: NSRange(ascii.startIndex..., in: ascii))
            .compactMap { Range($0.range, in: ascii).map { String(ascii[$0]) } }.sorted()
    }

    static func weekdays(_ text: String) -> [Int] {
        let pairs = [
            ("monday", "တနင်္လာ"), ("tuesday", "အင်္ဂါ"), ("wednesday", "ဗုဒ္ဓဟူး"),
            ("thursday", "ကြာသပတေး"), ("friday", "သောကြာ"), ("saturday", "စနေ"), ("sunday", "တနင်္ဂနွေ")
        ]
        let value = text.lowercased().precomposedStringWithCanonicalMapping
        return pairs.enumerated().compactMap { i, pair in
            let english = value.range(of: "\\b" + pair.0 + "\\b", options: .regularExpression) != nil
            return english || value.contains(pair.1) ? i : nil
        }
    }

    /// Negations, conditions, hedges and currencies whose loss changes meaning.
    static func qualifiers(_ input: String) -> [String] {
        let normal = input.replacingOccurrences(of: "’", with: "'").lowercased()
            .replacingOccurrences(of: #"[a-z]+n't\b"#, with: "not", options: .regularExpression)
        let pattern = #"\b(?:not|no|never|none|without|except|unless|if|tentative|estimated|pending|only|may|might|could|must|subject to|excluding|including|sgd|usd|myr|gst|vat)\b"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: normal, range: NSRange(normal.startIndex..., in: normal))
            .compactMap { Range($0.range, in: normal).map { String(normal[$0]) } }.sorted()
    }

    private static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "if", "then", "than", "that", "this", "these", "those",
        "i", "me", "my", "we", "us", "our", "you", "your", "he", "him", "his", "she", "her", "it", "its",
        "they", "them", "their", "there", "here", "what", "which", "who", "whom", "whose", "when", "where",
        "why", "how", "is", "am", "are", "was", "were", "be", "been", "being", "do", "does", "did", "done",
        "have", "has", "had", "will", "would", "shall", "should", "can", "could", "may", "might", "must",
        "to", "of", "in", "on", "at", "by", "for", "with", "from", "about", "as", "into", "onto", "up",
        "down", "out", "over", "under", "again", "also", "just", "very", "too", "please", "kindly", "let",
        "know", "get", "got", "not", "no", "yes", "all", "any", "some", "each", "both", "more", "most",
        "much", "many", "such", "own", "same", "other", "now", "still", "yet", "already", "however",
        "hi", "hello", "dear", "thanks", "thank", "regards", "best", "s", "t", "ll", "re", "ve", "d", "m"
    ]

    private static func words(_ text: String) -> [String] {
        let normal = text.replacingOccurrences(of: "’", with: "'").lowercased()
        guard let re = try? NSRegularExpression(pattern: #"[a-z]+"#) else { return [] }
        return re.matches(in: normal, range: NSRange(normal.startIndex..., in: normal))
            .compactMap { Range($0.range, in: normal).map { String(normal[$0]) } }
    }

    static func stem(_ word: String) -> String {
        for suffix in ["ing", "ed", "es", "ly", "s"] where word.count > suffix.count + 2 && word.hasSuffix(suffix) {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    /// Edit distance where swapping two neighbouring letters ("recieve") counts as one edit.
    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
    }

    /// Content words in `result` that the writer never used. Spelling fixes ("recieve" →
    /// "receive", "slike" → "like") and word forms ("donut" → "donuts") don't count.
    static func addedWords(source: String, result: String) -> [String] {
        let sourceWords = Set(words(source))
        let sourceStems = Set(sourceWords.map(stem))
        var added: [String] = []
        for word in words(result) where !stopwords.contains(word) && word.count > 2 {
            let s = stem(word)
            if sourceWords.contains(word) || sourceStems.contains(s) { continue }
            let near = sourceWords.contains { src in
                src.count >= 3 && (src.hasPrefix(s) || s.hasPrefix(stem(src))
                    || distance(src, word) <= (word.count >= 6 ? 2 : 1))
            }
            if !near && !added.contains(word) { added.append(word) }
        }
        return added
    }

    /// Per AI Writing option (see `LocalWritingAction.check`).
    static func assess(source: String, result: String, check: LocalWritingAction.Check) -> Verdict {
        switch check {
        case .grammar: return assess(source: source, result: result, rewrite: false)
        case .faithful: return assess(source: source, result: result, rewrite: true)
        case .reworded:
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .block("The local model returned nothing. Nothing was replaced.") }
            guard protectedFacts(source) == protectedFacts(trimmed), weekdays(source) == weekdays(trimmed) else {
                return .block(changedFactMessage)
            }
            // Tone and style changes may add "could" or "please"; only a changed negation matters.
            let negations: Set<String> = ["not", "no", "never", "none", "without", "except", "unless"]
            let before = qualifiers(source).filter(negations.contains), after = qualifiers(trimmed).filter(negations.contains)
            return before == after ? .ok : .warn(["⚠ Check: a negation such as “not” changed"])
        case .reply:
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .block("The local model returned nothing.") }
            let known = Set(protectedFacts(source)), days = Set(weekdays(source))
            let invented = protectedFacts(trimmed).filter { !known.contains($0) }
            guard invented.isEmpty, weekdays(trimmed).allSatisfy(days.contains) else {
                return .block("The reply made up a number, time or day. Nothing was inserted.")
            }
            return trimmed.contains("[ ]") ? .warn(["⚠ Fill in the [ ] before sending"]) : .ok
        }
    }

    static func assess(source: String, result: String, rewrite: Bool) -> Verdict {
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .block("The local model returned nothing. Nothing was replaced.") }
        // Hard block in every mode: numbers, reference codes and weekdays must survive.
        guard protectedFacts(source) == protectedFacts(trimmed), weekdays(source) == weekdays(trimmed) else {
            return .block(changedFactMessage)
        }
        let ratio = Double(trimmed.count) / Double(max(1, source.count))
        let lengthOK = source.count < 40 || (ratio <= 1.5 && ratio >= 0.65)
        let qualifiersOK = qualifiers(source) == qualifiers(trimmed)
        let added = addedWords(source: source, result: trimmed)
        if !rewrite {
            guard lengthOK, qualifiersOK else { return .block(changedQualifierMessage) }
            return added.isEmpty ? .ok : .warn(["⚠ Check: added " + quoted(added)])
        }
        var warnings: [String] = []
        if !added.isEmpty { warnings.append("⚠ Check: added " + quoted(added)) }
        if !qualifiersOK {
            let before = qualifiers(source), after = qualifiers(trimmed)
            let lost = before.filter { q in before.filter { $0 == q }.count > after.filter { $0 == q }.count }
            let gained = after.filter { q in after.filter { $0 == q }.count > before.filter { $0 == q }.count }
            let changed = Array(NSOrderedSet(array: lost + gained)) as? [String] ?? []
            warnings.append("⚠ Check: changed " + quoted(changed.isEmpty ? ["a qualifier"] : changed))
        }
        // Rewrites are meant to trim filler, so only a drastic change in length is worth a note.
        if source.count >= 40 && (ratio < 0.4 || ratio > 2) {
            warnings.append(ratio < 1 ? "⚠ Check: much shorter than your text" : "⚠ Check: much longer than your text")
        }
        return warnings.isEmpty ? .ok : .warn(warnings)
    }

    private static func quoted(_ words: [String]) -> String {
        words.prefix(4).map { "“\($0)”" }.joined(separator: ", ") + (words.count > 4 ? "…" : "")
    }
}
