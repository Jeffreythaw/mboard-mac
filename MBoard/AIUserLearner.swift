import AppKit
import Foundation

struct AIUserProfile: Codable, Equatable {
    var burmesePhrases: [String] = []
    var englishPhrases: [String] = []
    var burmeseNextWords: [String: [String]] = [:]
    var englishNextWords: [String: [String]] = [:]
    var styleHintBurmese: String = ""
    var styleHintEnglish: String = ""
    var lastDistilledAt: Date?
    var commitsSinceLastDistill: Int = 0
}

@MainActor
final class AIUserLearner {
    static let shared = AIUserLearner()

    private static let enabledPrefKey = "aiPersonalLearningEnabled"
    /// Distill at most once every 24 hours automatically, after enough new words are recorded.
    static let minDistillInterval: TimeInterval = 86_400
    /// After a failed auto distill, wait at least this long before retrying (also resets the commit counter).
    static let failedDistillBackoff: TimeInterval = 3_600
    static let minCommitsBeforeDistill = 20
    static let maxPhrasesPerLanguage = 80
    static let maxNextWordKeysPerLanguage = 60
    static let maxNextWordsPerKey = 5

    let profileURL: URL
    private(set) var profile = AIUserProfile()
    private(set) var isDistilling = false
    var onStateChanged: (() -> Void)?

    private var activeTask: Task<Void, Never>?
    /// When true, persistence writes are skipped (headless unit tests).
    private var suppressDiskWrites = false

