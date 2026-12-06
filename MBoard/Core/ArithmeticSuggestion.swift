import Foundation

/// A single binary expression ending at the caret in ordinary text.
struct ArithmeticSuggestion {
    let expression: String
    let answer: String

    private static let digits = Array("၀၁၂၃၄၅၆၇၈၉")
    private static let locale = Locale(identifier: "en_US_POSIX")

    private static func decimal(_ text: Substring) -> Decimal? {
        let ascii = text.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
        return Decimal(string: ascii, locale: locale)
    }

    private static func burmeseDigits(in text: String) -> String {
        String(text.map { $0.wholeNumberValue.map { digits[$0] } ?? $0 })
    }

    private static let pattern: NSRegularExpression = {
        let number = #"([+-]?[0-9၀-၉]+(?:\.[0-9၀-၉]+)?)"#
        return try! NSRegularExpression(pattern:
            #"(?:^|[\s(\[\{“‘"'])("# + number + #"\h*([+*/×÷-])\h*"# + number + #"\h*=)\z"#)
    }()

    init?(at context: HostContext) {
        guard context.document != nil, context.selection?.isEmpty != false,
              let before = context.before, before.last == "=",
              context.after?.first.map({ $0.isWhitespace || ".,!?;:)]}”’\"'၊။".contains($0) }) ?? true
        else { return nil }

        // Keep matching bounded and reject a match starting at an artificial edge.
        let window = before.suffix(65)
        let text = String(window)
        guard let match = Self.pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let equation = Range(match.range(at: 1), in: text),
              equation.lowerBound != text.startIndex || window.startIndex == before.startIndex,
              match.range(at: 1).length <= 64 else { return nil }
        func capture(_ index: Int) -> Substring { text[Range(match.range(at: index), in: text)!] }
        let first = capture(2)
        // Do not offer the last operation of a longer calculation or the final
        // three digits of a space-grouped number such as 12 345.
        let prefix = text[..<equation.lowerBound]
        func horizontalSpace(_ character: Character) -> Bool { character.isWhitespace && !character.isNewline }
        if prefix.last.map(horizontalSpace) == true {
            let preceding = prefix.reversed().first { !horizontalSpace($0) }
            let startsWithSign = first.first == "+" || first.first == "-"
            let startsInsideGroup = prefix.dropLast().last?.isNumber == true
                && prefix.last != "\t" && first.prefix(while: \.isNumber).count == 3
            if preceding.map({ "+-−*/×÷^%".contains($0) }) == true
                || (startsWithSign && preceding?.isNumber == true)
                || startsInsideGroup
                || (preceding == nil && window.startIndex != before.startIndex) { return nil }
        }

        func operand(_ source: Substring) -> Decimal? {
            guard source.filter(\.isNumber).count <= 12 else { return nil }
            return Self.decimal(source)
        }
        guard let left = operand(first), let right = operand(capture(4)) else { return nil }
        let result: String
        switch capture(3) {
        case "+": result = NSDecimalNumber(decimal: left + right).stringValue
        case "-": result = NSDecimalNumber(decimal: left - right).stringValue
        case "*", "×": result = NSDecimalNumber(decimal: left * right).stringValue
        case "/", "÷":
            guard right != 0 else { return nil }
            let formatter = NumberFormatter()
            formatter.locale = Self.locale
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = false
            formatter.usesSignificantDigits = true
            formatter.maximumSignificantDigits = 12
            guard let formatted = formatter.string(from: NSDecimalNumber(decimal: left / right)) else { return nil }
            result = formatted
        default: return nil
        }
        expression = String(text[equation])
        if let firstDigit = first.first(where: \.isNumber), Self.digits.contains(firstDigit) {
            answer = Self.burmeseDigits(in: result)
        } else {
            answer = result
        }
    }

    var completions: [Completion] {
        [Completion(title: expression + answer, suffix: answer, action: .equation),
         Completion(title: answer, suffix: "", action: .arithmeticResult(TextReplacementMatch(input: expression, replacement: answer)))]
    }

    /// Safe UTF-16 replace range when the caret is still empty and immediately after `expression`.
    /// Returns `nil` if the selection is non-empty, the caret moved, or the preceding text no longer
    /// equals `expression` — callers must not overwrite host text in that case.
    static func verifiedReplaceRange(
        expression: String,
        caretLocation: Int,
        selectionLength: Int,
        textBeforeCaret: String?
    ) -> NSRange? {
        guard selectionLength == 0, caretLocation != NSNotFound, !expression.isEmpty else { return nil }
        let inputLen = (expression as NSString).length
        guard caretLocation >= inputLen, let before = textBeforeCaret else { return nil }
        let nsBefore = before as NSString
        guard nsBefore.length >= inputLen else { return nil }
        let suffix = nsBefore.substring(from: nsBefore.length - inputLen)
        guard suffix == expression else { return nil }
        return NSRange(location: caretLocation - inputLen, length: inputLen)
    }

    /// True when an empty caret still sits immediately after `expression` (for appending the answer).
    static func caretStillAfterExpression(
        expression: String,
        caretLocation: Int,
        selectionLength: Int,
        textBeforeCaret: String?
    ) -> Bool {
        verifiedReplaceRange(
            expression: expression,
            caretLocation: caretLocation,
            selectionLength: selectionLength,
            textBeforeCaret: textBeforeCaret
        ) != nil
    }

    /// Display only. Acceptance and VoiceOver use the full completion title.
    static func preview(for choice: Completion, fits: (String) -> Bool) -> String {
        let answer = choice.action == .equation ? choice.suffix : choice.title
        let longFraction = answer.split(separator: ".").dropFirst().first.map { $0.count > 8 } ?? false
        if !longFraction, fits(choice.title) { return choice.title }
        switch choice.action {
        case .equation:
            return String(choice.title.dropLast(choice.suffix.count)) + "…"
        case .arithmeticResult:
            guard let value = decimal(choice.title[...]) else { return choice.title }
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = value.magnitude < 0.001 || value.magnitude >= 1_000_000 ? .scientific : .decimal
            if formatter.numberStyle == .scientific { formatter.positiveFormat = "0.########E0" }
            formatter.exponentSymbol = "e"
            formatter.usesGroupingSeparator = false
            formatter.usesSignificantDigits = true
            let burmese = choice.title.contains(where: digits.contains)
            let number = NSDecimalNumber(decimal: value)
            for precision in (1...(longFraction ? 6 : 8)).reversed() {
                formatter.maximumSignificantDigits = precision
                guard let formatted = formatter.string(from: number) else { continue }
                let exact = Decimal(string: formatted, locale: locale) == value
                let amount = burmese ? burmeseDigits(in: formatted) : formatted
                let title = exact ? amount : "≈" + amount
                if fits(title) { return title }
            }
            return "…"
        default: return choice.title
        }
    }
}
