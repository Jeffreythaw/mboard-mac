import Foundation

struct Completion: Equatable {
    let title: String
    let suffix: String
    var myanmarOriginal: String? = nil
    var isShortcut = false
    var learned = false
    var isAI = false
    /// Rewrite axis label shown in the candidate hint (`Friendly` / `Professional` / `Brief`).
    var toneLabel: String? = nil
    var isRewrite = false
    /// Non-insertable row (error / confirm / guidance / toast).
    var isActionRow = false
    var isErrorRow = false
    var isConfirmRow = false
    enum Action: Equatable {
        case append, replace(EnglishToken), selection, keep
        case textReplacement(TextReplacementMatch), keepShortcut(String)
        /// Append the answer after a typed `expr=` (host already ends with `=`).
        case equation
        /// Replace the typed expression with the computed answer.
        case arithmeticResult(TextReplacementMatch)
        /// Offline next-word prediction (unused by mac IMK today; reserved for Core parity).
        case nextWord
        /// Rewrite variant: replace the snapshotted draft span.
        case rewriteInsert
        /// Confirm / guidance / configure action — handled by rewrite state machine.
        case rewriteAction(String)
        /// Auto Grammar suggestion: replace the just-finished sentence after host re-verify.
        case autoGrammarInsert
        /// Auto Grammar notice ("fixed · ⌃⌥Z undo"): display only, never inserts.
        case autoGrammarNotice
    }
    var action = Action.append

    var keepsSpelling: Bool {
        switch action {
        case .keep, .keepShortcut: return true
        default: return false
        }
    }

    var isTextReplacement: Bool {
        if case .textReplacement = action { return true }
        return false
    }

    var isArithmetic: Bool {
        switch action {
        case .equation, .arithmeticResult: return true
        default: return false
        }
    }

    /// True when Tab/Enter/click must not insert `title` as host text.
    var isNonInsertableRow: Bool {
        isActionRow || isErrorRow || isConfirmRow
    }

    static func rewriteVariant(text: String, tone: String) -> Completion {
        Completion(title: text, suffix: text, isAI: true, toneLabel: tone, isRewrite: true, action: .rewriteInsert)
    }

    /// One Auto Grammar row. Not a Rewrite session row: digits/Enter keep their normal meaning.
    static func autoGrammar(_ corrected: String) -> Completion {
        Completion(title: corrected, suffix: corrected, isAI: true, toneLabel: "Grammar ⇥", action: .autoGrammarInsert)
    }

    var isAutoGrammar: Bool {
        if case .autoGrammarInsert = action { return true }
        return false
    }

    static func autoGrammarNotice(_ text: String) -> Completion {
        Completion(title: text, suffix: "", isAI: true, toneLabel: "Grammar", action: .autoGrammarNotice)
    }

    var isAutoGrammarNotice: Bool {
        if case .autoGrammarNotice = action { return true }
        return false
    }

    static func rewriteError(_ message: String, actionID: String = "dismiss") -> Completion {
        Completion(
            title: message,
            suffix: "",
            isAI: true,
            isActionRow: true,
            isErrorRow: true,
            action: .rewriteAction(actionID)
        )
    }

    static func rewriteConfirm(_ message: String, actionID: String) -> Completion {
        Completion(
            title: message,
            suffix: "",
            isAI: true,
            isActionRow: true,
            isConfirmRow: true,
            action: .rewriteAction(actionID)
        )
    }

    static func rewriteGuidance(_ message: String, actionID: String = "dismiss") -> Completion {
        Completion(
            title: message,
            suffix: "",
            isAI: true,
            isActionRow: true,
            action: .rewriteAction(actionID)
        )
    }

    func confirmed(from original: HostContext, to result: HostContext) -> Bool {
        guard let visible = result.before, !visible.isEmpty, result != original || keepsSpelling else { return false }
        let before = original.before ?? "", after = original.after ?? ""
        switch action {
        case .keepShortcut(let input):
            return result == original && original.document != nil && original.selection?.isEmpty != false
                && before.hasSuffix(input)
        case .textReplacement(let match), .arithmeticResult(let match):
            return match.confirmed(from: original, to: result)
        case .keep:
            guard result == original, original.document != nil, original.selection?.isEmpty != false,
                  let token = EnglishToken(before: before, after: after) else { return false }
            return token.word == title
        case .append, .nextWord, .equation:
            return result.matchesCaret(in: original, before: before + suffix, after: after)
        case .selection:
            return result.matchesCaret(in: original, before: before + title, after: after)
        case .replace(let token):
            return result.matchesCaret(in: original, before: before.dropLast(token.left.count) + title,
                                       after: String(after.dropFirst(token.right.count)))
        case .rewriteInsert, .rewriteAction, .autoGrammarInsert, .autoGrammarNotice:
            return false
        }
    }
}

extension HostContext {
    // A host may expose a sliding window on either side of the caret.
    func matchesCaret(in original: HostContext, before expectedLeft: String, after expectedRight: String) -> Bool {
        guard original.document != nil, document == original.document, selection?.isEmpty != false else { return false }
        let left = (before ?? "").utf8, right = (after ?? "").utf8
        let leftCount = min(left.count, expectedLeft.utf8.count)
        let rightCount = min(right.count, expectedRight.utf8.count)
        return left.isEmpty == expectedLeft.isEmpty && right.isEmpty == expectedRight.isEmpty
            && left.suffix(leftCount).elementsEqual(expectedLeft.utf8.suffix(leftCount))
            && right.prefix(rightCount).elementsEqual(expectedRight.utf8.prefix(rightCount))
    }
}

/// A decision about one verified insertion point. It is never persisted as a spelling preference.
struct EnglishCaseChoice {
    enum Action: Equatable {
        case keepSpelling, afterKeptSpelling, retryLowercase, automaticInitial, undoCapitalization(original: String)
    }
    let action: Action
    let caret: HostContext

    func action(at context: HostContext) -> Action? {
        guard caret.document != nil, caret == context, context.selection?.isEmpty != false else { return nil }
        return action
    }

    @MainActor func afterBackspace(from before: HostContext, in host: BurmeseEditHost) -> Self? {
        let after = host.context
        guard let action = action(at: before), after != before, let left = before.before, !left.isEmpty,
              after.matchesCaret(in: before, before: String(left.dropLast()), after: before.after ?? "")
        else { return nil }
        switch action {
        case .afterKeptSpelling:
            return Self(action: .keepSpelling, caret: after)
        case .automaticInitial:
            return Self(action: .retryLowercase, caret: after)
        case .undoCapitalization(let original):
            guard let token = EnglishToken(before: after.before ?? "", after: after.after ?? ""),
                  token.left == original.uppercased(), token.right.isEmpty,
                  token.replace(with: original, at: after, in: host) else { return nil }
            return Self(action: .keepSpelling, caret: host.context)
        default: return nil
        }
    }
}

