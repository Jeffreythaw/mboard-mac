import AppKit
import Foundation

@MainActor
final class SmartSuggester {
    static let shared = SmartSuggester()

    /// Cap how often a single (previous → next) pair can grow. Soft-decay
    /// still runs when a previous-key's total is large; this bound stops unbounded Int growth.
    static let maxCountPerPair = 48
    /// Max distinct next-words retained per previous word (weakest counts pruned).
    static let maxNextWordsPerPrevious = 24
    /// Max distinct previous-word keys retained overall.
    static let maxPreviousKeys = 512
    /// Soft-decay trigger: when a previous-key's summed counts reach this, halve entries.
    static let decayTriggerTotal = 64
    /// Coalesce rapid `recordBigram` calls into one disk write (~0.4s after last change).
    static let saveDebounceNanoseconds: UInt64 = 400_000_000

    private let spellChecker = NSSpellChecker.shared
    private var bigrams: [String: [String: Int]] = [:]
    private let bigramURL: URL
    private var pendingSaveTask: Task<Void, Never>?
    private var diskWritesSuppressedForTesting = false
    /// Counts schedule attempts while disk writes are suppressed (coalesce / record tests).
    private(set) var coalesceScheduleCountForTesting = 0

    // Built-in natural Burmese next-word / phrase continuations (U4 expanded).
    private static let burmeseNextWords: [String: [String]] = [
        "မင်္ဂလာ": ["ပါ", "နံနက်ခင်းပါ", "ညချမ်းပါ"],
        "မင်္ဂလာပါ": ["ခင်ဗျာ", "ရှင်"],
        "ကျေးဇူး": ["တင်ပါတယ်", "အများကြီးတင်ပါတယ်", "ပါပဲ", "ပါ"],
        "ကျေးဇူးတင်ပါတယ်": ["ခင်ဗျာ", "နော်"],
        "အဆင်": ["ပြေပါတယ်", "ပြေလား", "ပြေတယ်", "ပြေရဲ့လား", "မပြေဘူး", "ပြေ"],
        "ပြေ": ["ပါတယ်", "လား", "တယ်", "ရဲ့လား"],
        "နေ": ["ကောင်းလား", "ကောင်းပါတယ်", "ကောင်းရဲ့လား", "ကြကောင်းလား"],
        "နေကြ": ["ကောင်းလား"],
        "စစ်ဆေး": ["ပေးပါ", "ပြီးပါပြီ", "ကြည့်ပေးပါ"],
        "ပို့": ["ပေးပါ", "ထားပါတယ်", "ပြီးပါပြီ"],
        "လက်ခံ": ["ရရှိပါတယ်", "ပါတယ်"],
        "အကြောင်း": ["ပြန်ပေးပါ", "ကြားပေးပါ"],
        "အတည်": ["ပြုပေးပါ", "ပြုပါတယ်"],
        "အတည်ပြု": ["ပေးပါ", "ပါတယ်"],
        "ဟုတ်": ["ကဲ့", "ပါတယ်", "တယ်", "ကဲ့ခင်ဗျာ", "ကဲ့ရှင်"],
        "ခဏ": ["စောင့်ပါ", "လေး"],
        "စား": ["ပြီးပြီလား", "ပြီးပြီ"],
        "သဘော": ["တူပါတယ်", "ပေါက်ပြီ"],
        "ကူညီ": ["ပေးပါ", "ပေးပါဦး"],
        "ဆက်သွယ်": ["ပေးပါ", "မယ်"],
        "ပြန်": ["ပေးပါ", "ပြောမယ်", "ပို့ပေးပါ", "ခေါ်မယ်", "လာပြီ", "တွေ့မယ်"],
        "နောက်မှ": ["ပြောမယ်", "ဆက်ပြောမယ်"],
        "ပြီးရင်": ["ပြောမယ်"],
        "မနက်ဖြန်": ["တွေ့မယ်"],
        "ဘာ": ["လုပ်နေလဲ", "ဖြစ်လို့လဲ", "တွေလုပ်နေလဲ"],
        "ဘယ်လို": ["လဲ", "နေလဲ"],
        "ဘယ်": ["မှာလဲ", "တော့လဲ", "အချိန်လဲ", "လောက်လဲ"],
        "ရောက်": ["ပြီလား", "ပြီ", "တော့မယ်", "နေပါတယ်"],
        "လာ": ["နေပြီ", "တော့မယ်", "နေပါတယ်"],
        "သွား": ["မယ်", "တော့မယ်", "နေပါတယ်"],
        "လုပ်": ["ပေးပါ", "ဆောင်ပေးပါ"],
        "ကြည့်": ["ပေးပါ", "ပါ"],
        "ဖတ်": ["ကြည့်ပေးပါ", "ပြီးပါပြီ"],
        "ပေး": ["ပါ", "လိုက်ပါ"],
        "တောင်းပန်": ["ပါတယ်", "ပါတယ်နော်"],
        "ဂုဏ်ယူ": ["ပါတယ်"],
        "နားလည်": ["ပါတယ်", "ပါပြီ"],
        "ဝမ်းသာ": ["ပါတယ်"],
        "သေချာ": ["ပါတယ်"],
        "လိုအပ်": ["ပါတယ်"],
        "ရ": ["ပါတယ်", "တယ်", "နိုင်ပါတယ်"],
        "ကောင်း": ["ပါတယ်", "တယ်", "ရဲ့လား"],
        "အားလုံး": ["ကောင်းရဲ့လား"],
        "ဖုန်း": ["ဆက်မယ်", "နံပါတ်"],
        "ငွေ": ["ပေးချေမှု", "လွှဲ", "ပမာဏ"],
        "အီးမေးလ်": ["ပို့ပေးပါ", "ပို့ထားပါတယ်"],
        "အပ်ဒိတ်": ["ပေးပါ", "လုပ်ပေးပါ"],
        "ခွင့်": ["ပြုပါ"],
        "ချက်ချင်း": ["ပို့ပေးပါ"],
        "ကျေးဇူးပြု": ["၍"],
    ]

