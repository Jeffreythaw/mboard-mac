import Foundation

@main struct SpeechDecodingTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            FileHandle.standardError.write(Data("\(ok ? "PASS" : "FAIL") \(name) \(detail.isEmpty ? "" : "-> \(detail)")\n".utf8))
            if !ok { fails += 1 }
        }
        let json = #"{"<blank>": 0, "<unk>": 1, "မင်": 2, "ဂ": 3, "လာ": 4, "ပါ": 5}"#
        let vocab = (try? SpeechCTC.loadVocabulary(from: Data(json.utf8))) ?? [:]
        check("vocab loads", vocab.count == 6, "\(vocab.count)")
        check("vocab id → token", vocab[2] == "မင်")

        let text = SpeechCTC.decode([0, 2, 2, 0, 3, 3, 3, 0, 4, 0, 5, 5], vocabulary: vocab)
        check("greedy CTC collapses repeats and blanks", text == "မင်ဂလာပါ", text)
        check("repeat split by blank stays twice", SpeechCTC.decode([5, 0, 5], vocabulary: vocab) == "ပါပါ")
        check("unknown dropped", SpeechCTC.decode([2, 1, 4], vocabulary: vocab) == "မင်လာ")
        check("out-of-vocab id ignored", SpeechCTC.decode([2, 999, 4], vocabulary: vocab) == "မင်လာ")
        check("all blanks → empty", SpeechCTC.decode([0, 0, 0], vocabulary: vocab).isEmpty)
        check("bad vocab throws", (try? SpeechCTC.loadVocabulary(from: Data("[]".utf8))) == nil)

        // Bundled vocabulary is the model's (2,566 entries, blank 0, unk 1).
        let bundled = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "MBoard/Resources/SpeechVocab.json")
        if let data = try? Data(contentsOf: bundled), let full = try? SpeechCTC.loadVocabulary(from: data) {
            check("bundled vocab size", full.count == 2566, "\(full.count)")
            check("bundled blank/unk", full[0] == "<blank>" && full[1] == "<unk>")
        } else {
            check("bundled vocab readable", false, bundled.path)
        }
        check("hash compare is case-insensitive", SpeechCTC.hashMatches("ABcd", "abCD"))
        check("pinned model hash is 64 hex", SpeechAssets.modelSHA256.count == 64)
        check("pinned runtime hashes are 64 hex",
              SpeechAssets.runtimeArchiveSHA256.count == 64 && SpeechAssets.runtimeDylibSHA256.count == 64)

        precondition(fails == 0, "\(fails) speech decoding test(s) failed")
        print("All speech decoding tests passed")
    }
}
