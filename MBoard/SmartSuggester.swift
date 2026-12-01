import AppKit
import Foundation

@MainActor
final class SmartSuggester {
    static let shared = SmartSuggester()

    private let spellChecker = NSSpellChecker.shared
    private var bigrams: [String: [String: Int]] = [:]
    private let bigramURL: URL

    // Built-in natural Burmese next-word / phrase continuations
    private static let burmeseNextWords: [String: [String]] = [
        "မင်္ဂလာ": ["ပါ", "နံနက်ခင်းပါ", "ညချမ်းပါ"],
        "ကျေးဇူး": ["တင်ပါတယ်", "အများကြီးတင်ပါတယ်", "ပါပဲ"],
        "အဆင်": ["ပြေပါတယ်", "ပြေလား", "ပြေရဲ့လား", "မပြေဘူး"],
        "နေ": ["ကောင်းလား", "ကောင်းပါတယ်", "ကောင်းရဲ့လား"],
        "စစ်ဆေး": ["ပေးပါ", "ပြီးပါပြီ", "ကြည့်ပေးပါ"],
        "ပို့": ["ပေးပါ", "ထားပါတယ်", "ပြီးပါပြီ"],
        "လက်ခံ": ["ရရှိပါတယ်", "ပါတယ်"],
        "အကြောင်း": ["ပြန်ပေးပါ", "ကြားပေးပါ"],
        "အတည်": ["ပြုပေးပါ", "ပြုပါတယ်"],
        "ဟုတ်": ["ကဲ့", "ပါတယ်", "တယ်"],
        "ခဏ": ["စောင့်ပါ", "လေး"],
        "စား": ["ပြီးပြီလား", "ပြီးပြီ"],
        "သဘော": ["တူပါတယ်", "ပေါက်ပြီ"],
    ]

    // Built-in natural English next-word / phrase continuations
    private static let englishNextWords: [String: [String]] = [
        "thank": ["you", "you very much", "you for"],
        "thanks": ["a lot", "for the update", "for your help"],
        "good": ["morning", "afternoon", "evening", "luck"],
        "best": ["regards"],
        "kind": ["regards"],
        "warm": ["regards"],
        "please": ["let me know", "find attached", "check", "advise", "confirm"],
        "looking": ["forward to"],
        "let": ["me know", "us know"],
        "as": ["discussed", "per", "requested"],
        "for": ["your review", "your information", "your reference"],
        "have": ["a great day", "received", "attached"],
        "hope": ["you are well", "this helps"],
        "see": ["you", "you tomorrow", "you soon"],
        "happy": ["to help"],
        "no": ["problem", "worries"],
        "sounds": ["good", "great"],
        "will": ["be", "check", "update", "confirm"],
        "i'm": ["good", "on it", "available"],
    ]