/// Both segments contain only English letters and internal apostrophes. Keeping the
/// split at the original caret lets a tap edit just the word the user inspected.
struct EnglishToken: Equatable {
    let left: String
    let right: String
    var word: String { left + right }

    static func isLetter(_ c: Character) -> Bool {
        c.isLetter && c.unicodeScalars.first?.properties.name?.hasPrefix("LATIN ") == true
    }

    static func part(_ c: Character) -> Bool { isLetter(c) || c == "'" || c == "’" }

    static func standalonePronoun(at context: HostContext, before input: String) -> Self? {
        guard let left = context.before, left.last == "i", context.document != nil,
              context.selection?.isEmpty != false, let next = input.first,
              next.isWhitespace || ".,!?;:’')]}”\"—…၊။".contains(next),
              let token = Self(before: left, after: context.after ?? ""), token.left == "i",
              token.right.isEmpty else { return nil }
        return token
    }

    func previousWord(in before: String) -> String? {
        let prefix = before.dropLast(left.count)
        guard prefix.last == " " else { return nil }
        let window = prefix.reversed().prefix(97)
        let spaces = window.prefix { $0 == " " }.count
        let previous = window.dropFirst(spaces).prefix(while: { !$0.isWhitespace })
        guard spaces + previous.count < 97 else { return nil }
        let word = String(previous.reversed())
        guard let token = EnglishToken(before: word, after: ""), token.word == word else { return nil }
        return word
    }

    init?(before: String, after: String) {
        // Reject an unbroken run beyond our inspection window. Truncating and
        // matching its tail could treat part of an address as a standalone word.
        let leftRun = before.reversed().prefix(97).prefix { !$0.isWhitespace }
        let rightRun = after.prefix(97).prefix { !$0.isWhitespace }
        guard leftRun.count < 97, rightRun.count < 97 else { return nil }
        let nearby = String(leftRun.reversed()) + rightRun
        guard !nearby.contains(where: { "@#/_".contains($0) || $0.isNumber }),
              !nearby.contains("://"),
              !zip(nearby, nearby.dropFirst()).contains(where: { $0 == "." && Self.isLetter($1) })
        else { return nil }
        var leading = String(before.reversed().prefix(while: Self.part).reversed())
        var trailing = String(after.prefix(while: Self.part))
        // Opening and closing quotes belong to the surrounding sentence.
        if trailing.isEmpty, let last = leading.last, last == "'" || last == "’",
           leftRun.contains("‘") || leading.first == "'" { return nil }
        while let first = leading.first, !Self.isLetter(first) { leading.removeFirst() }
        while let last = trailing.last, !Self.isLetter(last) { trailing.removeLast() }
        guard let first = (leading + trailing).first, Self.isLetter(first),
              leading.count + trailing.count <= 48 else { return nil }
        left = leading
        right = trailing
    }

    /// Keep matching characters on both sides, including the suffix to the right
    /// of the caret. Move only through the validated word and never delete a neighbor.
    @MainActor
    func replace(with target: String, at original: HostContext, in host: BurmeseEditHost) -> Bool {
        guard original.document != nil, original.selection?.isEmpty != false,
              host.context == original,
              EnglishToken(before: original.before ?? "", after: original.after ?? "") == self
        else { return false }
        let shared = zip(word, target).prefix { $0 == $1 }.count
        let old = word.dropFirst(shared), new = target.dropFirst(shared)
        let tail = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let untouched = String(old.suffix(tail))
        let removed = String(old.dropLast(tail))
        let inserted = String(new.dropLast(tail))
        let prefix = String((original.before ?? "").dropLast(left.count)) + word.prefix(shared)
        let remaining = untouched + (original.after ?? "").dropFirst(right.count)
        let move = right.utf16.count - untouched.utf16.count
        if move != 0 { host.moveCaret(byUTF16: move) }
        let start = host.context
        guard start.matchesCaret(in: original, before: prefix + removed, after: remaining),
              (start.before ?? "").hasSuffix(removed) else { return false }

        // A filtering field can reject a suggestion. Insert first so a rejection
        // leaves the original text intact, even if the preceding letters repeat.
        if !inserted.isEmpty {
            host.insert(inserted)
            let staged = host.context
            if staged == start {
                if move != 0 { host.moveCaret(byUTF16: -move) }
                return false
            }
            guard staged.matchesCaret(in: original, before: prefix + removed + inserted, after: remaining)
            else { return false }
            if !removed.isEmpty { host.moveCaret(byUTF16: -inserted.utf16.count) }
        }

        var oldFragment = removed[...]
        while !oldFragment.isEmpty {
            let current = host.context
            guard current.matchesCaret(in: original, before: prefix + oldFragment, after: inserted + remaining),
                  current.before?.hasSuffix(oldFragment) == true else { return false }
            host.deleteBackward()
            oldFragment.removeLast()
        }
        let advance = untouched.utf16.count + (removed.isEmpty ? 0 : inserted.utf16.count)
        if advance != 0 { host.moveCaret(byUTF16: advance) }
        return host.context.matchesCaret(in: original, before: prefix + inserted + untouched,
                                         after: String((original.after ?? "").dropFirst(right.count)))
    }
}

struct DeferredEnglishSpace {
    private var anchor: HostContext?
    private var accepted = ""

    mutating func remember(_ context: HostContext, accepted title: String) {
        anchor = nil
        accepted = title
        guard context.document != nil, matchesAcceptedEnd(context) else { return }
        anchor = context
    }

    // A confirmed replacement may be longer than the host's visible text window.
    private func matchesAcceptedEnd(_ context: HostContext) -> Bool {
        guard context.selection?.isEmpty != false, (context.after ?? "").isEmpty,
              let left = context.before, !left.isEmpty, !accepted.isEmpty else { return false }
        return left.hasSuffix(accepted) || accepted.hasSuffix(left)
    }

    func applies(at context: HostContext) -> Bool {
        guard let anchor, anchor.document == context.document, matchesAcceptedEnd(context),
              let original = anchor.before, let current = context.before else { return false }
        if original == current { return true }
        return (accepted.hasSuffix(original) && current.hasSuffix(original))
            || (accepted.hasSuffix(current) && original.hasSuffix(current))
    }

    mutating func observe(_ context: HostContext) {
        guard applies(at: context) else { anchor = nil; return }
        if let original = anchor?.before, context.before?.count ?? 0 > original.count {
            anchor = context
        }
    }

    mutating func consume(before key: String, at context: HostContext) -> Bool {
        defer { anchor = nil }
        return applies(at: context) && key.count == 1 && key.first.map(EnglishToken.isLetter) == true
    }
}

