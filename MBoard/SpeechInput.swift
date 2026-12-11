import AppKit
import AVFoundation
import CryptoKit
import Foundation
import InputMethodKit

/// Burmese voice typing (⌃⌥M). Press once to listen, again to stop; the phrase is recognised on
/// this Mac with freococo/myanmar_asr (ONNX) and inserted at the caret. Esc, a click or typing
/// cancels. The model + ONNX Runtime (~110 MB) download once, after the user confirms, and are
/// verified by SHA-256. Apple silicon only (Microsoft ships the macOS runtime for arm64).
@MainActor
final class SpeechInput {
    static let shared = SpeechInput()

    enum State: Equatable {
        case idle
        case downloading
        case listening
        case transcribing
    }

    private(set) var state: State = .idle
    var isBusy: Bool { state != .idle }
    var isListening: Bool { state == .listening }

    /// Status row + caret position are drawn by the input controller.
    var present: ((Completion) -> Void)?
    var dismissPanel: (() -> Void)?
    /// Inserts recognised text into the client that was active when listening started.
    var insert: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private var captured: [Float] = []
    private var captureRate: Double = 48_000
    private var autoStopTask: Task<Void, Never>?
    private var generation = 0
    private var recognizer: OnnxSpeechRuntime?
    private var vocabulary: [Int64: String] = [:]

    private init() {}

    // MARK: - Files

