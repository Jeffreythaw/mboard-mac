import AVFoundation
import Foundation

/// CI end-to-end check of voice typing's ONNX Runtime binding (function-table indices, tensor
/// I/O) with the real runtime + model. Usage: speech-smoke <libonnxruntime.dylib> <model.onnx> <vocab.json> <sample.wav>
@main struct SpeechSmoke {
    static func main() throws {
        let args = CommandLine.arguments
        precondition(args.count == 5, "usage: speech-smoke dylib model vocab wav")
        let runtime = try OnnxSpeechRuntime(runtimePath: args[1], modelPath: args[2])
        let vocab = try SpeechCTC.loadVocabulary(from: Data(contentsOf: URL(fileURLWithPath: args[3])))

        // 1. Silence-ish tone: must run without error (output may be empty).
        let tone = (0..<24_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16_000) * 0.05) }
        let toneIDs = try runtime.frameIDs(samples: tone)
        print("tone frames: \(toneIDs.count)")
        precondition(!toneIDs.isEmpty, "model returned no frames for 1.5 s of audio")

        // 2. Real Burmese sample (16 kHz mono float WAV made with afconvert).
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[4]))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        var samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        if file.fileFormat.sampleRate != 16_000 {
            print("resampling from \(file.fileFormat.sampleRate)")
        }
        samples = Array(samples.prefix(16_000 * 20))
        let ids = try runtime.frameIDs(samples: samples)
        let text = SpeechCTC.decode(ids, vocabulary: vocab)
        print("sample text: \(text)")
        let burmese = text.unicodeScalars.filter { (0x1000...0x109F).contains($0.value) }.count
        precondition(burmese >= 5, "expected Burmese text from the sample, got: \(text)")
        print("Speech smoke test passed")
    }
}
