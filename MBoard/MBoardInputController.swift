import AppKit
import Carbon
import InputMethodKit

@MainActor
@objc(MBoardInputController)
final class MBoardInputController: IMKInputController {
    private static let suggestionsPrefKey = "wordSuggestionsEnabled"
    /// Keys in Info.plist `ComponentInputModeDict` — drive the system Input menu M/E icons.
    private static let burmeseModeID = "com.jeffreythaw.inputmethod.MBoard.Burmese"
    private static let englishModeID = "com.jeffreythaw.inputmethod.MBoard.English"
    private let notFoundRange = NSRange(location: NSNotFound, length: 0)

    private var activeLanguage: Language {
        get { StatusBarController.shared.currentLanguage }
        set { StatusBarController.shared.setLanguage(newValue) }
    }
    private var oneWordEnglish = false
    private var excelMarkedEnglish = false
    private var excelFormula = false
    private var typingEnglish: Bool { activeLanguage == .english || oneWordEnglish }
    private var hostID: String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
    private var privateInput: Bool { InputPrivacy.blocked }
    private var undoMyanmar: (original: String, fixed: String, location: Int)?
    private var pendingDelete: (word: String, start: Int)?
    private var composition = BurmeseComposition()
    private var committedWordPrefix = ""
    private var englishWord = ""
    private var previousCompletedWord: String?
    /// Word committed before `previousCompletedWord` (MM/EN trigram phrase chains, U4 / U4-EN).
    private var antecedentCompletedWord: String?
    private var englishGeneration = 0

    private weak var lastClient: (IMKTextInput & NSObjectProtocol)?
    private var learnedBurmese: [String] = []
    private var learnedEnglish: [String] = []
    /// Last word-level autocorrection; an immediate Backspace restores the typed word.
    private var autocorrectUndo: EnglishAutocorrectUndo?
    /// Words the user reverted this session: never autocorrect them again.
    private var autocorrectRejected: Set<String> = []
    /// Intentional spellings from `LearnedWords.Ranking.personalCase` (EN only).
    private var learnedEnglishCase: [String: String] = [:]
    /// Is the English word being typed part of an email / URL / path? (no suggestions there)
    private var englishTokenContext = EnglishTokenContext()

    private var suggestionsEnabled: Bool {
        if privateInput || excelFormula { return false }
        if UserDefaults.standard.object(forKey: Self.suggestionsPrefKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: Self.suggestionsPrefKey)
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        // Mouse downs too: a click in the text (moving the caret, starting a selection, picking
        // an autofill entry) must close the suggestion popup and commit composing Burmese.
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        return Int(mask.rawValue)
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        let inputClient = sender as? (IMKTextInput & NSObjectProtocol)
        inputClient?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.US")
        lastClient = inputClient
        // Focus change invalidates any in-flight rewrite / pending undo slot (MVP-0 cancels).
        RewriteController.shared.cancel()
        AutoGrammarController.shared.noteFocus(
            bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        )
        refreshLearnedWords()
        bindCandidateClick()
        bindStatusBar()
        StatusBarController.shared.setActiveInputSource(true)
        // Sync in-app MM/EN *from* the system-selected mode. Never TISSelect here:
        // PR #17's activate→TISSelect(activeLanguage) fought the user's choice and
        // made Myanmar unreachable once StatusBar still held .english (parent IM is
        // non-selectable; only .Burmese / .English modes can become CURRENT).
        // When CURRENT is the parent, prefer HIToolbox's selected Input Mode so we
        // do not treat parent-as-Burmese and fight an English mode selection.
        if let mode = resolvedInputModeID(), let lang = language(forModeID: mode) {
            StatusBarController.shared.setLanguage(lang)
        } else {
            StatusBarController.shared.setLanguage(activeLanguage)
            // IMK-only adopt when TIS did not hand us a mode (no TIS yank).
            inputClient?.selectMode(modeID(for: activeLanguage))
        }
    }

    override func deactivateServer(_ sender: Any!) {
        AISuggester.shared.cancelPending()
        RewriteController.shared.cancel()
        AutoGrammarController.shared.cancelAll()
        if let client = (sender as? (IMKTextInput & NSObjectProtocol)) ?? lastClient {
            commitPending(to: client)
        }
        resetBuffers(keepPreviousWord: false)
        CandidatesPanel.shared.hide()
        StatusBarController.shared.setActiveInputSource(false)
        excelFormula = false
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) {
        // Excel can request a commit on every unmarked key. Temporary English
        // has no marked text and must survive these callbacks just like English mode.
        if excelMarkedEnglish, let client = (sender as? (IMKTextInput & NSObjectProtocol)) ?? lastClient {
            commitPending(to: client)
            CandidatesPanel.shared.hide()
        } else if !typingEnglish {
            AISuggester.shared.cancelPending()
            if let client = (sender as? (IMKTextInput & NSObjectProtocol)) ?? lastClient {
                commitPending(to: client)
            }
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
        }
    }

    /// System Input menu / Caps Lock mode switch → sync in-app MM/EN language.
    override func setValue(_ value: Any!, forTag tag: Int, client sender: Any!) {
        super.setValue(value, forTag: tag, client: sender)
        guard tag == kTextServiceInputModePropertyTag,
              let mode = value as? String else { return }
        applySystemInputMode(mode, client: sender as? (IMKTextInput & NSObjectProtocol))
    }

