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
        let enNext = s.nextWordSuggestions(after: "please", language: .english).map(\.title)
        check("en next after please", enNext.contains("let me know"), "\(enNext)")
        check("en max 5", s.englishSuggestions(wordPrefix: "co", previousWord: nil, learned: []).count <= 5, "")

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

        precondition(fails == 0, "\(fails) suggestion test(s) failed")
        print("All suggestion tests passed")
    }
}
