import Foundation

/// Sizes the typing surface without using its own height as an input. The host
/// can relayout a keyboard repeatedly while negotiating its requested height.
struct KeyboardSizing {
    static let topInset: CGFloat = 10
    static let toolbarHeight: CGFloat = 33
    static let rowSpacing: CGFloat = 5
    static let emojiSearchResultsHeight: CGFloat = 140

    let typingHeight: CGFloat
    let keyScale: CGFloat

    init(isPad: Bool, width: CGFloat, availableHeight: CGFloat, compact: Bool,
         language: Language, numberRow: Bool) {
        let base: CGFloat = compact ? 199 : 275
        let numberHeight: CGFloat = numberRow ? (compact ? 24 : (language == .english ? 58 : 47)) : 0
        let keyRows = CGFloat((language == .english ? 3 : KeyboardLayout.base.count) + 1)
        let fullGrowth: CGFloat = 100 * (numberRow ? 1 + 1 / keyRows : 1)
        // Leave room for the host and populated emoji search. Reserving search
        // space up front keeps typing keys the same size when search opens.
        let searchGrowth = Self.emojiSearchResultsHeight - Self.toolbarHeight
        let spareHeight = max(0, availableHeight * 0.55 - Self.topInset - base - numberHeight - searchGrowth)
        let growth = isPad && !compact
            ? min(1, max(0, (width - 600) / 400), spareHeight / fullGrowth) : 0
        typingHeight = base + numberHeight + fullGrowth * growth
        keyScale = 1 + 0.3 * growth
    }
}

enum Language: String {
    case burmese = "my", english = "en"
    var title: String { self == .burmese ? "မြန်မာ" : "English" }

    static func isBurmeseWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0x104C...0x104F).contains(scalar.value) || ((0x1000...0x109F).contains(scalar.value) &&
            (CharacterSet.letters.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar)))
    }

    func needsWordSpace(before key: String, at context: HostContext) -> Bool {
        guard context.document != nil, context.selection?.isEmpty != false,
              let left = context.before, let last = left.last, let first = key.first,
              let lastScalar = left.unicodeScalars.last, let firstScalar = key.unicodeScalars.first else { return false }
        switch self {
        case .english:
            return Self.isBurmeseWordScalar(lastScalar) && EnglishToken.isLetter(first)
        case .burmese:
            return Self.isBurmeseWordScalar(firstScalar) && EnglishToken.isLetter(last)
        }
    }
}

/// Convert drag distance to visible characters, regardless of the host’s caret units.
struct SpacebarCursorDrag {
    let document: UUID
    private var anchorX: CGFloat
    private static let pointsPerCharacter: CGFloat = 10

    init(document: UUID, x: CGFloat) {
        self.document = document
        anchorX = x
    }

    mutating func steps(to x: CGFloat, in context: HostContext) -> Int {
        guard context.document == document else { return 0 }
        let steps = Int((x - anchorX) / Self.pointsPerCharacter)
        guard steps != 0 else { return 0 }
        anchorX += CGFloat(steps) * Self.pointsPerCharacter
        if steps < 0 {
            return -((context.before ?? "").suffix(-steps).count)
        }
        return (context.after ?? "").prefix(steps).count
    }

    struct Correction {
        let start: HostContext
        let partialLeft: String
        let partialRight: String
        let targetLeft: String
        let targetRight: String
        let remaining: Int

        @MainActor func finish(in host: BurmeseEditHost) -> Bool {
            let current = host.context
            guard !atDestination(current), current != start,
                  current.matchesCaret(in: start, before: partialLeft, after: partialRight) else { return false }
            host.moveCaret(byUTF16: remaining)
            return true
        }

        func atDestination(_ context: HostContext) -> Bool {
            context.matchesCaret(in: start, before: targetLeft, after: targetRight)
        }
    }

    /// WebKit moves by characters. UIKit text views can initially report that
    /// same destination, then publish the actual UTF-16 position a frame later.
    @discardableResult @MainActor static func move(_ steps: Int, document: UUID, in host: BurmeseEditHost) -> Correction? {
        let start = host.context
        guard steps != 0, start.document == document, start.selection?.isEmpty != false else { return nil }
        let left = start.before ?? "", right = start.after ?? ""
        let forward = steps > 0
        let crossed = forward ? String(right.prefix(steps)) : String(left.suffix(-steps))
        let count = crossed.count
        guard count > 0 else { return nil }
        let direction = forward ? 1 : -1
        host.moveCaret(byUTF16: direction * count)
        let units = crossed as NSString
        guard units.length > count else { return nil }
        let targetLeft = forward ? left + crossed : String(left.dropLast(count))
        let targetRight = forward ? String(right.dropFirst(count)) : crossed + right
        let split = forward ? count : units.length - count
        let correction = Correction(start: start,
                                    partialLeft: (forward ? left : targetLeft) + units.substring(to: split),
                                    partialRight: units.substring(from: split) + (forward ? targetRight : right),
                                    targetLeft: targetLeft, targetRight: targetRight,
                                    remaining: direction * (units.length - count))
        return correction.finish(in: host) ? nil : correction
    }

}