    /// Opt-in: unset preference defaults to OFF so frequent words are never uploaded until enabled.
    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledPrefKey) == nil {
                return false
            }
            return UserDefaults.standard.bool(forKey: Self.enabledPrefKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledPrefKey)
            if !newValue {
                activeTask?.cancel()
                activeTask = nil
                isDistilling = false
            }
            onStateChanged?()
        }
    }

    var hasProfileData: Bool {
        !profile.burmesePhrases.isEmpty
            || !profile.englishPhrases.isEmpty
            || !profile.burmeseNextWords.isEmpty
            || !profile.englishNextWords.isEmpty
    }

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        profileURL = dir.appendingPathComponent("ai-learned-phrases.json")
        loadProfile()
    }

    // MARK: - Privacy Guard

    /// Strictly rejects digits (ASCII & Myanmar), emails, URLs, paths, quotes, and overly long strings
    /// before any personal vocabulary is sent to an AI endpoint.
    static func isSafeForAI(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = trimmed.unicodeScalars.count
        guard count >= 2, count <= 36 else { return false }
        for scalar in trimmed.unicodeScalars {
            // Block ASCII digits and Myanmar digits (U+1040..U+1049)
            if (0x0030...0x0039).contains(scalar.value) || (0x1040...0x1049).contains(scalar.value) {
                return false
            }
            // Block path/URL/email markers plus quote/backtick characters that break prompts
            if "@:/\\._#?=&%$\"'`".unicodeScalars.contains(scalar) {
                return false
            }
            if scalar.value == 0x0A || scalar.value == 0x0D {
                return false
            }
        }
        return true
    }

    /// Strip / reject style-hint text that looks like prompt injection before it enters live ✦ prompts.
    static func sanitizeStyleHint(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        s = s.replacingOccurrences(of: #"[\r\n\t]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[\"'`]+"#, with: "", options: .regularExpression)
        let lower = s.lowercased()
        let bannedSubstrings = [
            "ignore previous", "ignore all", "disregard", "system:", "assistant:",
            "you are now", "new instructions", "<|", "```", "jailbreak",
        ]
        for banned in bannedSubstrings where lower.contains(banned) {
            return ""
        }
        // Keep letters (incl. Myanmar), spaces, and mild punctuation used in short tone labels.
        let filtered = String(s.unicodeScalars.filter { scalar in
            CharacterSet.letters.contains(scalar)
                || CharacterSet.whitespaces.contains(scalar)
                || "-/,.&()".unicodeScalars.contains(scalar)
        })
        let cleaned = filtered.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.unicodeScalars.count >= 2 else { return "" }
        return String(cleaned.prefix(80))
    }

    // MARK: - Live AI Style Context

    /// Compact, privacy-filtered style & top-vocabulary hint injected into live AI prompts.
    func styleContext(for language: Language, topLearned: [String]) -> String? {
        guard isEnabled else { return nil }
        let safeWords = topLearned.filter(Self.isSafeForAI).prefix(15)
        let rawHint = (language == .burmese) ? profile.styleHintBurmese : profile.styleHintEnglish
        let hint = Self.sanitizeStyleHint(rawHint)
        var parts: [String] = []
        if !hint.isEmpty {
            parts.append("User writing style: \(hint).")
        }
        if !safeWords.isEmpty {
            parts.append("User's frequent words: \(safeWords.joined(separator: ", ")).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: - Offline Lookup (0ms)

    func prefixMatches(for prefix: String, language: Language, limit: Int = 3) -> [Completion] {
        guard isEnabled, !prefix.isEmpty else { return [] }
        let list = (language == .burmese) ? profile.burmesePhrases : profile.englishPhrases
        guard !list.isEmpty else { return [] }

        var out: [Completion] = []
        var seen = Set<String>()
        if language == .burmese {
            for phrase in list where out.count < limit {
                guard phrase != prefix,
                      phrase.unicodeScalars.starts(with: prefix.unicodeScalars),
                      seen.insert(phrase).inserted else { continue }
                let suffix = String(phrase.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
                guard !suffix.isEmpty else { continue }
                var c = Completion(title: phrase, suffix: suffix)
                c.isAI = true
                out.append(c)
            }
        } else {
            let lower = prefix.lowercased()
            let allCaps = prefix.count > 1 && prefix == prefix.uppercased()
            for phrase in list where out.count < limit {
                let pl = phrase.lowercased()
                guard pl.count > lower.count, pl.hasPrefix(lower),
                      seen.insert(pl).inserted else { continue }
                let tail = String(phrase.dropFirst(prefix.count))
                let casedTail = allCaps ? tail.uppercased() : tail
                var c = Completion(title: prefix + casedTail, suffix: casedTail)
                c.isAI = true
                out.append(c)
            }
        }
        return out
    }

    func nextWordMatches(after previousWord: String, language: Language, limit: Int = 3) -> [Completion] {
        guard isEnabled else { return [] }
        let key = Completions.key(previousWord.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !key.isEmpty else { return [] }
        let map = (language == .burmese) ? profile.burmeseNextWords : profile.englishNextWords
        guard let nexts = map[key], !nexts.isEmpty else { return [] }

        var out: [Completion] = []
        var seen = Set<String>()
        for word in nexts where out.count < limit {
            guard !word.isEmpty, Self.isSafeForAI(word),
                  seen.insert(Completions.key(word)).inserted else { continue }
            var c = Completion(title: word, suffix: word)
            c.isAI = true
            out.append(c)
        }
        return out
    }

    // MARK: - Activity Tracking & Periodic Background Distillation

    func noteCommittedWord(learnedBurmese: [String], learnedEnglish: [String], bigrams: [String: [String: Int]]) {
        guard isEnabled, AISuggester.shared.isReady else { return }
        profile.commitsSinceLastDistill += 1
        // Persist commit counter lightly so a crash mid-session does not lose the threshold progress.
        // Disk writes remain private-mode (0600) via saveProfile.
        if profile.commitsSinceLastDistill % 5 == 0 {
            saveProfile()
        }
        guard profile.commitsSinceLastDistill >= Self.minCommitsBeforeDistill else { return }

        if let last = profile.lastDistilledAt,
           Date().timeIntervalSince(last) < Self.minDistillInterval {
            return
        }
        distillProfile(
            learnedBurmese: learnedBurmese,
            learnedEnglish: learnedEnglish,
            bigrams: bigrams,
            userInitiated: false
        )
    }

    func distillProfile(
        learnedBurmese: [String],
        learnedEnglish: [String],
        bigrams: [String: [String: Int]],
        userInitiated: Bool
    ) {
        guard !isDistilling else { return }
        // Opt-in gate: manual Refresh must not upload when Personal Learning is OFF.
        guard isEnabled else {
            if userInitiated {
                showAlert(
                    title: "AI Personal Learning Off",
                    message: "Turn on AI Personal Learning (opt-in) first. Refresh only runs while that toggle is enabled."
                )
            }
            return
        }
        let cfg = AISuggester.shared.loadConfig()
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cfg.enabled, !key.isEmpty else {
            if userInitiated {
                showAlert(
                    title: "AI Key Required",
                    message: "Enable AI Smart Suggestions and configure your API key first."
                )
            }
            return
        }

        let safeMM = Array(learnedBurmese.filter(Self.isSafeForAI).prefix(25))
        let safeEN = Array(learnedEnglish.filter(Self.isSafeForAI).prefix(25))
        let safePairs: [String] = bigrams
            .sorted { ($0.value.values.reduce(0, +)) > ($1.value.values.reduce(0, +)) }
            .prefix(20)
            .compactMap { prev, nextMap in
                guard Self.isSafeForAI(prev),
                      let bestNext = nextMap.max(by: { $0.value < $1.value })?.key,
                      Self.isSafeForAI(bestNext) else { return nil }
                return "\(prev) -> \(bestNext)"
            }

        guard !safeMM.isEmpty || !safeEN.isEmpty else {
            if userInitiated {
                showAlert(
                    title: "Not Enough Typing Data Yet",
                    message: "Type a few more Burmese or English words first so MBoard can learn your personal style."
                )
            }
            return
        }

        isDistilling = true
        onStateChanged?()

        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isDistilling = false
                self.onStateChanged?()
            }

            let prompt = Self.buildDistillationPrompt(
                burmeseWords: safeMM,
                englishWords: safeEN,
                topPairs: safePairs
            )
            guard let raw = await AISuggester.requestRawText(
                cfg: cfg,
                apiKey: key,
                prompt: prompt,
                maxTokens: 600,
                timeout: 12.0
            ), !Task.isCancelled else {
                self.recordDistillFailure()
                if userInitiated {
                    self.showAlert(
                        title: "AI Learning Failed",
                        message: "Could not reach the AI provider. Check your API key or network connection."
                    )
                }
                return
            }

            guard let parsed = Self.parseDistilledResponse(raw) else {
                self.recordDistillFailure()
                if userInitiated {
                    self.showAlert(
                        title: "AI Learning Failed",
                        message: "Received an unexpected format from the AI provider."
                    )
                }
                return
            }

            self.mergeDistilled(parsed)
            self.saveProfile()

            if userInitiated {
                let totalPhrases = self.profile.burmesePhrases.count + self.profile.englishPhrases.count
                let totalNexts = self.profile.burmeseNextWords.count + self.profile.englishNextWords.count
                self.showAlert(
                    title: "AI Personal Profile Updated",
                    message: "Learned \(totalPhrases) personalized phrases and \(totalNexts) next-word triggers for offline suggestions."
                )
            }
        }
    }

    func clearProfile() {
        activeTask?.cancel()
        activeTask = nil
        isDistilling = false
        profile = AIUserProfile()
        if !suppressDiskWrites {
            try? FileManager.default.removeItem(at: profileURL)
        }
        onStateChanged?()
    }

    // MARK: - Prompt & Parsing

    private struct DistilledPayload: Decodable {
        var styleHintBurmese: String?
        var styleHintEnglish: String?
        var burmesePhrases: [String]?
        var englishPhrases: [String]?
        var burmeseNextWords: [String: [String]]?
        var englishNextWords: [String: [String]]?
    }

    private static func buildDistillationPrompt(
        burmeseWords: [String],
        englishWords: [String],
        topPairs: [String]
    ) -> String {
        """
        You are personalizing an offline macOS Burmese (Myanmar Unicode) & English keyboard for a specific user based on their privacy-filtered frequent words.
        Frequent Burmese words: \(burmeseWords.joined(separator: ", "))
        Frequent English words: \(englishWords.joined(separator: ", "))
        Frequent word pairs: \(topPairs.joined(separator: "; "))

        Return ONLY a valid JSON object with these keys:
        - "styleHintBurmese": short <=8-word description of their Burmese tone/domain
        - "styleHintEnglish": short <=8-word description of their English tone/domain
        - "burmesePhrases": array of up to 15 natural Burmese words or short phrases tailored to this user
        - "englishPhrases": array of up to 15 natural English words or short phrases tailored to this user
        - "burmeseNextWords": object mapping up to 10 Burmese trigger words to arrays of 2-3 natural follow-up words
        - "englishNextWords": object mapping up to 10 lowercase English trigger words to arrays of 2-3 natural follow-up words
        Output JSON only, no markdown fences or explanation.
        """
    }

    private static func parseDistilledResponse(_ raw: String) -> DistilledPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(DistilledPayload.self, from: data) {
            return decoded
        }
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           let data = String(trimmed[start...end]).data(using: .utf8),
           let decoded = try? JSONDecoder().decode(DistilledPayload.self, from: data) {
            return decoded
        }
        return nil
    }

    private func mergeDistilled(_ payload: DistilledPayload) {
        if let hint = payload.styleHintBurmese {
            let cleaned = Self.sanitizeStyleHint(hint)
            if !cleaned.isEmpty {
                profile.styleHintBurmese = cleaned
            }
        }
        if let hint = payload.styleHintEnglish {
            let cleaned = Self.sanitizeStyleHint(hint)
            if !cleaned.isEmpty {
                profile.styleHintEnglish = cleaned
            }
        }

        if let mm = payload.burmesePhrases {
            profile.burmesePhrases = Self.mergeUnique(
                existing: profile.burmesePhrases,
                incoming: mm.filter(Self.isSafeForAI),
                limit: Self.maxPhrasesPerLanguage
            )
        }
        if let en = payload.englishPhrases {
            profile.englishPhrases = Self.mergeUnique(
                existing: profile.englishPhrases,
                incoming: en.filter(Self.isSafeForAI),
                limit: Self.maxPhrasesPerLanguage
            )
        }
        if let mmNext = payload.burmeseNextWords {
            profile.burmeseNextWords = Self.mergeNextMap(
                existing: profile.burmeseNextWords,
                incoming: mmNext
            )
        }
        if let enNext = payload.englishNextWords {
            profile.englishNextWords = Self.mergeNextMap(
                existing: profile.englishNextWords,
                incoming: enNext
            )
        }

        profile.lastDistilledAt = Date()
        profile.commitsSinceLastDistill = 0
    }

    /// On API/parse failure, advance attempt time and reset the commit counter so we do not
    /// re-hit the provider on every subsequent commit after the threshold.
    private func recordDistillFailure() {
        profile.lastDistilledAt = Date().addingTimeInterval(
            -(Self.minDistillInterval - Self.failedDistillBackoff)
        )
        profile.commitsSinceLastDistill = 0
        saveProfile()
    }

    private static func mergeUnique(existing: [String], incoming: [String], limit: Int) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        // Newer AI-distilled phrases take priority ahead of older ones
        for item in incoming + existing where out.count < limit {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(Completions.key(trimmed)).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    static func mergeNextMap(
        existing: [String: [String]],
        incoming: [String: [String]]
    ) -> [String: [String]] {
        var merged = existing
        for (rawKey, rawValues) in incoming {
            let k = Completions.key(rawKey.trimmingCharacters(in: .whitespacesAndNewlines))
            guard isSafeForAI(rawKey), !k.isEmpty else { continue }
            let cleanVals = rawValues
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { isSafeForAI($0) }
            guard !cleanVals.isEmpty else { continue }
            let combined = mergeUnique(
                existing: merged[k] ?? [],
                incoming: cleanVals,
                limit: maxNextWordsPerKey
            )
            merged[k] = combined
        }
        if merged.count > maxNextWordKeysPerLanguage {
            // Prefer newer incoming keys, then existing insertion order as a stable fallback.
            let incomingKeys = incoming.keys
                .map { Completions.key($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.isEmpty && merged[$0] != nil }
            var keep: [String] = []
            var seen = Set<String>()
            for k in incomingKeys + Array(merged.keys) where keep.count < maxNextWordKeysPerLanguage {
                if seen.insert(k).inserted {
                    keep.append(k)
                }
            }
            merged = merged.filter { keep.contains($0.key) }
        }
        return merged
    }

    // MARK: - Persistence

    private func loadProfile() {
        guard let data = try? Data(contentsOf: profileURL),
              let decoded = try? JSONDecoder().decode(AIUserProfile.self, from: data) else {
            return
        }
        // Re-sanitize on load so older profiles cannot inject into live prompts.
        var cleaned = decoded
        cleaned.styleHintBurmese = Self.sanitizeStyleHint(decoded.styleHintBurmese)
        cleaned.styleHintEnglish = Self.sanitizeStyleHint(decoded.styleHintEnglish)
        cleaned.burmesePhrases = decoded.burmesePhrases.filter(Self.isSafeForAI)
        cleaned.englishPhrases = decoded.englishPhrases.filter(Self.isSafeForAI)
        cleaned.burmeseNextWords = Self.mergeNextMap(existing: [:], incoming: decoded.burmeseNextWords)
        cleaned.englishNextWords = Self.mergeNextMap(existing: [:], incoming: decoded.englishNextWords)
        profile = cleaned
        Self.ensurePrivateFilePermissions(at: profileURL)
    }

    private func saveProfile() {
        guard !suppressDiskWrites else { return }
        let snapshot = profile
        let url = profileURL
        Task.detached(priority: .utility) {
            Self.writePrivateJSON(snapshot, to: url)
        }
    }

    /// Write Codable JSON with mode 0600 (owner read/write only).
    nonisolated static func writePrivateJSON<T: Encodable>(_ value: T, to url: URL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(value) else { return }
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: url.path
            )
        } catch {
            // Best-effort: still try a direct write + chmod if atomic path fails.
            try? data.write(to: url)
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: url.path
            )
        }
    }

    nonisolated static func ensurePrivateFilePermissions(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o600)],
            ofItemAtPath: url.path
        )
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Headless test seams

    /// Swap in-memory profile without touching disk (unit tests).
    func replaceProfileForTesting(_ newProfile: AIUserProfile) {
        suppressDiskWrites = true
        profile = newProfile
    }

    /// Force-enable / disable without relying on prior UserDefaults state (unit tests).
    func setEnabledForTesting(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledPrefKey)
        if !enabled {
            activeTask?.cancel()
            activeTask = nil
            isDistilling = false
        }
    }

    /// Simulate a failed distill for backoff assertions (unit tests).
    func recordDistillFailureForTesting() {
        suppressDiskWrites = true
        recordDistillFailure()
    }

    /// Expose whether auto-distill would fire given current counters (unit tests).
    func wouldAutoDistillNowForTesting() -> Bool {
        guard isEnabled else { return false }
        guard profile.commitsSinceLastDistill >= Self.minCommitsBeforeDistill else { return false }
        if let last = profile.lastDistilledAt,
           Date().timeIntervalSince(last) < Self.minDistillInterval {
            return false
        }
        return true
    }
}
