import Foundation

struct LearnedWords: Codable {
    private struct Choice: Codable {
        let word: String
        let language: String
        let weight: Double
        let lastPicked: Date

        // Optional fields keep existing selection-only history readable.
        var typedCount: Int?
        var picked: Bool?
        var personalCase: String?
        var predecessors: [String: Double]?

        func score(at time: Date) -> Double {
            let days = max(0, time.timeIntervalSince(lastPicked)) / 86_400
            return weight * pow(0.5, days / 30)
        }
    }

    private var choices = [Choice]()

    struct Ranking {
        var words = [String]()
        var personalCase = [String: String]()
    }

    /// Typed-only words must reach this many uses before they appear as suggestions.
    /// Myanmar uses 2 (unspaced personal phrases appear quickly); English keeps 2 for
    /// everyday + curated work/engineering allowlist words (B2) and 3 otherwise.
    static func requiredTypedUses(for word: String, language: Language) -> Int {
        switch language {
        case .burmese:
            return 2
        case .english:
            return Completions.isPreferredEnglish(word) ? 2 : 3
        }
    }

    func ranking(for language: Language, previous: String? = nil, at time: Date = Date()) -> Ranking {
        let context = previous.map(Completions.key)
        var scored = [(choice: Choice, contextScore: Double, score: Double)]()
        for choice in choices where choice.language == language.rawValue {
            let weight = choice.score(at: time)
            guard weight >= 0.25 else { continue }
            let requiredUses = Self.requiredTypedUses(for: choice.word, language: language)
            guard choice.picked != false || (choice.typedCount ?? 0) >= requiredUses else { continue }
            let association = context.flatMap { choice.predecessors?[$0] } ?? 0
            let local = association * weight / choice.weight
            scored.append((choice, local >= 0.45 ? local : 0, weight))
        }
        // Context association first, then decayed weight (picks accumulate faster than typed).
        scored.sort {
            ($0.contextScore, $0.score, $0.choice.lastPicked) > ($1.contextScore, $1.score, $1.choice.lastPicked)
        }
        var result = Ranking()
        for (choice, _, _) in scored {
            result.words.append(choice.word)
            if let spelling = choice.personalCase { result.personalCase[Completions.key(choice.word)] = spelling }
        }
        return result
    }

    func ranked(for language: Language, at time: Date = Date()) -> [String] {
        ranking(for: language, at: time).words
    }

    mutating func record(_ word: String, language: Language, previous: String? = nil,
                         typed: Bool = false, intentionalCase: Bool = false, at time: Date = Date()) {
        let key = Completions.key(word)
        // Repeated slips shouldn't train away their correction. An explicitly
        // capitalized name (such as Teh) or a suggestion tap can still qualify.
        if typed, language == .english, Completions.isCommonEnglishTypo(word),
           !(intentionalCase && word != word.lowercased()) { return }
        let index = choices.firstIndex { $0.language == language.rawValue && Completions.key($0.word) == key }
        let old = index.map { choices.remove(at: $0) }
        let priorScore = old?.score(at: time) ?? 0
        let increment = typed ? 0.3 : 1.0
        var contexts = old?.predecessors?.mapValues { $0 * priorScore / (old?.weight ?? 1) } ?? [:]
        // Predecessor associations apply to both English and Burmese so next-word
        // context can boost Myanmar suggestions the same way as English.
        if let previous {
            let predecessor = Completions.key(previous)
            contexts[predecessor, default: 0] += increment
            if contexts.count > 6, let weakest = contexts.min(by: { $0.value < $1.value }) {
                contexts.removeValue(forKey: weakest.key)
            }
        }
        if choices.count >= 256,
           let weakest = choices.indices.min(by: { choices[$0].score(at: time) < choices[$1].score(at: time) }) {
            choices.remove(at: weakest)
        }
        let hasPick = !typed || (old.map { $0.picked ?? true } ?? false)
        choices.append(Choice(word: word, language: language.rawValue, weight: priorScore + increment, lastPicked: time,
                              typedCount: min(255, (old?.typedCount ?? 0) + (typed ? 1 : 0)), picked: hasPick,
                              personalCase: intentionalCase ? word : old?.personalCase,
                              predecessors: contexts.isEmpty ? nil : contexts))
    }

    mutating func forget(_ word: String, language: Language) {
        let key = Completions.key(word)
        choices.removeAll { $0.language == language.rawValue && Completions.key($0.word) == key }
        for index in choices.indices where choices[index].language == language.rawValue {
            choices[index].predecessors?.removeValue(forKey: key)
        }
    }
}

// Submitting mutations synchronously orders a tap, a later forget/clear, and
// the next lookup. Persistence and ranking stay off the input thread.
final class LearnedWordStore: @unchecked Sendable {
    static let shared = LearnedWordStore()
    private static let queue = DispatchQueue(label: "com.jeffreythaw.mboard.learned-words")
    private let defaults: UserDefaults
    private let file: URL
    private let legacyKey = "learnedCompletions.v1"

    init(defaults: UserDefaults = .standard, file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MBoard", isDirectory: true).appendingPathComponent("learned-words.json")) {
        self.defaults = defaults
        self.file = file
    }

    // All extension instances use the same transaction boundary, including clear and forget.
    // Read the current file inside the coordinated operation before applying a mutation.
    private func withStorage<T>(fallback: T, _ operation: (URL) throws -> T) -> T {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch { return fallback }
        var result = fallback
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &error) { url in
            do { result = try operation(url) } catch { return }
        }
        return result
    }

    private func load(from url: URL) throws -> LearnedWords {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            guard let legacy = defaults.data(forKey: legacyKey),
                  let history = try? JSONDecoder().decode(LearnedWords.self, from: legacy)
            else { return LearnedWords() }
            return history
        }
        return try JSONDecoder().decode(LearnedWords.self, from: data)
    }

    private func save(_ words: LearnedWords, to url: URL) throws {
        try JSONEncoder().encode(words).write(to: url, options: .atomic)
        defaults.removeObject(forKey: legacyKey)
    }

    func ranked(for language: Language) async -> [String] {
        await ranking(for: language).words
    }

    func ranking(for language: Language, previous: String? = nil) async -> LearnedWords.Ranking {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let result = self.withStorage(fallback: LearnedWords.Ranking()) {
                    try self.load(from: $0).ranking(for: language, previous: previous)
                }
                continuation.resume(returning: result)
            }
        }
    }

    func record(_ word: String, language: Language, previous: String? = nil,
                typed: Bool = false, intentionalCase: Bool = false) {
        update { $0.record(word, language: language, previous: previous, typed: typed, intentionalCase: intentionalCase) }
    }

    func forget(_ word: String, language: Language) {
        update { $0.forget(word, language: language) }
    }

    private func update(_ change: @escaping @Sendable (inout LearnedWords) -> Void) {
        Self.queue.async {
            self.withStorage(fallback: ()) { url in
                var words = try self.load(from: url)
                change(&words)
                try self.save(words, to: url)
            }
        }
    }

    func clear() {
        Self.queue.async {
            self.withStorage(fallback: ()) { url in try self.save(LearnedWords(), to: url) }
        }
    }
}