/// Owns only a contiguous run of verified key insertions. A separator stages
/// the word until the next input so deleting it immediately cancels learning.
struct EnglishTypingHistory {
    struct Entry {
        let word: String
        let previous: String?
        let intentionalCase: Bool
    }
    private var anchor: HostContext?
    private var current: Entry?
    private var picked = false
    private var separator: Character?
    var awaitsSettlement: Bool { current != nil && separator != nil && separator != "." && separator != ":" && !picked }

    mutating func settled(at context: HostContext) -> Entry? {
        guard anchor == context, awaitsSettlement else { return nil }
        picked = true // Already counted. Keep the boundary for the next word.
        return current
    }

    mutating func finish() -> Entry? {
        defer { self = Self() }
        return separator != nil && !picked ? current : nil
    }

    mutating func observe(_ context: HostContext) {
        if anchor != context { self = Self() }
    }

    mutating func accepted(_ word: String, from before: HostContext, to after: HostContext) -> String? {
        observe(before)
        let previous = current?.previous
        current = Entry(word: word, previous: previous, intentionalCase: false)
        picked = true
        separator = nil
        anchor = after
        return previous
    }

    mutating func deleted(from before: HostContext, to after: HostContext) {
        observe(before)
        guard let entry = current, let old = before.before, !old.isEmpty,
              after.matchesCaret(in: before, before: String(old.dropLast()), after: before.after ?? "")
        else { self = Self(); return }
        anchor = after
        if separator != nil { separator = nil; return }
        let shorter = String(entry.word.dropLast())
        current = shorter.isEmpty ? nil : Entry(word: shorter, previous: entry.previous, intentionalCase: entry.intentionalCase)
        picked = false
    }

    mutating func inserted(_ text: String, from before: HostContext, to after: HostContext,
                           automaticInitial: Bool = false) -> Entry? {
        observe(before)
        guard before != after, before.selection?.isEmpty != false,
              after.matchesCaret(in: before, before: (before.before ?? "") + text, after: before.after ?? ""),
              let key = text.last else { self = Self(); return nil }
        let startsAfterSpace = text.count == 2 && text.first == " " && EnglishToken.isLetter(key)
            && (picked || Language.english.needsWordSpace(before: String(key), at: before))
        guard text.count == 1 || startsAfterSpace else { self = Self(); return nil }
        if startsAfterSpace { separator = " " }
        let boundary = separator
        let previous = boundary == " " ? current?.word : nil
        var completed: Entry?
        if let boundary {
            // A period followed directly by a letter may be part of an address.
            if (boundary != "." && boundary != ":") || key.isWhitespace { completed = finish() }
            else { self = Self() }
        }
        anchor = after
        if EnglishToken.part(key) {
            let word = (current?.word ?? "") + String(key)
            guard let token = EnglishToken(before: after.before ?? "", after: after.after ?? ""),
                  token.right.isEmpty, token.left == word else { self = Self(); return completed }
            current = Entry(word: word, previous: current?.previous ?? previous,
                            intentionalCase: current?.intentionalCase ?? !automaticInitial)
            picked = false
        } else if let entry = current, let last = entry.word.last, EnglishToken.isLetter(last),
                  key.isWhitespace || ".,!?;:".contains(key) {
            separator = key
        } else { self = Self() }
        return completed
    }
}

enum Completions {
    // A short allowlist also works without an installed English spelling dictionary.
    private static let joinedPhrases = [
        "thank you", "see you", "good morning", "how are", "are you",
        "can you", "let me", "call me", "miss you", "love you", "on my", "of course",
        "a lot", "for you", "see ya", "right now", "talk soon", "take care"
    ]
    // Index prefixes only after the user has started the second word. For
    // shared prefixes (e.g. seey), the phrase list supplies the tie-breaker.
    private static let joinedPrefixes: [String: String] = {
        var index = [String: String]()
        for phrase in joinedPhrases {
            let words = phrase.split(separator: " ")
            var prefix = String(words[0])
            for letter in words[1] {
                prefix.append(letter)
                if index[prefix] == nil || prefix.count == phrase.count - 1 {
                    index[prefix] = phrase
                }
            }
        }
        return index
    }()

    static func joinedPhrase(for token: EnglishToken, allCaps: Bool) -> Completion? {
        let source = token.word
        guard let phrase = joinedPrefixes[key(source)],
              let space = phrase.firstIndex(of: " ") else { return nil }
        let joined = phrase.replacingOccurrences(of: " ", with: "")
        guard token.right.isEmpty || source.count == joined.count else { return nil }
        let boundary = phrase.distance(from: phrase.startIndex, to: space)
        var title = String(source.prefix(boundary)) + " " + source.dropFirst(boundary)
        title += joined.dropFirst(source.count)
        if allCaps || source == source.uppercased() { title = title.uppercased() }
        return Completion(title: title, suffix: "", action: .replace(token))
    }

    /// Popup order for an English word (mac IMK). When the typed word is misspelled and the
    /// offline rules have a fix (typo list, contraction, missed space, dictionary guess), the
    /// fixes come FIRST, followed by the exact typed spelling as a "keep" row, then prefix
    /// completions. Otherwise prefix completions (learned / bigram / AI) lead as before.
    /// Like upstream MBoard: a correction is something you pick, the typed word stays one tap away.
    static func orderEnglishPopup(
        prefixMatches: [Completion],
        core: [Completion],
        misspelled: Bool,
        canReplace: Bool,
        limit: Int
    ) -> [Completion] {
        func isReplace(_ c: Completion) -> Bool {
            if case .replace = c.action { return true }
            return false
        }
        var results: [Completion] = []
        var seen = Set<String>()
        func add(_ c: Completion) {
            guard results.count < limit, seen.insert(c.title.lowercased()).inserted else { return }
            results.append(c)
        }
        let fixes = canReplace ? core.filter(isReplace) : []
        if misspelled, !fixes.isEmpty {
            for c in fixes.prefix(max(1, limit - 1)) { add(c) }
            if limit >= 2, let keep = core.first(where: { $0.action == .keep }) {
                add(keep)  // fixes used at most limit - 1 slots, so this always fits
            }
            for c in prefixMatches { add(c) }
            for c in core where !c.keepsSpelling && !isReplace(c) { add(c) }
            return results
        }
        for c in prefixMatches { add(c) }
        for c in core where !c.keepsSpelling {
            if !canReplace, isReplace(c) { continue }
            add(c)
        }
        return results
    }