    static func isExcelFormula(previous: Bool, selection: NSRange, typingEquals: Bool,
                               readFirst: () -> String?) -> Bool {
        if selection.location == 0 {
            if typingEquals { return true }
            // Replacing the whole cell starts a fresh entry.
            return selection.length == 0 && previous && readFirst() == "="
        }
        if selection.location == NSNotFound { return previous || typingEquals }
        guard let first = readFirst(), !first.isEmpty else { return previous }
        return first == "="
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? (IMKTextInput & NSObjectProtocol) else {
            return false
        }
        if IsSecureEventInputEnabled() || hostID == "com.jeffreythaw.inputmethod.MBoard" {
            dropPendingSuggestionWork()
            RewriteController.shared.cancel()
            AutoGrammarController.shared.cancelAll()
            composition = BurmeseComposition()
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            return false
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            excelFormula = false
            handleMouseDown(client: client)
            return false  // never swallow the click: the host moves the caret / selects
        case .keyDown:
            break
        default:
            return false
        }
        lastClient = client
        bindCandidateClick()
        CandidatesPanel.shared.noteKeyTyped()

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = Int(event.keyCode)

        if privateInput {
            dropPendingSuggestionWork()
            RewriteController.shared.cancel()
            AutoGrammarController.shared.cancelAll()
            CandidatesPanel.shared.hide()
            resetBuffers(keepPreviousWord: false)
            // Retain ordinary Myanmar composition in excluded editors without learning.
            if activeLanguage == .burmese && flags.intersection([.command,.option,.control]).isEmpty
                && !(keyCode == kVK_Space && flags.contains(.shift)) {
                return handleBurmeseKey(event: event, keyCode: keyCode, flags: flags, client: client)
            }
            if keyCode != kVK_Space || !flags.contains(.shift) || !flags.intersection([.command,.option,.control]).isEmpty {
                commitPending(to: client)
                return false
            }
        }
        // Excel owns formula input, including its completion list and Tab key.
        // Read only the leading character, never copy the formula into MBoard.
        let excel = (client.bundleIdentifier() ?? hostID).lowercased() == "com.microsoft.excel"
        if excel && !privateInput {
            let equals = event.characters == "=" && flags.intersection([.command, .option, .control]).isEmpty
            excelFormula = Self.isExcelFormula(previous: excelFormula, selection: client.selectedRange(),
                                               typingEquals: equals) {
                client.attributedSubstring(from: NSRange(location: 0, length: 1))?.string
            }
            if excelFormula {
                if !composition.isEmpty || excelMarkedEnglish { commitPending(to: client) }
                dropPendingSuggestionWork()
                resetBuffers(keepPreviousWord: false)
                CandidatesPanel.shared.hide()
                if [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape].contains(keyCode) {
                    excelFormula = false
                }
                return false
            }
        } else {
            excelFormula = false
        }
        if let pending = pendingDelete {
            pendingDelete = nil
            committedWordPrefix = TypingOptions.reconciledPrefix(pending.word, start: pending.start, selection: client.selectedRange()) {
                client.attributedSubstring(from: $0)?.string
            }
        }
        if let undo = undoMyanmar {
            undoMyanmar = nil
            if keyCode == kVK_Delete, flags.intersection([.command,.control,.option,.shift]).isEmpty,
               let range = verified(undo.fixed, client), range.location == undo.location {
                client.insertText(undo.original, replacementRange: range)
                resetBuffers(keepPreviousWord: false)
                CandidatesPanel.shared.hide()
                return true
            }
        }

        // Auto Grammar row: Tab accepts (only if the host still shows the original sentence
        // with the caret at its end), Esc dismisses, any other key dismisses and is processed
        // normally. Enter is NOT an accept key (it would send chat messages).
        let auto = AutoGrammarController.shared
        // "Grammar fixed · ⌃⌥Z to undo" notice: any key closes it and is processed normally.
        if auto.isShowingNotice {
            auto.hideNotice()
        }
        // Undo the last automatic correction (default ⌃⌥Z) while its text is untouched.
        if auto.canUndo, matchesUndoHotkey(flags: flags, keyCode: keyCode, event: event) {
            auto.noteKeystroke()
            auto.undo(client: client)
            return true
        }
        if auto.isShowingSuggestion {
            let plain = !flags.contains(.command) && !flags.contains(.control)
                && !flags.contains(.option) && !flags.contains(.shift)
            if keyCode == kVK_Tab && plain {
                if auto.canAcceptNow(client: client) {
                    auto.noteKeystroke()
                    auto.accept(client: client)
                    return true
                }
                auto.dismiss()
                // Fall through: Tab reaches the host untouched.
            } else if keyCode == kVK_Escape {
                auto.noteKeystroke()
                auto.dismiss()
                return true
            } else {
                auto.dismiss()
            }
        }
        // Any keystroke makes a pending idle timer / in-flight request stale.
        auto.noteKeystroke()

        // AI Rewrite hotkey (default ⌃⌥R) — intercept before generic modifier pass-through.
        if matchesRewriteHotkey(flags: flags, keyCode: keyCode, event: event) {
            invokeAIRewrite(client: client, localRewrite: true)
            return true
        }

        if activeLanguage == .burmese, keyCode == kVK_Space,
           flags.intersection([.command, .option, .shift, .control]) == [.option, .shift],
           TypingOptions.enabled("mixedTyping") {
            if event.isARepeat { return true }
            commitPending(to: client)
            let start = !oneWordEnglish
            resetBuffers(keepPreviousWord: false)
            oneWordEnglish = start
            dropPendingSuggestionWork()
            CandidatesPanel.shared.hide()
            return true
        }
        if keyCode == kVK_ANSI_L, !event.isARepeat,
           flags.intersection([.command, .option, .control, .shift]) == [.control, .option] {
            invokeAIRewrite(client: client, localTranslation: true)
            return true
        }
        if TypingOptions.enabled("writingCommands"),
           flags.intersection([.command, .option, .control, .shift]) == [.control, .option],
           let command = [kVK_ANSI_T: WritingCommand.translate, kVK_ANSI_P: .professional,
                          kVK_ANSI_W: .chat, kVK_ANSI_E: .email, kVK_ANSI_S: .shorten][keyCode] {
            invokeAIRewrite(client: client, command: command)
            return true
        }
        // Shift + Space quick language switch between English and မြန်မာ
        if keyCode == kVK_Space && flags.contains(.shift) && !flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) {
            AISuggester.shared.cancelPending()
            RewriteController.shared.cancel()
            commitPending(to: client)
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            let next: Language = (activeLanguage == .burmese) ? .english : .burmese
            activeLanguage = next
            StatusBarController.shared.setLanguage(next)
            // Ask TSM to select the matching input mode so the system Input menu icon flips M ↔ E.
            selectSystemInputMode(for: next, client: client)
            return true
        }

