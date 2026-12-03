import Foundation

/// Foundation-only helpers for Gemini header auth, multi-key config resolution,
/// quota-error detection, and automatic key rotation.
enum AIKeyPool {
    static let geminiHeaderName = "x-goog-api-key"

    /// Merge legacy `apiKey` and optional `apiKeys` array into an ordered, deduplicated
    /// list of non-empty trimmed keys.
    static func resolveKeys(apiKey: String, apiKeys: [String]?) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []

        func appendIfValid(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { return }
            seen.insert(trimmed)
            result.append(trimmed)
        }

        appendIfValid(apiKey)
        if let apiKeys {
            for k in apiKeys {
                appendIfValid(k)
            }
        }
        return result
    }

    /// Build the Gemini `generateContent` endpoint URL without embedding the API key
    /// in the query string (the key must be passed in `x-goog-api-key`).
    static func geminiGenerateContentURL(model: String) -> URL? {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(trimmed):generateContent")
    }

    /// Returns true when an HTTP response indicates rate limiting or quota exhaustion.
    static func isQuotaError(statusCode: Int, status: String = "", message: String = "") -> Bool {
        if statusCode == 429 { return true }
        let upperStatus = status.uppercased()
        if upperStatus == "RESOURCE_EXHAUSTED" { return true }
        let lowerMsg = message.lowercased()
        if lowerMsg.contains("quota") || lowerMsg.contains("rate limit") || lowerMsg.contains("resource exhausted") {
            return true
        }
        return false
    }
}

/// Tracks the active key index and rotates across available keys on quota/auth failure.
struct AIKeyRotator {
    private(set) var activeIndex: Int = 0

    /// Candidate indices to try for the next request, starting from `activeIndex`
    /// and wrapping around so each key is tried at most once per request.
    func orderedIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let start = ((activeIndex % count) + count) % count
        return (0..<count).map { (start + $0) % count }
    }

    mutating func recordSuccess(index: Int, count: Int) {
        guard count > 0 else { activeIndex = 0; return }
        activeIndex = ((index % count) + count) % count
    }

    mutating func advanceAfterFailure(index: Int, count: Int) {
        guard count > 0 else { activeIndex = 0; return }
        activeIndex = (index + 1) % count
    }
}
