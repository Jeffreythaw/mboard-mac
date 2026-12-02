import Foundation

struct RewriteAxisVariants: Equatable {
    var friendly: String
    var professional: String
    var brief: String
    var sourceLang: String
}

enum RewriteResponseParser {
    private struct Payload: Decodable {
        var friendly: String?
        var professional: String?
        var brief: String?
        var source_lang: String?
        var sourceLang: String?
    }

    /// Strict parse — fail closed. Requires all three axes + source_lang.
    static func parse(_ raw: String) -> RewriteAxisVariants? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let payload = decodePayload(trimmed) else { return nil }
        guard let friendly = clean(payload.friendly),
              let professional = clean(payload.professional),
              let brief = clean(payload.brief) else { return nil }
        let lang = (payload.source_lang ?? payload.sourceLang ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lang.isEmpty else { return nil }
        return RewriteAxisVariants(
            friendly: friendly,
            professional: professional,
            brief: brief,
            sourceLang: lang
        )
    }

    private static func decodePayload(_ trimmed: String) -> Payload? {
        if let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            return decoded
        }
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           let data = String(trimmed[start...end]).data(using: .utf8),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            return decoded
        }
        return nil
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // Strip wrapping quotes/markdown the model sometimes adds.
        var s = t
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.isEmpty ? nil : s
    }

    /// Runtime collapse: drop exact / trivial-whitespace-punctuation duplicates; keep first axis order.
    static func collapseRuntimeDuplicates(
        _ variants: RewriteAxisVariants
    ) -> [(tone: String, text: String)] {
        let ordered: [(String, String)] = [
            ("Friendly", variants.friendly),
            ("Professional", variants.professional),
            ("Brief", variants.brief),
        ]
        var out: [(String, String)] = []
        for (tone, text) in ordered {
            if out.contains(where: { RewriteMasking.areTriviallySame($0.1, text) }) {
                continue
            }
            out.append((tone, text))
        }
        return out
    }
}

/// Local numeric counters only — never draft text / variants / PII.
enum RewriteCounters {
    private static let prefix = "rewriteCounter."

    enum Key: String, CaseIterable {
        case accept
        case replace
        case undo
        case rejectMask
        case rejectDup
        case rejectJSON
        case undoRefuse
        case confirmRefuse
        case allowlistRefuse
    }

    static func increment(_ key: Key) {
        let defaults = UserDefaults.standard
        let name = prefix + key.rawValue
        defaults.set(defaults.integer(forKey: name) + 1, forKey: name)
    }

    static func value(_ key: Key) -> Int {
        UserDefaults.standard.integer(forKey: prefix + key.rawValue)
    }

    /// Test seam: reset all counters.
    static func resetAllForTesting() {
        for key in Key.allCases {
            UserDefaults.standard.removeObject(forKey: prefix + key.rawValue)
        }
    }
}