    nonisolated static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MBoard/Speech", isDirectory: true)
    }
    nonisolated static var modelPath: URL { directory.appendingPathComponent(SpeechAssets.modelFileName) }
    nonisolated static var runtimePath: URL { directory.appendingPathComponent(SpeechAssets.runtimeFileName) }

    static var isSupportedMac: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    var assetsInstalled: Bool {
        FileManager.default.fileExists(atPath: Self.modelPath.path)
            && FileManager.default.fileExists(atPath: Self.runtimePath.path)
    }

    /// One menu line for the status menu.
    var menuStatus: String {
        if !Self.isSupportedMac { return "Voice typing needs an Apple silicon Mac" }
        switch state {
        case .downloading: return "Voice typing: downloading speech model…"
        case .listening: return "Voice typing: listening…"
        case .transcribing: return "Voice typing: recognising…"
        case .idle:
            return assetsInstalled ? "Voice typing: ready (offline)" : "Voice typing: model not downloaded"
        }
    }

    // MARK: - Hotkey / menu

    /// ⌃⌥M or the menu item.
    func toggle() {
        switch state {
        case .idle: start()
        case .listening: stopAndTranscribe()
        case .downloading, .transcribing: break
        }
    }

    /// Esc / typing / click / focus change.
    func cancel() {
        generation &+= 1
        autoStopTask?.cancel()
        autoStopTask = nil
        if state == .listening { stopEngine() }
        captured = []
        if state == .listening || state == .transcribing {
            state = .idle
            dismissPanel?()
            StatusBarController.shared.setRewriteActivity(.idle)
        }
    }

    private func start() {
        guard Self.isSupportedMac else {
            alert(title: "Voice typing is not available",
                  text: "Burmese voice typing uses ONNX Runtime for Apple silicon. This Mac has an Intel processor.")
            return
        }
        guard assetsInstalled else {
            offerDownload()
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginListening()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in
                    if granted { SpeechInput.shared.beginListening() }
                }
            }
        default:
            alert(title: "Microphone access is off",
                  text: "Allow MBoard in System Settings → Privacy & Security → Microphone, then press ⌃⌥M again.")
        }
    }

    // MARK: - Listening

    private func beginListening() {
        guard state == .idle else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            alert(title: "No microphone", text: "MBoard could not find an audio input device.")
            return
        }
        captureRate = format.sampleRate
        captured = []
        captured.reserveCapacity(Int(format.sampleRate * SpeechAssets.maxSeconds))
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.makeTapBlock())
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            alert(title: "Could not start the microphone", text: error.localizedDescription)
            return
        }
        state = .listening
        generation &+= 1
        let gen = generation
        present?(.speechStatus("🎙 နားထောင်နေသည်… ⌃⌥M ရပ်ရန် · Esc ပယ်ဖျက်ရန်"))
        StatusBarController.shared.setRewriteActivity(.sending)
        autoStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(SpeechAssets.maxSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled, self.generation == gen, self.state == .listening else { return }
            self.stopAndTranscribe()
        }
    }

    /// Built outside the main actor: AVAudioEngine calls it on its own audio thread.
    nonisolated private static func makeTapBlock() -> AVAudioNodeTapBlock {
        let collector = SampleCollector()
        return { buffer, _ in
            let mono = collector.mono(from: buffer)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    SpeechInput.shared.append(mono)
                }
            }
        }
    }

    private func append(_ samples: [Float]) {
        guard state == .listening else { return }
        let cap = Int(captureRate * SpeechAssets.maxSeconds)
        guard captured.count < cap else { return }
        captured.append(contentsOf: samples.prefix(cap - captured.count))
    }

    private func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func stopAndTranscribe() {
        guard state == .listening else { return }
        autoStopTask?.cancel()
        autoStopTask = nil
        stopEngine()
        let samples = captured
        let rate = captureRate
        captured = []
        guard Double(samples.count) / rate >= SpeechAssets.minSeconds else {
            finish(error: "စကားသံ တိုလွန်းပါတယ်။ နည်းနည်းကြာကြာ ပြောကြည့်ပါ။")
            return
        }
        state = .transcribing
        present?(.speechStatus("✦ စာအဖြစ် ပြောင်းနေသည်…"))
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let runtime = try self.loadRecognizer()
                let vocab = self.vocabulary
                let text = try await Task.detached(priority: .userInitiated) {
                    let resampled = try SpeechInput.resample(samples, from: rate)
                    let ids = try runtime.frameIDs(samples: resampled)
                    return SpeechCTC.decode(ids, vocabulary: vocab)
                }.value
                guard self.generation == gen, self.state == .transcribing else { return }
                if text.isEmpty {
                    self.finish(error: "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။")
                } else {
                    self.state = .idle
                    self.dismissPanel?()
                    StatusBarController.shared.setRewriteActivity(.success)
                    self.insert?(text)
                }
            } catch {
                guard self.generation == gen else { return }
                self.finish(error: "အသံကို စာအဖြစ် ပြောင်း၍ မရပါ: \(error.localizedDescription)")
            }
        }
    }

    private func finish(error message: String) {
        state = .idle
        StatusBarController.shared.setRewriteActivity(.failure)
        present?(.speechStatus(message))
    }

    private func loadRecognizer() throws -> OnnxSpeechRuntime {
        if let recognizer { return recognizer }
        if vocabulary.isEmpty {
            guard let url = Bundle.main.url(forResource: "SpeechVocab", withExtension: "json") else {
                throw OnnxSpeechRuntime.Failure(message: "SpeechVocab.json missing from the app")
            }
            vocabulary = try SpeechCTC.loadVocabulary(from: Data(contentsOf: url))
        }
        let runtime = try OnnxSpeechRuntime(runtimePath: Self.runtimePath.path, modelPath: Self.modelPath.path)
        recognizer = runtime
        return runtime
    }

    /// Converts captured mono audio to 16 kHz float (the model's front end expects it).
    nonisolated static func resample(_ mono: [Float], from rate: Double) throws -> [Float] {
        if rate == SpeechAssets.sampleRate { return mono }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: SpeechAssets.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: source, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(mono.count)),
              let output = AVAudioPCMBuffer(
                pcmFormat: target,
                frameCapacity: AVAudioFrameCount(ceil(Double(mono.count) * SpeechAssets.sampleRate / rate)) + 256
              ) else {
            throw OnnxSpeechRuntime.Failure(message: "audio format")
        }
        input.frameLength = input.frameCapacity
        mono.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            supplied = true
            state.pointee = .haveData
            return input
        }
        guard status != .error, output.frameLength > 0 else {
            throw error ?? OnnxSpeechRuntime.Failure(message: "audio conversion")
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    // MARK: - Download

    private func offerDownload() {
        let alert = NSAlert()
        alert.messageText = "Download the Burmese speech model?"
        alert.informativeText = """
            Voice typing runs on this Mac, offline. It needs a one-time download of about \
            \(SpeechAssets.approximateDownloadMB) MB: the freococo Burmese speech model (Apache 2.0) \
            and Microsoft ONNX Runtime (MIT). Files are checked by SHA-256 before use. \
            Your voice is never uploaded.
            """
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        downloadAssets()
    }

    func downloadAssets() {
        guard state == .idle else { return }
        state = .downloading
        StatusBarController.shared.setRewriteActivity(.sending)
        StatusBarController.shared.refreshMenu()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.detached(priority: .utility) {
                    try await SpeechInput.installAssets()
                }.value
                self.state = .idle
                StatusBarController.shared.setRewriteActivity(.success)
                StatusBarController.shared.refreshMenu()
                self.alert(title: "Voice typing is ready",
                           text: "Press ⌃⌥M in any text field, speak Burmese, then press ⌃⌥M again.")
            } catch {
                self.state = .idle
                StatusBarController.shared.setRewriteActivity(.failure)
                StatusBarController.shared.refreshMenu()
                self.alert(title: "Download failed", text: error.localizedDescription)
            }
        }
    }

    nonisolated static func installAssets() async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let scratch = fm.temporaryDirectory.appendingPathComponent("mboard-speech-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }

        // Runtime: archive → verify → extract one file → verify → install.
        if !fm.fileExists(atPath: runtimePath.path) {
            let archive = try await download(SpeechAssets.runtimeURL, to: scratch.appendingPathComponent("ort.tgz"))
            try verify(archive, SpeechAssets.runtimeArchiveSHA256, what: "ONNX Runtime archive")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xzf", archive.path, "-C", scratch.path, SpeechAssets.runtimeMemberPath]
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else {
                throw OnnxSpeechRuntime.Failure(message: "Could not unpack ONNX Runtime (tar \(tar.terminationStatus)).")
            }
            let dylib = scratch.appendingPathComponent(SpeechAssets.runtimeMemberPath)
            try verify(dylib, SpeechAssets.runtimeDylibSHA256, what: "ONNX Runtime library")
            try? fm.removeItem(at: runtimePath)
            try fm.moveItem(at: dylib, to: runtimePath)
        }
        if !fm.fileExists(atPath: modelPath.path) {
            let model = try await download(SpeechAssets.modelURL, to: scratch.appendingPathComponent("model.onnx"))
            try verify(model, SpeechAssets.modelSHA256, what: "speech model")
            try? fm.removeItem(at: modelPath)
            try fm.moveItem(at: model, to: modelPath)
        }
    }

    nonisolated private static func download(_ url: URL, to destination: URL) async throws -> URL {
        let (temp, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OnnxSpeechRuntime.Failure(message: "Download failed for \(url.host ?? "server").")
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
        return destination
    }

    nonisolated private static func verify(_ file: URL, _ expected: String, what: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard SpeechCTC.hashMatches(actual, expected) else {
            throw OnnxSpeechRuntime.Failure(message: "The \(what) failed its SHA-256 check and was not installed.")
        }
    }

    func removeAssets() {
        cancel()
        recognizer = nil
        try? FileManager.default.removeItem(at: Self.directory)
        StatusBarController.shared.refreshMenu()
    }

    private func alert(title: String, text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// Runs on the audio thread: downmix one buffer to mono floats.
private final class SampleCollector: @unchecked Sendable {
    func mono(from buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channels = buffer.floatChannelData else { return [] }
        let count = Int(buffer.format.channelCount)
        if count == 1 {
            return Array(UnsafeBufferPointer(start: channels[0], count: frames))
        }
        var out = [Float](repeating: 0, count: frames)
        for c in 0..<count {
            let ch = channels[c]
            for i in 0..<frames { out[i] += ch[i] }
        }
        let scale = 1 / Float(count)
        for i in 0..<frames { out[i] *= scale }
        return out
    }
}
