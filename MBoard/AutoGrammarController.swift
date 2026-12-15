import AppKit
import Carbon
import Foundation
import InputMethodKit

/// Opt-in Auto Grammar. In an allowed app, when the user pauses typing for
/// `autoGrammarIdleMs` (default 2 s), MBoard reads the sentence the caret is at the end of
/// (finished or not), sends it masked to the configured AI, and then either
///   • `auto`    — replaces it in place (⌃⌥Z / undo hotkey restores the original), or
///   • `suggest` — shows one row; Tab applies.
/// Every replace re-reads the host first and requires the text to be unchanged with the
/// caret at its end; otherwise nothing is inserted. Never logs sentence text.
@MainActor
final class AutoGrammarController {
    static let shared = AutoGrammarController()

    private struct Pending {
        let sentence: String
        let range: NSRange
        let trailing: Int
        let corrected: String
        let bundleID: String
    }

    private var generation = AutoGrammarGeneration()
    private var limiter = AutoGrammarRateLimiter(maxPerMinute: RewriteConfig.defaultAutoGrammarMaxPerMinute)
    private var health = AutoGrammarAppHealth()
    private var recent = AutoGrammarRecent()
    private var idleTask: Task<Void, Never>?
    private var requestTask: Task<Void, Never>?
    private var pending: Pending?
    private var undoSlot: AutoGrammarUndoSlot?
    private var ownsActivityBadge = false
    /// Short, text-free description of the last check (shown in the menu). Never sentence text.
    private(set) var lastResult: String?

    /// Bundle id of the app MBoard last became active in (for the "Allow in <app>" menu item).
    private(set) var lastBundleID = ""

    private init() {}

    // MARK: - State

    var isEnabled: Bool { RewriteStore.shared.config.autoGrammarEnabled }

    /// True while the candidate panel shows our single suggestion row (suggest mode).
    var isShowingSuggestion: Bool {
        guard pending != nil, CandidatesPanel.shared.isShowing else { return false }
        return CandidatesPanel.shared.acceptTabCandidate()?.isAutoGrammar == true
    }

    /// True while the panel shows our "fixed · ⌃⌥Z undo" notice (auto mode).
    var isShowingNotice: Bool {
        CandidatesPanel.shared.isShowing && CandidatesPanel.shared.acceptTabCandidate()?.isAutoGrammarNotice == true
    }

    var canUndo: Bool { undoSlot != nil }

    /// One menu line explaining what Auto Grammar does in the current app right now.
    func statusLine(bundleID: String, appName: String) -> String {
        let cfg = RewriteStore.shared.config
        guard cfg.autoGrammarEnabled else { return "Status: off" }
        guard !bundleID.isEmpty else { return "Status: click into a text field first" }
        guard cfg.isAutoGrammarAllowed(bundleID: bundleID) else {
            return canBeAllowed(bundleID: bundleID)
                ? "Status: not allowed in \(appName) yet"
                : "Status: blocked in \(appName) (privacy deny list)"
        }
        guard AISuggester.shared.isReady else { return "Status: needs an AI key (Configure AI Key…)" }
        if health.isSuppressed(bundleID: bundleID) {
            return "Status: paused — \(appName) won't let MBoard read its text (re-allow to retry)"
        }
        if let lastResult { return "Status: on · last check: \(lastResult)" }
        return "Status: on · pause typing \(String(format: "%.1f", Double(cfg.autoGrammarIdleMs) / 1000)) s to check"
    }

    private func note(_ result: String) {
        guard result != lastResult else { return }
        lastResult = result
        StatusBarController.shared.refreshMenu()
    }

    // MARK: - Events from the input controller

    /// Focus moved to a (possibly different) app: drop everything in flight.
    func noteFocus(bundleID: String) {
        cancelAll()
        undoSlot = nil
        if bundleID != lastBundleID {
            lastBundleID = bundleID
            StatusBarController.shared.refreshMenu()
        }
    }

    /// Any keyDown: a pending idle timer or in-flight request is now stale.
    func noteKeystroke() {
        generation.invalidate()
        idleTask?.cancel()
        idleTask = nil
        requestTask?.cancel()
        requestTask = nil
        clearActivityBadge()
    }

    /// Focus loss, mode switch, deactivate.
    func cancelAll() {
        noteKeystroke()
        dismiss(countAsDismissed: false)
        hideNotice()
    }

    /// Hide our row (if it is the one showing) and forget the suggestion.
    func dismiss(countAsDismissed: Bool = true) {
        guard pending != nil else { return }
        let ours = CandidatesPanel.shared.acceptTabCandidate()?.isAutoGrammar == true
        pending = nil
        if ours { CandidatesPanel.shared.hide() }
        if countAsDismissed { AutoGrammarCounters.increment(.dismissed) }
    }

