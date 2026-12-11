import Foundation

/// Word-level English autocorrect, applied the moment a word is finished (space, Return,
/// punctuation) — like iPhone / macOS "Correct spelling automatically", but inside MBoard so
/// it works in every app. Offline: the curated typo list, unambiguous contractions and the
/// macOS spelling dictionary. Sentence-level fixes are left to Auto Grammar (AI, after a pause).
///
/// Conservative on purpose: a wrong silent change is worse than a missed one.
enum EnglishAutocorrect {
    static let prefKey = "englishAutocorrectEnabled"
    /// On by default; menu "Auto-correct Spelling (English)".
    static var isEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: prefKey) == nil ? true : UserDefaults.standard.bool(forKey: prefKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: prefKey) }
    }

    /// - Parameters:
    ///   - word: the word just typed (letters and apostrophes only).
    ///   - isRejected: words the user reverted with Backspace. Never corrected again.
    ///   - isKnownWord: the user's own learned words. Not second-guessed by the spelling
    ///     dictionary (the curated typo list still applies, so a learned "teh" is still fixed).
    ///   - spellGuess: the system's autocorrection for a misspelled word, or nil when the word
    ///     is spelled correctly / there is no confident guess.
    static func correction(
        for word: String,
        isRejected: (String) -> Bool = { _ in false },
        isKnownWord: (String) -> Bool,
        spellGuess: (String) -> String?
    ) -> String? {
        guard word.count >= 1,
              word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }),
              word.contains(where: \.isLetter) else { return nil }

        if isRejected(word.lowercased()) { return nil }
        if word == "i" { return "I" }
        guard word.count >= 2 else { return nil }

        // Acronyms (ASAP, HVAC) and inner capitals (iPhone, McDonald) are deliberate.
        let letters = word.filter(\.isLetter)
        if letters.count > 1, letters.allSatisfy(\.isUppercase) { return nil }
        if word.dropFirst().contains(where: \.isUppercase) { return nil }

        if let fixed = Completions.commonEnglishTypoCorrection(for: word) {
            return matchCase(fixed, like: word)
        }
        if !word.contains("'"), !word.contains("’"), let form = Completions.englishContraction(for: word) {
            return form.hasPrefix("I'") ? form : matchCase(form, like: word)
        }

        if isKnownWord(word) || isKnownWord(word.lowercased()) { return nil }
        // Chat shorthand is intentional; Auto Grammar expands it at sentence level.
        if chatShorthand.contains(word.lowercased()) { return nil }
        guard word.count >= 3, let guess = spellGuess(word) else { return nil }
        let g = guess.lowercased(), w = word.lowercased()
        guard g != w, !guess.contains(" "), guess.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return nil }
        // Short words have many neighbours: allow one edit; longer words two.
        let maxEdits = word.count <= 4 ? 1 : 2
        guard editDistance(w, g) <= maxEdits else { return nil }
        return matchCase(guess, like: word)
    }

    static let chatShorthand: Set<String> = [
        "thx", "tks", "pls", "plz", "btw", "lol", "omg", "idk", "imo", "tmr", "tmrw", "tdy",
        "ystd", "asap", "fyi", "brb", "np", "ty", "ok", "okk", "kk", "msg", "pic", "pics",
        "bcz", "bcos", "coz", "cuz", "wanna", "gonna", "gotta", "lemme", "dunno", "yeah", "yep",
        "nope", "hmm", "haha", "hehe", "ppl", "abt", "rgds", "pax", "eta", "etd", "wfh", "ooo",
    ]

    /// "Teh" → "The", "teh" → "the". Guesses that carry their own capitals (proper nouns) keep them.
    static func matchCase(_ correction: String, like typed: String) -> String {
        guard let first = typed.first, first.isUppercase,
              let cFirst = correction.first else { return correction }
        return cFirst.uppercased() + correction.dropFirst()
    }

    /// Optimal string alignment distance (Levenshtein + adjacent transposition).
    static func editDistance(_ a: String, _ b: String) -> Int {
        let s = Array(a), t = Array(b)
        if s.isEmpty { return t.count }
        if t.isEmpty { return s.count }
        var d = Array(repeating: Array(repeating: 0, count: t.count + 1), count: s.count + 1)
        for i in 0...s.count { d[i][0] = i }
        for j in 0...t.count { d[0][j] = j }
        for i in 1...s.count {
            for j in 1...t.count {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, s[i - 1] == t[j - 2], s[i - 2] == t[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[s.count][t.count]
    }
}

/// Remembers the last autocorrection so an immediate Backspace can put the typed word back.
struct EnglishAutocorrectUndo: Equatable {
    let original: String
    let corrected: String
    /// UTF-16 location where the corrected word starts in the host.
    let location: Int
}

/// Tracks whether the English word being typed belongs to an email address, URL, file path,
/// @handle or similar run with no spaces (`jeff@gmail.com`, `example.com/docs`, `a_b`).
/// Word suggestions, autocorrect and learning stay out of those: the popup used to cover the
/// browser's own email autofill list, and autocorrect could "fix" `gmial` inside an address.
struct EnglishTokenContext: Equatable {
    /// True from the first glued letter until whitespace / Return / caret move.
    private(set) var isTechnical = false
    private var last: Character?

    /// Characters that start a technical run outright.
    static let technicalMarks: Set<Character> = ["@", "/", "\\", "_", "#", "~", "=", "&", "%", "+", "|", "<", ">", "^", "$"]
    /// A word may follow these with no space and still be prose (`(word`, `"word`, `well-known`).
    static let proseOpeners: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘", "«", "-", "–", "—", "*"]

    /// Feed every character the user types in English mode (before the host inserts it).
    mutating func typed(_ ch: Character) {
        defer { last = ch }
        if ch.isWhitespace || ch.isNewline {
            isTechnical = false
            return
        }
        if Self.technicalMarks.contains(ch) {
            isTechnical = true
            return
        }
        guard EnglishToken.part(ch) else { return }
        // A word that starts glued to a non-space mark (`gmail` after `@`, `com` after `.`,
        // `abc` after `123`) is part of a technical token, not prose.
        if let prev = last, !EnglishToken.part(prev), !prev.isWhitespace, !Self.proseOpeners.contains(prev) {
            isTechnical = true
        }
    }

    /// Space / Return / Tab / caret move / click: next word starts fresh.
    mutating func reset() {
        isTechnical = false
        last = nil
    }

    /// Convenience for tests: feed a whole string.
    mutating func typed(_ text: String) {
        for ch in text { typed(ch) }
    }
}
