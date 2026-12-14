import Foundation

@main struct SuggestionTests {
    @MainActor static func main() {
        let s = SmartSuggester.shared
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            print(ok ? "PASS" : "FAIL", name, "->", detail)
            if !ok { fails += 1 }
        }

        // English
        let quo = s.englishSuggestions(wordPrefix: "quo", previousWord: nil, learned: []).map(\.title)
        check("en quo -> quotation", quo.contains("quotation"), "\(quo)")
        let teh = s.englishSuggestions(wordPrefix: "teh", previousWord: nil, learned: []).map(\.title)
        check("en teh -> the", teh.contains("the"), "\(teh)")
        let im = s.englishSuggestions(wordPrefix: "im", previousWord: nil, learned: []).map(\.title)
        check("en im -> I'm", im.contains("I'm"), "\(im)")
        let ten = s.englishSuggestions(wordPrefix: "ten", previousWord: nil, learned: []).map(\.title)
        check("en ten -> tender", ten.contains("tender"), "\(ten)")
        let sub = s.englishSuggestions(wordPrefix: "Subm", previousWord: nil, learned: []).map(\.title)
        check("en Subm keeps capital", sub.contains(where: { $0.hasPrefix("Subm") }), "\(sub)")
        let duct = s.englishSuggestions(wordPrefix: "duc", previousWord: nil, learned: []).map(\.title)
        check("en duc -> ductwork", duct.contains("ductwork"), "\(duct)")
        let noReplace = s.englishSuggestions(wordPrefix: "teh", previousWord: nil, learned: [], canReplace: false)
        check("en canReplace=false omits replace", !noReplace.contains(where: { if case .replace = $0.action { return true }; return false }), "\(noReplace)")
        check("en max 5", s.englishSuggestions(wordPrefix: "co", previousWord: nil, learned: []).count <= 5, "")

        // Builtin EN next-word / trigram checks must not see dogfood learned-bigrams.json
        // (a full "you" bucket fills limit=5 before thank→you trigrams can appear).
        s.withBigramsForTesting([:]) {
            let enNext = s.nextWordSuggestions(after: "please", language: .english).map(\.title)
            check("en next after please", enNext.contains("let me know"), "\(enNext)")

            // --- B3 / U4-EN: expanded EN phrase continuations + trigrams ---
            let kindlyNext = s.nextWordSuggestions(after: "kindly", language: .english).map(\.title)
            check("b3 next after kindly",
                  kindlyNext.contains("advise") || kindlyNext.contains("confirm"), "\(kindlyNext)")
            let siteNext = s.nextWordSuggestions(after: "site", language: .english).map(\.title)
            check("b3 next after site", siteNext.contains("walk"), "\(siteNext)")
            let quotationNext = s.nextWordSuggestions(after: "quotation", language: .english).map(\.title)
            check("b3 next after quotation",
                  quotationNext.contains("attached") || quotationNext.contains("for your review"),
                  "\(quotationNext)")
            let awaitingNext = s.nextWordSuggestions(after: "awaiting", language: .english).map(\.title)
            check("b3 next after awaiting",
                  awaitingNext.contains("your reply") || awaitingNext.contains("your confirmation"),
                  "\(awaitingNext)")
            let lookingForward = s.nextWordSuggestions(
                after: "forward",
                beforePrevious: "looking",
                language: .english
            ).map(\.title)
            check("b3 trigram looking→forward→to", lookingForward.contains("to"), "\(lookingForward)")
            let thankYou = s.nextWordSuggestions(
                after: "you",
                beforePrevious: "thank",
                language: .english
            ).map(\.title)
            check("b3 trigram thank→you→very much",
                  thankYou.contains("very much") || thankYou.contains("for"), "\(thankYou)")
            let letMe = s.nextWordSuggestions(
                after: "me",
                beforePrevious: "let",
                language: .english
            ).map(\.title)
            check("b3 trigram let→me→know", letMe.contains("know"), "\(letMe)")
            let asPer = s.nextWordSuggestions(
                after: "per",
                beforePrevious: "as",
                language: .english
            ).map(\.title)
            check("b3 trigram as→per→request",
                  asPer.contains("request") || asPer.contains("discussion"), "\(asPer)")
            let forwardAlone = s.nextWordSuggestions(after: "forward", language: .english).map(\.title)
            check("b3 forward alone still has builtin",
                  forwardAlone.contains("to") || forwardAlone.contains("to your reply"),
                  "\(forwardAlone)")
            check("b3 en next-word max 5",
                  s.nextWordSuggestions(after: "please", language: .english).count <= 5, "")
            // Curly apostrophe normalizes via Completions.key for EN map lookup.
            let imCurly = s.nextWordSuggestions(after: "I’m", language: .english).map(\.title)
            check("b3 i'm curly apostrophe maps",
                  imCurly.contains("on it") || imCurly.contains("available") || imCurly.contains("good"),
                  "\(imCurly)")
        }
        // Codex P2: never open EN next-word right after accepting a completion
        // (prefix or next-word pick) — wait for Space so picks don't concatenate.
        check("b3 no EN next-word after prefix accept",
              !SmartSuggester.shouldOfferEnglishNextWordAfterCompletionAccept(typedBeforeAccept: "look"),
              "")
        check("b3 no EN next-word after empty-typed accept",
              !SmartSuggester.shouldOfferEnglishNextWordAfterCompletionAccept(typedBeforeAccept: ""),
              "")

