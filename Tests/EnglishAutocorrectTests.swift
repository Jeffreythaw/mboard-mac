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

        precondition(fails == 0, "\(fails) autocorrect test(s) failed")
        print("All autocorrect tests passed")
    }
}
