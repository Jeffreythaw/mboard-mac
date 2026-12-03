import Foundation

/// Shared accent axes for the colourful keyboard icon and CandidatesPanel tone hints.
/// Foundation-only so Linux `./run_tests.sh` can cover tone → role mapping.
enum AccentRole: Equatable {
    case row0, row1, row2
    case ai
    case error
    case confirm
}

enum ToneAccent {
    /// Friendly / Professional / Brief map to keyboard rows 0 / 1 / 2.
    /// Missing or unknown tone labels fall back to `.ai` (same as keyboard row 0).
    static func role(forToneLabel tone: String?) -> AccentRole {
        switch tone?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "friendly": return .row0
        case "professional": return .row1
        case "brief": return .row2
        default: return .ai
        }
    }

    /// Role for a candidate row: error / confirm win; else tone label; else AI badge → `.ai`.
    static func role(
        toneLabel: String?,
        isAI: Bool,
        isRewrite: Bool,
        isErrorRow: Bool,
        isConfirmRow: Bool
    ) -> AccentRole? {
        if isErrorRow { return .error }
        if isConfirmRow { return .confirm }
        if let toneLabel, !toneLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return role(forToneLabel: toneLabel)
        }
        if isAI || isRewrite { return .ai }
        return nil
    }
}