    /// High-traffic MM chains: after committing B following A, offer C
    /// (e.g. အဆင် → ပြေ → ပါတယ်). Key = `Completions.key(A)|Completions.key(B)`.
    private static let burmeseTrigrams: [String: [String]] = [
        "အဆင်|ပြေ": ["ပါတယ်", "လား", "တယ်", "ရဲ့လား"],
        "နေ|ကောင်း": ["လား", "ပါတယ်", "ရဲ့လား"],
        "ကျေးဇူး|တင်": ["ပါတယ်"],
        "မင်္ဂလာ|နံနက်ခင်း": ["ပါ"],
        "သဘော|တူ": ["ပါတယ်"],
        "လက်ခံ|ရရှိ": ["ပါတယ်"],
        "အတည်|ပြု": ["ပေးပါ", "ပါတယ်"],
        "ဟုတ်|ကဲ့": ["ခင်ဗျာ", "ရှင်"],
        "ခဏ|စောင့်": ["ပါ"],
        "စား|ပြီးပြီ": ["လား"],
        "ရောက်|ပြီ": ["လား"],
        "နားလည်|ပါ": ["ပြီ"],
        "အားလုံး|ကောင်း": ["ရဲ့လား"],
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
            bigrams = Self.cappedBigrams(decoded)
        }
    }

    func recordBigram(previous: String?, current: String) {
        guard let prev = previous?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prev.isEmpty, !current.isEmpty, prev.count <= 48, current.count <= 48 else { return }
        let key = Completions.key(prev)
        var bucket = bigrams[key] ?? [:]
        Self.softDecayIfNeeded(&bucket)
        bucket[current, default: 0] = min(Self.maxCountPerPair, bucket[current, default: 0] + 1)
        Self.pruneNextWords(&bucket)
        bigrams[key] = bucket
        Self.prunePreviousKeys(&bigrams, protecting: key)
        scheduleSaveBigrams()
    }

    func clearBigrams() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        bigrams = [:]
        try? FileManager.default.removeItem(at: bigramURL)
    }

    /// Next-word / phrase continuations after a committed word.
    /// - Parameters:
    ///   - previousWord: the word just committed
    ///   - beforePrevious: optional word before that (enables MM trigram chains)
    func nextWordSuggestions(
        after previousWord: String,
        beforePrevious: String? = nil,
        language: Language,
        limit: Int = 5
    ) -> [Completion] {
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

        if language == .burmese {
            // Trigram continuations for high-traffic chains (A → B → C).
            if let ante = beforePrevious?.trimmingCharacters(in: .whitespacesAndNewlines),
               !ante.isEmpty,
               let trigram = Self.burmeseTrigrams[Self.trigramKey(ante, key)] {
                for w in trigram where out.count < limit && seen.insert(Completions.key(w)).inserted {
                    out.append(Completion(title: w, suffix: w))
                }
            }
            if let builtin = Self.burmeseNextWords[key] {
                for w in builtin where out.count < limit && seen.insert(Completions.key(w)).inserted {
                    out.append(Completion(title: w, suffix: w))
                }
            }
        } else if language == .english, let builtin = Self.englishNextWords[key.lowercased()] {
            for w in builtin where out.count < limit && seen.insert(w.lowercased()).inserted {
                out.append(Completion(title: w, suffix: w))
            }
        }
        return out
    }

    /// Myanmar suggestion blend (U1 learning + U3 conversational/dict ranking + U4 bigrams):
    /// 1. Learned words already sorted by `LearnedWords.ranking` —
    ///    predecessor context first, then decayed weight (picks accumulate faster than typed).
    /// 2. Personal bigram prefix hits for `previousWord` (count order; capped/decayed).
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

    /// English suggestion blend (U7 — mirror Myanmar U1 learning depth):
    /// 1. Learned words already sorted by `LearnedWords.ranking` —
    ///    predecessor context first, then decayed weight (picks > typed).
    /// 2. Personal bigram prefix hits for `previousWord` (count order; capped/decayed).
    /// 3. Completions.englishSuggestions: typos, contractions, joined phrases
    ///    (learned list still passed for known-word / personalCase gating).
    /// 4. Work English vocab + NSSpellChecker remainder.
    /// Callers should pass `learned` from `LearnedWordStore.ranking(for:previous:)`.
    /// Learned always outranks bigrams and raw spellcheck for the same prefix.
    func englishSuggestions(
        wordPrefix: String,
        previousWord: String?,
        learned: [String],
        personalCase: [String: String] = [:],
        canReplace: Bool = true,
        limit: Int = 5
    ) -> [Completion] {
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

        func appendLearnedPrefix(_ candidate: String) {
            guard results.count < limit else { return }
            let cl = candidate.lowercased()
            guard cl.hasPrefix(lower), seen.insert(cl).inserted else { return }
            let preferred = personalCase[Completions.key(candidate)] ?? candidate
            let cased = Self.applyCase(of: wordPrefix, to: preferred)
            // Prefix append only — full-word replaces stay in Completions.englishSuggestions.
            guard cased.count > wordPrefix.count, cased.lowercased().hasPrefix(lower) else { return }
            let suffix = String(cased.dropFirst(wordPrefix.count))
            results.append(Completion(title: cased, suffix: suffix, learned: true))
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

        // 3. Typos / contractions / joined phrases / keep (learned passed for known gating).
        let coreChoices = Completions.englishSuggestions(
            token,
            apple: combinedApple,
            guesses: guesses,
            learned: learned,
            allCaps: wordPrefix.count > 1 && wordPrefix == wordPrefix.uppercased(),
            personalCase: personalCase
        )
        for item in coreChoices where !item.keepsSpelling && results.count < limit {
            if !canReplace, case .replace = item.action { continue }
            if seen.insert(item.title.lowercased()).inserted {
                results.append(item)
            }
        }

        // 4. Fill up to `limit` from work vocab + NSSpellChecker.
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

    private static func trigramKey(_ antecedent: String, _ previous: String) -> String {
        Completions.key(antecedent) + "|" + Completions.key(previous)
    }

    private static func softDecayIfNeeded(_ bucket: inout [String: Int]) {
        let total = bucket.values.reduce(0, +)
        guard total >= decayTriggerTotal else { return }
        var next: [String: Int] = [:]
        for (word, count) in bucket {
            let halved = (count + 1) / 2
            if halved > 0 { next[word] = halved }
        }
        bucket = next
    }

    private static func pruneNextWords(_ bucket: inout [String: Int]) {
        while bucket.count > maxNextWordsPerPrevious {
            guard let weakest = bucket.min(by: { $0.value < $1.value }) else { break }
            bucket.removeValue(forKey: weakest.key)
        }
    }

    private static func prunePreviousKeys(_ map: inout [String: [String: Int]], protecting: String) {
        while map.count > maxPreviousKeys {
            let candidates = map.keys.filter { $0 != protecting }
            guard let weakest = candidates.min(by: {
                (map[$0]?.values.reduce(0, +) ?? 0) < (map[$1]?.values.reduce(0, +) ?? 0)
            }) else { break }
            map.removeValue(forKey: weakest)
        }
    }

    /// Apply caps when loading older unbounded JSON from disk.
    private static func cappedBigrams(_ raw: [String: [String: Int]]) -> [String: [String: Int]] {
        var result: [String: [String: Int]] = [:]
        for (prev, nextMap) in raw {
            var bucket: [String: Int] = [:]
            for (next, count) in nextMap {
                bucket[next] = min(maxCountPerPair, max(0, count))
            }
            pruneNextWords(&bucket)
            if !bucket.isEmpty {
                result[prev] = bucket
            }
        }
        // Drop weakest previous keys if over cap (no protected key on load).
        while result.count > maxPreviousKeys {
            guard let weakest = result.min(by: {
                $0.value.values.reduce(0, +) < $1.value.values.reduce(0, +)
            })?.key else { break }
            result.removeValue(forKey: weakest)
        }
        return result
    }

    /// Debounce disk I/O: cancel any pending write and schedule one after quiet period.
    private func scheduleSaveBigrams() {
        if diskWritesSuppressedForTesting {
            coalesceScheduleCountForTesting += 1
            return
        }
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.saveDebounceNanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.writeBigramsToDisk()
            self.pendingSaveTask = nil
        }
    }

    private func writeBigramsToDisk() {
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
        let previousSuppress = diskWritesSuppressedForTesting
        let previousCount = coalesceScheduleCountForTesting
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        bigrams = value
        diskWritesSuppressedForTesting = true
        coalesceScheduleCountForTesting = 0
        defer {
            pendingSaveTask?.cancel()
            pendingSaveTask = nil
            bigrams = previous
            diskWritesSuppressedForTesting = previousSuppress
            coalesceScheduleCountForTesting = previousCount
        }
        perform()
    }

    func bigramMapForTesting() -> [String: [String: Int]] { bigrams }

    /// Expose soft-decay helper for headless tests without touching disk.
    static func softDecayBucketForTesting(_ bucket: [String: Int]) -> [String: Int] {
        var copy = bucket
        softDecayIfNeeded(&copy)
        return copy
    }

    /// Shared validity check for async EN ranking / AI paint.
    /// Escape and suggestions-off bump `currentGeneration` so pending work fails this guard.
    static func englishRankingStillValid(
        currentGeneration: Int,
        scheduledGeneration: Int,
        suggestionsEnabled: Bool,
        activeIsEnglish: Bool,
        currentWord: String,
        scheduledWord: String
    ) -> Bool {
        currentGeneration == scheduledGeneration
            && suggestionsEnabled
            && activeIsEnglish
            && currentWord == scheduledWord
    }
}