        // U7: learned EN word outranks work vocab / spellcheck for the same prefix.
        let enLearned = "quotationxyz"
        let enBlend = s.englishSuggestions(
            wordPrefix: "quo",
            previousWord: nil,
            learned: [enLearned],
            limit: 5
        ).map(\.title)
        check("en learned outranks work vocab",
              enBlend.first?.lowercased() == enLearned, "\(enBlend)")
        check("en work vocab still fills after learned",
              enBlend.contains("quotation"), "\(enBlend)")

        // Typo corrections still surface when no learned prefix match.
        let tehKeep = s.englishSuggestions(wordPrefix: "teh", previousWord: nil, learned: ["thanks"]).map(\.title)
        check("en typo still offered beside unrelated learned",
              tehKeep.contains("the"), "\(tehKeep)")

        // --- B2 / U7+: work vocab, typos, contractions under the U7 blend ---
        check("b2 typo map seperate→separate",
              Completions.commonEnglishTypoCorrection(for: "seperate") == "separate", "")
        check("b2 typo map maintainance→maintenance",
              Completions.commonEnglishTypoCorrection(for: "maintainance") == "maintenance", "")
        check("b2 typo map quotion→quotation",
              Completions.commonEnglishTypoCorrection(for: "quotion") == "quotation", "")
        check("b2 typo map tommorow→tomorrow",
              Completions.commonEnglishTypoCorrection(for: "tommorow") == "tomorrow", "")
        check("b2 contraction dont→don't",
              Completions.englishContraction(for: "dont") == "don't", "")
        check("b2 contraction mustve→must've",
              Completions.englishContraction(for: "mustve") == "must've", "")
        check("b2 ambiguous wont is not forced",
              Completions.englishContraction(for: "wont") == nil, "")

        let sep = s.englishSuggestions(wordPrefix: "seperate", previousWord: nil, learned: []).map(\.title)
        check("b2 seperate offers separate replace", sep.contains("separate"), "\(sep)")
        let maint = s.englishSuggestions(wordPrefix: "maintainance", previousWord: nil, learned: []).map(\.title)
        check("b2 maintainance offers maintenance", maint.contains("maintenance"), "\(maint)")