    func hideNotice() {
        if isShowingNotice { CandidatesPanel.shared.hide() }
    }

    /// Called after every text-editing keystroke (letters, digits, space, punctuation,
    /// backspace). Restarts the idle timer; nothing is read or sent here.
    /// `prepare` commits any marked (composing) Burmese text and closes word suggestions
    /// right before the read, so the host holds exactly what the user sees.
    func textKeyTyped(
        client: IMKTextInput & NSObjectProtocol,
        isTyping: @escaping () -> Bool,
        prepare: @escaping () -> Void,
        present: @escaping ([Completion]) -> Void
    ) {
        let cfg = RewriteStore.shared.config
        guard cfg.autoGrammarEnabled else { return }
        let bundleID = Self.frontmostBundleID()
        guard cfg.isAutoGrammarAllowed(bundleID: bundleID), !health.isSuppressed(bundleID: bundleID) else { return }

        let token = generation.value
        let delay = UInt64(max(400, cfg.autoGrammarIdleMs)) * 1_000_000
        idleTask?.cancel()
        // Hold the IMK client strongly for the idle window: IMK may hand out a per-event
        // proxy, and a weak reference can be gone by the time the timer fires.
        idleTask = Task { @MainActor [weak self, client] in
            try? await Task.sleep(nanoseconds: delay)
            // A newer keystroke cancelled us: normal while typing, not counted.
            guard let self, !Task.isCancelled, self.generation.isCurrent(token) else { return }
            AutoGrammarCounters.increment(.armed)
            self.fire(client: client, bundleID: bundleID, token: token,
                      isTyping: isTyping, prepare: prepare, present: present)
        }
    }

    // MARK: - Suggest mode: Tab

    /// Read-only: would Tab apply the suggestion right now?
    func canAcceptNow(client: IMKTextInput & NSObjectProtocol) -> Bool {
        guard let p = pending else { return false }
        return verifiedRange(for: p, client: client) != nil
    }

    /// Apply the suggestion if (and only if) the host still shows the original sentence
    /// with the caret at its end. Otherwise insert NOTHING.
    @discardableResult
    func accept(client: IMKTextInput & NSObjectProtocol) -> Bool {
        guard let p = pending else { return false }
        pending = nil
        CandidatesPanel.shared.hide()
        guard let range = verifiedRange(for: p, client: client) else {
            AutoGrammarCounters.increment(.abortedReplace)
            health.recordAbort(bundleID: p.bundleID)
            return false
        }
        client.insertText(p.corrected, replacementRange: range)
        AutoGrammarCounters.increment(.accepted)
        health.recordSuccess(bundleID: p.bundleID)
        recent.insert(p.corrected)
        return true
    }

    // MARK: - Auto mode: undo

    /// Put the user's original sentence back if the corrected text is still untouched.
    @discardableResult
    func undo(client: IMKTextInput & NSObjectProtocol) -> Bool {
        guard let slot = undoSlot else { return false }
        undoSlot = nil
        hideNotice()
        let sel = client.selectedRange()
        let host = client.attributedSubstring(from: slot.range)?.string
        guard let range = slot.verifiedRange(
            hostTextAtRange: host,
            caretLocation: sel.location,
            selectionLength: sel.length
        ) else {
            AutoGrammarCounters.increment(.abortedReplace)
            return false
        }
        client.insertText(slot.original, replacementRange: range)
        // Do not immediately "fix" the text the user just chose to keep.
        recent.insert(slot.original)
        AutoGrammarCounters.increment(.undone)
        return true
    }

    // MARK: - Menu

    func setEnabled(_ enabled: Bool) {
        var cfg = RewriteStore.shared.config
        cfg.autoGrammarEnabled = enabled
        RewriteStore.shared.save(cfg)
        if !enabled { cancelAll() }
    }

    func isAllowed(bundleID: String) -> Bool {
        RewriteStore.shared.config.autoGrammarAllowedBundleIDs.contains(bundleID)
    }

    func canBeAllowed(bundleID: String) -> Bool {
        !bundleID.isEmpty && !RewriteStore.shared.config.deniedBundleIDs.contains(bundleID)
    }

    func setAllowed(_ allowed: Bool, bundleID: String) {
        guard canBeAllowed(bundleID: bundleID) else { return }
        var cfg = RewriteStore.shared.config
        var list = cfg.autoGrammarAllowedBundleIDs.filter { $0 != bundleID }
        if allowed { list.append(bundleID) }
        cfg.autoGrammarAllowedBundleIDs = list
        RewriteStore.shared.save(cfg)
        if allowed { health.recordSuccess(bundleID: bundleID) }  // re-allow = try again
        if !allowed { cancelAll() }
    }

    var applyMode: AutoGrammarApplyMode { RewriteStore.shared.config.autoGrammarApply }

