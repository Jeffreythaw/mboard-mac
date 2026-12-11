import Foundation
#if canImport(Carbon)
import Carbon
#endif

@main struct KeyRoutingTests {
    static func main() {
        typealias K = KeyRouting.Key
        typealias M = KeyRouting.Modifiers
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }

        // Auto Grammar row
        check("AG plain Tab tries accept", KeyRouting.autoGrammarRowAction(keyCode: K.tab, modifiers: .none) == .tryAccept)
        check("AG ⇧Tab is not accept", KeyRouting.autoGrammarRowAction(keyCode: K.tab, modifiers: M(shift: true)) == .dismissAndContinue)
        check("AG Esc consumes", KeyRouting.autoGrammarRowAction(keyCode: K.escape, modifiers: .none) == .dismissAndConsume)
        check("AG Enter never accepts", KeyRouting.autoGrammarRowAction(keyCode: K.returnKey, modifiers: .none) == .dismissAndContinue)
        check("AG letter continues", KeyRouting.autoGrammarRowAction(keyCode: 0, modifiers: .none) == .dismissAndContinue)

        // Language toggle
        check("⇧Space toggles", KeyRouting.isLanguageToggle(keyCode: K.space, modifiers: M(shift: true)))
        check("Space alone no toggle", !KeyRouting.isLanguageToggle(keyCode: K.space, modifiers: .none))
        check("⌃⇧Space no toggle", !KeyRouting.isLanguageToggle(keyCode: K.space, modifiers: M(control: true, shift: true)))
        check("⌘⇧Space no toggle", !KeyRouting.isLanguageToggle(keyCode: K.space, modifiers: M(command: true, shift: true)))

        // Host probe
        check("⌃⌥P probe", KeyRouting.isHostProbe(keyCode: K.ansiP, modifiers: M(control: true, option: true)))
        check("⌃⌥⇧P not probe", !KeyRouting.isHostProbe(keyCode: K.ansiP, modifiers: M(control: true, option: true, shift: true)))
        check("⌃P not probe", !KeyRouting.isHostProbe(keyCode: K.ansiP, modifiers: M(control: true)))

        // Modifier pass-through
        check("⌘ passes through", M(command: true).hasCommandControlOrOption)
        check("⇧ alone does not", !M(shift: true).hasCommandControlOrOption)

        // Candidate popup
        check("↓ moves +1", KeyRouting.candidateAction(keyCode: K.downArrow, isRewriteSession: false) == .moveSelection(1))
        check("↑ moves -1", KeyRouting.candidateAction(keyCode: K.upArrow, isRewriteSession: false) == .moveSelection(-1))
        check("Tab accepts", KeyRouting.candidateAction(keyCode: K.tab, isRewriteSession: false) == .acceptTab)
        check("Return explicit only", KeyRouting.candidateAction(keyCode: K.returnKey, isRewriteSession: false) == .acceptExplicit)
        check("keypad Enter explicit only", KeyRouting.candidateAction(keyCode: K.keypadEnter, isRewriteSession: false) == .acceptExplicit)
        check("Esc dismisses", KeyRouting.candidateAction(keyCode: K.escape, isRewriteSession: false) == .dismiss)
        check("2 in rewrite picks 2", KeyRouting.candidateAction(keyCode: K.ansi2, isRewriteSession: true) == .acceptRewriteDigit(2))
        check("3 in rewrite picks 3", KeyRouting.candidateAction(keyCode: K.ansi3, isRewriteSession: true) == .acceptRewriteDigit(3))
        check("1 outside rewrite types", KeyRouting.candidateAction(keyCode: K.ansi1, isRewriteSession: false) == .passThrough)
        check("letter is other", KeyRouting.candidateAction(keyCode: 0, isRewriteSession: true) == .other)

        // Text-editing keys
        check("letter edits", KeyRouting.isTextEditingKey(0))
        check("Delete edits", KeyRouting.isTextEditingKey(K.delete))
        for k in [K.returnKey, K.tab, K.escape, K.leftArrow, K.rightArrow, K.upArrow, K.downArrow, K.home, K.end, K.pageUp, K.pageDown, K.keypadEnter] {
            check("nav key \(k) not editing", !KeyRouting.isTextEditingKey(k))
        }

        #if canImport(Carbon)
        // Our constants must match Carbon's kVK_* values.
        let pairs: [(String, Int, Int)] = [
            ("Return", K.returnKey, kVK_Return), ("Tab", K.tab, kVK_Tab), ("Space", K.space, kVK_Space),
            ("Delete", K.delete, kVK_Delete), ("Escape", K.escape, kVK_Escape), ("KeypadEnter", K.keypadEnter, kVK_ANSI_KeypadEnter),
            ("Home", K.home, kVK_Home), ("PageUp", K.pageUp, kVK_PageUp), ("End", K.end, kVK_End), ("PageDown", K.pageDown, kVK_PageDown),
            ("Left", K.leftArrow, kVK_LeftArrow), ("Right", K.rightArrow, kVK_RightArrow), ("Down", K.downArrow, kVK_DownArrow),
            ("Up", K.upArrow, kVK_UpArrow), ("1", K.ansi1, kVK_ANSI_1), ("2", K.ansi2, kVK_ANSI_2), ("3", K.ansi3, kVK_ANSI_3),
            ("P", K.ansiP, kVK_ANSI_P),
        ]
        for (name, ours, carbon) in pairs {
            check("kVK \(name) matches Carbon", ours == carbon, "\(ours) vs \(carbon)")
        }
        #endif

        precondition(fails == 0, "\(fails) key routing test(s) failed")
        print("All key routing tests passed")
    }
}