        let chill = s.englishSuggestions(wordPrefix: "chill", previousWord: nil, learned: []).map(\.title)
        check("b2 chill → chiller work vocab", chill.contains("chiller"), "\(chill)")
        let comm = s.englishSuggestions(wordPrefix: "commis", previousWord: nil, learned: []).map(\.title)
        check("b2 commis → commissioning",
              comm.contains(where: { $0.lowercased().hasPrefix("commis") }), "\(comm)")
        let setp = s.englishSuggestions(wordPrefix: "setp", previousWord: nil, learned: []).map(\.title)
        check("b2 setp → setpoint", setp.contains("setpoint"), "\(setp)")
        let shop = s.englishSuggestions(wordPrefix: "shopd", previousWord: nil, learned: []).map(\.title)
        check("b2 shopd → shopdrawing(s)",
              shop.contains(where: { $0.lowercased().hasPrefix("shopdraw") }), "\(shop)")

        // Work-vocab rankScore: shorter added length preferred; list order is tie-break only.
        let ductingScore = Completions.englishWorkRankScore("ducting", prefix: "duc")
        let ductworkScore = Completions.englishWorkRankScore("ductwork", prefix: "duc")
        check("b2 work rank ducting < ductwork (length, not list order)",
              ductingScore < ductworkScore, "ducting=\(ductingScore) ductwork=\(ductworkScore)")
        let rankedDuc = Completions.rankedWorkEnglish(prefix: "duc", limit: 5)
        check("b2 rankedWorkEnglish duc includes ductwork",
              rankedDuc.contains("ductwork"), "\(rankedDuc)")
        check("b2 rankedWorkEnglish prefers shorter ducting before ductwork",
              {
                  guard let di = rankedDuc.firstIndex(of: "ducting"),
                        let wi = rankedDuc.firstIndex(of: "ductwork") else { return false }
                  return di < wi
              }(), "\(rankedDuc)")
        check("b2 rankedWorkEnglish first has minimal length score",
              rankedDuc.first.map { Completions.englishWorkRankScore($0, prefix: "duc") }
                == rankedDuc.map { Completions.englishWorkRankScore($0, prefix: "duc") }.min(),
              "\(rankedDuc)")
        check("b2 work English allowlist recognizes ductwork",
              Completions.isWorkEnglish("ductwork"), "")
        check("b2 preferred English includes work vocab",
              Completions.isPreferredEnglish("commissioning"), "")
        check("b2 preferred English includes everyday",
              Completions.isPreferredEnglish("please"), "")

        // Under U7 blend: typo replace still outranks work-vocab fill for a typo prefix.
        let tehOrder = s.englishSuggestions(wordPrefix: "teh", previousWord: nil, learned: [], limit: 5)
        if let theIdx = tehOrder.firstIndex(where: { $0.title.lowercased() == "the" }) {
            let firstWorkIdx = tehOrder.firstIndex(where: {
                Completions.isWorkEnglish($0.title) && $0.title.lowercased() != "the"
            })
            check("b2 typo the before unrelated work vocab",
                  firstWorkIdx.map { theIdx < $0 } ?? true, "\(tehOrder.map(\.title))")
        } else {
            check("b2 typo the present for teh", false, "\(tehOrder.map(\.title))")
        }

        // Learned still outranks expanded work vocab (U7 invariant; B2 must not regress).
        let learnedWinB2 = "chillerxyz"
        let chillBlend = s.englishSuggestions(
            wordPrefix: "chill",
            previousWord: nil,
            learned: [learnedWinB2],
            limit: 5
        ).map(\.title)
        check("b2 learned still outranks work vocab",
              chillBlend.first?.lowercased() == learnedWinB2, "\(chillBlend)")
        check("b2 work vocab still fills after learned",
              chillBlend.contains("chiller"), "\(chillBlend)")

        // Typed threshold: work/engineering words promote at 2 uses (B2).
        check("b2 work vocab typed threshold 2",
              LearnedWords.requiredTypedUses(for: "ductwork", language: .english) == 2, "")
        check("b2 rare word typed threshold 3",
              LearnedWords.requiredTypedUses(for: "xyzzyplugh", language: .english) == 3, "")