/// Only a pair of Space key taps at the same insertion point can end a sentence.
struct DoubleSpaceShortcut {
    private var first: (time: Date, language: Language, context: HostContext)?

    private func followsFirstSpace(_ context: HostContext) -> Bool {
        guard let first, let prefix = first.context.before, let left = context.before,
              context.document == first.context.document, context.after == first.context.after,
              context.selection?.isEmpty != false, left.last == " " else { return false }
        // iOS may slide its surrounding-text window after inserting a space.
        let expected = (prefix + " ").unicodeScalars.suffix(64)
        let visible = left.unicodeScalars.suffix(64)
        let length = min(expected.count, visible.count)
        return length >= 2 && expected.suffix(length).elementsEqual(visible.suffix(length))
    }

    mutating func selectionChanged(to context: HostContext) {
        if !followsFirstSpace(context) { first = nil }
    }

    mutating func separator(for language: Language, at context: HostContext,
                            now: Date = Date()) -> String? {
        let completesPair = first.map {
            $0.language == language && (0...0.45).contains(now.timeIntervalSince($0.time))
        } == true && followsFirstSpace(context)
        first = nil
        if completesPair { return language == .english ? ". " : "။ " }
        guard context.document != nil, context.selection?.isEmpty != false,
              let last = context.before?.last else { return nil }
        if last.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) })
            || ")]}’”\"'".contains(last) {
            first = (now, language, context)
        }
        return nil
    }
}

enum LongPressDelay: String, CaseIterable {
    case short, normal, long

    static let preferenceKey = "longPressDelay"

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .short
    }

    /// Each stage of a character hold: default alternate, then the full list.
    var duration: TimeInterval {
        switch self {
        case .short: return 0.20
        case .normal: return 0.35
        case .long: return 0.50
        }
    }

    /// Keep the original relative delays for Delete and emoji variants.
    func duration(relativeTo normalDuration: TimeInterval) -> TimeInterval {
        normalDuration * (duration / Self.normal.duration)
    }
}

enum HapticMode: String, CaseIterable {
    case everyKeypress, alternatesOnly, off

    static let preferenceKey = "hapticFeedback"

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .everyKeypress
    }
}

enum CapitalizationStyle: String, CaseIterable {
    case off, sentenceStarts, firstEnglishWord, everyEnglishWord

    static let preferenceKey = "capitalizationStyle"

    init(defaults: UserDefaults) {
        if let value = defaults.string(forKey: Self.preferenceKey), let style = Self(rawValue: value) {
            self = style
        } else {
            let wasEnabled = defaults.object(forKey: "autoCapitalize") as? Bool ?? true
            self = wasEnabled ? .everyEnglishWord : .off
        }
    }
}

enum EnglishCapitalization {
    case none, words, sentences, allCharacters

    private static func containsBurmeseInSentence<S: BidirectionalCollection>(_ scalars: S, stopAtOtherLetter: Bool = false) -> Bool
        where S.Element == Unicode.Scalar {
        for index in scalars.indices {
            let scalar = scalars[index]
            if scalar == "." {
                // A decimal point separates digits in either scan direction.
                let next = scalars.index(after: index)
                guard index != scalars.startIndex, next != scalars.endIndex,
                      CharacterSet.decimalDigits.contains(scalars[scalars.index(before: index)]),
                      CharacterSet.decimalDigits.contains(scalars[next]) else { break }
                continue
            }
            if CharacterSet.newlines.contains(scalar) || "!?။…".unicodeScalars.contains(scalar) { break }
            if Language.isBurmeseWordScalar(scalar) { return true }
            if stopAtOtherLetter && CharacterSet.letters.contains(scalar) { break }
        }
        return false
    }