    func setApplyMode(_ mode: AutoGrammarApplyMode) {
        var cfg = RewriteStore.shared.config
        cfg.autoGrammarApply = mode
        RewriteStore.shared.save(cfg)
        cancelAll()
    }

    // MARK: - Internals

    private func fire(
        client: IMKTextInput & NSObjectProtocol,
        bundleID: String,
        token: UInt64,
        isTyping: () -> Bool,
        prepare: @escaping () -> Void,
        present: @escaping ([Completion]) -> Void
    ) {
        AutoGrammarCounters.increment(.fired)
        // A word is still being typed (Burmese composition, an English word with its
        // suggestions open): a pause is not the end of the word. Never commit it for the user.
        if isTyping() {
            note("waiting (word still being typed)")
            AutoGrammarCounters.increment(.skipTyping)
            return
        }
        guard !RewriteController.shared.isActive else {
            AutoGrammarCounters.increment(.skipBusy)
            return
        }
        let cfg = RewriteStore.shared.config

        // 1. Checks that need no text — Secure Input is checked before ANY host read.
        if let skip = AutoGrammarGate.preRead(
            config: cfg,
            bundleID: bundleID,
            secureInput: InputPrivacy.blocked,
            aiReady: AISuggester.shared.isReady
        ) {
            AutoGrammarCounters.increment(.skippedGuard)
            AutoGrammarCounters.increment(AutoGrammarCounters.skipKey(skip))
            return
        }

        // 2. Commit composing text, close word suggestions, then read before the caret.
        prepare()
        let sel = client.selectedRange()
        guard sel.location != NSNotFound, sel.length == 0, sel.location > 0 else {
            note("text selected or caret unknown")
            AutoGrammarCounters.increment(.abortedRead)
            return
        }
        // Mid-text edit (more text right after the caret on the same line): leave it alone.
        let docLen = Int(client.length())
        if docLen > sel.location,
           let after = client.attributedSubstring(from: NSRange(location: sel.location, length: 1))?.string,
           let c = after.first, !c.isNewline {
            note("skipped (editing mid-text)")
            AutoGrammarCounters.increment(.skipMidText)
            return
        }
        let windowLength = min(sel.location, max(64, cfg.maxSourceScalars * 2))
        let windowStart = sel.location - windowLength
        guard let window = client.attributedSubstring(
            from: NSRange(location: windowStart, length: windowLength)
        )?.string,
            (window as NSString).length == windowLength else {
            note("app did not share its text")
            AutoGrammarCounters.increment(.abortedRead)
            health.recordAbort(bundleID: bundleID)
            return
        }
        // Too short / nothing typed on this line: normal, silent.
        guard let extracted = AutoGrammarSentence.extractCurrent(from: window) else {
            note("sentence too short")
            AutoGrammarCounters.increment(.skipShort)
            return
        }
        let sentence = extracted.text
        let range = NSRange(location: windowStart + extracted.utf16Offset, length: extracted.utf16Length)
        let trailing = extracted.trailingUTF16

        guard !recent.contains(sentence) else {
            AutoGrammarCounters.increment(.skipRecent)
            return
        }

        // 3. Text checks (block reasons, Romanized) + rate limit.
        if case .skip(let skip) = AutoGrammarGate.evaluate(
            config: cfg,
            bundleID: bundleID,
            secureInput: InputPrivacy.blocked,
            aiReady: true,
            sentence: sentence
        ) {
            switch skip {
            case .blocked: note("skipped (email, link, path, secret-looking or too long)")
            case .romanized: note("skipped (Romanized Burmese)")
            default: note("skipped")
            }
            AutoGrammarCounters.increment(.skippedGuard)
            AutoGrammarCounters.increment(AutoGrammarCounters.skipKey(skip))
            return
        }
        limiter.maxPerMinute = cfg.autoGrammarMaxPerMinute
        guard limiter.tryAcquire(now: Date()) else {
            AutoGrammarCounters.increment(.skippedGuard)
            note("rate limit reached (\(cfg.autoGrammarMaxPerMinute)/min)")
            AutoGrammarCounters.increment(.skipRateLimited)
            return
        }
        recent.insert(sentence)

        // 4. Mask and send one request on our own task.
        let mask = RewriteMasking.mask(sentence, customTerms: cfg.customMaskTerms)
        let prompt = RewritePrompt.buildAuto(
            maskedSentence: mask.masked,
            register: cfg.professionalRegister,
            unfinished: extracted.unfinished
        )
        let aiConfig = AISuggester.shared.loadConfig()
        let maxTokens = cfg.maxTokens
        let timeout = cfg.requestTimeoutSeconds
        let mode = cfg.autoGrammarApply

        AutoGrammarCounters.increment(.sent)
        setActivityBadge()
        requestTask?.cancel()
        requestTask = Task { @MainActor [weak self, client] in
            let outcome = await AISuggester.requestRawTextDetailed(
                cfg: aiConfig,
                prompt: prompt,
                maxTokens: maxTokens,
                timeout: timeout
            )
            guard let self else { return }
            self.clearActivityBadge()
            guard !InputPrivacy.blocked, !Task.isCancelled, self.generation.isCurrent(token) else {
                AutoGrammarCounters.increment(.staleIdle)
                return
            }

            let raw: String
            switch outcome {
            case .success(let text):
                raw = text
            case .failure:
                self.note("AI request failed (check key / network)")
                AutoGrammarCounters.increment(.requestFailed)
                return
            }
            guard let result = AutoGrammarResponseParser.parse(raw) else {
                AutoGrammarCounters.increment(.badResponse)
                return
            }
            guard result.changed else {
                self.note("no change needed")
                AutoGrammarCounters.increment(.noChange)
                return
            }
            guard AutoGrammarDecision.isAcceptable(corrected: result.corrected, masked: mask.masked),
                  let restored0 = AutoGrammarSurface.restore(corrected: result.corrected, original: sentence, mask: mask) else {
                AutoGrammarCounters.increment(.badResponse)
                return
            }
            let restored = extracted.unfinished
                ? AutoGrammarDecision.keepTrailingPunctuation(original: sentence, corrected: restored0)
                : restored0
            guard AutoGrammarDecision.shouldShow(original: sentence, corrected: restored, changed: true) else {
                AutoGrammarCounters.increment(.noChange)
                return
            }
            guard !AutoGrammarDecision.addsContent(original: sentence, corrected: restored) else {
                self.note("not applied (the AI added words)")
                AutoGrammarCounters.increment(.addedContent)
                return
            }
            let p = Pending(sentence: sentence, range: range, trailing: trailing, corrected: restored, bundleID: bundleID)

            switch mode {
            case .auto:
                guard AutoGrammarDecision.isSafeForAutoApply(original: sentence, corrected: restored) else {
                    AutoGrammarCounters.increment(.badResponse)
                    return
                }
                self.applyNow(p, client: client, present: present)
            case .suggest:
                // Caret must not have moved (mouse clicks produce no keystroke).
                guard self.verifiedRange(for: p, client: client) != nil else {
                    AutoGrammarCounters.increment(.abortedRead)
                    return
                }
                guard !RewriteController.shared.isActive else {
                    AutoGrammarCounters.increment(.skipBusy)
                    return
                }
                AutoGrammarCounters.increment(.shown)
                self.note("suggested (Tab to apply)")
                self.pending = p
                present([.autoGrammar(restored)])
            }
        }
    }

