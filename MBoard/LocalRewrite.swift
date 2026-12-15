import CryptoKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Offline engines for Local Rewrite / Local Grammar, tried in this order:
/// Apple Intelligence (on-device), then MBoard's bundled llama.cpp helper with a downloaded
/// Qwen 4B model, then an already-running Ollama. None of them uses a cloud service, and the
/// Qwen model always runs in a separate process so the input method never holds it in memory.
enum LocalRewriteEngine: String, CaseIterable {
    case apple, qwen, ollama
    var label: String {
        switch self {
        case .apple: return "Apple Intelligence"
        case .qwen: return "Qwen 4B"
        case .ollama: return "Ollama"
        }
    }
    var shortLabel: String {
        switch self {
        case .apple: return "Apple"
        case .qwen: return "Qwen"
        case .ollama: return "Ollama"
        }
    }
}

enum LocalRewrite {
    static let modelName = "Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
    static let modelDir = LocalTranslation.root.appendingPathComponent("qwen3-4b-instruct-2507-q4km", isDirectory: true)
    static var modelFile: URL { modelDir.appendingPathComponent(modelName) }
    /// Hidden testing/override default: "apple", "qwen" or "ollama" forces one engine.
    static let forcedEngineKey = "localRewriteEngine"
    static let helperName = "mboard-local-rewriter"
    private static let modelURL = "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/" + modelName
    static let modelSize = 2_497_281_120
    private static let modelSHA = "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597"

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    static let setupMessage = "Set up Local Rewrite in MBoard → Local Models. No cloud request was made."

    // MARK: Availability

    /// Bundled helper first (Contents/Helpers), then a hand-built copy in Application Support.
    static var helper: URL? {
        let fm = FileManager.default
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/" + helperName)
        if fm.isExecutableFile(atPath: bundled.path) { return bundled }
        let local = LocalTranslation.root.appendingPathComponent(helperName)
        return fm.isExecutableFile(atPath: local.path) ? local : nil
    }

