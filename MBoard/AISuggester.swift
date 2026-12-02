import AppKit
import Foundation

struct AIConfig: Codable {
    var enabled: Bool
    var provider: String      // "gemini" or "openai-compatible"
    var model: String         // e.g. "gemini-2.5-flash-lite"
    var apiKey: String
    var baseURL: String       // used when provider == "openai-compatible"
}

@MainActor
final class AISuggester {
    static let shared = AISuggester()

    let configURL: URL
    private var cache: [String: [String]] = [:]
    private var cacheOrder: [String] = []
    private var activeTask: Task<Void, Never>?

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
            model: "gemini-2.5-flash-lite",
            apiKey: "",
            baseURL: "https://api.openai.com/v1/chat/completions"
        )
        AIUserLearner.writePrivateJSON(template, to: configURL)
    }

    func loadConfig() -> AIConfig {
        ensureDefaultConfigFile()
        guard let data = try? Data(contentsOf: configURL),
              var cfg = try? JSONDecoder().decode(AIConfig.self, from: data) else {
            return AIConfig(enabled: false, provider: "gemini", model: "gemini-2.5-flash-lite", apiKey: "", baseURL: "")
        }
        // Keep local key file owner-only even if an older install wrote 0644.
        AIUserLearner.ensurePrivateFilePermissions(at: configURL)
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cfg.enabled && !key.isEmpty && !UserDefaults.standard.bool(forKey: "aiExplicitlyDisabled") {
            cfg.enabled = true
            saveConfig(cfg)
        }
        return cfg
    }

    func saveConfig(_ cfg: AIConfig) {
        AIUserLearner.writePrivateJSON(cfg, to: configURL)
    }

    var isReady: Bool {
        let cfg = loadConfig()
        return cfg.enabled && !cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func cancelPending() {
        activeTask?.cancel()
        activeTask = nil
    }

    /// One-shot rewrite: Friendly / Professional / Brief in a single API round-trip.
    /// Calls `onResult` with parsed variants, or `nil` on cancel / network / parse failure.
    func requestRewrite(
        maskedDraft: String,
        targetHint: String,
        styleContext: String?,
        maxTokens: Int = 400,
        timeout: TimeInterval = 8,
        onResult: @escaping (RewriteAxisVariants?) -> Void
    ) {
        cancelPending()
        let cfg = loadConfig()
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cfg.enabled, !key.isEmpty else {
            onResult(nil)
            return
        }

        activeTask = Task { @MainActor in
            let prompt = Self.rewritePrompt(
                maskedDraft: maskedDraft,
                targetHint: targetHint,
                styleContext: styleContext
            )
            let raw = await Self.requestRawText(
                cfg: cfg,
                apiKey: key,
                prompt: prompt,
                maxTokens: maxTokens,
                timeout: timeout
            )
            guard !Task.isCancelled else { return }
            guard let raw, let parsed = RewriteResponseParser.parse(raw) else {
                onResult(nil)
                return
            }
            onResult(parsed)
        }
    }

    private static func rewritePrompt(
        maskedDraft: String,
        targetHint: String,
        styleContext: String?
    ) -> String {
        let stylePart = styleContext.map { "\($0)\n" } ?? ""
        return """
        \(stylePart)Rewrite the user's chat draft for WhatsApp-style messaging.
        Target language HINT: \(targetHint) (heuristic only — not authoritative).
        Source may be Myanmar script, English, or Romanized Burmese; detect and set source_lang.
        Return ONLY JSON:
        {"friendly":"...","professional":"...","brief":"...","source_lang":"my"|"en"|"mixed"}
        Preserve placeholders like {N1}/{T1} exactly; include every source placeholder at least as often as in the draft; do not invent new placeholders.
        Masked {N#} values may be counts (people/items) — keep grammatical number after the placeholder.
        Keep meaning; no quotes/markdown; each value one message ready to send; variants must differ in tone/length.
        Respect Burmese register: Friendly ≈ casual spoken; Professional ≈ polite written chat; Brief ≈ minimal particles.
        Draft: \"\"\"\(maskedDraft)\"\"\"
        """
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
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cfg.enabled, !key.isEmpty, prefix.unicodeScalars.count >= 2 else { return }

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

            let words = await Self.fetchFromAPI(
                cfg: cfg,
                apiKey: key,
                prefix: prefix,
                previousWord: previousWord,
                language: language,
                userStyleContext: userStyleContext
            )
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
        apiKey: String,
        prefix: String,
        previousWord: String?,
        language: Language,
        userStyleContext: String?
    ) async -> [String] {
        let langName = (language == .burmese) ? "Burmese (Myanmar Unicode)" : "English"
        let stylePart = userStyleContext.map { "\($0) " } ?? ""
        let contextPart = previousWord.map { "Preceding word: \"\($0)\". " } ?? ""
        let prompt = "\(stylePart)\(contextPart)Suggest 3 natural \(langName) words or short 2-word phrases that start with the exact prefix \"\(prefix)\". Output ONLY a JSON array of strings, nothing else."
        guard let raw = await requestRawText(cfg: cfg, apiKey: apiKey, prompt: prompt, maxTokens: 60, timeout: 2.5) else {
            return []
        }
        return parseStringArray(from: raw)
    }

    static func requestRawText(
        cfg: AIConfig,
        apiKey: String,
        prompt: String,
        maxTokens: Int,
        timeout: TimeInterval
    ) async -> String? {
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
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any],
                  let content = msg["content"] as? String else { return nil }
            return content
        } else {
            let model = cfg.model.isEmpty ? "gemini-2.5-flash-lite" : cfg.model
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)") else {
                return nil
            }
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "contents": [["parts": [["text": prompt]]]],
                "generationConfig": [
                    "temperature": 0.2,
                    "maxOutputTokens": maxTokens,
                    "responseMimeType": "application/json",
                    "thinkingConfig": ["thinkingBudget": 0],
                ],
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let text = parts.first?["text"] as? String else { return nil }
            return text
        }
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