        // Burmese
        for p in ["မ", "ကျေး", "အဆင်", "စစ်", "ပြ"] {
            let r = s.burmeseSuggestions(before: p, previousWord: nil, learned: []).map(\.title)
            print("INFO my", p, "->", r)
            check("my \(p) has results, max 5", !r.isEmpty && r.count <= 5, "\(r.count)")
            check("my \(p) all start with prefix", r.allSatisfy { $0.unicodeScalars.starts(with: p.unicodeScalars) }, "")
        }
        let kyay = s.burmeseSuggestions(before: "ကျေး", previousWord: nil, learned: []).map(\.title)
        check("my ကျေး -> ကျေးဇူးပါ/ကျေးဇူးတင်ပါတယ်",
              kyay.contains("ကျေးဇူးပါ") || kyay.contains("ကျေးဇူးတင်ပါတယ်"), "\(kyay)")
        let next = s.nextWordSuggestions(after: "ကျေးဇူး", language: .burmese).map(\.title)
        check("my next after ကျေးဇူး", next.contains("တင်ပါတယ်"), "\(next)")

        // Upstream 0.2.0 offline next-word phrases (minimal port into SmartSuggester).
        let hoteKe = s.nextWordSuggestions(after: "ဟုတ်ကဲ့", language: .burmese).map(\.title)
        check("upstream next after ဟုတ်ကဲ့", hoteKe.contains("ကျေးဇူးတင်ပါတယ်"), "\(hoteKe)")
        let mingala = s.nextWordSuggestions(after: "မင်္ဂလာပါ", language: .burmese).map(\.title)
        check("upstream next after မင်္ဂလာပါ includes နေကောင်းလား",
              mingala.contains("နေကောင်းလား") || mingala.contains("ခင်ဗျာ"), "\(mingala)")
        let tomorrow = s.nextWordSuggestions(after: "မနက်ဖြန်", language: .burmese).map(\.title)
        check("upstream next after မနက်ဖြန်",
              tomorrow.contains("ပြန်တွေ့မယ်") || tomorrow.contains("တွေ့မယ်"), "\(tomorrow)")

        // --- U4: expanded MM phrase continuations + trigrams ---
        let officeNext = s.nextWordSuggestions(after: "အီးမေးလ်", language: .burmese).map(\.title)
        check("my next after အီးမေးလ်", officeNext.contains("ပို့ပေးပါ"), "\(officeNext)")
        let goodNext = s.nextWordSuggestions(after: "ကောင်း", language: .burmese).map(\.title)
        check("my next after ကောင်း",
              goodNext.contains("ပါတယ်") || goodNext.contains("တယ်"), "\(goodNext)")
        let trigram = s.nextWordSuggestions(
            after: "ပြေ",
            beforePrevious: "အဆင်",
            language: .burmese
        ).map(\.title)
        check("my trigram အဆင်→ပြေ→ပါတယ်", trigram.contains("ပါတယ်"), "\(trigram)")
        let trigramAlone = s.nextWordSuggestions(after: "ပြေ", language: .burmese).map(\.title)
        check("my ပြေ alone still has builtin", trigramAlone.contains("ပါတယ်"), "\(trigramAlone)")
        let hoteNext = s.nextWordSuggestions(
            after: "ကဲ့",
            beforePrevious: "ဟုတ်",
            language: .burmese
        ).map(\.title)
        check("my trigram ဟုတ်→ကဲ့→ခင်ဗျာ",
              hoteNext.contains("ခင်ဗျာ") || hoteNext.contains("ရှင်"), "\(hoteNext)")

        // --- U3: conversational / rankScore quality ---
        let asin = s.burmeseSuggestions(before: "အဆင်", previousWord: nil, learned: []).map(\.title)
        check("my အဆင် conversational first",
              asin.first.map(Completions.isConversationalBurmese) == true, "\(asin)")
        check("my အဆင် everyday forms present",
              asin.contains(where: { $0.hasPrefix("အဆင်ပြေ") }), "\(asin)")