    /// Auto mode: replace now, keep an undo slot, show a short notice.
    private func applyNow(
        _ p: Pending,
        client: IMKTextInput & NSObjectProtocol,
        present: @escaping ([Completion]) -> Void
    ) {
        guard !RewriteController.shared.isActive, let range = verifiedRange(for: p, client: client) else {
            AutoGrammarCounters.increment(.abortedReplace)
            health.recordAbort(bundleID: p.bundleID)
            return
        }
        // Keep the trailing space(s) the user typed after the sentence.
        client.insertText(p.corrected, replacementRange: range)
        let newRange = NSRange(location: range.location, length: (p.corrected as NSString).length)
        undoSlot = AutoGrammarUndoSlot(original: p.sentence, corrected: p.corrected, range: newRange, bundleID: p.bundleID)
        recent.insert(p.corrected)
        health.recordSuccess(bundleID: p.bundleID)
        AutoGrammarCounters.increment(.applied)
        note("fixed")
        StatusBarController.shared.setRewriteActivity(.success)
        let undoGlyph = RewriteStore.shared.undoBinding().menuGlyph
        present([.autoGrammarNotice("Grammar fixed · \(undoGlyph) to undo")])
    }

    private func verifiedRange(for p: Pending, client: IMKTextInput & NSObjectProtocol) -> NSRange? {
        let sel = client.selectedRange()
        let host = client.attributedSubstring(from: p.range)?.string
        return AutoGrammarReplace.verifiedRange(
            sentence: p.sentence,
            sentenceRange: p.range,
            caretLocation: sel.location,
            selectionLength: sel.length,
            hostTextAtRange: host,
            trailingLength: p.trailing
        )
    }

    private func setActivityBadge() {
        guard !RewriteController.shared.isActive else { return }
        ownsActivityBadge = true
        StatusBarController.shared.setRewriteActivity(.sending)
    }

    private func clearActivityBadge() {
        guard ownsActivityBadge else { return }
        ownsActivityBadge = false
        if !RewriteController.shared.isActive {
            StatusBarController.shared.setRewriteActivity(.idle)
        }
    }

    private static func frontmostBundleID() -> String {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    }
}