    static var modelReady: Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: modelFile.path)
        return (attributes?[.size] as? NSNumber)?.intValue == modelSize
            && FileManager.default.fileExists(atPath: modelDir.appendingPathComponent(".verified-v1").path)
    }

    /// The bundled llama.cpp helper is built for Apple Silicon only: a 4B model on an Intel
    /// CPU would take far too long per rewrite to be useful.
    static var qwenSupported: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    static var qwenReady: Bool { qwenSupported && helper != nil && modelReady }

    /// One line for the setup panel.
    static var appleStatus: (ready: Bool, canEnable: Bool, text: String) {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return (true, false, "Ready")
            case .unavailable(.appleIntelligenceNotEnabled):
                return (false, true, "Off. Turn on Apple Intelligence in System Settings.")
            case .unavailable(.modelNotReady): return (false, false, "macOS is still preparing it. Try again later.")
            case .unavailable(.deviceNotEligible): return (false, false, "Not supported on this Mac")
            default: return (false, false, "Not available")
            }
        }
        #endif
        return (false, false, "Needs macOS 26 or later")
    }

    static var appleAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return SystemLanguageModel.default.availability == .available }
        #endif
        return false
    }

    /// Last result of a background Ollama probe; used only for the menu label.
    @MainActor static var ollamaSeen = false

    /// True when Ollama answers on 127.0.0.1 and has the Qwen 4B tag pulled.
    static func ollamaReachable() async -> Bool {
        await Task.detached(priority: .utility) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            p.arguments = ["-q", "--noproxy", "*", "--proto", "=http", "--max-time", "2", "--silent", "--fail",
                           "http://127.0.0.1:11434/api/tags"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return p.terminationStatus == 0 && String(decoding: data, as: UTF8.self).contains(LocalGrammar.model)
        }.value
    }

    /// The engine that would be used next, ignoring Ollama when it has not been seen.
    @MainActor static var activeEngine: LocalRewriteEngine? {
        if let forced = UserDefaults.standard.string(forKey: forcedEngineKey).flatMap(LocalRewriteEngine.init) { return forced }
        if appleAvailable { return .apple }
        if qwenReady { return .qwen }
        return ollamaSeen ? .ollama : nil
    }

    // MARK: Apple Intelligence

    static func apple(system: String, user: String, key: String, temperature: Double) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            guard SystemLanguageModel.default.availability == .available else { throw Failure(message: setupMessage) }
            let session = LanguageModelSession(model: .default, instructions: system)
            let options = GenerationOptions(temperature: temperature, maximumResponseTokens: 700)
            do {
                if key == "corrected" {
                    return try await session.respond(to: user, generating: AppleCorrection.self, options: options).content.corrected
                }
                return try await session.respond(to: user, generating: AppleRewrite.self, options: options).content.text
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize: throw Failure(message: "Select a shorter passage for Apple Intelligence.")
                case .guardrailViolation, .refusal: throw Failure(message: "Apple Intelligence declined this text. Nothing was replaced.")
                case .unsupportedLanguageOrLocale: throw Failure(message: "Apple Intelligence doesn’t support this language yet.")
                default: throw Failure(message: "Apple Intelligence couldn’t edit this text. No cloud request was made.")
                }
            }
        }
        #endif
        throw Failure(message: setupMessage)
    }

    // MARK: Bundled llama.cpp + Qwen 4B

    static func qwen(system: String, user: String, key: String, temperature: Double) async throws -> String {
        guard let helper, modelReady else { throw Failure(message: setupMessage) }
        // Chat-template control tokens in the selection would let text act as instructions.
        guard !["<|im_start|>", "<|im_end|>", "<|endoftext|>"].contains(where: { user.contains($0) }) else {
            throw Failure(message: "The selection contains model control text. Nothing was replaced.")
        }
        let prompt = "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"
        let schema = #"{"type":"object","properties":{"\#(key)":{"type":"string"}},"required":["\#(key)"],"additionalProperties":false}"#
        return try await Task.detached(priority: .userInitiated) {
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = helper
            p.arguments = ["-m", modelFile.path, "-f", "/dev/stdin", "-no-cnv", "--no-display-prompt",
                           "--simple-io", "--no-warmup", "--offline", "-ngl", "99", "-c", "4096", "-n", "700",
                           "--temp", String(temperature), "--seed", "7", "--json-schema", schema]
            // No inherited LLAMA_ARG_* / proxy variables; the binary has no download support anyway.
            p.environment = ["TMPDIR": NSTemporaryDirectory()]
            p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
            try p.run()
            let timeout = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout)
            defer { timeout.cancel() }
            try input.fileHandleForWriting.write(contentsOf: Data(prompt.utf8))
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationReason == .uncaughtSignal {
                throw Failure(message: "Local rewrite took too long. Try a shorter selection.")
            }
            guard p.terminationStatus == 0 else {
                throw Failure(message: "The offline rewrite engine stopped unexpectedly. No cloud request was made.")
            }
            let text = String(decoding: data, as: UTF8.self)
            guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
                  let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
                  let value = object[key] as? String else {
                throw Failure(message: "The local model returned an incomplete draft. Try a shorter selection.")
            }
            return value
        }.value
    }

    // MARK: Download

    /// Fraction 0…1 while a download is running; read by the status bar menu.
    @MainActor static var downloadProgress: Double?

    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var task: URLSessionTask?
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { self.task = task }
    }

    static func download() async throws {
        guard qwenSupported else { throw Failure(message: "The offline Qwen model requires a Mac with Apple silicon.") }
        guard helper != nil else { throw Failure(message: "The offline rewrite engine isn’t included in this MBoard build.") }
        let fm = FileManager.default
        try fm.createDirectory(at: LocalTranslation.root, withIntermediateDirectories: true)
        let free = (try? LocalTranslation.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        guard free > Int64(modelSize) + 1_000_000_000 else {
            throw Failure(message: "Free at least 3.5 GB of disk space, then try again.")
        }
        await MainActor.run { downloadProgress = 0 }
        defer { Task { @MainActor in downloadProgress = nil } }
        let stage = LocalTranslation.root.appendingPathComponent(".download-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 4 * 3600
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        guard let url = URL(string: modelURL) else { throw Failure(message: "Invalid model URL") }
        let delegate = ProgressDelegate()
        let poll = Task.detached {
            while !Task.isCancelled {
                if let p = delegate.task?.progress, p.totalUnitCount > 0 {
                    let f = p.fractionCompleted
                    await MainActor.run { downloadProgress = f }
                } else if let t = delegate.task, t.countOfBytesReceived > 0 {
                    let f = Double(t.countOfBytesReceived) / Double(modelSize)
                    await MainActor.run { downloadProgress = f }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        defer { poll.cancel() }
        let (tmp, response) = try await session.download(from: url, delegate: delegate)
        poll.cancel()
        let target = stage.appendingPathComponent(modelName)
        try fm.moveItem(at: tmp, to: target)
        let n = try fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber
        guard (response as? HTTPURLResponse)?.statusCode == 200, n?.intValue == modelSize,
              try await Task.detached(priority: .utility, operation: { try digest(target) }).value == modelSHA else {
            throw Failure(message: "Model file verification failed")
        }
        try Data().write(to: stage.appendingPathComponent(".verified-v1"))
        if fm.fileExists(atPath: modelDir.path) {
            _ = try fm.replaceItemAt(modelDir, withItemAt: stage)
        } else { try fm.moveItem(at: stage, to: modelDir) }
    }

    static func remove() throws { try FileManager.default.removeItem(at: modelDir) }

    private static func digest(_ url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var h = SHA256()
        while let chunk = try input.read(upToCount: 4 << 20), !chunk.isEmpty { h.update(data: chunk) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static let licenseNotice = """
    Local Rewrite runs on this Mac. Apple Intelligence is used when macOS provides it.
    Otherwise MBoard runs llama.cpp v1.1.1 (MIT, © The ggml authors; includes nlohmann/json, MIT) \
    with Qwen3-4B-Instruct-2507 Q4_K_M (Apache 2.0, © Alibaba Cloud; GGUF by Unsloth, \
    revision a06e946). Ollama is used only if you already run it.

    English ↔ Myanmar translation uses MyanmarTranslator-210M-Pro (Apache 2.0), \
    SentencePiece v0.2.0 (Apache 2.0) and code from the original MBoard core (MIT).
    """
}

#if canImport(FoundationModels)
@available(macOS 26, *)
@Generable struct AppleCorrection {
    var corrected: String
}

@available(macOS 26, *)
@Generable struct AppleRewrite {
    var text: String
}
#endif
