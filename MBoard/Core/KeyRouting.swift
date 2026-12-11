import Foundation

/// Foundation-only key-routing decisions for `MBoardInputController.handle`.
/// The controller asks these small pure functions what a key means, then performs the
/// side effects. Keeping the decisions here lets them run in Linux-friendly tests.
/// Key codes are Carbon `kVK_*` values (HIToolbox Events.h).
enum KeyRouting {
    enum Key {
        static let returnKey = 36
        static let tab = 48
        static let space = 49
        static let delete = 51
        static let escape = 53
        static let keypadEnter = 76
        static let home = 115
        static let pageUp = 116
        static let end = 119
        static let pageDown = 121
        static let leftArrow = 123
        static let rightArrow = 124
        static let downArrow = 125
        static let upArrow = 126
        static let ansi1 = 18
        static let ansi2 = 19
        static let ansi3 = 20
        static let ansiP = 35
    }

    struct Modifiers: Equatable {
        var command = false
        var control = false
        var option = false
        var shift = false

        static let none = Modifiers()
        var isPlain: Bool { !command && !control && !option && !shift }
        /// ⌘ / ⌃ / ⌥ chords go to the host app (after committing composition).
        var hasCommandControlOrOption: Bool { command || control || option }
    }

    // MARK: Auto Grammar suggestion row

    enum AutoGrammarRowAction: Equatable {
        /// Plain Tab: accept if the host still shows the original sentence, else dismiss and pass Tab on.
        case tryAccept
        /// Esc: dismiss and swallow the key.
        case dismissAndConsume
        /// Any other key: dismiss, then process the key normally. Enter is never an accept key.
        case dismissAndContinue
    }

    static func autoGrammarRowAction(keyCode: Int, modifiers: Modifiers) -> AutoGrammarRowAction {
        if keyCode == Key.tab && modifiers.isPlain { return .tryAccept }
        if keyCode == Key.escape { return .dismissAndConsume }
        return .dismissAndContinue
    }

    // MARK: Global shortcuts

    /// ⇧Space toggles MM ↔ EN (no ⌘ / ⌃ / ⌥).
    static func isLanguageToggle(keyCode: Int, modifiers: Modifiers) -> Bool {
        keyCode == Key.space && modifiers.shift
            && !modifiers.command && !modifiers.control && !modifiers.option
    }

    /// ⌃⌥P host probe (Debug builds only; the caller gates on `#if DEBUG`).
    static func isHostProbe(keyCode: Int, modifiers: Modifiers) -> Bool {
        keyCode == Key.ansiP && modifiers.control && modifiers.option
            && !modifiers.command && !modifiers.shift
    }

    // MARK: Candidate popup

    enum CandidateAction: Equatable {
        case moveSelection(Int)
        /// Tab: accept the highlighted / first candidate if there is one.
        case acceptTab
        /// Return / keypad Enter: accept only an explicit ↑/↓ selection (plain Enter is not hijacked).
        case acceptExplicit
        case dismiss
        /// 1 / 2 / 3 while a rewrite session is showing.
        case acceptRewriteDigit(Int)
        /// Anything else: let normal typing handle it (an open rewrite session is cancelled).
        case other
        /// 1 / 2 / 3 outside a rewrite session: type the digit, leave any session alone.
        case passThrough
    }

    static func candidateAction(keyCode: Int, isRewriteSession: Bool) -> CandidateAction {
        switch keyCode {
        case Key.downArrow: return .moveSelection(1)
        case Key.upArrow: return .moveSelection(-1)
        case Key.tab: return .acceptTab
        case Key.returnKey, Key.keypadEnter: return .acceptExplicit
        case Key.escape: return .dismiss
        case Key.ansi1, Key.ansi2, Key.ansi3:
            guard isRewriteSession else { return .passThrough }
            return .acceptRewriteDigit(keyCode == Key.ansi1 ? 1 : (keyCode == Key.ansi2 ? 2 : 3))
        default: return .other
        }
    }

    /// Keys that change text (not navigation / Return / Tab / Esc). Restarts the Auto Grammar idle timer.
    static func isTextEditingKey(_ keyCode: Int) -> Bool {
        switch keyCode {
        case Key.returnKey, Key.keypadEnter, Key.tab, Key.escape,
             Key.leftArrow, Key.rightArrow, Key.upArrow, Key.downArrow,
             Key.home, Key.end, Key.pageUp, Key.pageDown:
            return false
        default:
            return true
        }
    }
}
