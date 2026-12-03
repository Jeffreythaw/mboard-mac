import Foundation

/// Pure timing / glow helpers for the menu-bar keyboard icon (Prompt 7).
/// AppKit StatusBarController owns the Timer; this stays Foundation-only for Linux tests.
enum KeyboardIconAnimation {
    /// Seconds without `pulseTyping` before the icon freezes on frame 0.
    static let idleTimeout: TimeInterval = 10

    /// Cap phase advances from `pulseTyping` (~14 Hz).
    static let maxAdvanceHz: Double = 14

    static var minAdvanceInterval: TimeInterval { 1.0 / maxAdvanceHz }

    /// Sliding window used to estimate recent typing rate for glow.
    static let rateWindow: TimeInterval = 1.0

    /// Whether enough time has passed since the last phase advance.
    static func shouldAdvance(now: Date, lastAdvance: Date) -> Bool {
        now.timeIntervalSince(lastAdvance) >= minAdvanceInterval
    }

    /// Count pulses whose timestamps fall inside `[now - rateWindow, now]`.
    static func pulseCount(in timestamps: [Date], now: Date) -> Int {
        let cutoff = now.addingTimeInterval(-rateWindow)
        return timestamps.reduce(0) { count, t in
            count + (t >= cutoff && t <= now ? 1 : 0)
        }
    }

    /// Glow alpha for the pressed-key halo, scaled by recent typing rate and clamped.
    /// Resting (no recent pulses) → `restingGlow`; saturated near maxAdvanceHz → `1.0`.
    static func glowAlpha(
        pulseCountInWindow: Int,
        resting: Double = 0.35,
        peak: Double = 1.0
    ) -> Double {
        let span = max(0, peak - resting)
        // Treat ~10 pulses/s as "full" so normal typing saturates without needing every 14 Hz slot.
        let t = min(1.0, max(0.0, Double(pulseCountInWindow) / 10.0))
        return resting + span * t
    }

    /// Drop timestamps older than the rate window (keeps the array bounded).
    static func prunedTimestamps(_ timestamps: [Date], now: Date) -> [Date] {
        let cutoff = now.addingTimeInterval(-rateWindow)
        return timestamps.filter { $0 >= cutoff }
    }
}
