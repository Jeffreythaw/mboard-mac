import Foundation

/// Headless coverage for U1 Myanmar + U7 English context learning (no disk side effects on user JSON).
@main struct LearningTests {
    @MainActor static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }

        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // --- Threshold gate (MM typed needs 2; EN non-everyday needs 3) ---
        do {
            var store = LearnedWords()
            store.record("ဇေယျာ", language: .burmese, typed: true, at: now)
            check("mm typed×1 hidden", store.ranking(for: .burmese, at: now).words.isEmpty,
                  "\(store.ranking(for: .burmese, at: now).words)")
            store.record("ဇေယျာ", language: .burmese, typed: true, at: now.addingTimeInterval(1))
            check("mm typed×2 visible",
                  store.ranking(for: .burmese, at: now.addingTimeInterval(1)).words.contains("ဇေယျာ"))

            var en = LearnedWords()
            en.record("ductwork", language: .english, typed: true, at: now)
            en.record("ductwork", language: .english, typed: true, at: now.addingTimeInterval(1))
            check("en typed×2 still hidden for non-everyday",
                  en.ranking(for: .english, at: now.addingTimeInterval(1)).words.isEmpty)
            en.record("ductwork", language: .english, typed: true, at: now.addingTimeInterval(2))
            check("en typed×3 visible",
                  en.ranking(for: .english, at: now.addingTimeInterval(2)).words.contains("ductwork"))

            var picked = LearnedWords()
            picked.record("ဇေယျာ", language: .burmese, typed: false, at: now)
            check("mm pick visible immediately",
                  picked.ranking(for: .burmese, at: now).words.contains("ဇေယျာ"))
        }

        // --- record → rank with / without previous (MM predecessors) ---
        do {
            var store = LearnedWords()
            store.record("တင်ပါတယ်", language: .burmese, previous: "ကျေးဇူး", at: now)
            store.record("ပါပဲ", language: .burmese, previous: "မင်္ဂလာပါ", at: now.addingTimeInterval(1))

            let plain = store.ranking(for: .burmese, at: now.addingTimeInterval(2)).words
            check("mm without previous still lists both",
                  plain.contains("တင်ပါတယ်") && plain.contains("ပါပဲ"), "\(plain)")

            let contextual = store.ranking(for: .burmese, previous: "ကျေးဇူး", at: now.addingTimeInterval(2)).words
            check("mm with previous prefers associated next",
                  contextual.first == "တင်ပါတယ်", "\(contextual)")

            var en = LearnedWords()
            en.record("regards", language: .english, previous: "best", at: now)
            en.record("morning", language: .english, previous: "good", at: now.addingTimeInterval(1))
            let enCtx = en.ranking(for: .english, previous: "best", at: now.addingTimeInterval(2)).words
            check("en with previous prefers associated next", enCtx.first == "regards", "\(enCtx)")

            // Codex P2 regression: after sentence boundary, ranking must not keep the
            // prior-word context bias (controller refreshes EN cache with previous: nil).
            let enCleared = en.ranking(for: .english, previous: nil, at: now.addingTimeInterval(2)).words
            check("en without previous drops context bias (recency wins)",
                  enCleared.first == "morning", "\(enCleared)")
        }

        // --- Suggestion blend: learned ahead of conversational/dict ---
        do {
            let s = SmartSuggester.shared
            let learned = ["ဇေယျာမောင်", "ဇေယျာ"]
            let titles = s.burmeseSuggestions(before: "ဇေ", previousWord: nil, learned: learned, limit: 5).map(\.title)
            check("learned prefix leads blend", titles.first == "ဇေယျာမောင်", "\(titles)")
            check("second learned stays second when both match",
                  titles.count >= 2 && titles[1] == "ဇေယျာ", "\(titles)")
        }

        // --- Bigram boost after learned, before bare conversational ---
        do {
            let s = SmartSuggester.shared
            let prev = "ကျေးဇူး"
            let bigramOnly = "ကြီးတင်"
            s.withBigramsForTesting([Completions.key(prev): [bigramOnly: 9]]) {
                let fromBigram = s.burmeseSuggestions(before: "ကြီး", previousWord: prev, learned: [], limit: 5).map(\.title)
                check("bigram prefix surfaces when learned empty",
                      fromBigram.first == bigramOnly || fromBigram.contains(bigramOnly), "\(fromBigram)")

                let learnedWin = "ကြီးစား"
                let blended = s.burmeseSuggestions(
                    before: "ကြီး",
                    previousWord: prev,
                    learned: [learnedWin],
                    limit: 5
                ).map(\.title)
                check("learned outranks bigram for same prefix",
                      blended.first == learnedWin, "\(blended)")
                if let li = blended.firstIndex(of: learnedWin), let bi = blended.firstIndex(of: bigramOnly) {
                    check("learned index before bigram", li < bi)
                } else {
                    check("bigram still present after learned", blended.contains(bigramOnly), "\(blended)")
                }
            }
        }

        check("mm required uses == 2", LearnedWords.requiredTypedUses(for: "ဇေယျာ", language: .burmese) == 2)
        check("en everyday required uses == 2", LearnedWords.requiredTypedUses(for: "please", language: .english) == 2)
        check("en other required uses == 3", LearnedWords.requiredTypedUses(for: "ductwork", language: .english) == 3)

        // --- U4: bigram cap / soft-decay / coalesce schedule (no disk) ---
        do {
            let s = SmartSuggester.shared
            s.withBigramsForTesting([:]) {
                for i in 0..<(SmartSuggester.maxNextWordsPerPrevious + 8) {
                    s.recordBigram(previous: "ကျေးဇူး", current: "နောက်\(i)")
                }
                let bucket = s.bigramMapForTesting()[Completions.key("ကျေးဇူး")] ?? [:]
                check("bigram next-per-prev capped",
                      bucket.count <= SmartSuggester.maxNextWordsPerPrevious,
                      "count=\(bucket.count)")
                check("recordBigram schedules coalesced save (suppressed)",
                      s.coalesceScheduleCountForTesting == SmartSuggester.maxNextWordsPerPrevious + 8,
                      "\(s.coalesceScheduleCountForTesting)")
            }

            s.withBigramsForTesting([:]) {
                for _ in 0..<(SmartSuggester.maxCountPerPair + 10) {
                    s.recordBigram(previous: "အဆင်", current: "ပြေ")
                }
                let count = s.bigramMapForTesting()[Completions.key("အဆင်")]?["ပြေ"] ?? -1
                check("bigram pair count capped",
                      count <= SmartSuggester.maxCountPerPair, "count=\(count)")
            }

            // Soft-decay halves when total reaches trigger (without needing live record).
            let heavy = ["က": 40, "ခ": 30]  // total 70 >= decayTriggerTotal 64
            let decayed = SmartSuggester.softDecayBucketForTesting(heavy)
            check("soft-decay halves heavy bucket",
                  (decayed["က"] ?? 0) == 20 && (decayed["ခ"] ?? 0) == 15, "\(decayed)")
            let light = ["က": 10, "ခ": 5]
            let untouched = SmartSuggester.softDecayBucketForTesting(light)
            check("soft-decay skips light bucket",
                  untouched["က"] == 10 && untouched["ခ"] == 5, "\(untouched)")

            // Learned bigrams still outrank builtin trigram/phrase for next-word.
            s.withBigramsForTesting([Completions.key("ပြေ"): ["ကိုယ်ပိုင်": 5]]) {
                let titles = s.nextWordSuggestions(
                    after: "ပြေ",
                    beforePrevious: "အဆင်",
                    language: .burmese,
                    limit: 5
                ).map(\.title)
                check("learned next-word ahead of trigram/builtin",
                      titles.first == "ကိုယ်ပိုင်", "\(titles)")
                check("trigram still fills after learned",
                      titles.contains("ပါတယ်"), "\(titles)")
            }

            // B3 / U4-EN: learned EN bigrams outrank builtin trigram/phrase.
            s.withBigramsForTesting([Completions.key("forward"): ["customnext": 5]]) {
                let titles = s.nextWordSuggestions(
                    after: "forward",
                    beforePrevious: "looking",
                    language: .english,
                    limit: 5
                ).map(\.title)
                check("en learned next-word ahead of trigram/builtin",
                      titles.first == "customnext", "\(titles)")
                check("en trigram still fills after learned",
                      titles.contains("to") || titles.contains("to your reply"), "\(titles)")
            }
        }

        // --- U7: English blend — learned → bigram → work vocab ---
        do {
            let s = SmartSuggester.shared
            let learnedWin = "ductworkxyz"
            let titles = s.englishSuggestions(
                wordPrefix: "duct",
                previousWord: nil,
                learned: [learnedWin],
                limit: 5
            ).map(\.title)
            check("en learned prefix leads blend",
                  titles.first?.lowercased() == learnedWin, "\(titles)")

            s.withBigramsForTesting([Completions.key("please"): ["ductworkxyz": 9, "ductile": 3]]) {
                let fromBigram = s.englishSuggestions(
                    wordPrefix: "duc",
                    previousWord: "please",
                    learned: [],
                    limit: 5
                ).map { $0.title.lowercased() }
                check("en bigram prefix surfaces when learned empty",
                      fromBigram.first == "ductworkxyz" || fromBigram.contains("ductworkxyz"),
                      "\(fromBigram)")

                let personal = "ductpersonal"
                let blended = s.englishSuggestions(
                    wordPrefix: "duc",
                    previousWord: "please",
                    learned: [personal],
                    limit: 5
                ).map { $0.title.lowercased() }
                check("en learned outranks bigram for same prefix",
                      blended.first == personal, "\(blended)")
                if let li = blended.firstIndex(of: personal),
                   let bi = blended.firstIndex(of: "ductworkxyz") {
                    check("en learned index before bigram", li < bi)
                } else {
                    check("en bigram still present after learned",
                          blended.contains("ductworkxyz"), "\(blended)")
                }
            }

            // Context-ranked learned list: first entry (associated) wins over later.
            let ranked = ["regards", "registration"]
            let ctx = s.englishSuggestions(
                wordPrefix: "reg",
                previousWord: "best",
                learned: ranked,
                limit: 5
            ).map { $0.title.lowercased() }
            check("en context-ordered learned list preserved",
                  ctx.first == "regards", "\(ctx)")
            check("en second learned still present",
                  ctx.contains("registration"), "\(ctx)")

            // personalCase: preferred spelling applied to learned prefix hit.
            let cased = s.englishSuggestions(
                wordPrefix: "iph",
                previousWord: nil,
                learned: ["iphone"],
                personalCase: ["iphone": "iPhone"],
                limit: 5
            ).map(\.title)
            check("en personalCase applied to learned prefix",
                  cased.contains("iPhone"), "\(cased)")

            // Codex P2: Escape / suggestions-off must invalidate pending EN paint.
            check("en ranking valid when unchanged",
                  SmartSuggester.englishRankingStillValid(
                    currentGeneration: 3,
                    scheduledGeneration: 3,
                    suggestionsEnabled: true,
                    activeIsEnglish: true,
                    currentWord: "quo",
                    scheduledWord: "quo"
                  ))
            check("en ranking invalid after Escape bump",
                  !SmartSuggester.englishRankingStillValid(
                    currentGeneration: 4,
                    scheduledGeneration: 3,
                    suggestionsEnabled: true,
                    activeIsEnglish: true,
                    currentWord: "quo",
                    scheduledWord: "quo"
                  ))
            check("en ranking invalid when suggestions disabled",
                  !SmartSuggester.englishRankingStillValid(
                    currentGeneration: 3,
                    scheduledGeneration: 3,
                    suggestionsEnabled: false,
                    activeIsEnglish: true,
                    currentWord: "quo",
                    scheduledWord: "quo"
                  ))
        }

        // --- B2: work-vocab / typo quality under U7 blend (no learning rewrite) ---
        do {
            let s = SmartSuggester.shared
            // Typo correction still appears ahead of work-vocab prefix fill.
            let titles = s.englishSuggestions(
                wordPrefix: "recieve",
                previousWord: nil,
                learned: [],
                limit: 5
            ).map(\.title)
            check("b2 recieve → receive", titles.contains("receive"), "\(titles)")

            // Ranked work vocab surfaces engineering terms for short prefixes.
            let eng = s.englishSuggestions(
                wordPrefix: "engin",
                previousWord: nil,
                learned: [],
                limit: 5
            ).map { $0.title.lowercased() }
            check("b2 engin → engineering", eng.contains("engineering"), "\(eng)")

            // Context-ranked learned still wins over work vocab for same prefix.
            let personal = "engineeringxyz"
            let blended = s.englishSuggestions(
                wordPrefix: "engin",
                previousWord: "please",
                learned: [personal],
                limit: 5
            ).map { $0.title.lowercased() }
            check("b2 learned outranks engineering work vocab",
                  blended.first == personal, "\(blended)")
            check("b2 engineering still fills after learned",
                  blended.contains("engineering"), "\(blended)")

            // Friendlier typed threshold for curated work words.
            var store = LearnedWords()
            let now = Date()
            store.record("ductwork", language: .english, typed: true, at: now)
            store.record("ductwork", language: .english, typed: true, at: now)
            let promoted = store.ranked(for: .english, at: now)
            check("b2 ductwork promotes after 2 typed uses",
                  promoted.contains("ductwork"), "\(promoted)")

            var rare = LearnedWords()
            rare.record("xyzzyplugh", language: .english, typed: true, at: now)
            rare.record("xyzzyplugh", language: .english, typed: true, at: now)
            check("b2 rare word still gated at 2 typed uses",
                  !rare.ranked(for: .english, at: now).contains("xyzzyplugh"), "")
            rare.record("xyzzyplugh", language: .english, typed: true, at: now)
            check("b2 rare word promotes after 3 typed uses",
                  rare.ranked(for: .english, at: now).contains("xyzzyplugh"), "")
        }

        precondition(fails == 0, "\(fails) learning test(s) failed")
        print("All learning tests passed")
    }
}
