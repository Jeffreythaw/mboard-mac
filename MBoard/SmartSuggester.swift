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
    // Session only. Never include these chains in profile uploads or disk snapshots.
    private var chains: [String: [String:Int]] = [:]
    func observeChain(_ first: String?, _ second: String?, _ word: String) {
        guard let first, let second, [first, second, word].allSatisfy({
            !$0.isEmpty && $0.unicodeScalars.count <= 48 &&
            $0.unicodeScalars.allSatisfy { (0x1000...0x103F).contains($0.value) }
        }) else { return }
        let key = Self.trigramKey(first, second)
        if chains.count >= 512, chains[key] == nil { chains.removeAll(keepingCapacity: true) }
        var bucket = chains[key] ?? [:]
        bucket[word, default: 0] += 1
        Self.pruneNextWords(&bucket)
        chains[key] = bucket
    }
    private var bigrams: [String: [String: Int]] = [:]
    private let bigramURL: URL
    private var pendingSaveTask: Task<Void, Never>?
    private var diskWritesSuppressedForTesting = false
    /// Counts schedule attempts while disk writes are suppressed (coalesce / record tests).
    private(set) var coalesceScheduleCountForTesting = 0

    // Built-in natural Burmese next-word / phrase continuations (U4 expanded).
    private static let burmeseNextWords: [String: [String]] = [
        "မင်္ဂလာ": ["ပါ", "နံနက်ခင်းပါ", "ညချမ်းပါ"],
        "မင်္ဂလာပါ": ["ခင်ဗျာ", "ရှင်", "နေကောင်းလား"],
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
        // Upstream offline next-word (0.2.0): whole-greeting continuations.
        "ဟုတ်ကဲ့": ["ကျေးဇူးတင်ပါတယ်"],
        "ခဏ": ["စောင့်ပါ", "လေး"],
        "စား": ["ပြီးပြီလား", "ပြီးပြီ"],
        "သဘော": ["တူပါတယ်", "ပေါက်ပြီ"],
        "ကူညီ": ["ပေးပါ", "ပေးပါဦး"],
        "ဆက်သွယ်": ["ပေးပါ", "မယ်"],
        "ပြန်": ["ပေးပါ", "ပြောမယ်", "ပို့ပေးပါ", "ခေါ်မယ်", "လာပြီ", "တွေ့မယ်"],
        "နောက်မှ": ["ပြောမယ်", "ဆက်ပြောမယ်", "ပြန်ခေါ်မယ်", "ပြန်တွေ့မယ်"],
        "ပြီးရင်": ["ပြောမယ်"],
        "မနက်ဖြန်": ["တွေ့မယ်", "ပြန်တွေ့မယ်"],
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

    // Built-in natural English next-word / phrase continuations (U4-EN / B3 expanded).
    // Keys are Completions.key forms (lowercase, straight apostrophe).
    private static let englishNextWords: [String: [String]] = [
        "thank": ["you", "you very much", "you for"],
        "thanks": ["a lot", "for the update", "for your help", "again", "in advance"],
        "good": ["morning", "afternoon", "evening", "luck", "to know", "job"],
        "best": ["regards", "wishes"],
        "kind": ["regards", "reminder"],
        "warm": ["regards"],
        "please": ["let me know", "find attached", "check", "advise", "confirm", "review", "approve", "proceed"],
        "looking": ["forward to", "forward", "into", "at"],
        "forward": ["to", "to your reply", "to hearing from you"],
        "let": ["me know", "us know", "me check", "me confirm"],
        "as": ["discussed", "per", "requested", "agreed", "mentioned", "soon as possible"],
        "per": ["request", "discussion", "email", "our call", "site instruction"],
        "for": ["your review", "your information", "your reference", "your confirmation", "your approval", "your action"],
        "have": ["a great day", "received", "attached", "a look", "confirmed", "updated"],
        "hope": ["you are well", "this helps", "this finds you well"],
        "see": ["you", "you tomorrow", "you soon", "attached", "below"],
        "happy": ["to help", "to discuss", "to clarify"],
        "no": ["problem", "worries", "issue", "further comments"],
        "sounds": ["good", "great", "fine"],
        "will": ["be", "check", "update", "confirm", "send", "review", "follow up"],
        "i'm": ["good", "on it", "available", "fine", "checking", "following up"],
        "i'll": ["check", "confirm", "update", "send", "follow up", "get back to you"],
        "we'll": ["check", "confirm", "update", "send", "follow up", "get back to you"],
        "feel": ["free to", "free"],
        "talk": ["soon", "to you soon", "later", "to"],
        "catch": ["you later", "up soon"],
        "nice": ["to meet you", "day", "work"],
        "much": ["appreciated", "obliged"],
        "greatly": ["appreciated"],
        "kindly": ["advise", "confirm", "review", "approve", "proceed", "note"],
        "attached": ["for your review", "file", "drawing", "quotation", "is the"],
        "find": ["attached", "enclosed", "below"],
        "regarding": ["the", "your", "our", "the quotation", "the submission", "the site"],
        "concerning": ["the", "your request"],
        "with": ["regards", "reference to", "thanks", "pleasure"],
        "in": ["progress", "advance", "order", "addition", "line with", "hand"],
        "on": ["site", "track", "hold", "schedule", "Monday", "Tuesday"],
        "at": ["site", "your earliest convenience", "the moment"],
        "by": ["tomorrow", "Friday", "end of day", "next week", "close of business"],
        "before": ["tomorrow", "Friday", "the meeting", "handover"],
        "after": ["the meeting", "review", "approval", "site walk"],
        "once": ["confirmed", "approved", "received", "ready"],
        "upon": ["receipt", "confirmation", "approval"],
        "awaiting": ["your reply", "your confirmation", "your approval", "feedback"],
        "pending": ["approval", "confirmation", "review", "your reply"],
        "under": ["review", "discussion", "construction"],
        "need": ["your confirmation", "your approval", "more details", "clarification"],
        "needs": ["your confirmation", "your approval", "review"],
        "require": ["your confirmation", "your approval", "clarification"],
        "required": ["by", "for", "urgently"],
        "could": ["you please", "you confirm", "you advise", "you check", "we proceed"],
        "can": ["you please", "you confirm", "you advise", "you check", "we proceed"],
        "would": ["you please", "appreciate", "be grateful", "like to"],
        "should": ["be", "be fine", "work", "arrive"],
        "may": ["I clarify", "I confirm", "we proceed"],
        "just": ["checking", "following up", "a reminder", "to confirm"],
        "quick": ["update", "question", "reminder", "check"],
        "gentle": ["reminder"],
        "friendly": ["reminder"],
        "following": ["up", "up on", "the discussion"],
        "follow": ["up", "up soon", "the drawing"],
        "got": ["it", "your email", "your message"],
        "noted": ["with thanks", "thanks", "and will update"],
        "received": ["with thanks", "your email", "the files", "the quotation"],
        "confirmed": ["received", "for", "as discussed"],
        "approved": ["as requested", "for construction", "please proceed"],
        "revised": ["drawing", "quotation", "schedule", "submission"],
        "updated": ["drawing", "schedule", "status", "quotation"],
        "submit": ["for approval", "by", "the documents"],
        "submitted": ["for approval", "already", "yesterday"],
        "submission": ["for approval", "package", "deadline"],
        "quotation": ["attached", "for your review", "revised", "as discussed"],
        "invoice": ["attached", "for payment", "number"],
        "drawing": ["attached", "revised", "for approval", "issue"],
        "drawings": ["attached", "for review", "revised"],
        "site": ["walk", "visit", "instruction", "progress", "meeting"],
        "project": ["update", "status", "meeting", "schedule", "manager"],
        "meeting": ["tomorrow", "today", "notes", "invite", "confirmed"],
        "inspection": ["tomorrow", "completed", "pending", "report"],
        "commissioning": ["schedule", "checklist", "completed", "in progress"],
        "handover": ["checklist", "package", "date", "meeting"],
        "rectification": ["works", "completed", "pending"],
        "variation": ["order", "request", "as discussed"],
        "rfi": ["response", "attached", "clarification"],
        "send": ["over", "the file", "the drawing", "an update", "confirmation"],
        "sent": ["already", "yesterday", "the file", "for your review"],
        "check": ["and confirm", "the drawing", "on site", "tomorrow"],
        "review": ["and advise", "and confirm", "the submission", "attached"],
        "advise": ["accordingly", "if any issue", "on the status"],
        "confirm": ["receipt", "availability", "the schedule", "if okay"],
        "clarify": ["the requirement", "the scope", "please"],
        "coordinate": ["with", "on site", "the inspection"],
        "proceed": ["as discussed", "with the works", "accordingly"],
        "complete": ["by", "the works", "the checklist"],
        "completed": ["as requested", "on site", "yesterday"],
        "works": ["for me", "in progress", "completed", "pending", "on hold"],
        "status": ["update", "is", "pending"],
        "any": ["update", "comments", "issues", "questions"],
        "further": ["update", "comments", "action", "clarification"],
        "more": ["details", "information", "time", "clarification"],
        "your": ["review", "confirmation", "approval", "reply", "feedback", "earliest convenience"],
        "our": ["discussion", "meeting", "quotation", "submission", "understanding"],
        "the": ["quotation", "drawing", "submission", "site", "meeting", "inspection"],
        "this": ["week", "morning", "afternoon", "helps", "is confirmed"],
        "next": ["week", "Monday", "steps", "update"],
        "tomorrow": ["morning", "afternoon", "works", "meeting"],
        "today": ["morning", "afternoon", "if possible"],
        "singapore": ["time", "office", "site"],
        "myanmar": ["time", "office", "site"],
        "speak": ["soon", "later"],
        "hear": ["from you", "from you soon"],
        "back": ["to you", "to you shortly", "on site"],
        "get": ["back to you", "back", "it sorted", "confirmation"],
        "keep": ["you posted", "me posted", "in touch"],
        "stay": ["in touch", "safe"],
        "take": ["care", "a look", "note"],
        "make": ["sense", "sure"],
        "fine": ["with me", "thanks"],
        "okay": ["thanks", "with me", "to proceed"],
        "ok": ["thanks", "with me", "to proceed"],
        "all": ["good", "set", "noted", "clear"],
        "well": ["noted", "received", "done"],
        "done": ["thanks"],
        "copied": ["thanks", "for your information"],
        "cc": ["the team", "for information"],
        "fyi": ["as discussed", "please see below"],
        "re": ["the quotation", "the submission", "your email"],
        "dear": ["team", "all", "sir", "madam"],
        "hi": ["team", "all", "there"],
        "hello": ["team", "all", "there"],
        "cheers": ["thanks"],
    ]

    /// High-traffic EN chains: after committing B following A, offer C
    /// (e.g. looking → forward → to). Key = `Completions.key(A)|Completions.key(B)`.
    private static let englishTrigrams: [String: [String]] = [
        "looking|forward": ["to", "to your reply", "to hearing from you"],
        "thank|you": ["very much", "for", "for your help", "for the update"],
        "thanks|for": ["the update", "your help", "your confirmation", "your review"],
        "let|me": ["know", "check", "confirm", "know if okay"],
        "let|us": ["know", "know if okay", "confirm"],
        "please|let": ["me know", "us know"],
        "please|find": ["attached", "enclosed", "below"],
        "find|attached": ["the file", "the drawing", "the quotation", "for your review"],
        "as|per": ["request", "discussion", "email", "our call", "site instruction"],
        "as|discussed": ["please proceed", "on site", "yesterday"],
        "for|your": ["review", "information", "reference", "confirmation", "approval", "action"],
        "have|a": ["great day", "look", "nice day"],
        "have|received": ["with thanks", "your email", "the files"],
        "hope|you": ["are well", "had a good weekend"],
        "hope|this": ["helps", "finds you well"],
        "feel|free": ["to", "to call", "to clarify"],
        "talk|to": ["you soon", "you later"],
        "get|back": ["to you", "to you shortly"],
        "keep|you": ["posted", "updated"],
        "will|be": ["there", "ready", "available", "in touch", "on site"],
        "i'll|get": ["back to you", "it sorted"],
        "we'll|get": ["back to you", "it sorted"],
        "just|checking": ["in", "on the status", "if okay"],
        "just|following": ["up", "up on"],
        "following|up": ["on", "on the quotation", "on the submission"],
        "looking|into": ["this", "the issue", "it"],
        "awaiting|your": ["reply", "confirmation", "approval", "feedback"],
        "pending|your": ["reply", "confirmation", "approval"],
        "need|your": ["confirmation", "approval", "clarification"],
        "kindly|advise": ["accordingly", "if any issue", "on the status"],
        "kindly|confirm": ["receipt", "availability", "if okay"],
        "could|you": ["please", "confirm", "advise", "check"],
        "can|you": ["please", "confirm", "advise", "check"],
        "would|you": ["please", "mind", "confirm"],
        "see|you": ["tomorrow", "soon", "later", "on site"],
        "on|site": ["tomorrow", "today", "walk", "inspection"],
        "site|walk": ["tomorrow", "today", "completed"],
        "for|approval": ["please", "as discussed"],
        "under|review": ["internally", "will update"],
        "in|progress": ["on site", "will update"],
        "no|further": ["comments", "action", "issues"],
        "sounds|good": ["to me", "thanks"],
        "all|good": ["thanks", "on my side"],
        "well|noted": ["thanks", "with thanks"],
        "got|it": ["thanks", "will update"],
        "best|regards": ["thanks"],
        "kind|regards": ["thanks"],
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

    /// macOS spelling dictionary's autocorrection for a finished word, or nil when the word
    /// is spelled correctly (or the dictionary has no confident guess).
    func englishAutocorrectGuess(for word: String) -> String? {
        let ns = word as NSString
        let miss = spellChecker.checkSpelling(
            of: word, startingAt: 0, language: "en", wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil
        )
        guard miss.location != NSNotFound else { return nil }
        return spellChecker.correction(
            forWordRange: NSRange(location: 0, length: ns.length),
            in: word, language: "en", inSpellDocumentWithTag: 0
        )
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

    func currentBigramsSnapshot() -> [String: [String: Int]] {
        bigrams
    }

    func clearBigrams() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        chains.removeAll()
        bigrams = [:]
        try? FileManager.default.removeItem(at: bigramURL)
    }

    /// Whether to open the EN next-word panel immediately after accepting a completion.
    /// Always `false`: English needs a Space delimiter first. Mid-word/prefix accepts
    /// (e.g. `look` → `looking`) leave the caret glued to the word; presenting next-word
    /// then lets a pick concatenate (`lookingforward`). Next-word is shown from Space via
    /// `scheduleEnglishNextWordCandidates` instead. (MM stays unspaced and can offer immediately.)
    static func shouldOfferEnglishNextWordAfterCompletionAccept(typedBeforeAccept: String) -> Bool {
        _ = typedBeforeAccept
        return false
    }

    /// Next-word / phrase continuations after a committed word.
    /// Blend (U4 MM / U4-EN): learned bigrams → language trigrams → builtin next-word map.
    /// - Parameters:
    ///   - previousWord: the word just committed
    ///   - beforePrevious: optional word before that (enables trigram chains for MM and EN)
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

        if language == .burmese, let first = beforePrevious,
           let bucket = chains[Self.trigramKey(first, key)] {
            for (word, count) in bucket.sorted(by: { $0.value > $1.value })
                where count >= 2 && out.count < limit && seen.insert(Completions.key(word)).inserted {
                out.append(Completion(title: word, suffix: word, learned: true))
            }
        }
        if let learnedMap = bigrams[Completions.key(key)] {
            let sorted = learnedMap.sorted { $0.value > $1.value }.map(\.key)
            for w in sorted where out.count < limit && seen.insert(Completions.key(w)).inserted {
                out.append(Completion(title: w, suffix: w, learned: true))
            }
        }

        // Offline AI-distilled personal next-word continuations (0ms)
        if AIUserLearner.shared.hasProfileData {
            for item in AIUserLearner.shared.nextWordMatches(after: key, language: language, limit: limit)
                where out.count < limit && seen.insert(Completions.key(item.title)).inserted {
                out.append(item)
            }
        }

        switch language {
        case .burmese:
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
        case .english:
            if let ante = beforePrevious?.trimmingCharacters(in: .whitespacesAndNewlines),
               !ante.isEmpty,
               let trigram = Self.englishTrigrams[Self.trigramKey(ante, key)] {
                for w in trigram where out.count < limit && seen.insert(Completions.key(w)).inserted {
                    out.append(Completion(title: w, suffix: w))
                }
            }
            if let builtin = Self.englishNextWords[Completions.key(key)] {
                for w in builtin where out.count < limit && seen.insert(Completions.key(w)).inserted {
                    out.append(Completion(title: w, suffix: w))
                }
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

        // 2b. Offline AI-distilled personal Burmese phrases (0ms).
        if AIUserLearner.shared.hasProfileData {
            for item in AIUserLearner.shared.prefixMatches(for: before, language: .burmese, limit: 2)
                where results.count < limit && seen.insert(item.title).inserted {
                results.append(item)
            }
        }

        if before.unicodeScalars.count >= 2 {
            for word in TypingOptions.conversational where results.count < limit &&
                word != before && word.unicodeScalars.starts(with: before.unicodeScalars) && seen.insert(word).inserted {
                results.append(Completion(title: word, suffix: String(word.unicodeScalars.dropFirst(before.unicodeScalars.count))))
            }
        }
        // 3–4. Conversational allowlist, then frequency-scored dictionary (no learned re-pass).
        let core = Completions.matches(before: before, language: .burmese, learned: [], limit: limit)
        for item in core where results.count < limit && seen.insert(item.title).inserted {
            results.append(item)
        }
        return results
    }

    /// English suggestion blend (U7 learning + B2 work-vocab / typo quality):
    /// 1. Learned words already sorted by `LearnedWords.ranking` —
    ///    predecessor context first, then decayed weight (picks > typed).
    /// 2. Personal bigram prefix hits for `previousWord` (count order; capped/decayed).
    /// 3. Completions.englishSuggestions: typos, contractions, joined phrases
    ///    (learned list still passed for known-word / personalCase gating).
    /// 4. Ranked work/engineering vocab (`Completions.rankedWorkEnglish`), then
    ///    NSSpellChecker remainder.
    /// Callers should pass `learned` from `LearnedWordStore.ranking(for:previous:)`.
    /// Learned always outranks bigrams / typos / work vocab for the same prefix.
    /// Typos & contractions outrank work vocab; work vocab outranks raw spellcheck.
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

        // B2: ranked work/engineering vocabulary ahead of generic spellcheck completions.
        let lower = wordPrefix.lowercased()
        let workMatches = Completions.rankedWorkEnglish(prefix: wordPrefix, limit: max(limit * 2, 8))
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

        // 2b. Offline AI-distilled personal English phrases (0ms).
        if AIUserLearner.shared.hasProfileData {
            for item in AIUserLearner.shared.prefixMatches(for: wordPrefix, language: .english, limit: 2)
                where results.count < limit && seen.insert(item.title.lowercased()).inserted {
                results.append(item)
            }
        }

        // 3. Typos / contractions / joined phrases / keep (learned passed for known gating).
        //    A misspelled word puts its fixes first, with the typed spelling as a "keep" row.
        let coreChoices = Completions.englishSuggestions(
            token,
            apple: combinedApple,
            guesses: guesses,
            learned: learned,
            allCaps: wordPrefix.count > 1 && wordPrefix == wordPrefix.uppercased(),
            personalCase: personalCase
        )
        // Still a prefix of a real word ("recie" → receive)? Then it is not a typo yet: keep
        // completions first so Tab does not jump to a guess like "recipe".
        let extendsToWord = (combinedApple + learned).contains {
            let c = $0.lowercased()
            return c.count > lower.count && c.hasPrefix(lower)
        }
        let wordIsMisspelled = misspelled.location != NSNotFound
            && !extendsToWord
            && !learned.contains { $0.lowercased() == lower }
        results = Completions.orderEnglishPopup(
            prefixMatches: results,
            core: coreChoices,
            misspelled: wordIsMisspelled,
            canReplace: canReplace,
            limit: limit
        )
        seen = Set([lower] + results.map { $0.title.lowercased() })

        // 4. Fill up to `limit` from ranked work vocab, then NSSpellChecker.
        for comp in combinedApple where results.count < limit {
            let cl = comp.lowercased()
            guard cl.hasPrefix(lower), seen.insert(cl).inserted else { continue }
            let cased = Self.applyCase(of: wordPrefix, to: comp)
            let suffix = String(cased.dropFirst(wordPrefix.count))
            results.append(Completion(title: cased, suffix: suffix))
        }

        if canReplace {
            let shortcuts = TypingOptions.lookup(wordPrefix, entries: TypingOptions.shortcuts, exact: true)
            let excel = TypingOptions.enabled("appStyles") && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.microsoft.Excel"
            let terms = TypingOptions.lookup(wordPrefix, entries: excel ? TypingOptions.entries(TypingOptions.text("myDictionary", default: TypingOptions.engineering)) : TypingOptions.glossary, exact: false)
            // Exact shortcuts lead; the user's learned words keep priority over glossary
            // terms; a glossary term that only re-cases a word already offered is skipped.
            let offered = Set(results.map { $0.title.lowercased() })
            var used = Set<String>()
            var lead = [Completion](), glossary = [Completion]()
            for value in shortcuts where used.insert(value.lowercased()).inserted {
                lead.append(Completion(title: value, suffix: "", isShortcut: true))
            }
            for value in terms where !offered.contains(value.lowercased()) && used.insert(value.lowercased()).inserted {
                glossary.append(Completion(title: value, suffix: ""))
            }
            let rest = results.filter { !used.contains($0.title.lowercased()) }
            let learnedSet = Set(learned.map { $0.lowercased() })
            let learnedLead = rest.prefix { learnedSet.contains($0.title.lowercased()) }
            results = Array((lead + learnedLead + glossary + rest.dropFirst(learnedLead.count)).prefix(limit))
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
