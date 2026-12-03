import Foundation

/// Extra Rewrite refusal for secrets (Foundation-only; digit/time masking stays separate).
enum RewriteSecretGuard {
    /// True when draft looks like a card number, API key, or password/OTP near a secret token.
    static func refuses(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        if containsLuhnCard(trimmed) { return true }
        if containsAPIKeyPrefix(trimmed) { return true }
        if containsPasswordNearToken(trimmed) { return true }
        return false
    }

    // MARK: - Luhn (13–19 digit runs, Arabic + Myanmar)

    /// Digit runs of length 13…19 that pass the Luhn check (separators ignored).
    static func containsLuhnCard(_ text: String) -> Bool {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            guard RewriteMasking.isDigit(chars[i]) else {
                i += 1
                continue
            }
            var j = i
            var arabic = ""
            var lastWasDigit = false
            while j < chars.count {
                let c = chars[j]
                if RewriteMasking.isDigit(c) {
                    arabic.append(RewriteMasking.normalizeDigit(c))
                    lastWasDigit = true
                    j += 1
                    continue
                }
                if lastWasDigit, isCardSeparator(c), j + 1 < chars.count, RewriteMasking.isDigit(chars[j + 1]) {
                    j += 1
                    lastWasDigit = false
                    continue
                }
                break
            }
            if (13...19).contains(arabic.count), passesLuhn(arabic) {
                return true
            }
            i = max(j, i + 1)
        }
        return false
    }

    static func passesLuhn(_ arabicDigits: String) -> Bool {
        let digits = arabicDigits.compactMap { c -> Int? in
            guard let v = c.unicodeScalars.first?.value, (0x30...0x39).contains(v) else { return nil }
            return Int(v - 0x30)
        }
        guard digits.count == arabicDigits.count, (13...19).contains(digits.count) else { return false }
        var sum = 0
        var doubleIt = false
        for d in digits.reversed() {
            var v = d
            if doubleIt {
                v *= 2
                if v > 9 { v -= 9 }
            }
            sum += v
            doubleIt.toggle()
        }
        return sum % 10 == 0
    }

    private static func isCardSeparator(_ c: Character) -> Bool {
        c == "-" || c == " " || c == "\u{00A0}" || c == "\u{2009}"
    }

    // MARK: - API key prefixes

    /// Known API / token prefixes: `sk-`, `AIza`, `ghp_`, `xox[bp]-`, `AKIA`.
    static func containsAPIKeyPrefix(_ text: String) -> Bool {
        let patterns = [
            #"sk-"#,
            #"AIza"#,
            #"ghp_"#,
            #"xox[bp]-"#,
            #"AKIA"#,
        ]
        for pattern in patterns {
            if text.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    // MARK: - Password / passcode / OTP / PIN near digit or alnum token

    /// Keyword (`password` / `passcode` / `otp` / `pin`) within 20 chars of a digit or mixed alnum token.
    static func containsPasswordNearToken(_ text: String) -> Bool {
        let lower = text.lowercased()
        let ns = lower as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard let regex = try? NSRegularExpression(
            pattern: #"\b(password|passcode|otp|pin)\b"#,
            options: []
        ) else { return false }

        for match in regex.matches(in: lower, range: full) {
            let keywordRange = match.range
            let windowStart = max(0, keywordRange.location - 20)
            let windowEnd = min(ns.length, keywordRange.location + keywordRange.length + 20)
            let windowRange = NSRange(location: windowStart, length: windowEnd - windowStart)
            let window = ns.substring(with: windowRange)
            if windowHasSecretToken(window) {
                return true
            }
        }
        return false
    }

    /// Digit run (≥2, Arabic/Myanmar) or mixed letter+digit alnum token (≥4).
    private static func windowHasSecretToken(_ window: String) -> Bool {
        let chars = Array(window)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if RewriteMasking.isDigit(c) {
                var j = i
                var count = 0
                while j < chars.count, RewriteMasking.isDigit(chars[j]) {
                    count += 1
                    j += 1
                }
                if count >= 2 { return true }
                i = j
                continue
            }
            if isASCIIAlnum(c) {
                var j = i
                var hasLetter = false
                var hasDigit = false
                while j < chars.count, isASCIIAlnum(chars[j]) || chars[j] == "_" || chars[j] == "-" {
                    let ch = chars[j]
                    if ch.isLetter { hasLetter = true }
                    if ch.isNumber || RewriteMasking.isDigit(ch) { hasDigit = true }
                    j += 1
                }
                let len = j - i
                if len >= 4, hasLetter, hasDigit { return true }
                i = j
                continue
            }
            i += 1
        }
        return false
    }

    private static func isASCIIAlnum(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || RewriteMasking.isDigit(c)
    }
}