    // Built-in work, engineering, and everyday English vocabulary prioritized alongside NSSpellChecker
    private static let workEnglishWords: [String] = [
        "quotation", "variation", "schedule", "submission", "maintenance",
        "engineering", "tender", "chiller", "ductwork", "compliance",
        "approval", "regards", "attached", "attachment", "clarification",
        "inspection", "commissioning", "specification", "drawing", "drawings",
        "confirmation", "invoice", "purchase", "delivery", "singapore",
        "tomorrow", "morning", "afternoon", "meeting", "received",
        "acknowledgement", "accordingly", "approximately", "available", "immediately",
        "necessary", "contractor", "subcontractor", "consultant", "architect",
        "installation", "rectification", "certificate", "handover", "warranty",
        "preventive", "progress", "report", "minutes", "proposal",
        "agreement", "ventilation", "exhaust", "thermostat", "refrigerant",
        "compressor", "condenser", "evaporator", "damper", "aircon",
        "equipment", "coordination", "requirement", "requirements", "completed",
        "pending", "updated", "revised", "estimate", "budget",
        "project", "problem", "process", "provide", "please",
        "business", "company", "customer", "client", "service",
        "question", "request", "response", "reply", "review",
        "document", "detail", "details", "design", "system",
        "control", "contract", "check", "change", "continue",
        "address", "account", "action", "advice", "advise",
        "already", "always", "another", "answer", "arrange",
        "because", "before", "between", "building", "better",
        "follow", "following", "forward", "further", "finish",
        "important", "include", "including", "information", "issue",
        "location", "looking", "letter", "latest", "layout",
        "manager", "material", "materials", "measure", "message",
        "number", "needed", "normal", "notice", "nothing",
        "office", "option", "order", "original", "otherwise",
        "payment", "person", "phone", "photo", "planning",
        "possible", "prepare", "present", "pressure", "pricing",
        "quality", "quantity", "quickly", "quiet", "quarter",
        "reason", "recent", "recommend", "record", "reference",
        "regarding", "register", "release", "remain", "remember",
        "request", "require", "required", "result", "return",
        "safety", "sample", "second", "section", "select",
        "separate", "several", "should", "simple", "single",
        "situation", "solution", "someone", "something", "special",
        "standard", "start", "status", "still", "structure",
        "submit", "submitted", "success", "suggest", "suggestion",
        "summary", "supplier", "support", "system", "technical",
        "temperature", "testing", "thank", "thanks", "therefore",
        "through", "together", "tonight", "total", "training",
        "transfer", "trouble", "understand", "update", "urgent",
        "usually", "verify", "version", "visit", "waiting",
        "weather", "website", "weekend", "welcome", "whether",
        "without", "working", "writing", "written", "yesterday",
    ]

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        bigramURL = dir.appendingPathComponent("learned-bigrams.json")
        if let data = try? Data(contentsOf: bigramURL),
           let decoded = try? JSONDecoder().decode([String: [String: Int]].self, from: data) {
            bigrams = decoded
        }
    }

    func recordBigram(previous: String?, current: String) {
        guard let prev = previous?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prev.isEmpty, !current.isEmpty, prev.count <= 48, current.count <= 48 else { return }
        let key = Completions.key(prev)
        var bucket = bigrams[key] ?? [:]
        bucket[current, default: 0] += 1
        bigrams[key] = bucket
        saveBigrams()
    }

    func clearBigrams() {
        bigrams = [:]
        try? FileManager.default.removeItem(at: bigramURL)
    }

    func nextWordSuggestions(after previousWord: String, language: Language, limit: Int = 5) -> [Completion] {
        let key = previousWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }
        var out: [Completion] = []
        var seen = Set<String>()

        if let learnedMap = bigrams[Completions.key(key)] {
            let sorted = learnedMap.sorted { $0.value > $1.value }.map(\.key)
            for w in sorted where out.count < limit && seen.insert(Completions.key(w)).inserted {
                out.append(Completion(title: w, suffix: w, learned: true))
            }
        }
        if language == .burmese, let builtin = Self.burmeseNextWords[key] {
            for w in builtin where out.count < limit && seen.insert(w).inserted {
                out.append(Completion(title: w, suffix: w))
            }
        } else if language == .english, let builtin = Self.englishNextWords[key.lowercased()] {
            for w in builtin where out.count < limit && seen.insert(w.lowercased()).inserted {
                out.append(Completion(title: w, suffix: w))
            }
        }
        return out
    }

    /// Myanmar suggestion blend (U1 learning + U3 conversational/dict ranking):
    /// 1. Learned words already sorted by `LearnedWords.ranking` —
    ///    predecessor context first, then decayed weight (picks accumulate faster than typed).
    /// 2. Personal bigram prefix hits for `previousWord` (count order).
    /// 3. Conversational allowlist (`Completions.matches` speech-ranked; no learned re-inject).
    /// 4. Dictionary `rankScore` remainder from `BurmeseWords.txt` (citation endings sunk).
    /// Callers should pass `learned` from `LearnedWordStore.ranking(for:previous:)`.
    /// Learned always outranks raw conversational/dict for the same prefix (U1 / U3).
    func burmeseSuggestions(before: String, previousWord: String?, learned: [String], limit: Int = 5) -> [Completion] {
        var results: [Completion] = []
        var seen = Set<String>()

        func appendLearnedPrefix(_ candidate: String) {
            guard results.count < limit,
                  candidate != before,
                  candidate.unicodeScalars.starts(with: before.unicodeScalars),
                  seen.insert(candidate).inserted else { return }
            let suffix = String(candidate.unicodeScalars.dropFirst(before.unicodeScalars.count))
            results.append(Completion(title: candidate, suffix: suffix, learned: true))
        }

        // 1. Context-ranked + frequency-ranked learned list from the store.
        for word in learned where results.count < limit {
            appendLearnedPrefix(word)
        }

        // 2. Bigram-boosted prefix matches if we know the preceding word.
        if let prev = previousWord.map(Completions.key), let nextMap = bigrams[prev] {
            let rankedNext = nextMap.sorted { $0.value > $1.value }.map(\.key)
            for candidate in rankedNext where results.count < limit {
                appendLearnedPrefix(candidate)
            }
        }

        // 3–4. Conversational allowlist, then frequency-scored dictionary (no learned re-pass).
        let core = Completions.matches(before: before, language: .burmese, learned: [], limit: limit)
        for item in core where results.count < limit && seen.insert(item.title).inserted {
            results.append(item)
        }
        return results
    }

    func englishSuggestions(wordPrefix: String, previousWord: String?, learned: [String], canReplace: Bool = true, limit: Int = 5) -> [Completion] {
        guard !wordPrefix.isEmpty,
              let token = EnglishToken(before: wordPrefix, after: "") else { return [] }

        let nsWord = wordPrefix as NSString
        let range = NSRange(location: 0, length: nsWord.length)

        // Native macOS NSSpellChecker completions + spelling guesses
        let rawCompletions = spellChecker.completions(
            forPartialWordRange: range,
            in: wordPrefix,
            language: "en",
            inSpellDocumentWithTag: 0
        ) ?? []

        var guesses: [String] = []
        let misspelled = spellChecker.checkSpelling(of: wordPrefix, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        if misspelled.location != NSNotFound {
            guesses = spellChecker.guesses(forWordRange: range, in: wordPrefix, language: "en", inSpellDocumentWithTag: 0) ?? []
        }

        // Merge work/engineering vocabulary matches ahead of generic completions
        let lower = wordPrefix.lowercased()
        let workMatches = Self.workEnglishWords.filter { $0.hasPrefix(lower) && $0 != lower }
        let combinedApple = workMatches + rawCompletions

        var results: [Completion] = []
        var seen = Set<String>([lower])

        // 1. Personal bigram prefix match
        if let prev = previousWord?.lowercased(), let nextMap = bigrams[prev] {
            for candidate in nextMap.sorted(by: { $0.value > $1.value }).map(\.key) where results.count < limit {
                let cl = candidate.lowercased()
                if cl.hasPrefix(lower), seen.insert(cl).inserted {
                    let cased = Self.applyCase(of: wordPrefix, to: candidate)
                    let suffix = String(cased.dropFirst(wordPrefix.count))
                    results.append(Completion(title: cased, suffix: suffix, learned: true))
                }
            }
        }

        // 2. MBoardCore contractions (im -> I'm, dont -> don't), typos (teh -> the), joined phrases
        let coreChoices = Completions.englishSuggestions(
            token,
            apple: combinedApple,
            guesses: guesses,
            learned: learned,
            allCaps: wordPrefix.count > 1 && wordPrefix == wordPrefix.uppercased()
        )
        for item in coreChoices where !item.keepsSpelling && results.count < limit {
            if !canReplace, case .replace = item.action { continue }
            if seen.insert(item.title.lowercased()).inserted {
                results.append(item)
            }
        }

        // 3. Fill up to `limit` (5) from NSSpellChecker completions
        for comp in combinedApple where results.count < limit {
            let cl = comp.lowercased()
            guard cl.hasPrefix(lower), seen.insert(cl).inserted else { continue }
            let cased = Self.applyCase(of: wordPrefix, to: comp)
            let suffix = String(cased.dropFirst(wordPrefix.count))
            results.append(Completion(title: cased, suffix: suffix))
        }

        return results
    }

    private static func applyCase(of typed: String, to target: String) -> String {
        if typed.count > 1 && typed == typed.uppercased() {
            return target.uppercased()
        }
        if typed.first?.isUppercase == true {
            return target.prefix(1).uppercased() + target.dropFirst()
        }
        return target
    }

    private func saveBigrams() {
        let snapshot = bigrams
        let url = bigramURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Headless-test seam: swap in-memory bigrams without writing `learned-bigrams.json`.
    func withBigramsForTesting(_ value: [String: [String: Int]], perform: () -> Void) {
        let previous = bigrams
        bigrams = value
        defer { bigrams = previous }
        perform()
    }
}