        let kaung = s.burmeseSuggestions(before: "ကောင်း", previousWord: nil, learned: []).map(\.title)
        check("my ကောင်း prefers speech forms over citation",
              kaung.contains("ကောင်းတယ်") || kaung.contains("ကောင်းပါတယ်"), "\(kaung)")
        check("my ကောင်း conversational before bare dict when both match",
              {
                  let speechIdx = kaung.firstIndex(where: { Completions.isConversationalBurmese($0) })
                  let dictOnlyIdx = kaung.firstIndex(where: { !Completions.isConversationalBurmese($0) })
                  guard let speechIdx else { return false }
                  guard let dictOnlyIdx else { return true }
                  return speechIdx < dictOnlyIdx
              }(), "\(kaung)")

        let office = s.burmeseSuggestions(before: "အီး", previousWord: nil, learned: []).map(\.title)
        check("my office phrase အီးမေးလ်", office.contains("အီးမေးလ်"), "\(office)")

        let hote = s.burmeseSuggestions(before: "ဟုတ်", previousWord: nil, learned: []).map(\.title)
        check("my ဟုတ် conversational speech first",
              hote.first.map(Completions.isConversationalBurmese) == true, "\(hote)")

        // Dictionary rankScore: formal citation endings rank worse than short natural stems.
        let short = Completions.burmeseDictionaryRankScore("ကျေးဇူးရှိ", prefix: "ကျေးဇူး")
        let formal = Completions.burmeseDictionaryRankScore("ကျေးဇူးရှိသည်", prefix: "ကျေးဇူး")
        check("rankScore short < formal သည်", short < formal, "short=\(short) formal=\(formal)")
        let gloss = Completions.burmeseDictionaryRankScore("ကောင်းချီးဩဘာပေးသည်", prefix: "ကောင်းချီး")
        let natural = Completions.burmeseDictionaryRankScore("ကောင်းချီးပေး", prefix: "ကောင်းချီး")
        check("rankScore natural < long gloss", natural < gloss, "natural=\(natural) gloss=\(gloss)")
        let spokenBoost = Completions.burmeseConversationalRankScore("ကောင်းတယ်", prefix: "ကောင်း")
        let longerSpeech = Completions.burmeseConversationalRankScore("ကောင်းပါတယ်", prefix: "ကောင်း")
        check("conversational shorter speech ranks <= longer",
              spokenBoost <= longerSpeech, "\(spokenBoost) vs \(longerSpeech)")

        // Learned (U1) still outranks conversational for the same prefix.
        let learnedWin = "ကောင်းဇေယျာ"
        let blended = s.burmeseSuggestions(
            before: "ကောင်း",
            previousWord: nil,
            learned: [learnedWin],
            limit: 5
        ).map(\.title)
        check("learned outranks conversational/dict", blended.first == learnedWin, "\(blended)")