    func shouldShift(before text: String, after: String = "", style: CapitalizationStyle = .everyEnglishWord) -> Bool {
        guard style != .off else { return false }
        switch self {
        case .none: return false
        case .allCharacters: return true
        case .words, .sentences:
            var context = text[...]
            let quotes = "\"'“‘([{"
            while let last = context.last, quotes.contains(last) { context.removeLast() }
            guard let last = context.last else { return true }
            if last == "။" { return true }
            let afterBurmese = context.unicodeScalars.last.map(Language.isBurmeseWordScalar) == true
            guard last.isWhitespace || afterBurmese || last == "၊" else { return false }
            if self == .words { return true }
            while let space = context.last, space.isWhitespace {
                if space.isNewline { return true }
                context.removeLast()
            }
            while let closing = context.last, "\"'”’)]}".contains(closing) { context.removeLast() }
            guard let preceding = context.last else { return true }
            if ".!?။…".contains(preceding) { return true }
            switch style {
            case .off, .sentenceStarts: return false
            case .firstEnglishWord:
                return Self.containsBurmeseInSentence(context.unicodeScalars.reversed(), stopAtOtherLetter: true)
            case .everyEnglishWord:
                return last == "၊" || Self.containsBurmeseInSentence(context.unicodeScalars.reversed()) ||
                    Self.containsBurmeseInSentence(after.unicodeScalars)
            }
        }
    }
}

struct LetterKey {
    let text: String
    let alternatives: [String]
    var defaultIndex = 0
    // Keep the original Gboard rows nearest the key when adding more choices.
    var originalHoldGrid: (columns: Int, count: Int)?

    init(_ text: String, alternatives: [String] = [], defaultIndex: Int = 0) {
        self.text = text
        self.alternatives = alternatives
        self.defaultIndex = defaultIndex
    }

    static func label(for value: String) -> String {
        guard let first = value.unicodeScalars.first,
              CharacterSet.nonBaseCharacters.contains(first) else { return value }
        return "◌" + value
    }
}

enum EnglishFieldLayout {
    case text, email, url, social, numbers, decimal

    var letterPunctuation: (leading: String, trailing: LetterKey) {
        switch self {
        case .email: return ("@", KeyboardLayout.period)
        case .url: return ("/", KeyboardLayout.period)
        case .social: return ("@", LetterKey("#"))
        case .text, .numbers, .decimal: return (",", KeyboardLayout.period)
        }
    }

    var usesSentenceShortcuts: Bool {
        switch self {
        case .email, .url, .numbers, .decimal: return false
        case .text, .social: return true
        }
    }

    var startsOnSymbols: Bool { self == .numbers || self == .decimal }

    func firstSymbolPunctuation(locale: Locale) -> (leading: String, trailing: LetterKey) {
        let separator = self == .decimal ? (locale.decimalSeparator ?? ".") : "."
        return (separator == "," ? "." : ",", LetterKey(separator))
    }
}

enum KeyboardLayout {
    // Parallel rows follow the observed Android layout, including multi-scalar keys.
    static let base = [
        ["ဈ", "ဝ", "ဋ", "ုံ", "ော", "ဪ", "ရ", "ဂ", "ဟ", "၏"],
        ["ဆ", "တ", "န", "မ", "အ", "ပ", "က", "င", "သ", "စ"],
        ["ေ", "ျ", "ိ", "်", "ါ", "့", "ြ", "ု", "ူ", "း"],
        ["ဖ", "ထ", "ခ", "လ", "ဘ", "ည", "ာ", "ယ"]
    ]
    static let shifted = [
        ["၁", "၂", "၃", "၄", "၅", "၆", "၇", "၈", "၉", "၀"],
        ["ဍ", "ဏ္ဍ", "ဣ", "၎င်း", "ဤ", "၌", "ဥ", "၍", "ဿ", "ဏ"],
        ["ဗ", "ှ", "ီ", "္", "ွ", "ံ", "ဲ", "ဒ", "ဓ", "ဏ္ဌ"],
        ["ဇ", "ဌ", "ဃ", "ဠ", "ဎ", "ဉ", "ဦ", "ဧ"]
    ]
    // Non-numeric choices on the Gboard top row, in keyboard order.
    static let topHolds = [["ဍ္ဎ"], ["ကျပ်"], ["ဋ္ဌ"], ["င်္"], ["ေါ"], ["ဩ"], ["ၒ"], ["ၔ"], ["ၐ"], []]