        // Week-1 host-matrix spike probe (⌃⌥P). Logs IMK selection/substring/replace — no rewrite/API.
        if keyCode == kVK_ANSI_P || (keyCode == kVK_ANSI_H && TypingOptions.enabled("writingCommands")),
           flags.contains(.control),
           flags.contains(.option),
           !flags.contains(.command),
           !flags.contains(.shift) {
            HostProbe.run(
                client: client,
                compositionMarkedLength: (displayText(composition.text) as NSString).length,
                englishWord: englishWord
            )
            return true
        }

        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            AISuggester.shared.cancelPending()
            // Don't cancel Tier B clipboard wait on unrelated modifiers while awaiting Copy.
            if !RewriteController.shared.isActive {
                CandidatesPanel.shared.hide()
            }
            commitPending(to: client)
            resetBuffers(keepPreviousWord: false)
            return false
        }

        StatusBarController.shared.pulseTyping()

        // AI Writing panel (Improve / Translate / Adjust Tone / Reply) takes the keys while open.
        if WritingToolsPanel.shared.isShowing {
            if WritingToolsPanel.shared.handleKey(Int(keyCode), characters: event.charactersIgnoringModifiers) {
                return true
            }
            // Any other key closes the panel and types as usual.
            WritingToolsPanel.shared.close()
        }

        // Shared candidate popup navigation (↑ / ↓ / Tab / Enter / Esc) + rewrite modal digits
        if CandidatesPanel.shared.isShowing {
            switch keyCode {
            case kVK_LeftArrow where RewriteController.shared.canReopenWritingPanel:
                RewriteController.shared.reopenWritingPanel()
                return true
            case kVK_DownArrow:
                CandidatesPanel.shared.moveSelection(1)
                return true
            case kVK_UpArrow:
                CandidatesPanel.shared.moveSelection(-1)
                return true
            case kVK_Tab:
                if let chosen = CandidatesPanel.shared.acceptTabCandidate() {
                    applyCompletion(chosen, to: client)
                    return true
                }
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if let chosen = CandidatesPanel.shared.acceptExplicitSelection() {
                    applyCompletion(chosen, to: client)
                    return true
                }
            case kVK_Escape:
                invalidatePendingEnglishCandidates()
                CandidatesPanel.shared.dismissUntilNextKey()
                if RewriteController.shared.isActive {
                    RewriteController.shared.cancel()
                }
                CandidatesPanel.shared.hide()
                return true
            case kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3:
                if CandidatesPanel.shared.isShowingRewriteSession {
                    let digit = (keyCode == kVK_ANSI_1) ? 1 : (keyCode == kVK_ANSI_2 ? 2 : 3)
                    if let chosen = CandidatesPanel.shared.acceptRewriteDigit(digit) {
                        applyCompletion(chosen, to: client)
                        return true
                    }
                    return true
                }
            default:
                // Typing away dismisses an open rewrite session (draft unchanged until accept).
                if RewriteController.shared.isActive {
                    RewriteController.shared.cancel()
                    CandidatesPanel.shared.hide()
                }
                break
            }
        } else if RewriteController.shared.isActive {
            // Panel already hidden but session still active (e.g. clipboard poll) — Esc handled above;
            // other printable input cancels.
            RewriteController.shared.cancel()
        }

        // Auto Grammar: restart the idle timer on every text-editing key.
        if Self.isTextEditingKey(keyCode) {
            scheduleAutoGrammar(for: client)
        }

        if oneWordEnglish, excel {
            // Keep the whole term in the IME. Passing the first letter through
            // lets Excel restart its editor, losing the temporary mode.
            if keyCode == kVK_Delete, excelMarkedEnglish, !englishWord.isEmpty {
                englishWord.removeLast()
                englishTokenContext.reset()
                englishTokenContext.typed(englishWord)
                excelMarkedEnglish = !englishWord.isEmpty
                setMarked(englishWord, in: client)
                scheduleEnglishCandidates(for: client)
                return true
            }
            if let text = event.characters, text.count == 1, let ch = text.first,
               ch.isASCII && (ch.isLetter || ch.isNumber || "-_".contains(ch)) {
                englishTokenContext.typed(ch)
                englishWord.append(ch)
                excelMarkedEnglish = true
                setMarked(englishWord, in: client)
                scheduleEnglishCandidates(for: client)
                return true
            }
            if excelMarkedEnglish { commitPending(to: client) }
        }
        if typingEnglish {
            let handled = handleEnglishKey(event: event, keyCode: keyCode, client: client)
            if oneWordEnglish && [kVK_Space,kVK_Return,kVK_ANSI_KeypadEnter,kVK_Escape].contains(keyCode) {
                resetBuffers(keepPreviousWord: false)
                CandidatesPanel.shared.hide()
            }
            return handled
        } else {
            return handleBurmeseKey(event: event, keyCode: keyCode, flags: flags, client: client)
        }
    }

    /// A click inside the client's text: the caret or selection is about to move under us, so
    /// everything tied to the old caret is stale. Keep an active AI Rewrite session (Tier B asks
    /// the user to select + copy with the mouse).
    private func handleMouseDown(client: IMKTextInput & NSObjectProtocol) {
        lastClient = client
        if activeLanguage == .burmese {
            commitPending(to: client)
        }
        resetBuffers(keepPreviousWord: false)
        dropPendingSuggestionWork()
        guard !RewriteController.shared.isActive else { return }
        CandidatesPanel.shared.dismissUntilNextKey()
    }

    /// Stop every in-flight path that could repaint the popup (EN ranking / AI completions /
    /// arithmetic / Auto Grammar idle timer + its suggestion row).
    private func dropPendingSuggestionWork() {
        AISuggester.shared.cancelPending()
        englishGeneration &+= 1
        autocorrectUndo = nil
        let auto = AutoGrammarController.shared
        auto.noteKeystroke()
        auto.dismiss(countAsDismissed: false)
        auto.hideNotice()
    }

    /// Keys that change text (not navigation / Return / Tab / Esc).
    private static func isTextEditingKey(_ keyCode: Int) -> Bool {
        switch keyCode {
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape,
             kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            return false
        default:
            return true
        }
    }

    private func matchesUndoHotkey(flags: NSEvent.ModifierFlags, keyCode: Int, event: NSEvent) -> Bool {
        let binding = RewriteStore.shared.undoBinding()
        var present = Set<String>()
        if flags.contains(.control) { present.insert("control") }
        if flags.contains(.option) { present.insert("option") }
        if flags.contains(.shift) { present.insert("shift") }
        if flags.contains(.command) { present.insert("command") }
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        let key: String
        if keyCode == kVK_ANSI_Z { key = "z" }
        else if chars.count == 1 { key = chars }
        else { return false }
        return binding.matches(flags: present, key: key)
    }

    // MARK: - English Mode

    private func handleEnglishKey(
        event: NSEvent,
        keyCode: Int,
        client: IMKTextInput & NSObjectProtocol
    ) -> Bool {
        AISuggester.shared.cancelPending()

        // Backspace right after an autocorrection puts the typed word back (like macOS).
        let undo = autocorrectUndo
        autocorrectUndo = nil
        if keyCode == kVK_Delete, let undo, revertAutocorrect(undo, client: client) {
            return true
        }

        if keyCode == kVK_Delete {
            if !englishWord.isEmpty {
                englishWord.removeLast()
                scheduleEnglishCandidates(for: client)
            } else {
                clearPreviousWordContext()
                englishTokenContext.reset()
                CandidatesPanel.shared.hide()
            }
            return false
        }

        switch keyCode {
        case kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Tab, kVK_Escape:
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            return false
        case kVK_Space:
            let wasTechnical = englishTokenContext.isTechnical
            autocorrectEnglishWord(client: client)
            finalizeTypedEnglishWord()
            englishTokenContext.reset()
            if wasTechnical {
                // No "next word" guesses after an email / URL.
                clearPreviousWordContext()
                CandidatesPanel.shared.hide()
            } else {
                scheduleEnglishNextWordCandidates(for: client)
            }
            return false
        case kVK_Return, kVK_ANSI_KeypadEnter:
            autocorrectEnglishWord(client: client)
            finalizeTypedEnglishWord()
            englishTokenContext.reset()
            clearPreviousWordContext()
            CandidatesPanel.shared.hide()
            return false
        default:
            break
        }

        guard let chars = event.characters, chars.count == 1, let ch = chars.first else {
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            return false
        }
        englishTokenContext.typed(ch)

        if EnglishToken.part(ch) {
            if englishWord.isEmpty && (ch == "'" || ch == "’") {
                CandidatesPanel.shared.hide()
                return false
            }
            englishWord.append(ch)
            scheduleEnglishCandidates(for: client)
        } else {
            if ".,!?;:)\"".contains(ch) {
                autocorrectEnglishWord(client: client)
            }
            finalizeTypedEnglishWord()
            clearPreviousWordContext()
            CandidatesPanel.shared.hide()
            // Host inserts the character after we return false; probe once `=` lands.
            if ch == "=" {
                scheduleArithmeticCandidates(for: client)
            }
        }
        return false
    }

    /// Word-level autocorrect when a word is finished (space, Return, punctuation). The host has
    /// already inserted the word; the separator is inserted after we return false. Replaces the
    /// word only when the host still shows exactly it right before the caret.
    private func autocorrectEnglishWord(client: IMKTextInput & NSObjectProtocol) {
        guard !TypingOptions.excluded(hostID, list: TypingOptions.text("noCorrection", default: "com.microsoft.VSCode")),
              !TypingOptions.protects(englishWord), EnglishAutocorrect.isEnabled, !englishWord.isEmpty, !IsSecureEventInputEnabled(),
              !englishTokenContext.isTechnical else { return }
        let typed = englishWord
        let learned = Set(learnedEnglish.map { $0.lowercased() })
        guard let fixed = EnglishAutocorrect.correction(
            for: typed,
            isRejected: { [autocorrectRejected] w in autocorrectRejected.contains(w) },
            isKnownWord: { learned.contains($0.lowercased()) },
            spellGuess: { SmartSuggester.shared.englishAutocorrectGuess(for: $0) }
        ), fixed != typed else { return }

        let sel = client.selectedRange()
        let len = (typed as NSString).length
        guard sel.location != NSNotFound, sel.length == 0, sel.location >= len else { return }
        let range = NSRange(location: sel.location - len, length: len)
        guard client.attributedSubstring(from: range)?.string == typed else { return }
        if range.location > 0,
           let before = client.attributedSubstring(from: NSRange(location: range.location - 1, length: 1))?.string,
           let c = before.first, c.isLetter || c.isNumber || "@./\\:_#~".contains(c) {
            return  // not a whole word in the host (we missed the start, or it is an email / URL)
        }
        client.insertText(fixed, replacementRange: range)
        englishWord = fixed
        autocorrectUndo = EnglishAutocorrectUndo(original: typed, corrected: fixed, location: range.location)
    }

    /// Backspace straight after an autocorrection: restore the typed word (and drop the
    /// separator, as the Backspace would have). Returns false if the host text no longer matches.
    private func revertAutocorrect(_ undo: EnglishAutocorrectUndo, client: IMKTextInput & NSObjectProtocol) -> Bool {
        let sel = client.selectedRange()
        let correctedLen = (undo.corrected as NSString).length
        guard sel.location != NSNotFound, sel.length == 0,
              sel.location == undo.location + correctedLen + 1,
              let host = client.attributedSubstring(from: NSRange(location: undo.location, length: correctedLen))?.string,
              host == undo.corrected else { return false }
        client.insertText(undo.original, replacementRange: NSRange(location: undo.location, length: correctedLen + 1))
        autocorrectRejected.insert(undo.original.lowercased())
        resetBuffers(keepPreviousWord: false)
        CandidatesPanel.shared.hide()
        return true
    }

    /// Drop sentence-level predecessor context (incl. U4 antecedent) and re-rank learned caches.
    private func clearPreviousWordContext() {
        guard previousCompletedWord != nil || antecedentCompletedWord != nil else { return }
        previousCompletedWord = nil
        antecedentCompletedWord = nil
        refreshLearnedWords()
    }

    private func finalizeTypedEnglishWord() {
        // Never learn pieces of an email / URL ("gmail", "com") as words.
        guard englishWord.count >= 2, !englishTokenContext.isTechnical,
              !TypingOptions.shortcuts.contains(where: { $0.0 == englishWord.lowercased() }) else {
            englishWord = ""
            return
        }
        let completed = englishWord
        englishWord = ""
        LearnedWordStore.shared.record(completed, language: .english, previous: previousCompletedWord, typed: true)
        SmartSuggester.shared.recordBigram(previous: previousCompletedWord, current: completed)
        rememberCompletedWord(completed)
        refreshLearnedWords()
    }

    private func scheduleEnglishCandidates(for client: IMKTextInput & NSObjectProtocol) {
        englishGeneration &+= 1
        let gen = englishGeneration
        let snapshotWord = englishWord
        let prevWord = previousCompletedWord

        guard suggestionsEnabled, snapshotWord.count >= 2, !englishTokenContext.isTechnical else {
            CandidatesPanel.shared.hide()
            return
        }

        let canReplace = excelMarkedEnglish || client.selectedRange().location != NSNotFound
        // Paint immediately with the last context-ranked cache, then refresh from store.
        let immediate = SmartSuggester.shared.englishSuggestions(
            wordPrefix: snapshotWord,
            previousWord: prevWord,
            learned: learnedEnglish,
            personalCase: learnedEnglishCase,
            canReplace: canReplace,
            limit: 5
        )
        if immediate.isEmpty {
            CandidatesPanel.shared.hide()
        } else {
            let caret = caretScreenRect(from: client, markedLength: 0)
            CandidatesPanel.shared.show(immediate, near: caret)
        }

        Task { @MainActor [weak self, weak lastClient] in
            guard let self else { return }
            let ranking = await LearnedWordStore.shared.ranking(for: .english, previous: prevWord)
            guard SmartSuggester.englishRankingStillValid(
                currentGeneration: self.englishGeneration,
                scheduledGeneration: gen,
                suggestionsEnabled: self.suggestionsEnabled,
                activeIsEnglish: self.typingEnglish,
                currentWord: self.englishWord,
                scheduledWord: snapshotWord
            ) else { return }
            self.learnedEnglish = ranking.words
            self.learnedEnglishCase = ranking.personalCase
            let base = SmartSuggester.shared.englishSuggestions(
                wordPrefix: snapshotWord,
                previousWord: prevWord,
                learned: ranking.words,
                personalCase: ranking.personalCase,
                canReplace: canReplace,
                limit: 5
            )
            guard let activeClient = lastClient,
                  SmartSuggester.englishRankingStillValid(
                    currentGeneration: self.englishGeneration,
                    scheduledGeneration: gen,
                    suggestionsEnabled: self.suggestionsEnabled,
                    activeIsEnglish: self.typingEnglish,
                    currentWord: self.englishWord,
                    scheduledWord: snapshotWord
                  ) else { return }
            let caret = self.caretScreenRect(from: activeClient, markedLength: 0)
            if base.isEmpty {
                CandidatesPanel.shared.hide()
            } else {
                CandidatesPanel.shared.show(base, near: caret, preserveSelection: true)
            }

            guard !TypingOptions.protects(snapshotWord) else { return }
            let enStyle = AIUserLearner.shared.styleContext(for: .english, topLearned: ranking.words)
            AISuggester.shared.requestCompletions(
                prefix: snapshotWord,
                previousWord: prevWord,
                language: .english,
                userStyleContext: enStyle
            ) { [weak self, weak lastClient] aiItems in
                guard let self, let activeClient = lastClient,
                      SmartSuggester.englishRankingStillValid(
                        currentGeneration: self.englishGeneration,
                        scheduledGeneration: gen,
                        suggestionsEnabled: self.suggestionsEnabled,
                        activeIsEnglish: self.typingEnglish,
                        currentWord: self.englishWord,
                        scheduledWord: snapshotWord
                      ) else { return }
                let merged = Self.mergeWithAI(base: base, ai: aiItems, limit: 5)
                let aiCaret = self.caretScreenRect(from: activeClient, markedLength: 0)
                CandidatesPanel.shared.show(merged, near: aiCaret, preserveSelection: true)
            }
        }
    }

    /// Invalidate in-flight EN ranking / AI paint (Escape dismiss, suggestions off).
    private func invalidatePendingEnglishCandidates() {
        englishGeneration &+= 1
        AISuggester.shared.cancelPending()
    }

    private func scheduleEnglishNextWordCandidates(for client: IMKTextInput & NSObjectProtocol) {
        englishGeneration &+= 1
        guard suggestionsEnabled, let prev = previousCompletedWord else {
            CandidatesPanel.shared.hide()
            return
        }
        // Pass antecedent so EN trigram chains (U4-EN) can fire after two commits.
        let nexts = SmartSuggester.shared.nextWordSuggestions(
            after: prev,
            beforePrevious: antecedentCompletedWord,
            language: .english,
            limit: 5
        )
        guard !nexts.isEmpty else {
            CandidatesPanel.shared.hide()
            return
        }
        let caret = caretScreenRect(from: client, markedLength: 0)
        CandidatesPanel.shared.show(nexts, near: caret)
    }

    // MARK: - Burmese Mode

    private func handleBurmeseKey(
        event: NSEvent,
        keyCode: Int,
        flags: NSEvent.ModifierFlags,
        client: IMKTextInput & NSObjectProtocol
    ) -> Bool {
        AISuggester.shared.cancelPending()

        if keyCode == kVK_Delete {
            if !composition.isEmpty {
                composition.backspace()
                if composition.isEmpty {
                    client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: notFoundRange)
                } else {
                    setMarked(displayText(composition.text), in: client)
                }
                refreshBurmeseCandidates(for: client)
                return true
            } else {
                if !committedWordPrefix.isEmpty {
                    // Host may erase one scalar or an entire grapheme. Reconcile on its next event.
                    if let range = verified(committedWordPrefix, client) {
                        pendingDelete = (committedWordPrefix, range.location)
                    }
                    committedWordPrefix = ""
                } else {
                    clearPreviousWordContext()
                }
                CandidatesPanel.shared.hide()
                return false
            }
        }

        switch keyCode {
        case kVK_Space:
            let completed = recordTypedBurmeseWordIfValid()
            commitPending(to: client)
            committedWordPrefix = ""
            if let completed {
                rememberCompletedWord(completed)
                showBurmeseNextWordIfAvailable(after: completed, client: client)
            } else {
                CandidatesPanel.shared.hide()
            }
            return false

        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape,
             kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete:
            if keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
                _ = recordTypedBurmeseWordIfValid()
            }
            let hadMarked = !composition.isEmpty
            commitPending(to: client)
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            if keyCode == kVK_Escape && hadMarked {
                return true
            }
            return false
        default:
            break
        }

        let shift = flags.contains(.shift)
        guard let mapped = PyidaungsuKeyMap.map(keyCode: event.keyCode, shift: shift) else {
            commitPending(to: client)
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            return false
        }

        switch mapped {
        case .composable(let piece):
            if composition.isEmpty {
                let sel = client.selectedRange()
                if sel.location != NSNotFound, sel.length > 0 {
                    committedWordPrefix = ""
                }
            }
            if composition.startsNewSegment(piece) {
                let finished = finalizedText(composition.text)
                client.insertText(finished, replacementRange: notFoundRange)
                committedWordPrefix += finished
                composition = BurmeseComposition()
            }
            composition.append(piece)
            setMarked(displayText(composition.text), in: client)
            refreshBurmeseCandidates(for: client)
            return true

        case .desktopM:
            if composition.isEmpty {
                let sel = client.selectedRange()
                if sel.location != NSNotFound, sel.length > 0 {
                    committedWordPrefix = ""
                }
            }
            composition.appendDesktopM()
            setMarked(displayText(composition.text), in: client)
            refreshBurmeseCandidates(for: client)
            return true

        case .literal(let str):
            if str == "၊" || str == "။" {
                _ = recordTypedBurmeseWordIfValid()
            }
            commitPending(to: client)
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            client.insertText(str, replacementRange: notFoundRange)
            if str == "=" {
                scheduleArithmeticCandidates(for: client)
            }
            return true
        }
    }

    // MARK: - Menu Bar

    override func menu() -> NSMenu! {
        let m = NSMenu(title: "MBoard")

        let modeTitle = (activeLanguage == .burmese)
            ? "Mode: မြန်မာ → Switch to English (⇧Space)"
            : "Mode: English → Switch to မြန်မာ (⇧Space)"
        let switchModeItem = NSMenuItem(
            title: modeTitle,
            action: #selector(toggleLanguageMode(_:)),
            keyEquivalent: ""
        )
        switchModeItem.target = self
        m.addItem(switchModeItem)
        m.addItem(.separator())

        let toggleSuggestionsItem = NSMenuItem(
            title: "Word Suggestions",
            action: #selector(toggleSuggestions(_:)),
            keyEquivalent: ""
        )
        toggleSuggestionsItem.target = self
        toggleSuggestionsItem.state = suggestionsEnabled ? .on : .off
        m.addItem(toggleSuggestionsItem)

        let toggleAIItem = NSMenuItem(
            title: "AI Smart Suggestions (✦)",
            action: #selector(toggleAISuggestions(_:)),
            keyEquivalent: ""
        )
        toggleAIItem.target = self
        toggleAIItem.state = AISuggester.shared.isReady ? .on : .off
        m.addItem(toggleAIItem)

        let hotkeyGlyph = RewriteStore.shared.rewriteBinding().menuGlyph
        let rewriteItem = NSMenuItem(
            title: "AI Writing… (\(hotkeyGlyph))",
            action: #selector(invokeAIRewriteMenu(_:)),
            keyEquivalent: ""
        )
        rewriteItem.target = self
        m.addItem(rewriteItem)

        let setupAIItem = NSMenuItem(
            title: "Configure AI Key…",
            action: #selector(openAIConfig(_:)),
            keyEquivalent: ""
        )
        setupAIItem.target = self
        m.addItem(setupAIItem)

        m.addItem(.separator())

        let clearItem = NSMenuItem(
            title: "Clear Learned Words",
            action: #selector(clearLearnedWords(_:)),
            keyEquivalent: ""
        )
        clearItem.target = self
        m.addItem(clearItem)

        return m
    }

    @objc private func toggleSuggestions(_ sender: Any?) {
        let next = !suggestionsEnabled
        UserDefaults.standard.set(next, forKey: Self.suggestionsPrefKey)
        if !next {
            invalidatePendingEnglishCandidates()
            CandidatesPanel.shared.hide()
        }
    }

    @objc private func toggleLanguageMode(_ sender: Any?) {
        AISuggester.shared.cancelPending()
        RewriteController.shared.cancel()
        if let client = lastClient {
            commitPending(to: client)
        }
        resetBuffers(keepPreviousWord: false)
        CandidatesPanel.shared.hide()
        let next: Language = (activeLanguage == .burmese) ? .english : .burmese
        activeLanguage = next
        StatusBarController.shared.setLanguage(next)
        if let client = lastClient {
            selectSystemInputMode(for: next, client: client)
        }
    }

    private func modeID(for language: Language) -> String {
        switch language {
        case .burmese: return Self.burmeseModeID
        case .english: return Self.englishModeID
        }
    }

    private func language(forModeID mode: String) -> Language? {
        if mode == Self.englishModeID || mode.hasSuffix(".English") {
            return .english
        }
        if mode == Self.burmeseModeID || mode.hasSuffix(".Burmese") {
            return .burmese
        }
        // Parent IM id is not a language signal — CURRENT often sticks on the parent
        // while HIToolbox's selected Input Mode is English/Burmese.
        return nil
    }

    /// Flip the system Input menu icon M ↔ E on *intentional* language switch
    /// (⇧Space / status-menu). Do not call from `activateServer`.
    ///
    /// Parent `…MBoard` is `TISTypeKeyboardInputMethodModeEnabled` and
    /// `selectable=false` (`TISSelect` → -50). Only `.Burmese` / `.English` modes
    /// can become CURRENT. `selectMode` alone is not enough for TextInputMenuAgent;
    /// `TISSelectInputSource` on the mode is, plus a soft menu-icon refresh when the
    /// select-only path leaves the glyph stale (see `StatusBarController.selectInputSource`).
    ///
    /// Selection must not re-`TISEnable` already-enabled sources — that opens
    /// Keyboard Settings + the Allow sheet and can drop CURRENT onto U.S. ABC.
    private func selectSystemInputMode(for language: Language, client: IMKTextInput & NSObjectProtocol) {
        let id = modeID(for: language)
        // Always TISSelect on intentional switch so CURRENT + menu icon stay in sync
        // even when HIToolbox already lists this Input Mode but CURRENT is the parent.
        StatusBarController.selectInputSource(id: id)
        client.selectMode(id)
    }

    /// Prefer a real `.Burmese` / `.English` mode id (TIS CURRENT, else HIToolbox).
    private func resolvedInputModeID() -> String? {
        if let cur = currentSelectedModeID(),
           cur == Self.burmeseModeID || cur == Self.englishModeID {
            return cur
        }
        if let fromPrefs = selectedMBoardModeFromHIToolbox() {
            return fromPrefs
        }
        return currentSelectedModeID()
    }

    /// TIS CURRENT keyboard source id (mode or layout), if any.
    private func currentSelectedModeID() -> String? {
        guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(cur, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? String
    }

    /// HIToolbox `AppleSelectedInputSources` Input Mode for MBoard, when present.
    private func selectedMBoardModeFromHIToolbox() -> String? {
        guard let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.HIToolbox"),
              let selected = domain["AppleSelectedInputSources"] as? [[String: Any]] else {
            return nil
        }
        for src in selected {
            guard let mode = src["Input Mode"] as? String,
                  mode == Self.burmeseModeID || mode == Self.englishModeID else {
                continue
            }
            return mode
        }
        return nil
    }

    private func applySystemInputMode(_ mode: String, client: (IMKTextInput & NSObjectProtocol)?) {
        guard let next = language(forModeID: mode), next != activeLanguage else {
            // Still refresh status appearance when re-selecting the same mode.
            StatusBarController.shared.setLanguage(activeLanguage)
            return
        }
        AISuggester.shared.cancelPending()
        RewriteController.shared.cancel()
        AutoGrammarController.shared.cancelAll()
        if let client = client ?? lastClient {
            commitPending(to: client)
        }
        resetBuffers(keepPreviousWord: false)
        CandidatesPanel.shared.hide()
        activeLanguage = next
        StatusBarController.shared.setLanguage(next)
    }

    @objc private func toggleAISuggestions(_ sender: Any?) {
        var cfg = AISuggester.shared.loadConfig()
        cfg.enabled.toggle()
        UserDefaults.standard.set(!cfg.enabled, forKey: "aiExplicitlyDisabled")
        AISuggester.shared.saveConfig(cfg)
        StatusBarController.shared.refreshMenu()
        if cfg.enabled && !cfg.hasAPIKey {
            KeyboardSettings.shared.show(ai: true)
        }
    }

    private func bindStatusBar() {
        let sb = StatusBarController.shared
        sb.onToggleLanguage = { [weak self] in self?.toggleLanguageMode(nil) }
        sb.onToggleSuggestions = { [weak self] in self?.toggleSuggestions(nil) }
        sb.onToggleAI = { [weak self] in self?.toggleAISuggestions(nil) }
        sb.onOpenAIConfig = { [weak self] in self?.openAIConfig(nil) }
        sb.onClearLearned = { [weak self] in self?.clearLearnedWords(nil) }
        sb.onRefreshAIProfile = { [weak self] in self?.refreshAIProfileNow() }
        sb.onLocalTranslate = { [weak self] fromHotkey in
            guard let self, let client = self.lastClient else { return }
            if fromHotkey {
                guard !self.excelFormula, !self.privateInput,
                      let clientBundle = client.bundleIdentifier(),
                      clientBundle == self.hostID else { return }
            }
            self.invokeAIRewrite(client: client, localTranslation: true)
        }
        sb.onLocalGrammar = { [weak self] in
            guard let self, let client = self.lastClient else { return }
            self.invokeAIRewrite(client: client, localGrammar: true)
        }
        sb.onRewrite = { [weak self] in
            guard let self else { return }
            if let client = self.lastClient {
                self.invokeAIRewrite(client: client, localRewrite: true)
            }
        }
    }

    @objc private func invokeAIRewriteMenu(_ sender: Any?) {
        if let client = lastClient {
            invokeAIRewrite(client: client, localRewrite: true)
        }
    }

    private func matchesRewriteHotkey(flags: NSEvent.ModifierFlags, keyCode: Int, event: NSEvent) -> Bool {
        let binding = RewriteStore.shared.rewriteBinding()
        var present = Set<String>()
        if flags.contains(.control) { present.insert("control") }
        if flags.contains(.option) { present.insert("option") }
        if flags.contains(.shift) { present.insert("shift") }
        if flags.contains(.command) { present.insert("command") }
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        let key: String
        if keyCode == kVK_ANSI_R { key = "r" }
        else if keyCode == kVK_ANSI_Z { key = "z" }
        else if chars.count == 1 { key = chars }
        else { return false }
        return binding.matches(flags: present, key: key)
    }

    private func invokeAIRewrite(client: IMKTextInput & NSObjectProtocol, command: WritingCommand? = nil, localTranslation: Bool = false, localGrammar: Bool = false, localRewrite: Bool = false) {
        guard !privateInput else { return }
        // Explicit request: allowed even right after a click closed the popup.
        CandidatesPanel.shared.noteKeyTyped()
        if !localTranslation && !localGrammar && !localRewrite && !AISuggester.shared.isReady {
            openAIConfig(nil)
            return
        }
        AISuggester.shared.cancelPending()
        invalidatePendingEnglishCandidates()

        let imeBuffer: String
        if !typingEnglish {
            imeBuffer = committedWordPrefix + finalizedText(composition.text)
        } else {
            imeBuffer = englishWord
        }

        let topLearned = typingEnglish ? learnedEnglish : learnedBurmese
        let style = AIUserLearner.shared.styleContext(for: activeLanguage, topLearned: topLearned)
        let caret = caretScreenRect(from: client, markedLength: (displayText(composition.text) as NSString).length)

        RewriteController.shared.invoke(
            command: command ?? TypingOptions.appCommand(hostID),
            localTranslation: localTranslation,
            localGrammar: localGrammar,
            localRewrite: localRewrite,
            client: client,
            imeBuffer: imeBuffer,
            styleContext: style,
            present: { completions, rect in
                CandidatesPanel.shared.show(completions, near: rect)
            },
            caret: caret
        )
    }

    private func refreshAIProfileNow() {
        // Defense in depth: never gather/upload vocab when Personal Learning is off.
        guard AIUserLearner.shared.isEnabled else { return }
        Task { @MainActor in
            guard AIUserLearner.shared.isEnabled else { return }
            async let my = LearnedWordStore.shared.ranked(for: .burmese)
            async let en = LearnedWordStore.shared.ranked(for: .english)
            let (myWords, enWords) = await (my, en)
            AIUserLearner.shared.distillProfile(
                learnedBurmese: myWords,
                learnedEnglish: enWords,
                bigrams: SmartSuggester.shared.currentBigramsSnapshot(),
                userInitiated: true
            )
        }
    }

    @objc private func openAIConfig(_ sender: Any?) {
        _ = AISuggester.shared.loadConfig()
        KeyboardSettings.shared.show(ai: true)
    }

    @objc private func clearLearnedWords(_ sender: Any?) {
        LearnedWordStore.shared.clear()
        SmartSuggester.shared.clearBigrams()
        AIUserLearner.shared.clearProfile()
        learnedBurmese = []
        learnedEnglish = []
        learnedEnglishCase = [:]
        // Store already empty; skip refreshLearnedWords.
        previousCompletedWord = nil
        antecedentCompletedWord = nil
    }

    // MARK: - Candidate Application & Merging

    private func bindCandidateClick() {
        let panel = CandidatesPanel.shared
        panel.onPick = { [weak self] completion in
            guard let self, let active = self.lastClient else { return }
            self.applyCompletion(completion, to: active)
        }
        panel.onOutsideDismiss = { [weak self] in
            guard let self else { return }
            if self.activeLanguage == .burmese, let client = self.lastClient {
                self.commitPending(to: client)
            }
            self.resetBuffers(keepPreviousWord: false)
            self.dropPendingSuggestionWork()
        }
        panel.keepOpenOnOutsideClick = { RewriteController.shared.isActive }
    }

    private func verified(_ text: String, _ client: IMKTextInput) -> NSRange? {
        TypingOptions.checkedRange(text, selection: client.selectedRange()) {
            client.attributedSubstring(from: $0)?.string
        }
    }

    private func applyCompletion(_ completion: Completion, to client: IMKTextInput & NSObjectProtocol) {
        guard !privateInput else { CandidatesPanel.shared.hide(); return }
        if let original = completion.myanmarOriginal {
            AISuggester.shared.cancelPending()
            guard !typingEnglish, !composition.isEmpty,
                  (committedWordPrefix + finalizedText(composition.text)).utf16.elementsEqual(original.utf16) else { return }
            commitPending(to: client)
            resetBuffers(keepPreviousWord: false)
            CandidatesPanel.shared.hide()
            guard let range = verified(original, client) else { return }
            client.insertText(completion.title, replacementRange: range)
            undoMyanmar = (original, completion.title, range.location)
            return
        }
        AISuggester.shared.cancelPending()
        englishGeneration &+= 1

        if completion.isAutoGrammarNotice {
            AutoGrammarController.shared.hideNotice()
            return
        }
        // Auto Grammar row (click or Tab): verified replace or nothing — never a plain insert.
        if completion.isAutoGrammar {
            AutoGrammarController.shared.accept(client: client)
            return
        }

        if completion.isArithmetic {
            applyArithmeticCompletion(completion, to: client)
            return
        }

        // "Keep" row: the typed spelling is intended. Insert nothing, stop autocorrect from
        // touching it (this session) and learn it so it ranks as a known word.
        if completion.action == .keep, typingEnglish {
            let typed = englishWord.isEmpty ? completion.title : englishWord
            autocorrectRejected.insert(typed.lowercased())
            LearnedWordStore.shared.record(typed, language: .english, previous: previousCompletedWord)
            CandidatesPanel.shared.hide()
            refreshLearnedWords()
            return
        }

        // Rewrite variants / confirm / error rows — never fall through to word-completion insert.
        if completion.isRewrite || completion.isNonInsertableRow || RewriteController.shared.isActive {
            let caret = caretScreenRect(from: client, markedLength: (displayText(composition.text) as NSString).length)
            let topLearned = typingEnglish ? learnedEnglish : learnedBurmese
            let style = AIUserLearner.shared.styleContext(for: activeLanguage, topLearned: topLearned)
            let handled = RewriteController.shared.handlePick(
                completion,
                client: client,
                styleContext: style,
                present: { completions, rect in
                    CandidatesPanel.shared.show(completions, near: rect)
                },
                caret: caret
            )
            if handled {
                if case .rewriteInsert = completion.action {
                    // Clear IME buffers after a successful Tier A replace.
                    composition = BurmeseComposition()
                    committedWordPrefix = ""
                    englishWord = ""
                }
                return
            }
            if completion.isNonInsertableRow {
                CandidatesPanel.shared.hide()
                return
            }
        }

        if typingEnglish {
            let typed = englishWord
            englishWord = ""
            CandidatesPanel.shared.hide()

            if excelMarkedEnglish {
                excelMarkedEnglish = false
                client.insertText(completion.title, replacementRange: notFoundRange)
            } else if typed.isEmpty {
                client.insertText(completion.title, replacementRange: notFoundRange)
            } else if completion.title.hasPrefix(typed) {
                let selection = client.selectedRange()
                if selection.location != NSNotFound {
                    guard selection.length == 0, selection.location >= typed.utf16.count else { return }
                    let range = NSRange(location: selection.location - typed.utf16.count, length: typed.utf16.count)
                    if let actual = client.attributedSubstring(from: range)?.string, actual != typed { return }
                }
                let tail = String(completion.title.dropFirst(typed.count))
                if !tail.isEmpty {
                    client.insertText(tail, replacementRange: notFoundRange)
                }
            } else {
                guard let range = verified(typed, client) else { return }
                client.insertText(completion.title, replacementRange: range)
            }
            if completion.isShortcut {
                clearPreviousWordContext()
                return
            }

            LearnedWordStore.shared.record(completion.title, language: .english, previous: previousCompletedWord)
            SmartSuggester.shared.recordBigram(previous: previousCompletedWord, current: completion.title)
            rememberCompletedWord(completion.title)
            refreshLearnedWords()
            // EN next-word only after Space (`scheduleEnglishNextWordCandidates`). Do not
            // open it here: a mid-word/prefix accept has no delimiter, so a next pick would
            // concatenate (look→looking + forward → lookingforward). See
            // SmartSuggester.shouldOfferEnglishNextWordAfterCompletionAccept.
        } else {
            let textToInsert = finalizedText(composition.text) + completion.suffix
            composition = BurmeseComposition()
            committedWordPrefix = ""
            CandidatesPanel.shared.hide()
            client.insertText(textToInsert, replacementRange: notFoundRange)

            LearnedWordStore.shared.record(completion.title, language: .burmese, previous: previousCompletedWord)
            SmartSuggester.shared.recordBigram(previous: previousCompletedWord, current: completion.title)
            rememberCompletedWord(completion.title)
            refreshLearnedWords()

            // Immediately offer natural Burmese phrase continuation if known (e.g. ကျေးဇူး -> တင်ပါတယ်)
            showBurmeseNextWordIfAvailable(after: completion.title, client: client)
        }
    }

    private func myanmarRows(_ raw: String, _ rows: [Completion]) -> [Completion] {
        guard TypingOptions.enabled("myCorrections"), let fixed = TypingOptions.correction(raw) else { return rows }
        var row = Completion(title: fixed, suffix: "")
        row.myanmarOriginal = raw
        return [row] + rows.filter { $0.title != fixed }.prefix(4)
    }

    private func refreshBurmeseCandidates(for client: IMKTextInput) {
        guard suggestionsEnabled else {
            CandidatesPanel.shared.hide()
            return
        }
        let fullBefore = committedWordPrefix + finalizedText(composition.text)
        guard fullBefore.unicodeScalars.count >= 2 else {
            CandidatesPanel.shared.hide()
            return
        }
        let snapshotBefore = fullBefore
        let prevWord = previousCompletedWord
        let markedLen = (displayText(composition.text) as NSString).length
        let caret = caretScreenRect(from: client, markedLength: markedLen)

        // Paint immediately with the last context-ranked cache, then refresh from store.
        let immediate = myanmarRows(snapshotBefore, SmartSuggester.shared.burmeseSuggestions(
            before: snapshotBefore,
            previousWord: prevWord,
            learned: learnedBurmese,
            limit: 5
        ))
        if immediate.isEmpty {
            CandidatesPanel.shared.hide()
        } else {
            CandidatesPanel.shared.show(immediate, near: caret)
        }

        Task { @MainActor [weak self, weak lastClient] in
            guard let self else { return }
            let ranking = await LearnedWordStore.shared.ranking(for: .burmese, previous: prevWord)
            guard self.suggestionsEnabled, !self.typingEnglish,
                  (self.committedWordPrefix + self.finalizedText(self.composition.text)) == snapshotBefore else { return }
            self.learnedBurmese = ranking.words
            let base = self.myanmarRows(snapshotBefore, SmartSuggester.shared.burmeseSuggestions(
                before: snapshotBefore,
                previousWord: prevWord,
                learned: ranking.words,
                limit: 5
            ))
            guard let activeClient = lastClient else { return }
            let updatedCaret = self.caretScreenRect(
                from: activeClient,
                markedLength: (self.displayText(self.composition.text) as NSString).length
            )
            if base.isEmpty {
                CandidatesPanel.shared.hide()
            } else {
                CandidatesPanel.shared.show(base, near: updatedCaret, preserveSelection: true)
            }

            let mmStyle = AIUserLearner.shared.styleContext(for: .burmese, topLearned: ranking.words)
            AISuggester.shared.requestCompletions(
                prefix: snapshotBefore,
                previousWord: prevWord,
                language: .burmese,
                userStyleContext: mmStyle
            ) { [weak self, weak lastClient] aiItems in
                guard let self, let activeClient = lastClient,
                      self.suggestionsEnabled, !self.typingEnglish,
                      (self.committedWordPrefix + self.finalizedText(self.composition.text)) == snapshotBefore else { return }
                let merged = Self.mergeWithAI(base: base, ai: aiItems, limit: 5)
                let aiCaret = self.caretScreenRect(
                    from: activeClient,
                    markedLength: (self.displayText(self.composition.text) as NSString).length
                )
                CandidatesPanel.shared.show(merged, near: aiCaret, preserveSelection: true)
            }
        }
    }

    private func showBurmeseNextWordIfAvailable(after word: String, client: IMKTextInput) {
        guard suggestionsEnabled else { return }
        let nexts = SmartSuggester.shared.nextWordSuggestions(
            after: word,
            beforePrevious: antecedentCompletedWord,
            language: .burmese,
            limit: 5
        )
        guard !nexts.isEmpty else {
            CandidatesPanel.shared.hide()
            return
        }
        let caret = caretScreenRect(from: client, markedLength: 0)
        CandidatesPanel.shared.show(nexts, near: caret)
    }

    private func rememberCompletedWord(_ word: String) {
        SmartSuggester.shared.observeChain(antecedentCompletedWord, previousCompletedWord, word)
        antecedentCompletedWord = previousCompletedWord
        previousCompletedWord = word
        AIUserLearner.shared.noteCommittedWord(
            learnedBurmese: learnedBurmese,
            learnedEnglish: learnedEnglish,
            bigrams: SmartSuggester.shared.currentBigramsSnapshot()
        )
    }

    // MARK: - Auto Grammar

    /// Restart Auto Grammar's idle timer. All checks (opt-in, allowed app, Secure Input,
    /// block reasons, rate limit) happen inside `AutoGrammarController` when it fires.
    private func scheduleAutoGrammar(for client: IMKTextInput & NSObjectProtocol) {
        AutoGrammarController.shared.textKeyTyped(
            client: client,
            isTyping: { [weak self] in
                guard let self else { return false }
                if !self.composition.isEmpty || !self.englishWord.isEmpty { return true }
                // Word suggestions on screen (not our own Auto Grammar rows) mean a word is open.
                if CandidatesPanel.shared.isShowing,
                   let first = CandidatesPanel.shared.acceptTabCandidate(),
                   !first.isAutoGrammar, !first.isAutoGrammarNotice { return true }
                return false
            },
            prepare: { [weak self, client] in
                // Commit composing Burmese and close word suggestions so the host text
                // is exactly what the user sees before it is read.
                guard let self else { return }
                AISuggester.shared.cancelPending()
                self.englishGeneration &+= 1
                self.commitPending(to: client)
                self.committedWordPrefix = ""
                self.englishWord = ""
                if !RewriteController.shared.isActive {
                    CandidatesPanel.shared.hide()
                }
            },
            present: { [weak self, client] items in
                guard let self else { return }
                let caret = self.caretScreenRect(from: client, markedLength: 0)
                CandidatesPanel.shared.show(items, near: caret)
            }
        )
    }

    // MARK: - Arithmetic (upstream Core port)

    /// After the host accepts `=` (EN passthrough or MM literal insert), look for `expr=`.
    private func scheduleArithmeticCandidates(for client: IMKTextInput & NSObjectProtocol) {
        guard suggestionsEnabled, !RewriteController.shared.isActive else { return }
        englishGeneration &+= 1
        let gen = englishGeneration
        DispatchQueue.main.async { [weak self, weak lastClient] in
            guard let self, let active = lastClient ?? self.lastClient else { return }
            guard self.englishGeneration == gen, self.suggestionsEnabled,
                  !RewriteController.shared.isActive else { return }
            guard let context = self.arithmeticHostContext(from: active),
                  let calculation = ArithmeticSuggestion(at: context) else { return }
            let caret = self.caretScreenRect(from: active, markedLength: 0)
            CandidatesPanel.shared.show(calculation.completions, near: caret)
        }
    }

    /// Best-effort IMK document window around the caret for Foundation `HostContext` matching.
    private func arithmeticHostContext(from client: IMKTextInput) -> HostContext? {
        let sel = client.selectedRange()
        guard sel.location != NSNotFound, sel.length == 0 else { return nil }
        let beforeLen = min(sel.location, 128)
        let beforeRange = NSRange(location: sel.location - beforeLen, length: beforeLen)
        let before = beforeLen > 0 ? client.attributedSubstring(from: beforeRange)?.string : ""
        let docLen = Int(client.length())
        let afterLen = min(8, max(0, docLen - sel.location))
        let afterRange = NSRange(location: sel.location, length: afterLen)
        let after = afterLen > 0 ? (client.attributedSubstring(from: afterRange)?.string ?? "") : ""
        // Any stable document id is fine — ArithmeticSuggestion only requires non-nil.
        return HostContext(document: UUID(), before: before, after: after, selection: nil)
    }

    private func applyArithmeticCompletion(
        _ completion: Completion,
        to client: IMKTextInput & NSObjectProtocol
    ) {
        CandidatesPanel.shared.hide()
        let sel = client.selectedRange()
        guard sel.location != NSNotFound else { return }
        let before = arithmeticTextBeforeCaret(from: client, caret: sel.location)

        switch completion.action {
        case .equation:
            // title = expression + answer; only append when caret is still after that expression.
            let expression = String(completion.title.dropLast(completion.suffix.count))
            guard !completion.suffix.isEmpty,
                  ArithmeticSuggestion.caretStillAfterExpression(
                    expression: expression,
                    caretLocation: sel.location,
                    selectionLength: sel.length,
                    textBeforeCaret: before
                  ) else { return }
            client.insertText(completion.suffix, replacementRange: notFoundRange)
        case .arithmeticResult(let match):
            guard let rep = ArithmeticSuggestion.verifiedReplaceRange(
                expression: match.input,
                caretLocation: sel.location,
                selectionLength: sel.length,
                textBeforeCaret: before
            ) else { return }
            client.insertText(match.replacement, replacementRange: rep)
        default:
            break
        }
    }

    /// UTF-16-accurate text immediately before `caret` (bounded read for arithmetic verify).
    private func arithmeticTextBeforeCaret(from client: IMKTextInput, caret: Int) -> String? {
        guard caret > 0 else { return "" }
        let beforeLen = min(caret, 128)
        let range = NSRange(location: caret - beforeLen, length: beforeLen)
        return client.attributedSubstring(from: range)?.string
    }

    private static func mergeWithAI(base: [Completion], ai: [Completion], limit: Int) -> [Completion] {
        guard !ai.isEmpty else { return base }
        var kept = Array(base.prefix(max(1, limit - min(2, ai.count))))
        var seen = Set(kept.map { $0.title.lowercased() })
        for item in ai where kept.count < limit {
            if seen.insert(item.title.lowercased()).inserted {
                kept.append(item)
            }
        }
        for item in base where kept.count < limit {
            if seen.insert(item.title.lowercased()).inserted {
                kept.append(item)
            }
        }
        return kept
    }

    // MARK: - Composition & Caret Helpers

    private func setMarked(_ text: String, in client: IMKTextInput) {
        let nsText = text as NSString
        let rawAttrs = mark(forStyle: kTSMHiliteSelectedRawText, at: NSRange(location: 0, length: nsText.length))
        var attrs = (rawAttrs as? [NSAttributedString.Key: Any]) ?? [:]
        if attrs[.underlineStyle] == nil {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        let attr = NSAttributedString(string: text, attributes: attrs)
        client.setMarkedText(
            attr,
            selectionRange: NSRange(location: nsText.length, length: 0),
            replacementRange: notFoundRange
        )
    }

    private func displayText(_ raw: String) -> String {
        String(raw.unicodeScalars.filter { $0.value != 0x200C })
    }

    private func finalizedText(_ raw: String) -> String {
        String(raw.unicodeScalars.filter { $0.value != 0x200C })
    }

    private func commitPending(to client: IMKTextInput) {
        if excelMarkedEnglish {
            excelMarkedEnglish = false
            let term = englishWord
            englishWord = ""
            englishGeneration &+= 1
            if !term.isEmpty { client.insertText(term, replacementRange: notFoundRange) }
        }
        guard !composition.isEmpty else { return }
        let text = finalizedText(composition.text)
        composition = BurmeseComposition()
        if !text.isEmpty {
            client.insertText(text, replacementRange: notFoundRange)
        }
    }

    private func resetBuffers(keepPreviousWord: Bool) {
        oneWordEnglish = false
        excelMarkedEnglish = false
        undoMyanmar = nil
        pendingDelete = nil
        autocorrectUndo = nil
        englishGeneration &+= 1
        committedWordPrefix = ""
        englishWord = ""
        englishTokenContext.reset()
        if !keepPreviousWord {
            clearPreviousWordContext()
        }
    }

    private func caretScreenRect(from client: IMKTextInput, markedLength: Int) -> NSRect {
        // Prefer the actual insertion point over a composition-relative offset,
        // which some hosts interpret as the first line of the document.
        let sel = client.selectedRange()
        var rect = NSRect.zero
        if sel.location != NSNotFound {
            rect = client.firstRect(forCharacterRange: NSRange(location: sel.location, length: 0), actualRange: nil)
        }
        // Some hosts report a plausible height at a point far off every screen. Excel also
        // alternates that with a denormal rect at (0, 0) (height ~1e-314), which put the bar in
        // the screen corner on one key and at the mouse on the next. Require a real line height.
        func usable(_ r: NSRect) -> Bool {
            r.height >= 4 && r.height <= 120 && r.origin.x.isFinite && r.origin.y.isFinite
                && CandidatesPanel.isOnScreen(r)
        }
        if !usable(rect) {
            _ = client.attributes(forCharacterIndex: max(0, markedLength), lineHeightRectangle: &rect)
        }
        if !usable(rect) {
            let mouse = NSEvent.mouseLocation
            rect = NSRect(x: mouse.x, y: mouse.y, width: 0, height: 20)
        }
        // Standard Cocoa text views (TextEdit, NSTextView apps) answer the caret query with the
        // line's top edge as the origin, one line too high. The line-height rectangle at index 0
        // (the insertion point, or the start of the marked text) is right in every host tested, so
        // it corrects that answer. At 12 pt the error hid inside the gap; at 30–48 pt the bar
        // covered the line.
        var lineRect = NSRect.zero
        _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &lineRect)
        let line: NSRect? = usable(lineRect) ? lineRect : nil
        if usable(rect) {
            rect = PopupPlacement.correctTopOrigin(caret: rect, line: line)
            rect = PopupPlacement.expandToLine(caret: rect, line: line)
        }
        // Anchor to the composition too: Chromium hosts answer the caret query one keystroke
        // late, so after a wrap it points at the previous line and the bar covered the line
        // being typed. Excel likewise reports the editing row for the marked range.
        let marked = client.markedRange()
        if marked.location != NSNotFound && marked.length > 0 {
            let region = PopupPlacement.correctTopOrigin(
                caret: client.firstRect(forCharacterRange: marked, actualRange: nil), line: line)
            if usable(region) { rect = PopupPlacement.anchor(caret: rect, composition: region) }
        }
        if (client.bundleIdentifier() ?? hostID).lowercased() == "com.microsoft.excel",
           TypingOptions.enabled("popupSmart", default: true) {
            rect = rect.insetBy(dx: 0, dy: 6)
        }
        CandidatesPanel.shared.caretProvider = { [weak self, weak client] in
            guard let self, let client else { return nil }
            let length = client.markedRange().length
            return self.caretScreenRect(from: client, markedLength: length == NSNotFound ? 0 : length)
        }
        return rect
    }

    private func recordTypedBurmeseWordIfValid() -> String? {
        let word = committedWordPrefix + finalizedText(composition.text)
        guard !privateInput, word.unicodeScalars.count >= 2,
              word.unicodeScalars.allSatisfy({ (0x1000...0x103F).contains($0.value) }) else {
            return nil
        }
        LearnedWordStore.shared.record(word, language: .burmese, previous: previousCompletedWord, typed: true)
        SmartSuggester.shared.recordBigram(previous: previousCompletedWord, current: word)
        refreshLearnedWords()
        return word
    }

    private func refreshLearnedWords() {
        let previous = previousCompletedWord
        Task { @MainActor [weak self] in
            // Both languages use previous-aware ranking for the immediate candidate paint path (U1 MM, U7 EN).
            async let my = LearnedWordStore.shared.ranking(for: .burmese, previous: previous)
            async let en = LearnedWordStore.shared.ranking(for: .english, previous: previous)
            let (burmeseRanking, englishRanking) = await (my, en)
            self?.learnedBurmese = burmeseRanking.words
            self?.learnedEnglish = englishRanking.words
            self?.learnedEnglishCase = englishRanking.personalCase
        }
    }
}