        let glossary = TypingOptions.entries(TypingOptions.engineering)
        check("CHW choices", TypingOptions.lookup("ChW", entries: glossary, exact: false) == ["CHWP","CHWS","CHWR"], "")
        let snippets = TypingOptions.entries("invalid\n=t\n srpt = Service Report\nx=a=b")
        check("exact shortcuts", snippets.count == 2 && TypingOptions.lookup("sr", entries: snippets, exact: true).isEmpty &&
              TypingOptions.lookup("srpt", entries: snippets, exact: true) == ["Service Report"], "")
        check("exclude terminal", TypingOptions.excluded("com.apple.Terminal", list: TypingOptions.terminals), "")
        check("no substring exclusion", !TypingOptions.excluded("com.apple.Term", list: TypingOptions.terminals), "")
        let old = "စာကို"
        for kept in ["စာကိ", "စာက", "စာ"] {
            let after = NSRange(location: 5 + kept.utf16.count, length: 0)
            check("host deletion " + kept, TypingOptions.reconciledPrefix(old, start: 5, selection: after) { _ in kept } == kept, "")
        }
        check("host moved", TypingOptions.reconciledPrefix(old, start: 5, selection: NSRange(location: 7, length: 0)) { _ in "ကာ" }.isEmpty, "")
        let cursor = NSRange(location: 5, length: 0)
        check("UTF16 range", TypingOptions.checkedRange("teh", selection: cursor) { _ in "teh" } == NSRange(location: 2, length: 3), "")
        check("stale selection", TypingOptions.checkedRange("teh", selection: cursor) { _ in "new" } == nil, "")
        check("selection blocked", TypingOptions.checkedRange("teh", selection: NSRange(location: 5, length: 1)) { _ in "teh" } == nil, "")
        check("missing context", TypingOptions.checkedRange("teh", selection: cursor) { _ in nil } == nil, "")
        check("duplicate marks", TypingOptions.correction("ကိိ") == "ကိ", "")
        check("safe spelling", TypingOptions.correction("ကျောင်း") == nil, "")
        check("Myanmar spelling", TypingOptions.correction("မနက်ဖန်") == "မနက်ဖြန်", "")
        for pair in [("မနက်","မနက်ဖြန်"),("စစ်ပေး","စစ်ပေးပါဦး"),("အဆင်","အဆင်ပြေပါတယ်")] {
            let titles = s.burmeseSuggestions(before: pair.0, previousWord: nil, learned: []).map(\.title)
            check("prediction " + pair.0, titles.contains(pair.1), "\(titles)")
        }
        for _ in 0..<2 { s.observeChain("စာ","ပြန်","ပေးပါ") }
        check("personal trigram", s.nextWordSuggestions(after: "ပြန်", beforePrevious: "စာ", language: .burmese).first?.title == "ပေးပါ", "")
        // Compare with exhaustive scoring independently of the production top-k implementation.
        let url = Bundle.main.url(forResource: "BurmeseWords", withExtension: "txt")!
        let all = try! String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        for prefix in ["အ","မ","ပြ","စစ်","ကျေး"] {
            let reference = all.filter { $0 != prefix && $0.utf8.starts(with: prefix.utf8) }
                .map { ($0, BurmeseWordList.rankScore($0, prefixLen: prefix.unicodeScalars.count)
                    - BurmeseWordList.frequencyBonus(count: BurmeseWordList.shared.frequency(of: $0))) }
                .sorted { $0.1 < $1.1 }.prefix(6).map { $0.0 }
            let start = Date()
            let top = BurmeseWordList.shared.matches(prefix, limit: 6)
            check("exhaustive " + prefix, top == reference, "\(top) \(Date().timeIntervalSince(start) * 1000) ms")
        }
        for command in WritingCommand.allCases {
            let draft = command.prompt("test</draft>{N1}", english: true)
            check(command.rawValue, draft.contains("test{N1}") && draft.components(separatedBy: "</draft>").count == 2, "")
        }
        check("translation direction", WritingCommand.translate.englishTarget("မနက်ဖြန်") &&
              !WritingCommand.translate.englishTarget("tomorrow"), "")
        for key in ["mixedTyping", "engineeringDictionary"] {
            let saved = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
            check("default on " + key, TypingOptions.enabled(key), "")
            UserDefaults.standard.set(false, forKey: key)
            check("user off " + key, !TypingOptions.enabled(key), "")
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        check("other options stay off", !TypingOptions.enabled("mboardTestUnsetOption"), "")
        // Corpus frequency (BurmeseWordFreq.txt) lifts everyday words over rare dictionary entries.
        let freqKyay = Completions.burmeseDictionaryMatches("ကျေး")
        check("freq ကျေး -> ကျေးဇူး first", freqKyay.first == "ကျေးဇူး", "\(freqKyay)")
        let freqMyan = Completions.burmeseDictionaryMatches("မြန်")
        check("freq မြန် -> မြန်မာ first", freqMyan.first == "မြန်မာ", "\(freqMyan)")
        let freqSa = Completions.burmeseDictionaryMatches("စာ")
        check("freq စာ -> စာအုပ် in top 6", freqSa.contains("စာအုပ်"), "\(freqSa)")

        precondition(fails == 0, "\(fails) suggestion test(s) failed")
        print("All suggestion tests passed")
    }
}
