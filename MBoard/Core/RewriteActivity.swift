import Foundation

/// Menu-bar keyboard ✦ badge while AI Rewrite (and later AI suggestions) is in flight.
/// Foundation-only so Linux `./run_tests.sh` can cover visibility / accent mapping.
enum RewriteActivity: Equatable {
    case idle
    case sending
    case success
    case failure
}

enum RewriteActivityBadge {
    /// Success / failure flash duration before returning to idle (StatusBar clears the timer).
    static let resultFlashSeconds: TimeInterval = 1.2

    /// AI suggestion requests shorter than this stay badge-free (phase-2 AISuggester).
    static let suggestionBadgeDelaySeconds: TimeInterval = 0.3

    /// Inactive input source never shows a badge; idle never shows one.
    static func shouldShow(activity: RewriteActivity, isActiveInputSource: Bool) -> Bool {
        isActiveInputSource && activity != .idle
    }

    /// Sending / success share the AI (row0) accent; failure uses system red via `.error`.
    /// Differentiate Without Colour still draws ✦ — colour is optional, the glyph is not.
    static func accentRole(for activity: RewriteActivity) -> AccentRole? {
        switch activity {
        case .idle:
            return nil
        case .sending, .success:
            return .ai
        case .failure:
            return .error
        }
    }

    /// Opacity for the ✦ overlay. Sending pulses when motion is allowed; otherwise static.
    static func badgeAlpha(
        activity: RewriteActivity,
        phase: Int,
        phaseCount: Int,
        animate: Bool
    ) -> Double {
        switch activity {
        case .idle:
            return 0
        case .success, .failure:
            return 1
        case .sending:
            guard animate, phaseCount > 0 else { return 1 }
            let t = Double(phase % phaseCount) / Double(phaseCount)
            // 0.55…1.0 soft pulse so Reduce Motion / animation-off keep a solid ✦.
            return 0.55 + 0.45 * (0.5 + 0.5 * sin(t * 2 * Double.pi))
        }
    }
}
