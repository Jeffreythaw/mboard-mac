import Foundation

/// Burmese voice typing: pure pieces (no AppKit / audio), so they run in the Linux test suite.
/// Model: freococo/myanmar_asr (Conformer CTC, 23.8M params), ONNX export by thura2. The graph
/// takes raw 16 kHz mono float samples (`audio`, shape [1, N]) and returns per-frame syllable
/// ids (`ids`, int64). Same model and decoding as the upstream MSpeech app.
enum SpeechAssets {
    /// Pinned revision of thura2/freococo-myanmar-asr-onnx (same pin and hash as upstream MSpeech).
    static let modelURL = URL(string: "https://huggingface.co/thura2/freococo-myanmar-asr-onnx/resolve/e5041e673745d9fcd62872710820c22d8ccb9307/freococo.onnx")!
    static let modelSHA256 = "07f445eb6fd7b558e3d59accd8bdbd579f4af13ef15cd2efb8d271eca0209a3c"
    static let modelFileName = "freococo.onnx"

    /// ONNX Runtime 1.24.2 for Apple silicon (official Microsoft release archive).
    static let runtimeURL = URL(string: "https://github.com/microsoft/onnxruntime/releases/download/v1.24.2/onnxruntime-osx-arm64-1.24.2.tgz")!
    static let runtimeArchiveSHA256 = "0af4fa503e8ea285245b47ee42d0a7461b8156a81270857da0c1d4ecf858abde"
    static let runtimeMemberPath = "onnxruntime-osx-arm64-1.24.2/lib/libonnxruntime.1.24.2.dylib"
    static let runtimeDylibSHA256 = "87df6f94dd559ea958748adc80fd4c46d91c52bc025771f513291d155539590a"
    static let runtimeFileName = "libonnxruntime.1.24.2.dylib"

    /// Shown before the one-time download (model 78 MB + runtime archive 32 MB).
    static let approximateDownloadMB = 110

    static let sampleRate: Double = 16_000
    /// The model returns nothing for clips under 0.5 s.
    static let minSeconds: Double = 0.5
    /// Same cap as MSpeech: one phrase at a time.
    static let maxSeconds: Double = 20

    static let blankID: Int64 = 0
    static let unknownID: Int64 = 1
}

enum SpeechCTC {
    enum DecodeError: Error, Equatable {
        case badVocabulary
    }

    /// `vocab.json` maps token → id. Returns id → token.
    static func loadVocabulary(from data: Data) throws -> [Int64: String] {
        guard let mapping = try? JSONDecoder().decode([String: Int].self, from: data), !mapping.isEmpty else {
            throw DecodeError.badVocabulary
        }
        var result: [Int64: String] = [:]
        result.reserveCapacity(mapping.count)
        for (token, id) in mapping { result[Int64(id)] = token }
        return result
    }

    /// Greedy CTC: collapse repeated ids, drop blank (0) and unknown (1), join syllables.
    /// Burmese is written without spaces between syllables, so tokens are concatenated.
    static func decode(_ ids: [Int64], vocabulary: [Int64: String]) -> String {
        var previous: Int64 = -1
        var out = ""
        for id in ids {
            defer { previous = id }
            guard id != previous, id != SpeechAssets.blankID, id != SpeechAssets.unknownID,
                  let token = vocabulary[id] else { continue }
            out += token
        }
        return out
    }

    /// Lower-case hex SHA-256 comparison helper (case-insensitive).
    static func hashMatches(_ actual: String, _ expected: String) -> Bool {
        actual.lowercased() == expected.lowercased()
    }
}
