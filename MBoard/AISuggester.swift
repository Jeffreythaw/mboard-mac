import AppKit
import Foundation

struct AIConfig: Codable {
    var enabled: Bool
    var provider: String      // "gemini" or "openai-compatible"
    var model: String         // e.g. "gemini-3.5-flash-lite"
    var apiKey: String
    var apiKeys: [String]?    // optional multi-key pool (e.g. 3 Gemini keys for quota rotation)
    var baseURL: String       // used when provider == "openai-compatible"
    /// Informational only: tells someone reading ai-config.json where the keys went.
    var keyStorage: String? = nil

    var resolvedAPIKeys: [String] {
        AIKeyPool.resolveKeys(apiKey: apiKey, apiKeys: apiKeys)
    }

    var hasAPIKey: Bool {
        !resolvedAPIKeys.isEmpty
    }
}

/// User-safe failure reason for AI raw requests (never includes secrets).
enum AIRequestFailure: Error, Equatable {
    case disabledOrMissingKey
    case network
    case httpStatus(Int)
    case modelUnavailable
    case keyRejected
    case quotaExceeded
    case badResponse
    case cancelled

    var shouldRotateKey: Bool {
        switch self {
        case .quotaExceeded, .keyRejected:
            return true
        default:
            return false
        }
    }

    var toastMessage: String {
        switch self {
        case .disabledOrMissingKey:
            return "Key missing — Configure AI…"
        case .network:
            return "AI request failed — check network"
        case .modelUnavailable:
            return "AI model unavailable — update AI config"
        case .keyRejected:
            return "AI key rejected — Configure AI…"
        case .quotaExceeded:
            return "AI quota reached — try again or add key"
        case .badResponse:
            return "Rewrite failed — bad AI response"
        case .httpStatus:
            return "AI request failed — try again"
        case .cancelled:
            return "Rewrite cancelled"
        }
    }
}

@MainActor
final class AISuggester {
    static let shared = AISuggester()

