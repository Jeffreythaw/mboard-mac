import Foundation

/// Headless coverage for U1 Myanmar context learning (no disk side effects on user JSON).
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

        precondition(fails == 0, "\(fails) learning test(s) failed")
        print("All learning tests passed")
    }
}
