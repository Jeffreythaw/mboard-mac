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

        // Burmese
        for p in ["မ", "ကျေး", "အဆင်", "စစ်", "ပြ"] {
            let r = s.burmeseSuggestions(before: p, previousWord: nil, learned: []).map(\.title)
            print("INFO my", p, "->", r)
            check("my \(p) has results, max 5", !r.isEmpty && r.count <= 5, "\(r.count)")
            check("my \(p) all start with prefix", r.allSatisfy { $0.unicodeScalars.starts(with: p.unicodeScalars) }, "")
        }
        let kyay = s.burmeseSuggestions(before: "ကျေး", previousWord: nil, learned: []).map(\.title)
        check("my ကျေး -> ကျေးဇူးတင်ပါတယ်", kyay.contains("ကျေးဇူးတင်ပါတယ်"), "\(kyay)")
        let next = s.nextWordSuggestions(after: "ကျေးဇူး", language: .burmese).map(\.title)
        check("my next after ကျေးဇူး", next.contains("တင်ပါတယ်"), "\(next)")

        precondition(fails == 0, "\(fails) suggestion test(s) failed")
        print("All suggestion tests passed")
    }
}