    // iOS Burmese stack shortcuts, grouped on the corresponding Gboard key.
    // Append only choices that the existing menu doesn't already offer.
    private static let additionalBurmeseHolds: [String: [String]] = [
        "ဈ": ["ဍ္ဍ"], "ဋ": ["ဋ္ဋ"], "ဂ": ["ဂ္ဂ", "ဂ္ဃ"],
        "ဆ": ["ဍ္ဍ", "ဍ္ဎ"], "တ": ["တ္တ", "တ္ထ"],
        "န": ["န္တ", "န္ထ", "န္ဒ", "န္ဓ", "န္န"],
        "မ": ["မ္ပ", "မ္ဗ", "မ္ဘ", "မ္မ"], "ပ": ["ပ္ပ", "ပ္ဖ"],
        "က": ["က္က", "က္ခ"], "င": ["င်္"],
        "စ": ["စ္စ", "စ္ဆ", "ဏ္ဋ", "ဏ္ဍ", "ဏ္ဌ", "ဏ္ဎ", "ဏ္ဏ"],
        "ေ": ["ဗ္ဗ", "ဗ္ဘ"], "ု": ["ဒ္ဒ", "ဒ္ဓ"],
        "ဖ": ["ဇ္ဇ", "ဇ္ဈ"], "လ": ["လ္လ"], "ည": ["ဉ္စ", "ဉ္ဆ", "ဉ္ဇ", "ဉ္ဈ"]
    ]

    static let period = LetterKey(".", alternatives: ["&", "%", "+", "\"", "-", ":", "'", "@", ";", "/", "(", ")", "#", "!", ",", "?"], defaultIndex: 14)
    static let burmesePeriod: LetterKey = {
        // Extend left from the trailing key: period stays over the finger,
        // with comma immediately beside it and the less frequent choices farther away.
        var key = LetterKey("။", alternatives: [";", ":", "!", "?", ",", "."], defaultIndex: 5)
        key.originalHoldGrid = (6, 6)
        return key
    }()
    // English letter variants from the iOS 27.2 simulator's Keyboard-en.plist.
    // Keep the captured Gboard accents first on A and E.
    private static let englishAccents: [Character: String] = [
        "a": "æãåāàáâäǎăą", "c": "çćčċ", "d": "ďð", "e": "ēêëèéěẽėę",
        "g": "ğġ", "h": "ħ", "i": "ìíîïǐĩīıį", "k": "ķ", "l": "łļľ",
        "n": "ñńņň", "o": "òóôöǒœøõōő", "r": "ř", "s": "ßşșśš",
        "t": "țťþ", "u": "ùúûüǔũūűůų", "w": "ŵ", "y": "ýŷÿ", "z": "źžż"
    ]

    static func numberKeys(_ language: Language, punctuation: Bool) -> [LetterKey] {
        if punctuation { return "!@#$%^&*()".map { LetterKey(String($0)) } }
        if language == .burmese {
            return zip(shifted[0], "1234567890").map { myanmar, ascii in
                LetterKey(myanmar, alternatives: [String(ascii)])
            }
        }
        return "1234567890".map { LetterKey(String($0)) }
    }

    private static func englishKey(_ char: Character, shift: Bool) -> LetterKey {
        var choices = (englishAccents[char] ?? "").map(String.init)
        let index: Int
        switch char {
        case "a": index = choices.firstIndex(of: "à") ?? 0
        case "e": index = choices.firstIndex(of: "é") ?? 0
        default: index = 0
        }
        if shift {
            choices = choices.map {
                switch $0 {
                case "ß": return "ẞ"
                case "ı": return "İ"
                default: return $0.uppercased()
                }
            }
        }
        var key = LetterKey(shift ? char.uppercased() : String(char), alternatives: choices,
                            defaultIndex: index)
        if char == "a" { key.originalHoldGrid = (4, 8) }
        return key
    }

    static func letters(_ language: Language, shift: Bool, numberRow: Bool = false) -> [[LetterKey]] {
        if language == .english {
            return ["qwertyuiop","asdfghjkl","zxcvbnm"].map { row in
                row.map { englishKey($0, shift: shift) }
            }
        }
        return base.enumerated().map { row, letters in
            letters.enumerated().map { col, letter in
                if shift {
                    // Dedicated digits free the top character row for its
                    // default hold results. A key without an alternate stays put.
                    if row == 0 && numberRow { return LetterKey(topHolds[col].first ?? letter) }
                    return LetterKey(shifted[row][col])
                }
                let existing = row == 0 ? topHolds[col] : [shifted[row][col]]
                let additions = additionalBurmeseHolds[letter] ?? []
                return LetterKey(letter, alternatives: existing + additions)
            }
        }
    }

    static func symbols(_ language: Language, second: Bool) -> [[LetterKey]] {
        var rows = second ? ["~`±•√π÷×§∆", "£¢€¥^°=≠…—", "%©®™✓[]"]
                          : [language == .burmese ? "၁၂၃၄၅၆၇၈၉၀" : "1234567890", "@#$_&-+()/", "*\"':;!?"]
        if !second { rows.insert("=%<>[]{}\\|", at: 2) }
        return rows.map { $0.map { LetterKey(String($0)) } }
    }
}