    let configURL: URL
    private var cache: [String: [String]] = [:]
    private var cacheOrder: [String] = []
    private var activeTask: Task<Void, Never>?
    /// True while this suggester owns the menu-bar ✦ badge (slow AI completion path).
    private var suggestionBadgeArmed = false
    /// App wiring (StatusBar): return false while Rewrite owns the badge.
    var shouldArmSuggestionBadge: (() -> Bool)?
    /// App wiring (StatusBar): `true` = show sending ✦; `false` = clear if we armed it.
    var onSuggestionBadge: ((Bool) -> Void)?

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("ai-config.json")
        ensureDefaultConfigFile()
    }

    private func ensureDefaultConfigFile() {
        guard !FileManager.default.fileExists(atPath: configURL.path) else {
            AIUserLearner.ensurePrivateFilePermissions(at: configURL)
            return
        }
        let template = AIConfig(
            enabled: false,
            provider: "gemini",
            model: Self.defaultGeminiModel,
            apiKey: "",
            apiKeys: ["", "", ""],
            baseURL: "https://api.openai.com/v1/chat/completions"
        )
        AIUserLearner.writePrivateJSON(template, to: configURL)
    }

    /// Current Gemini default. Older flash-lite IDs 404 for new keys.
    static let defaultGeminiModel = "gemini-3.5-flash-lite"
    /// Models Google has retired / blocked for new users — migrate quietly on load.
    private static let retiredGeminiModels: Set<String> = [
        "gemini-2.5-flash-lite",
        "gemini-2.0-flash-lite",
        "gemini-2.0-flash",
    ]
    private static let rotatorLock = NSLock()
    private static var keyRotator = AIKeyRotator()

    func loadConfig() -> AIConfig {
        ensureDefaultConfigFile()
        guard let data = try? Data(contentsOf: configURL),
              var cfg = try? JSONDecoder().decode(AIConfig.self, from: data) else {
            return AIConfig(
                enabled: false,
                provider: "gemini",
                model: Self.defaultGeminiModel,
                apiKey: "",
                apiKeys: ["", "", ""],
                baseURL: ""
            )
        }
        // Keep local key file owner-only even if an older install wrote 0644.
        AIUserLearner.ensurePrivateFilePermissions(at: configURL)
        var dirty = false
        // Keys pasted into the file move to the Keychain and are blanked on disk.
        let fileKeys = cfg.resolvedAPIKeys
        var keys = fileKeys
        if AIKeyStore.isAvailable {
            if !fileKeys.isEmpty {
                if AIKeyStore.save(fileKeys) {
                    var onDisk = cfg
                    onDisk.apiKey = ""
                    onDisk.apiKeys = ["", "", ""]
                    onDisk.keyStorage = Self.keychainNote
                    saveConfig(onDisk)
                    cfg.keyStorage = Self.keychainNote
                }
            } else {
                keys = AIKeyStore.load()
            }
        }
        // In-memory config carries the keys; never write this copy to disk as-is.
        cfg.apiKey = ""
        cfg.apiKeys = keys
        if !cfg.enabled && cfg.hasAPIKey && !UserDefaults.standard.bool(forKey: "aiExplicitlyDisabled") {
            cfg.enabled = true
            dirty = true
        }
        if cfg.provider == "gemini", Self.retiredGeminiModels.contains(cfg.model) {
            cfg.model = Self.defaultGeminiModel
            dirty = true
        }
        if dirty {
            var onDisk = cfg
            if AIKeyStore.isAvailable && !keys.isEmpty {
                onDisk.apiKeys = ["", "", ""]
                onDisk.keyStorage = Self.keychainNote
            }
            saveConfig(onDisk)
        }
        return cfg
    }

    static let keychainNote = "Your API keys are saved in macOS Keychain (MBoard AI API keys). Paste new keys into apiKey/apiKeys to replace them; use the menu item Remove AI Keys from Keychain to delete them."

    /// Deletes Keychain keys and switches AI off.
    func removeStoredKeys() {
        AIKeyStore.clear()
        guard let data = try? Data(contentsOf: configURL),
              var cfg = try? JSONDecoder().decode(AIConfig.self, from: data) else { return }
        cfg.apiKey = ""
        cfg.apiKeys = ["", "", ""]
        cfg.keyStorage = nil
        cfg.enabled = false
        saveConfig(cfg)
    }

    func saveConfig(_ cfg: AIConfig) {
        var onDisk = cfg
        // Never write Keychain-held keys back to plaintext (e.g. menu toggles save a loaded config).
        if AIKeyStore.isAvailable, !cfg.resolvedAPIKeys.isEmpty,
           cfg.resolvedAPIKeys == AIKeyStore.load() {
            onDisk.apiKey = ""
            onDisk.apiKeys = ["", "", ""]
            onDisk.keyStorage = Self.keychainNote
        }
        AIUserLearner.writePrivateJSON(onDisk, to: configURL)
    }

    var isReady: Bool {
        let cfg = loadConfig()
        return cfg.enabled && cfg.hasAPIKey
    }

    func cancelPending() {
        activeTask?.cancel()
        activeTask = nil
        clearSuggestionBadgeIfOwned()
    }

    private func clearSuggestionBadgeIfOwned() {
        guard suggestionBadgeArmed else { return }
        suggestionBadgeArmed = false
        onSuggestionBadge?(false)
    }

    private func armSuggestionBadgeIfStillPending() {
        guard shouldArmSuggestionBadge?() ?? true else { return }
        suggestionBadgeArmed = true
        onSuggestionBadge?(true)
    }

    /// One-shot rewrite: Friendly / Professional / Brief in a single API round-trip.
    /// Calls `onResult` with parsed variants, or a user-safe failure (never secrets).
    func requestRewrite(
        maskedDraft: String,
        targetHint: String,
        styleContext: String?,
        register: ProfessionalRegister = .polite,
        promptVersion: Int = RewritePrompt.version,
        maxTokens: Int = 400,
        timeout: TimeInterval = 8,
        onResult: @escaping (Result<RewriteAxisVariants, AIRequestFailure>) -> Void
    ) {
        cancelPending()
        let cfg = loadConfig()
        guard cfg.enabled, cfg.hasAPIKey else {
            onResult(.failure(.disabledOrMissingKey))
            return
        }

        activeTask = Task { @MainActor in
            let prompt = RewritePrompt.build(
                maskedDraft: maskedDraft,
                targetHint: targetHint,
                styleContext: styleContext,
                register: register,
                promptVersion: promptVersion
            )
            let outcome = await Self.requestRawTextDetailed(
                cfg: cfg,
                prompt: prompt,
                maxTokens: maxTokens,
                timeout: timeout
            )
            // Cancelled mid-flight: RewriteController already reset UI; skip callback.
            guard !Task.isCancelled else { return }
            switch outcome {
            case .success(let raw):
                if let parsed = RewriteResponseParser.parse(raw) {
                    onResult(.success(parsed))
                } else {
                    onResult(.failure(.badResponse))
                }
            case .failure(let err):
                onResult(.failure(err))
            }
        }
    }

    /// Non-blocking debounced AI completion lookup; calls `onResult` on MainActor if still current.
    func requestCompletions(
        prefix: String,
        previousWord: String?,
        language: Language,
        userStyleContext: String? = nil,
        onResult: @escaping ([Completion]) -> Void
    ) {
        cancelPending()
        let cfg = loadConfig()
        guard cfg.enabled, cfg.hasAPIKey, prefix.unicodeScalars.count >= 2 else { return }

        // Privacy guard: never send strings containing digits, emails, or URLs
        guard !prefix.contains(where: { $0.isNumber || "@:/\\".contains($0) }) else { return }

        let cacheKey = "\(language.rawValue)|\(previousWord ?? "")|\(prefix)"
        if let cached = cache[cacheKey] {
            onResult(Self.toCompletions(cached, prefix: prefix, language: language))
            return
        }

        activeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms pause debounce
            guard !Task.isCancelled else { return }

            // Phase 2: show ✦ only when the network fetch itself exceeds 300ms.
            let badgeDelay = RewriteActivityBadge.suggestionBadgeDelaySeconds
            let badgeWait = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(badgeDelay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self.armSuggestionBadgeIfStillPending()
            }

            let words = await Self.fetchFromAPI(
                cfg: cfg,
                prefix: prefix,
                previousWord: previousWord,
                language: language,
                userStyleContext: userStyleContext
            )
            badgeWait.cancel()
            self.clearSuggestionBadgeIfOwned()
            guard !Task.isCancelled, !words.isEmpty else { return }

            self.storeCache(key: cacheKey, value: words)
            onResult(Self.toCompletions(words, prefix: prefix, language: language))
        }
    }

    private func storeCache(key: String, value: [String]) {
        if cache[key] == nil {
            cacheOrder.append(key)
            if cacheOrder.count > 128, let oldest = cacheOrder.first {
                cacheOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = value
    }

    private static func toCompletions(_ words: [String], prefix: String, language: Language) -> [Completion] {
        var out: [Completion] = []
        for w in words {
            let trimmed = w.trimmingCharacters(in: .whitespacesAndNewlines)
            if language == .english {
                guard trimmed.count > prefix.count,
                      trimmed.lowercased().hasPrefix(prefix.lowercased()) else { continue }
                let tail = String(trimmed.dropFirst(prefix.count))
                let casedTail = (prefix.count > 1 && prefix == prefix.uppercased()) ? tail.uppercased() : tail
                var c = Completion(title: prefix + casedTail, suffix: casedTail)
                c.isAI = true
                out.append(c)
            } else {
                guard trimmed != prefix,
                      trimmed.unicodeScalars.starts(with: prefix.unicodeScalars) else { continue }
                let suffix = String(trimmed.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
                guard !suffix.isEmpty else { continue }
                var c = Completion(title: trimmed, suffix: suffix)
                c.isAI = true
                out.append(c)
            }
        }
        return out
    }

    private static func fetchFromAPI(
        cfg: AIConfig,
        prefix: String,
        previousWord: String?,
        language: Language,
        userStyleContext: String?
    ) async -> [String] {
        let langName = (language == .burmese) ? "Burmese (Myanmar Unicode)" : "English"
        let stylePart = userStyleContext.map { "\($0) " } ?? ""
        let contextPart = previousWord.map { "Preceding word: \"\($0)\". " } ?? ""
        let prompt = "\(stylePart)\(contextPart)Suggest 3 natural \(langName) words or short 2-word phrases that start with the exact prefix \"\(prefix)\". Output ONLY a JSON array of strings, nothing else."
        guard let raw = await requestRawText(cfg: cfg, prompt: prompt, maxTokens: 60, timeout: 2.5) else {
            return []
        }
        return parseStringArray(from: raw)
    }

    static func requestRawText(
        cfg: AIConfig,
        prompt: String,
        maxTokens: Int,
        timeout: TimeInterval
    ) async -> String? {
        switch await requestRawTextDetailed(
            cfg: cfg,
            prompt: prompt,
            maxTokens: maxTokens,
            timeout: timeout
        ) {
        case .success(let text): return text
        case .failure: return nil
        }
    }

    static func requestRawTextDetailed(
        cfg: AIConfig,
        prompt: String,
        maxTokens: Int,
        timeout: TimeInterval
    ) async -> Result<String, AIRequestFailure> {
        let keys = cfg.resolvedAPIKeys
        guard !keys.isEmpty else {
            return .failure(.disabledOrMissingKey)
        }

        let indices = rotatorLock.withLock { keyRotator.orderedIndices(count: keys.count) }

        var lastFailure: AIRequestFailure = .disabledOrMissingKey
        for idx in indices {
            if Task.isCancelled { return .failure(.cancelled) }
            let outcome = await sendSingleRequest(
                cfg: cfg,
                apiKey: keys[idx],
                prompt: prompt,
                maxTokens: maxTokens,
                timeout: timeout
            )
            switch outcome {
            case .success(let text):
                rotatorLock.withLock { keyRotator.recordSuccess(index: idx, count: keys.count) }
                return .success(text)
            case .failure(let err):
                lastFailure = err
                if err.shouldRotateKey {
                    rotatorLock.withLock { keyRotator.advanceAfterFailure(index: idx, count: keys.count) }
                    continue
                }
                return .failure(err)
            }
        }
        return .failure(lastFailure)
    }

    private static func sendSingleRequest(
        cfg: AIConfig,
        apiKey: String,
        prompt: String,
        maxTokens: Int,
        timeout: TimeInterval
    ) async -> Result<String, AIRequestFailure> {
        if cfg.provider == "openai-compatible", let url = URL(string: cfg.baseURL) {
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            let body: [String: Any] = [
                "model": cfg.model,
                "messages": [["role": "user", "content": prompt]],
                "temperature": 0.2,
                "max_tokens": maxTokens,
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let failure = classifyHTTPFailure(response: response, data: data) {
                    return .failure(failure)
                }
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = json["choices"] as? [[String: Any]],
                      let msg = choices.first?["message"] as? [String: Any],
                      let content = msg["content"] as? String else {
                    return .failure(.badResponse)
                }
                return .success(content)
            } catch {
                return .failure(.network)
            }
        } else {
            let model = cfg.model.isEmpty ? defaultGeminiModel : cfg.model
            guard let url = AIKeyPool.geminiGenerateContentURL(model: model) else {
                return .failure(.badResponse)
            }
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: AIKeyPool.geminiHeaderName)
            var generationConfig: [String: Any] = [
                "temperature": 0.2,
                "maxOutputTokens": maxTokens,
                "responseMimeType": "application/json",
            ]
            // thinkingConfig is valid on gemini-2.5* but 400s on gemini-3.5-flash-lite.
            if model.hasPrefix("gemini-2.5") {
                generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
            }
            let body: [String: Any] = [
                "contents": [["parts": [["text": prompt]]]],
                "generationConfig": generationConfig,
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let failure = classifyHTTPFailure(response: response, data: data) {
                    return .failure(failure)
                }
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let candidates = json["candidates"] as? [[String: Any]],
                      let content = candidates.first?["content"] as? [String: Any],
                      let parts = content["parts"] as? [[String: Any]],
                      let text = parts.first?["text"] as? String else {
                    return .failure(.badResponse)
                }
                return .success(text)
            } catch {
                return .failure(.network)
            }
        }
    }

    /// Map provider HTTP errors to user-safe toasts. Never returns response bodies or keys.
    static func classifyHTTPFailure(response: URLResponse?, data: Data) -> AIRequestFailure? {
        guard let http = response as? HTTPURLResponse else { return .network }
        guard !(200...299).contains(http.statusCode) else { return nil }
        if http.statusCode == 401 || http.statusCode == 403 {
            return .keyRejected
        }
        var errStatus = ""
        var errMessage = ""
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any] {
            errStatus = ((err["status"] as? String) ?? "").uppercased()
            errMessage = ((err["message"] as? String) ?? "").lowercased()
            if http.statusCode == 404
                || errStatus == "NOT_FOUND"
                || errMessage.contains("no longer available")
                || errMessage.contains("not found") {
                return .modelUnavailable
            }
            if errStatus == "UNAUTHENTICATED" || errStatus == "PERMISSION_DENIED" {
                return .keyRejected
            }
        }
        if AIKeyPool.isQuotaError(statusCode: http.statusCode, status: errStatus, message: errMessage) {
            return .quotaExceeded
        }
        if http.statusCode == 404 {
            return .modelUnavailable
        }
        return .httpStatus(http.statusCode)
    }

    private static func parseStringArray(from raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            return arr
        }
        if let start = trimmed.firstIndex(of: "["),
           let end = trimmed.lastIndex(of: "]"),
           let data = String(trimmed[start...end]).data(using: .utf8),
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            return arr
        }
        return []
    }
}