    static func englishSuggestions(_ token: EnglishToken, apple: [String], guesses: [String],
                                   learned: [String], allCaps: Bool, personalCase: [String: String] = [:]) -> [Completion] {
        let source = token.word
        var choices: [Completion] = []
        var seen = Set([key(source)])
        func offer(_ spelling: String) {
            guard choices.count < 3, seen.insert(key(spelling)).inserted else { return }
            let title: String
            if allCaps || source == source.uppercased() { title = spelling.uppercased() }
            else if source.first?.isUppercase == true { title = spelling.prefix(1).uppercased() + spelling.dropFirst() }
            else { title = spelling }
            choices.append(Completion(title: title, suffix: "", action: .replace(token)))
        }
        func offerSplit(_ phrase: String) {
            guard let space = phrase.firstIndex(of: " ") else { return }
            let boundary = phrase.distance(from: phrase.startIndex, to: space)
            offer(String(source.prefix(boundary)) + " " + source.dropFirst(boundary))
        }
        if let phrase = joinedPhrase(for: token, allCaps: allCaps) {
            choices.append(phrase)
            seen.insert(key(phrase.title))
        }
        let literal = key(source)
        let learnedWord = learned.first { key($0) == literal }
        let known = learnedWord != nil
        let preferredCase = personalCase[literal]
        let sameSpelling = (preferredCase ?? learnedWord) == source
        let contraction = contractions[literal]
        let secondaryContraction = contraction != nil && (ambiguousContractions.contains(literal) || known)
        // Prefer an established correction over a speculative dictionary split.
        if !sameSpelling, let correction = commonTypos[literal] { offer(correction) }
        if let contraction, !secondaryContraction { offer(contraction) }
        if known, !allCaps, source == source.lowercased(), let spelling = preferredCase,
           spelling != source, spelling.caseInsensitiveCompare(source) == .orderedSame {
            choices.append(Completion(title: spelling, suffix: "", learned: true, action: .replace(token)))
        }
        // A spelling dictionary may itself propose a missed space. Accept only
        // splits which preserve every typed letter and introduce one space.
        for guess in guesses where choices.isEmpty && !known && contraction == nil {
            let parts = guess.components(separatedBy: " ")
            if parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isLetter) }),
               key(parts.joined()) == key(source) { offerSplit(guess) }
        }
        let spellings = guesses.filter { !$0.isEmpty && $0.allSatisfy(EnglishToken.part) && key($0) != literal }
        if token.right.isEmpty {
            let extensionsOfPrefix = spellings.filter { key($0).hasPrefix(literal) }
            let completions = matches(before: source, language: .english, apple: apple + extensionsOfPrefix,
                                      learned: learned, allCaps: allCaps).map {
                candidate -> Completion in
                guard candidate.learned, !allCaps, let spelling = personalCase[key(candidate.title)],
                      source == source.lowercased() || spelling.hasPrefix(source),
                      spelling.caseInsensitiveCompare(candidate.title) == .orderedSame,
                      spelling != candidate.title else { return candidate }
                return Completion(title: spelling, suffix: "", learned: true, action: .replace(token))
            }
            let contractionKey = contraction.map(key)
            let alternatives = known ? [] : spellings.filter { !key($0).hasPrefix(literal) && key($0) != contractionKey }
            if let swap = alternatives.first(where: { isAdjacentSwap(literal, key($0)) }) { offer(swap) }
            let slots = alternatives.isEmpty && !secondaryContraction ? 3 : 2
            for candidate in completions where choices.count < slots && seen.insert(key(candidate.title)).inserted {
                choices.append(candidate)
            }
            if let contraction, secondaryContraction {
                if choices.isEmpty {
                    choices.append(Completion(title: source, suffix: "", learned: known, action: .keep))
                }
                offer(contraction)
            }
            for guess in alternatives { offer(guess) }
            for candidate in completions where choices.count < 3 && seen.insert(key(candidate.title)).inserted {
                choices.append(candidate)
            }
        } else {
            if let contraction, secondaryContraction { offer(contraction) }
            if !known { for guess in spellings { offer(guess) } }
        }
        // Keep the literal available beside a correction, even when all three slots are contested.
        if source == "i" && !choices.contains(where: { $0.title == "I" }) {
            choices.insert(Completion(title: "I", suffix: "", action: .replace(token)), at: 0)
        }
        let correction = choices.first { candidate in
            if case .replace = candidate.action { return true }
            return false
        }
        if let correction,
           !choices.contains(where: { $0.action == .keep }) {
            let first = choices[0]
            let second = first == correction ? choices.dropFirst().first : correction
            choices = [first, second].compactMap { $0 }
            choices.append(Completion(title: source, suffix: "", action: .keep))
        }
        return choices
    }

    // B2 / U7+: common office + engineering slips that should correct before work-vocab fill.
    private static let commonTypos: [String: String] = [
        "teh": "the", "helo": "hello", "thier": "their", "recieve": "receive",
        "adn": "and", "becuase": "because", "becasue": "because", "becouse": "because",
        "seperate": "separate", "seperated": "separated", "seperation": "separation",
        "occured": "occurred", "occurence": "occurrence", "definately": "definitely",
        "untill": "until", "accomodate": "accommodate", "accomodation": "accommodation",
        "neccessary": "necessary", "necesary": "necessary", "sucess": "success",
        "adress": "address", "enviroment": "environment", "enviromental": "environmental",
        "lenght": "length", "wierd": "weird", "tommorow": "tomorrow", "tommorrow": "tomorrow",
        "begining": "beginning", "freind": "friend", "goverment": "government",
        "buisness": "business", "recomend": "recommend", "recomendation": "recommendation",
        "maintainance": "maintenance", "maintanance": "maintenance",
        "commisioning": "commissioning", "commision": "commission",
        "specifcation": "specification", "specfication": "specification",
        "equipement": "equipment", "equiptment": "equipment",
        "quotion": "quotation", "quatation": "quotation", "qoutation": "quotation",
        "acknowlege": "acknowledge", "acknowledement": "acknowledgement",
        "aproval": "approval", "appoval": "approval", "avaliable": "available",
        "immediatly": "immediately", "immediatelly": "immediately",
        "refrigarant": "refrigerant", "refriderant": "refrigerant",
        "temprature": "temperature", "tempature": "temperature",
        "coodination": "coordination", "cordinate": "coordinate",
        "responsability": "responsibility", "oppurtunity": "opportunity",
        "schedual": "schedule", "shedule": "schedule", "scheduel": "schedule",
        "attachement": "attachment", "attachmant": "attachment",
        "refering": "referring", "prefered": "preferred", "transfered": "transferred",
        "instalation": "installation", "installtion": "installation",
        "rectifcation": "rectification", "warrenty": "warranty",
        "complience": "compliance", "complaince": "compliance",
        "submision": "submission", "submittion": "submission",
        "variaton": "variation", "vairation": "variation",
        "engeneering": "engineering", "enginering": "engineering",
        "contracter": "contractor", "subcontracter": "subcontractor",
        "architecht": "architect", "architech": "architect",
        "reciept": "receipt", "recievd": "received", "recieved": "received",
        "foward": "forward", "follwing": "following", "infomation": "information",
        "docuement": "document", "documnet": "document",
        "proejct": "project", "porject": "project",
        "udpate": "update", "upadte": "update",
        "reivew": "review", "reveiw": "review",
        "responce": "response", "reponse": "response",
        "calender": "calendar", "collegue": "colleague", "colleage": "colleague",
        "convienence": "convenience", "convience": "convenience",
        "appriciate": "appreciate", "apprecate": "appreciate",
        "singaproe": "singapore", "singpore": "singapore",
    ]

    // Removing one apostrophe gives an exact lookup, even if UIKit considers
    // the typed form valid or the installed spelling dictionary is unavailable.
    private static let contractions = Dictionary(uniqueKeysWithValues: """
        I'm I've I'll I'd you're you've you'll you'd we're we've we'll we'd they're they've they'll they'd
        he's he'll he'd she's she'll she'd it's it'll that'd that's that'll there'd there's there'll
        what's what'll who'd who's how's how'd let's isn't aren't wasn't weren't don't doesn't didn't
        can't couldn't won't wouldn't shouldn't haven't hasn't hadn't mustn't needn't
        could've would've should've might've must've y'all ain't o'clock
        """.split(whereSeparator: \.isWhitespace).map {
            (key(String($0)).replacingOccurrences(of: "'", with: ""), String($0))
        })
    private static let ambiguousContractions: Set<String> = [
        "ill", "id", "were", "well", "wed", "hell", "hed", "shell", "shed", "its", "lets",
        "cant", "wont", "hows", "whats", "whod", "aint",
    ]

    static func isCommonEnglishTypo(_ word: String) -> Bool {
        let spelling = key(word)
        return commonTypos[spelling] != nil || (contractions[spelling] != nil && !ambiguousContractions.contains(spelling))
    }

    /// Exact typo → correction mapping used by suggestion replace offers (B2 tests).
    static func commonEnglishTypoCorrection(for word: String) -> String? {
        commonTypos[key(word)]
    }

    /// Unambiguous contraction restore (apostrophe omitted), or nil when ambiguous / unknown.
    static func englishContraction(for word: String) -> String? {
        let spelling = key(word).replacingOccurrences(of: "'", with: "")
        guard let form = contractions[spelling], !ambiguousContractions.contains(spelling) else { return nil }
        return form
    }

    private static func isAdjacentSwap(_ input: String, _ guess: String) -> Bool {
        let a = Array(input), b = Array(guess)
        guard a.count == b.count, let i = a.indices.first(where: { a[$0] != b[$0] }),
              i + 1 < a.count, a[i] == b[i + 1], a[i + 1] == b[i] else { return false }
        return a.dropFirst(i + 2).elementsEqual(b.dropFirst(i + 2))
    }

    static func selectedBurmese(_ selected: String, learned: [String]) -> [Completion] {
        guard !selected.isEmpty, selected.unicodeScalars.count <= 48,
              selected.unicodeScalars.allSatisfy({ (0x1000...0x103F).contains($0.value) }) else { return [] }
        return matches(before: selected, language: .burmese, learned: learned).compactMap {
            guard $0.title.utf8.starts(with: selected.utf8) else { return nil }
            var candidate = $0
            candidate.action = .selection
            return candidate
        }
    }

    // Everyday chat + office forms. B2 expands this so typed promotion stays friendly
    // for common EN without waiting for a third retype (see LearnedWords threshold).
    private static let english = """
    hello help helpful here home hope how good goodbye morning night nice next
    please thank thanks tomorrow today tonight time together there their then
    meeting message minutes much welcome weekend work working would what when
    where which will with without yes yesterday you your keyboard language
    already always another answer arrange because before between better building
    business company customer client service question request response reply review
    document detail details design system control contract check change continue
    address account action advice advise follow following forward further finish
    important include including information issue location looking letter latest
    manager material materials measure number needed normal notice nothing office
    option order original otherwise payment person phone photo planning possible
    prepare present pressure pricing quality quantity quickly reason recent
    recommend record reference regarding register release remain remember require
    required result return safety sample second section select separate several
    should simple single situation solution someone something special standard
    start status still structure submit submitted success suggest suggestion
    summary support technical testing thank therefore through total training
    transfer trouble understand update urgent usually verify version visit waiting
    weather website whether writing written singapore colleague calendar deadline
    appreciate convenience available immediately necessary project problem process
    provide I'll I'm I've I'd don't didn't doesn't can't couldn't won't wouldn't
    you're we're they're that's there's let's isn't aren't wasn't
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private static let everydayEnglish = Set(english.map(key))
    static func isEverydayEnglish(_ word: String) -> Bool { everydayEnglish.contains(key(word)) }

    // Work / engineering / MEP / tender vocabulary (B2). List order is a soft prior
    // among equal rankScore — keep high-traffic office & site terms earlier.
    static let workEnglishWords: [String] = {
        let curated = """
        quotation variation schedule submission maintenance engineering tender
        chiller ductwork compliance approval regards attached attachment clarification
        inspection commissioning specification drawing drawings confirmation invoice
        purchase delivery singapore tomorrow morning afternoon meeting received
        acknowledgement accordingly approximately available immediately necessary
        contractor subcontractor consultant architect installation rectification
        certificate handover warranty preventive progress report minutes proposal
        agreement ventilation exhaust thermostat refrigerant compressor condenser
        evaporator damper aircon equipment coordination requirement requirements
        completed pending updated revised estimate budget project problem process
        provide please business company customer client service question request
        response reply review document detail details design system control contract
        check change continue address account action advice advise already always
        another answer arrange because before between building better follow
        following forward further finish important include including information
        issue location looking letter latest layout manager material materials
        measure message number needed normal notice nothing office option order
        original otherwise payment person phone photo planning possible prepare
        present pressure pricing quality quantity quickly quiet quarter reason
        recent recommend record reference regarding register release remain
        remember require required result return safety sample second section
        select separate several should simple single situation solution someone
        something special standard start status still structure submit submitted
        success suggest suggestion summary supplier support technical temperature
        testing thank thanks therefore through together tonight total training
        transfer trouble understand update urgent usually verify version visit
        waiting weather website weekend welcome whether without working writing
        written yesterday airside waterside riser plenum diffuser ahu vrf bms
        scada setpoint ducting insulation firestop firestopping penetrations
        shopdrawing shopdrawings asbuilt methodstatement remittance receipt
        colleague calendar deadline followup asap regarding kindly appreciate
        convenience invoicing procurement logistics scaffolding formwork excavation
        airhandling chilled piping valve strainer pumps fancoil grille louvre
        electrical mechanical plumbing fireprotection lighting switchboard
        distribution trunking earthing authoritysubmission sitewalk walkthrough
        snaglist punchlist defect defects liability retention provisional contingency
        billofquantities boq rfi rfq ncr extensionoftime eot liquidated damages
        assessment submittal surveyor nominated malaysia indonesia myanmar bangkok
        monday tuesday wednesday thursday friday saturday sunday
        january february march april june july august september october november december
        attachments clarifications inspections manuals claim claims
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        var seen = Set<String>()
        var ordered: [String] = []
        for word in curated {
            let k = key(word)
            guard k.count >= 2, k.allSatisfy(\.isLetter), seen.insert(k).inserted else { continue }
            ordered.append(word)
        }
        return ordered
    }()

    private static let workEnglishSet = Set(workEnglishWords.map(key))
    private static let workEnglishOrder: [String: Int] = {
        Dictionary(uniqueKeysWithValues: workEnglishWords.enumerated().map { (key($0.element), $0.offset) })
    }()

    static func isWorkEnglish(_ word: String) -> Bool { workEnglishSet.contains(key(word)) }

    /// Everyday chat allowlist or curated work/engineering vocab — friendlier typed threshold.
    static func isPreferredEnglish(_ word: String) -> Bool {
        isEverydayEnglish(word) || isWorkEnglish(word)
    }

    /// Lower is better. Prefer shorter completions (added character count).
    /// List order is **not** part of this score — `rankedWorkEnglish` applies it only
    /// as a tie-breaker so earlier-listed terms cannot beat a one-letter-shorter match.
    static func englishWorkRankScore(_ word: String, prefix: String) -> Int {
        let needle = key(prefix)
        let spelling = key(word)
        guard spelling.hasPrefix(needle), spelling != needle else { return Int.max }
        let added = max(1, spelling.count - needle.count)
        var score = added
        if added > 6 { score += (added - 6) }
        if added > 10 { score += (added - 10) * 2 }
        return score
    }

    /// Prefix matches from work vocab, ranked for the U7 step-4 fill (before raw spellcheck).
    static func rankedWorkEnglish(prefix: String, limit: Int = 8) -> [String] {
        let needle = key(prefix)
        guard !needle.isEmpty else { return [] }
        let hits = workEnglishWords.filter {
            let k = key($0)
            return k.hasPrefix(needle) && k != needle
        }
        let ranked = hits.sorted { a, b in
            let sa = englishWorkRankScore(a, prefix: prefix)
            let sb = englishWorkRankScore(b, prefix: prefix)
            if sa != sb { return sa < sb }
            // Tie-breaker only: earlier list entries win when length scores match.
            return (workEnglishOrder[key(a)] ?? Int.max) < (workEnglishOrder[key(b)] ?? Int.max)
        }
        return Array(ranked.prefix(limit))
    }

    // Everyday & office/work phrases take precedence over the alphabetical word-break dictionary.
    // U3: keep chat/office speech forms first; list order is a soft prior among equal-rank matches.
    private static let conversational = """
    မင်္ဂလာပါ မင်္ဂလာ မြန်မာ မြန်မာစာ မြန်မာနိုင်ငံ မနက်ဖြန် မနက်ခင်း မသိသေးဘူး မရသေးဘူး
    မဟုတ်ဘူး မလိုပါဘူး မေးချင်လို့ပါ ကျေးဇူးတင်ပါတယ် ကျေးဇူးပါ ကျွန်တော် ကျွန်မ ကျောင်း
    ကျောင်းသား ကျန်းမာရေး ကောင်းပါတယ် ကောင်းတယ် ကိစ္စမရှိပါဘူး ကူညီပေးပါ ကုမ္ပဏီ ကွန်ပျူတာ
    ခဏစောင့်ပါ ခဏလေး ခင်ဗျာ ခွင့်ပြုပါ ချက်ချင်း ချိတ်ဆက်ပေးပါ ဂရုစိုက်ပါ ဂုဏ်ယူပါတယ် ငါ
    ငါ့ကို ငါတို့ ငွေပေးချေမှု ငွေစာရင်း စာ စာအုပ် စာရင်း စာချုပ် စာရွက်စာတမ်း စစ်ဆေးပေးပါ
    စစ်ကြည့်ပေးပါ စောင့်ပေးပါ စောင့်နေတယ် စားပြီးပြီလား စားပြီးပြီ စကားပြော စီစဉ်ပေးပါ
    ဈေးနှုန်း ဆက်သွယ်ပေးပါ ဆောင်ရွက်ပေးပါ ဆွေးနွေးချင်ပါတယ် ဆရာ ဆိုင် ညနေ ညီလေး
    ညှိနှိုင်းပေးပါ တောင်းပန်ပါတယ် တစ်ချက်ကြည့်ပေးပါ တင်ပြအပ်ပါတယ် တိုက်စစ်ပေးပါ တာဝန်
    တနင်္လာနေ့ တနင်္ဂနွေနေ့ ထည့်ပေးပါ ထပ်ပို့ပေးပါ ထင်ပါတယ် ထုတ်ပေးပါ ထမင်းစားပြီးပြီလား ဒီနေ့
    ဒီည ဒီမှာ ဒါပေမဲ့ ဒါဆိုရင် ဒီအတိုင်းပဲ နေကောင်းလား နေကောင်းပါတယ် နားလည်ပါတယ် နောက်မှ
    နောက်မှပြောမယ် နိုင်ငံ နည်းပညာ နှစ်သစ် ပါ ပါတယ် ပေးပါ ပို့ပေးပါ ပို့ထားပါတယ် ပြီးပြီ
    ပြီးရင်ပြောမယ် ပြင်ပေးပါ ပြန်ပို့ပေးပါ ပြန်ပြောမယ် ပြန်ခေါ်မယ် ပြန်လာပြီ ပြန်တွေ့မယ် ပြဿနာ
    ဖုန်းဆက်မယ် ဖိုင်ပို့ပေးပါ ဖျက်ပေးပါ ဖတ်ကြည့်ပေးပါ ဖွင့်ပေးပါ ဘယ်မှာလဲ ဘယ်တော့လဲ
    ဘယ်အချိန်လဲ ဘယ်လောက်လဲ ဘယ်လိုလဲ ဘာလုပ်နေလဲ ဘာဖြစ်လို့လဲ ယနေ့ ယခု ယူလာပေးပါ ရပါတယ် ရတယ်
    ရောက်ပြီလား ရောက်ပြီ ရောက်တော့မယ် ရန်ကုန် ရုံး ရက်စွဲ ရွေးပေးပါ ရေးပေးပါ လုပ်ပေးပါ
    လိုအပ်ပါတယ် လက်ခံရရှိပါတယ် လောလောဆယ် လာနေပြီ လာတော့မယ် လုံးဝ လွယ်ကူပါတယ် လျှောက်လွှာ
    ဝမ်းသာပါတယ် ဝယ်ယူရန် ဝန်ထမ်း သိပါပြီ သဘောတူပါတယ် သဘောပေါက်ပြီ သတိရတယ် သတင်း သူငယ်ချင်း
    သုံးကြည့်ပါ သွားမယ် သေချာပါတယ် သတ်မှတ်ချက် ဟုတ်ကဲ့ ဟုတ်ပါတယ် ဟုတ်တယ် ဟိုမှာ အဆင်ပြေပါတယ်
    အဆင်ပြေလား အဆင်ပြေတယ် အကြောင်းပြန်ပေးပါ အတည်ပြုပေးပါ အခု အခုပဲ အလုပ် အိမ် အိမ်ပြန်ရောက်ပြီ
    အချိန် အစည်းအဝေး အချက်အလက် အကူအညီ အရမ်းကောင်းတယ် အားလုံး မင်္ဂလာပါခင်ဗျာ မင်္ဂလာပါရှင်
    မနက်ဖြန်တွေ့မယ် မရှိပါဘူး မရနိုင်ပါဘူး ကျေးဇူးအများကြီးတင်ပါတယ် ကျေးဇူးတင်ပါတယ်ခင်ဗျာ
    ကျေးဇူးပြု၍ ချက်ချင်းပို့ပေးပါ ငွေလွှဲ ငွေပမာဏ စကားဝှက် စောင့်နေပါတယ် စောင့်ဆိုင်းပေးပါ
    ဆော့ဖ်ဝဲ ညနေမှာ တောင်းပန်ပါတယ်နော် ဒက်ဒလိုင်း နေကြကောင်းလား နားလည်ပါပြီ နောက်မှဆက်ပြောမယ်
    ပြင်ဆင်ပေးပါ ပရောဂျက် ဖုန်းနံပါတ် ဖတ်ပြီးပါပြီ ဘာတွေလုပ်နေလဲ မှတ်သားထားပါတယ် ယနေ့ည
    ရနိုင်ပါတယ် ရောက်နေပါတယ် ရုံးခန်း လုပ်ဆောင်ပေးပါ လိပ်စာ လာနေပါတယ် သိမ်းပေးပါ သွားတော့မယ်
    သွားနေပါတယ် ရှာပေးပါ ဟုတ်ကဲ့ခင်ဗျာ ဟုတ်ကဲ့ရှင် အတည်ပြုပါတယ် အလုပ်ချိန် အားလုံးကောင်းရဲ့လား
    အကောင့် အီးမေးလ် အပ်ဒိတ် အိုကေ အိုကေပါ
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private static let conversationalWords = Set(conversational)
    private static let conversationalOrder: [String: Int] = {
        Dictionary(uniqueKeysWithValues: conversational.enumerated().map { ($0.element, $0.offset) })
    }()

    /// Dictionary-only Burmese matches (length + corpus-frequency ranking). For headless tests.
    static func burmeseDictionaryMatches(_ prefix: String, limit: Int = 6) -> [String] {
        BurmeseWordList.shared.matches(prefix, limit: limit)
    }

    /// Lower is better. Used by headless U3 tests and conversational match ordering.
    static func burmeseConversationalRankScore(_ word: String, prefix: String) -> Int {
        conversationalRankScore(word, prefixLen: prefix.unicodeScalars.count)
    }

    /// Lower is better. Dictionary remainder scoring after conversational / learned blend.
    static func burmeseDictionaryRankScore(_ word: String, prefix: String) -> Int {
        BurmeseWordList.rankScore(word, prefixLen: prefix.unicodeScalars.count)
    }

    static func isConversationalBurmese(_ word: String) -> Bool {
        conversationalWords.contains(word)
    }

    /// Prefer short speech-like completions; list order breaks ties for equal score.
    private static func conversationalRankScore(_ word: String, prefixLen: Int) -> Int {
        let scalars = word.unicodeScalars.count
        let added = max(1, scalars - prefixLen)
        var score = added
        // Mild preference for everyday spoken endings over long noun phrases.
        if word.hasSuffix("ပါတယ်") || word.hasSuffix("တယ်") || word.hasSuffix("လား")
            || word.hasSuffix("ဘူး") || word.hasSuffix("မယ်") || word.hasSuffix("ပါပြီ")
            || word.hasSuffix("ပါ") || word.hasSuffix("နော်") {
            score -= 2
        }
        // Short prefixes should not flood with long office compounds first.
        if prefixLen <= 2, scalars > 10 {
            score += (scalars - 10)
        }
        return score
    }

    static func englishPrefix(in text: String) -> String {
        let tail = text.reversed().prefix(while: EnglishToken.part).reversed()
        return String(tail.drop(while: { !EnglishToken.isLetter($0) }))
    }

    static func key(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static func burmesePrefixes(in text: String) -> [String] {
        let run = Array(text.unicodeScalars.suffix(48).reversed().prefix {
            (0x1000...0x103F).contains($0.value)
        }.reversed())
        return run.indices.compactMap { i in
            guard (0x1000...0x102A).contains(run[i].value), i == 0 || run[i-1].value != 0x1039 else { return nil }
            return String(String.UnicodeScalarView(run[i...]))
        }
    }

    private static func insideBurmeseWord(_ prefixes: [String], after right: String?, learned: [String]) -> Bool {
        guard let right, let first = right.unicodeScalars.first else { return false }
        if (0x102B...0x103E).contains(first.value) { return true }
        guard (0x1000...0x102A).contains(first.value) || first.value == 0x103F else { return false }
        let continuation = right.unicodeScalars.prefix(48).prefix { (0x1000...0x103F).contains($0.value) }
        let endings = String(continuation)
        let savedWords = Set(learned)
        for prefix in prefixes {
            var word = prefix
            for character in endings {
                word.append(character)
                if conversationalWords.contains(word) || savedWords.contains(word) || BurmeseWordList.shared.contains(word) {
                    return true
                }
            }
        }
        return false
    }

    private static func overlapsBurmeseContinuation(_ suffix: String, after right: String?) -> Bool {
        guard let right, !right.isEmpty else { return false }
        if suffix.first == right.first { return true }
        // A longer candidate can also end with the next word in unspaced text.
        return suffix.indices.contains { right.unicodeScalars.starts(with: suffix[$0...].unicodeScalars) }
    }

    static func matches(before: String, after: String? = nil, language: Language, apple: [String] = [],
                        learned: [String] = [], allCaps: Bool = false, limit: Int = 5) -> [Completion] {
        let prefixes = language == .english ? [englishPrefix(in: before)] : burmesePrefixes(in: before)
        if language == .burmese, insideBurmeseWord(prefixes, after: after, learned: learned) { return [] }
        for prefix in prefixes where !prefix.isEmpty {
            let needle = key(prefix)
            var result = [Completion]()
            var seen = Set<String>()
            func add(_ word: String, learned: Bool = false) {
                guard result.count < limit else { return }
                // A Burmese prefix contains only Myanmar scalars. Reject nonmatches
                // before folding case and apostrophes for duplicate detection.
                if language == .burmese, !word.utf8.starts(with: prefix.utf8) { return }
                let normalized = key(word)
                guard normalized.utf8.starts(with: needle.utf8), normalized != needle,
                      seen.insert(normalized).inserted else { return }
                let rest = word.unicodeScalars.dropFirst(prefix.unicodeScalars.count)
                let caps = language == .english && (allCaps || (prefix.filter(\.isLetter).count > 1 && prefix == prefix.uppercased()))
                let suffix: String
                if caps { suffix = String(rest).uppercased() }
                else if learned && language == .english {
                    // A previous tap may have been in an all-caps field. Use
                    // dictionary spelling for names such as iPhone when available.
                    let spelling = apple.first { key($0) == normalized && $0 != $0.uppercased() }
                    suffix = spelling.map { String($0.unicodeScalars.dropFirst(prefix.unicodeScalars.count)) }
                        ?? String(rest).lowercased()
                }
                else { suffix = String(rest) }
                if language == .burmese, overlapsBurmeseContinuation(suffix, after: after) { return }
                result.append(Completion(title: prefix + suffix, suffix: suffix, learned: learned))
            }

            for word in learned where result.count < limit { add(word, learned: true) }
            if language == .english {
                // Keep one familiar everyday completion alongside Apple's leading choices.
                for word in apple {
                    if result.count >= 2 { break }
                    add(word)
                }
                for word in english where result.count < limit { add(word) }
                for word in apple where result.count < limit { add(word) }
            } else {
                // U3: score conversational hits (speech endings / short forms), then dict remainder.
                let prefixLen = prefix.unicodeScalars.count
                let conversationalHits = conversational.filter {
                    key($0).utf8.starts(with: needle.utf8) && key($0) != needle
                }.sorted { a, b in
                    let sa = conversationalRankScore(a, prefixLen: prefixLen)
                    let sb = conversationalRankScore(b, prefixLen: prefixLen)
                    if sa != sb { return sa < sb }
                    return (conversationalOrder[a] ?? Int.max) < (conversationalOrder[b] ?? Int.max)
                }
                for word in conversationalHits where result.count < limit { add(word) }
                if result.count < limit {
                    for word in BurmeseWordList.shared.matches(prefix, limit: limit + 1) { add(word) }
                }
            }
            if !result.isEmpty { return result }
        }
        return []
    }
}

struct BurmeseWordList {
    static let shared = BurmeseWordList()
    private let words: [ArraySlice<UInt8>]

    private init() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "BurmeseWords", withExtension: "txt"),
              let data = try? Data(contentsOf: url) else { words = []; frequencies = [:]; return }
        words = Array(data).split(separator: 10)
        frequencies = Self.loadFrequencies(bundle: bundle)
    }

    /// Corpus counts (myWord unigram list, MIT) for ~15k everyday words; see BurmeseWordFreq-LICENSE.txt.
    private let frequencies: [String: Int]

    private static func loadFrequencies(bundle: Bundle) -> [String: Int] {
        guard let url = bundle.url(forResource: "BurmeseWordFreq", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: Int] = [:]
        result.reserveCapacity(16_000)
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t"),
                  let count = Int(line[line.index(after: tab)...]) else { continue }
            result[String(line[..<tab])] = count
        }
        return result
    }

    /// Bonus subtracted from the length penalty: ~log2(count), capped so a very common long
    /// word still cannot beat a short exact continuation by too much.
    static let maxFrequencyBonus = 14
    static func frequencyBonus(count: Int) -> Int {
        guard count > 1 else { return 0 }
        return min(maxFrequencyBonus, Int(log2(Double(count))))
    }

    func frequency(of word: String) -> Int { frequencies[word] ?? 0 }

    private func lowerBound(_ needle: String.UTF8View) -> Int {
        // The bundled lines are sorted by UTF-8. Search by bytes so a partial
        // Myanmar grapheme can match its continuation without scanning the list.
        var low = 0, high = words.count
        while low < high {
            let mid = low + (high - low) / 2
            if words[mid].lexicographicallyPrecedes(needle) { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func contains(_ word: String) -> Bool {
        let bytes = word.utf8
        let index = lowerBound(bytes)
        return index < words.count && words[index].elementsEqual(bytes)
    }

    func matches(_ prefix: String, limit: Int = 6) -> [String] {
        let needle = prefix.utf8
        let start = lowerBound(needle)
        guard limit > 0, !prefix.isEmpty else { return [] }
        // Keep only the best k over the whole prefix range (frequent words can sit far down
        // the sorted list). Score = length penalty minus corpus frequency bonus, so common
        // everyday words lead and long dictionary glosses sink. Myanmar scalars occupy at most
        // three UTF-8 bytes here, so long entries can often be ruled out cheaply.
        let length = prefix.unicodeScalars.count
        var best: [(score: Int, word: String)] = []
        for bytes in words[start...] {
            guard bytes.starts(with: needle) else { break }
            if bytes.count == needle.count { continue }
            if best.count == limit, let worst = best.last,
               (bytes.count - needle.count + 2) / 3 - Self.maxFrequencyBonus >= worst.score { continue }
            let word = String(decoding: bytes, as: UTF8.self)
            let score = Self.rankScore(word, prefixLen: length)
                - Self.frequencyBonus(count: frequency(of: word))
            let slot = best.firstIndex { $0.score > score } ?? best.count
            if slot < limit {
                best.insert((score, word), at: slot)
                if best.count > limit { best.removeLast() }
            }
        }
        return best.map(\.word)
    }

    /// Lower is better. Tuned in U3 so short spoken forms beat long citation glosses.
    static func rankScore(_ word: String, prefixLen: Int) -> Int {
        let scalars = word.unicodeScalars.count
        let added = max(1, scalars - prefixLen)
        var penalty = added
        // Progressive length: long dictionary tails should sink quickly.
        if added > 4 { penalty += (added - 4) * 2 }
        if added > 8 { penalty += (added - 8) * 3 }
        // Formal / literary citation endings ("...သည်", "...သော", …).
        if scalars > 5 {
            let formalSuffixes = ["သည်", "သော", "ခြင်း", "၏", "၍", "နှင့်", "သော်", "မည်"]
            if formalSuffixes.contains(where: { word.hasSuffix($0) }) {
                penalty += 18
            }
        }
        if scalars > 12 {
            penalty += (scalars - 12) * 3
        }
        return penalty
    }
}
