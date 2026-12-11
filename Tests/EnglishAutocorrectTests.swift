import Foundation

@main struct EnglishAutocorrectTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            // stderr is unbuffered, so the failing name survives the precondition crash.
            FileHandle.standardError.write(Data("\(ok ? "PASS" : "FAIL") \(name) \(detail.isEmpty ? "" : "-> \(detail)")\n".utf8))
            if !ok { fails += 1 }
        }
        let guesses: [String: String] = [
            "recieve": "receive", "wrok": "work", "becuz": "because", "quikly": "quickly",
            "mesage": "message", "hte": "the", "thx": "the", "zzzq": "quiz", "teh": "the",
            "alot": "a lot", "ur": "our",
        ]
        let known: Set<String> = ["mboard", "kojeffrey"]
        func fix(_ w: String) -> String? {
            EnglishAutocorrect.correction(for: w, isKnownWord: { known.contains($0) }, spellGuess: { guesses[$0.lowercased()] })
        }

        check("i -> I", fix("i") == "I")
        check("teh -> the (typo list)", fix("teh") == "the", "\(String(describing: fix("teh")))")
        check("Teh -> The (case)", fix("Teh") == "The", "\(String(describing: fix("Teh")))")
        check("im -> I'm", fix("im") == "I'm", "\(String(describing: fix("im")))")
        check("dont -> don't", fix("dont") == "don't", "\(String(describing: fix("dont")))")
        check("Dont -> Don't", fix("Dont") == "Don't", "\(String(describing: fix("Dont")))")
        check("ambiguous were kept", fix("were") == nil)
        check("ambiguous its kept", fix("its") == nil)
        check("wrok -> work (spell guess, transposition)", fix("wrok") == "work", "\(String(describing: fix("wrok")))")
        check("quikly -> quickly", fix("quikly") == "quickly", "\(String(describing: fix("quikly")))")
        check("mesage -> message", fix("mesage") == "message", "\(String(describing: fix("mesage")))")
        check("far guess refused (zzzq)", fix("zzzq") == nil)
        check("multi-word guess refused (alot)", fix("alot") == nil)
        check("chat shorthand kept (thx)", fix("thx") == nil)
        check("short word 2 edits refused (hwta)", EnglishAutocorrect.correction(for: "hwta", isKnownWord: { _ in false }, spellGuess: { _ in "what" }) == nil)
        check("2-letter word not spell-guessed (ur)", fix("ur") == nil)
        check("acronym kept", fix("HVAC") == nil)
        check("inner caps kept", fix("iPhone") == nil)
        check("known word kept", fix("mboard") == nil)
        check("known word kept (cap)", fix("Kojeffrey") == nil)
        check("learned typo still fixed by list", EnglishAutocorrect.correction(for: "teh", isKnownWord: { _ in true }, spellGuess: { _ in nil }) == "the")
        check("rejected word never fixed", EnglishAutocorrect.correction(for: "teh", isRejected: { $0 == "teh" }, isKnownWord: { _ in false }, spellGuess: { _ in nil }) == nil)
        check("correct word untouched", fix("hello") == nil)
        check("digits refused", fix("abc1") == nil)
        check("editDistance swap = 1", EnglishAutocorrect.editDistance("wrok", "work") == 1)
        check("editDistance = 2", EnglishAutocorrect.editDistance("quikly", "quickly") == 1)
        check("matchCase keeps proper noun", EnglishAutocorrect.matchCase("Singapore", like: "singpore") == "Singapore")

        // Email / URL / path context: no suggestions or autocorrect inside the token.
        func technical(_ text: String) -> Bool {
            var c = EnglishTokenContext()
            c.typed(text)
            return c.isTechnical
        }
        check("plain word is prose", !technical("hello"))
        check("sentence is prose", !technical("see you tomorrow"))
        check("email user part before @ is prose", !technical("jeff"))
        check("email domain is technical", technical("jeff@gmail"))
        check("email tld is technical", technical("jeff@gmail.co"))
        check("dotted host is technical", technical("example.com"))
        check("url path is technical", technical("https://site.com/do"))
        check("underscore handle is technical", technical("my_name"))
        check("space ends technical run", !technical("jeff@gmail.com and"))
        check("hyphen word is prose", !technical("well-known"))
        check("parenthesised word is prose", !technical("(hello"))
        check("quoted word is prose", !technical("\"hello"))
        var ctx = EnglishTokenContext()
        ctx.typed("a@b")
        ctx.reset()
        ctx.typed("word")
        check("reset clears technical", !ctx.isTechnical)

        // Popup order: a misspelled word shows its fix first, then the typed spelling to keep.
        let tok = EnglishToken(before: "recieve", after: "")!
        let fixRow = Completion(title: "receive", suffix: "", action: .replace(tok))
        let keepRow = Completion(title: "recieve", suffix: "", action: .keep)
        let prefixRow = Completion(title: "recieves", suffix: "s", learned: true)
        let ordered = Completions.orderEnglishPopup(prefixMatches: [prefixRow], core: [fixRow, keepRow],
                                                    misspelled: true, canReplace: true, limit: 5)
        check("misspelled: fix first", ordered.first?.title == "receive", "\(ordered.map(\.title))")
        check("misspelled: keep second", ordered.dropFirst().first?.action == .keep, "\(ordered.map(\.title))")
        let plain = Completions.orderEnglishPopup(prefixMatches: [prefixRow], core: [fixRow, keepRow],
                                                  misspelled: false, canReplace: true, limit: 5)
        check("valid prefix: completion first, no keep row", plain.first?.title == "recieves" && !plain.contains { $0.action == .keep },
              "\(plain.map(\.title))")
        let noReplace = Completions.orderEnglishPopup(prefixMatches: [], core: [fixRow, keepRow],
                                                      misspelled: true, canReplace: false, limit: 5)
        check("cannot replace: no fix rows", !noReplace.contains { $0.title == "receive" }, "\(noReplace.map(\.title))")
        let tight = Completions.orderEnglishPopup(prefixMatches: [prefixRow], core: [fixRow, fixRow, keepRow],
                                                  misspelled: true, canReplace: true, limit: 1)
        check("limit 1 still keeps a fix", tight.count == 1 && tight[0].title == "receive", "\(tight.map(\.title))")

        precondition(fails == 0, "\(fails) autocorrect test(s) failed")
        print("All autocorrect tests passed")
    }
}
