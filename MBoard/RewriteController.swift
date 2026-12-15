import AppKit
import Carbon
import Foundation
import InputMethodKit

/// Snapshot of text about to be rewritten + how to replace it on accept.
struct RewriteSnapshot: Equatable {
    enum Source: Equatable {
        case selection
        case imeBuffer
        case clipboard
    }

    var text: String
    var source: Source
    /// UTF-16 NSRange in the host document when selection/buffer replace is known.
    var replacementRange: NSRange?
    var bundleID: String
}

@MainActor
final class RewriteController {
    static let shared = RewriteController()

    enum Phase: Equatable {
        case idle
        case awaitingAppConfirm(snapshot: RewriteSnapshot)
        case awaitingClipboardCopy(savedChangeCount: Int, savedItems: [[String: Data]], bundleID: String)
        case awaitingClipboardPreview(text: String, savedChangeCount: Int, savedItems: [[String: Data]], bundleID: String)
        case pending(snapshot: RewriteSnapshot, mask: RewriteMasking.MaskResult)
        case showingVariants(snapshot: RewriteSnapshot, mask: RewriteMasking.MaskResult, targetEnglish: Bool)
        /// `variantChangeCount` is the pasteboard changeCount right after writing the variant;
        /// restore only when it is still unchanged (user did not copy something else).
        case awaitingTierBPaste(variant: String, savedItems: [[String: Data]], variantChangeCount: Int)
    }

    private(set) var phase: Phase = .idle
    private var clipboardPollTask: Task<Void, Never>?
    private let notFoundRange = NSRange(location: NSNotFound, length: 0)

    private init() {}

    var isActive: Bool {
        if case .idle = phase { return false }
        return true
    }

    func cancel() {
        if WritingToolsPanel.shared.isShowing { WritingToolsPanel.shared.close(notify: false) }
        localTranslationTask?.cancel()
        localTranslationTask = nil
        clipboardPollTask?.cancel()
        clipboardPollTask = nil
        restoreClipboardIfNeeded()
        phase = .idle
        StatusBarController.shared.setRewriteActivity(.idle)
        AISuggester.shared.cancelPending()
    }

    // MARK: - Invoke

    private var command: WritingCommand?
    private var useLocalTranslation = false
    private var useLocalGrammar = false
    private var useLocalRewrite = false
    private var localTranslationTask: Task<Void, Never>?

    func invoke(
        command: WritingCommand? = nil,
        localTranslation: Bool = false,
        localGrammar: Bool = false,
        localRewrite: Bool = false,
        client: IMKTextInput & NSObjectProtocol,
        imeBuffer: String,
        styleContext: String?,
        present: @escaping ([Completion], NSRect) -> Void,
        caret: NSRect
    ) {
        cancel()
        self.command = command
        self.useLocalTranslation = localTranslation
        self.useLocalGrammar = localGrammar
        self.useLocalRewrite = localRewrite

        if localTranslation && !LocalTranslation.ready {
            present([.rewriteError("Download Myanmar Translator in MBoard → Local Models first")], caret)
            return
        }
        guard localTranslation || localGrammar || localRewrite || AISuggester.shared.isReady else {
            StatusBarController.shared.setRewriteActivity(.failure)
            present([.rewriteError("Key missing — Configure AI…", actionID: "configure")], caret)
            return
        }

        // Before any host/clipboard snapshot: Secure Input means we must not read draft text.
        if InputPrivacy.blocked {
            StatusBarController.shared.setRewriteActivity(.failure)
            present([.rewriteError("Secure input is on — Rewrite disabled")], caret)
            return
        }

        let bundleID = frontmostBundleID() ?? ""
        let cfg = RewriteStore.shared.config

        guard !bundleID.isEmpty, cfg.isAllowed(bundleID: bundleID) else {
            RewriteCounters.increment(.allowlistRefuse)
            StatusBarController.shared.setRewriteActivity(.failure)
            present([.rewriteError("Rewrite not enabled for this app")], caret)
            return
        }

        // Prefer Tier A snapshot.
        if let snap = snapshotTierA(client: client, imeBuffer: imeBuffer, bundleID: bundleID) {
            if RewriteStore.shared.needsConfirm(bundleID: bundleID) {
                phase = .awaitingAppConfirm(snapshot: snap)
                let name = RewriteAppNaming.shortAppName(bundleID)
                let label = cfg.isBrowser(bundleID: bundleID)
                    ? "Allow AI Writing in \(name) this session?"
                    : "Allow AI Writing in \(name)?"
                present([.rewriteConfirm(label, actionID: "confirm-app")], caret)
                return
            }
            beginRewrite(snapshot: snap, styleContext: styleContext, present: present, caret: caret)
            return
        }

        // Tier A hosts (WhatsApp Desktop / Messages / Notes): never degrade to clipboard
        // guidance when the compose field is empty or unreadable — that looks like a hang
        // after the first successful rewrite (caret collapsed + IME buffer cleared).
        if cfg.isTierA(bundleID: bundleID) {
            StatusBarController.shared.setRewriteActivity(.failure)
            present([.rewriteError("Select draft text, then retry")], caret)
            return
        }

        // Tier B clipboard path (browsers / opaque compose).
        beginTierB(bundleID: bundleID, present: present, caret: caret)
    }

    func handlePick(
        _ completion: Completion,
        client: IMKTextInput & NSObjectProtocol,
        styleContext: String?,
        present: @escaping ([Completion], NSRect) -> Void,
        caret: NSRect
    ) -> Bool {
        guard isActive || completion.isRewrite || completion.isNonInsertableRow else { return false }

        switch completion.action {
        case .rewriteAction(let id):
            return handleAction(id, client: client, styleContext: styleContext, present: present, caret: caret)
        case .rewriteInsert:
            insertVariant(completion.title, client: client, present: present, caret: caret)
            return true
        default:
            if completion.isNonInsertableRow {
                // Tab/Enter on error → dismiss (or configure).
                if completion.isErrorRow, case .rewriteAction(let id) = completion.action, id == "configure" {
                    return handleAction("configure", client: client, styleContext: styleContext, present: present, caret: caret)
                }
                cancel()
                CandidatesPanel.shared.hide()
                return true
            }
            return false
        }
    }

    // MARK: - Internals

    private func handleAction(
        _ id: String,
        client: IMKTextInput & NSObjectProtocol,
        styleContext: String?,
        present: @escaping ([Completion], NSRect) -> Void,
        caret: NSRect
    ) -> Bool {
        switch id {
        case "configure":
            cancel()
            CandidatesPanel.shared.hide()
            _ = AISuggester.shared.loadConfig()
            KeyboardSettings.shared.show(ai: true)
            return true
        case "confirm-app":
            if case .awaitingAppConfirm(let snap) = phase {
                RewriteStore.shared.markConfirmed(bundleID: snap.bundleID)
                beginRewrite(snapshot: snap, styleContext: styleContext, present: present, caret: caret)
            }
            return true
        case "confirm-clipboard":
            if case .awaitingClipboardPreview(let text, _, let savedItems, let bundleID) = phase {
                let snap = RewriteSnapshot(
                    text: text,
                    source: .clipboard,
                    replacementRange: nil,
                    bundleID: bundleID
                )
                beginRewrite(
                    snapshot: snap,
                    styleContext: styleContext,
                    present: present,
                    caret: caret,
                    savedClipboard: savedItems
                )
            }
            return true
        case "refuse-confirm":
            RewriteCounters.increment(.confirmRefuse)
            cancel()
            CandidatesPanel.shared.hide()
            return true
        case "local-back":
            reopenWritingPanel()
            return true
        case "dismiss":
            cancel()
            CandidatesPanel.shared.hide()
            return true
        default:
            cancel()
            CandidatesPanel.shared.hide()
            return true
        }
    }

    private func beginTierB(
        bundleID: String,
        present: @escaping ([Completion], NSRect) -> Void,
        caret: NSRect
    ) {
        let pb = NSPasteboard.general
        let savedChangeCount = pb.changeCount
        let savedItems = snapshotPasteboard(pb)
        phase = .awaitingClipboardCopy(
            savedChangeCount: savedChangeCount,
            savedItems: savedItems,
            bundleID: bundleID
        )
        present([
            .rewriteGuidance("Select draft → Copy (⌘C). Esc cancels.", actionID: "dismiss"),
        ], caret)

        clipboardPollTask?.cancel()
        clipboardPollTask = Task { @MainActor [weak self] in
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self else { return }
                guard case .awaitingClipboardCopy(let baseline, let saved, let bid) = self.phase else { return }
                guard !InputPrivacy.blocked else { self.cancel(); return }
                let count = NSPasteboard.general.changeCount
                guard count != baseline else { continue }
                guard let text = NSPasteboard.general.string(forType: .string)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { continue }
                self.phase = .awaitingClipboardPreview(
                    text: text,
                    savedChangeCount: count,
                    savedItems: saved,
                    bundleID: bid
                )
                let preview = Self.previewPrefix(text, max: 48)
                let caretNow = caret
                present([
                    .rewriteConfirm((self.useLocalTranslation || self.useLocalGrammar || self.useLocalRewrite) ? "Use copied text on this Mac? (⇥ confirm)"
                                    : "Send “\(preview)” to AI? (⇥ confirm)", actionID: "confirm-clipboard"),
                    .rewriteGuidance("Esc cancels — clipboard will be restored", actionID: "refuse-confirm"),
                ], caretNow)
                return
            }
            guard let self else { return }
            if case .awaitingClipboardCopy = self.phase {
                self.cancel()
                StatusBarController.shared.setRewriteActivity(.failure)
                present([.rewriteError("Copy timed out — try again")], caret)
            }
        }
    }

    private var pendingSavedClipboard: [[String: Data]]?
    /// Last AI Writing request, so "More options" can reopen the panel on the same text.
    private var lastWriting: (snapshot: RewriteSnapshot, mask: RewriteMasking.MaskResult,
                              tab: LocalWritingAction.Tab,
                              present: ([Completion], NSRect) -> Void, caret: NSRect)?

    /// True while an AI Writing result (or error) is showing and ← can reopen the panel.
    var canReopenWritingPanel: Bool {
        guard useLocalRewrite, lastWriting != nil else { return false }
        if case .showingVariants = phase { return true }
        return false
    }

    func reopenWritingPanel() {
        guard let w = lastWriting else { return }
        localTranslationTask?.cancel()
        showWritingPanel(snapshot: w.snapshot, mask: w.mask, tab: w.tab, present: w.present, caret: w.caret)
    }

    /// iOS-style AI Writing panel: Improve / Translate / Adjust Tone / Reply.
    private func showWritingPanel(snapshot: RewriteSnapshot, mask: RewriteMasking.MaskResult,
                                  tab: LocalWritingAction.Tab,
                                  present: @escaping ([Completion], NSRect) -> Void, caret: NSRect) {
        phase = .pending(snapshot: snapshot, mask: mask)
        CandidatesPanel.shared.hide()
        let setup: WritingToolsPanel.Setup
        if LocalRewrite.qwenReady || LocalRewrite.ollamaSeen { setup = .none }
        else if StatusBarController.shared.isDownloadingRewriteModel { setup = .downloading }
        else if !LocalRewrite.qwenSupported { setup = .unsupported }
        else { setup = .needsDownload }
        WritingToolsPanel.shared.show(near: caret, tab: tab, setup: setup, onPick: { [weak self] action in
            self?.runLocal(action, snapshot: snapshot, mask: mask, present: present, caret: caret)
        }, onSetup: { [weak self] download in
            self?.cancel()
            if download { StatusBarController.shared.startRewriteDownload() }
        }, onClose: { [weak self] in
            self?.cancel()
        })
        // Ollama may have started since the last probe; refresh for next time.
        Task { @MainActor in LocalRewrite.ollamaSeen = await LocalRewrite.ollamaReachable() }
    }

    private func runLocal(_ action: LocalWritingAction, snapshot: RewriteSnapshot, mask: RewriteMasking.MaskResult,
                          present: @escaping ([Completion], NSRect) -> Void, caret: NSRect) {
        lastWriting = (snapshot, mask, action.tab, present, caret)
        if action.isTranslation && !LocalTranslation.ready {
            cancel()
            present([.rewriteError("Download Myanmar Translator in MBoard → Local Models first"),
                     .rewriteGuidance("← More options", actionID: "local-back")], caret)
            return
        }
        phase = .pending(snapshot: snapshot, mask: mask)
        StatusBarController.shared.setRewriteActivity(.sending)
        let working = action == .grammar ? "Checking English grammar on this Mac…"
            : action.isTranslation ? "Translating on this Mac…" : "\(action.resultLabel) on this Mac…"
        present([.rewriteGuidance(working, actionID: "dismiss")], caret)
        let target = action.translationTarget ?? LocalTranslation.target(for: snapshot.text)
        let offerBack = useLocalRewrite
        localTranslationTask = Task { @MainActor [weak self] in
            do {
                var warnings: [String] = []
                var engineName = ""
                let result: String
                if action.isTranslation {
                    result = try await LocalTranslation.translate(snapshot.text, target: target)
                } else {
                    let edit = try await LocalGrammar.edit(snapshot.text, action: action)
                    result = edit.text
                    warnings = edit.warnings
                    engineName = edit.engine.shortLabel
                }
                guard let self, !Task.isCancelled, !InputPrivacy.blocked,
                      case .pending(let active, _) = self.phase, active == snapshot else { return }
                let back: [Completion] = offerBack ? [.rewriteGuidance("← More options (←)", actionID: "local-back")] : []
                if !action.isTranslation && result == snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                    self.phase = .showingVariants(snapshot: snapshot, mask: mask, targetEnglish: true)
                    StatusBarController.shared.setRewriteActivity(.idle)
                    present([.rewriteGuidance(action == .grammar ? "No grammar corrections suggested" : "No changes suggested", actionID: "dismiss")] + back, caret)
                    return
                }
                self.phase = .showingVariants(snapshot: snapshot, mask: mask, targetEnglish: action.isTranslation ? target == "en" : true)
                StatusBarController.shared.setRewriteActivity(.success)
                let base = action.isTranslation ? "Local" : action.shortTitle
                let tone = engineName.isEmpty ? base : base + " · " + engineName
                // The result stays first so Tab inserts it; warnings and "More options" sit below.
                present([.rewriteVariant(text: result, tone: tone)] + warnings.map { .rewriteGuidance($0) } + back, caret)
            } catch {
                guard let self, !Task.isCancelled,
                      case .pending(let active, _) = self.phase, active == snapshot else { return }
                let back: [Completion] = offerBack ? [.rewriteGuidance("← More options (←)", actionID: "local-back")] : []
                if offerBack {
                    self.phase = .showingVariants(snapshot: snapshot, mask: mask, targetEnglish: true)
                } else {
                    self.cancel()
                }
                StatusBarController.shared.setRewriteActivity(.failure)
                present([.rewriteError(error.localizedDescription)] + back, caret)
                if !action.isTranslation && error.localizedDescription == LocalRewrite.setupMessage {
                    StatusBarController.shared.presentRewriteSetup(automatic: true)
                }
            }
        }
    }

    private func beginRewrite(
        snapshot: RewriteSnapshot,
        styleContext: String?,
        present: @escaping ([Completion], NSRect) -> Void,
        caret: NSRect,
        savedClipboard: [[String: Data]]? = nil
    ) {
        // Defense in depth (confirm paths): never send while Secure Input is on.
        if InputPrivacy.blocked {
            phase = .idle
            StatusBarController.shared.setRewriteActivity(.failure)
            restorePasteboard(savedClipboard)
            present([.rewriteError("Secure input is on — Rewrite disabled")], caret)
            return
        }

        let cfg = RewriteStore.shared.config
        if let reason = RewriteMasking.blockReason(for: snapshot.text, maxScalars: cfg.maxSourceScalars) {
            RewriteCounters.increment(.rejectMask)
            let msg: String
            switch reason {
            case .empty: msg = "Nothing to rewrite"
            case .tooLong: msg = "Draft too long (max \(cfg.maxSourceScalars) chars)"
            case .handleOrURL: msg = "Remove @ / links, then retry"
            case .path: msg = "Remove file paths, then retry"
            case .secret: msg = "Looks like a secret — Rewrite disabled"
            }
            phase = .idle
            StatusBarController.shared.setRewriteActivity(.failure)
            restorePasteboard(savedClipboard)
            present([.rewriteError(msg)], caret)
            return
        }

        let mask = RewriteMasking.mask(snapshot.text, customTerms: cfg.customMaskTerms)
        if useLocalTranslation || useLocalGrammar || useLocalRewrite {
            pendingSavedClipboard = savedClipboard
            if useLocalTranslation {
                runLocal(.translateAuto, snapshot: snapshot, mask: mask, present: present, caret: caret)
            } else if useLocalGrammar {
                runLocal(.grammar, snapshot: snapshot, mask: mask, present: present, caret: caret)
            } else {
                showWritingPanel(snapshot: snapshot, mask: mask, tab: .improve, present: present, caret: caret)
            }
            return
        }
        phase = .pending(snapshot: snapshot, mask: mask)
        StatusBarController.shared.setRewriteActivity(.sending)
        pendingSavedClipboard = savedClipboard
        present([.rewriteGuidance("Rewriting…", actionID: "dismiss")], caret)

        let targetEnglish = command?.englishTarget(snapshot.text) ?? RewriteMasking.prefersEnglishTarget(snapshot.text)
        let hint = targetEnglish ? "English" : "same-as-source"
        AISuggester.shared.requestRewrite(
            command: command,
            maskedDraft: mask.masked,
            targetHint: hint,
            styleContext: styleContext,
            register: cfg.professionalRegister,
            promptVersion: cfg.rewritePromptVersion,
            maxTokens: cfg.maxTokens,
            timeout: cfg.requestTimeoutSeconds
        ) { [weak self] result in
            guard let self else { return }
            guard !InputPrivacy.blocked else { self.cancel(); return }
            guard case .pending(let snap, let maskResult) = self.phase else { return }
            let parsed: RewriteAxisVariants
            switch result {
            case .failure(let failure):
                RewriteCounters.increment(.rejectJSON)
                self.phase = .idle
                self.restorePasteboard(self.pendingSavedClipboard)
                self.pendingSavedClipboard = nil
                switch failure {
                case .cancelled:
                    StatusBarController.shared.setRewriteActivity(.idle)
                    return
                case .disabledOrMissingKey, .keyRejected, .quotaExceeded:
                    StatusBarController.shared.setRewriteActivity(.failure)
                    present([.rewriteError(failure.toastMessage, actionID: "configure")], caret)
                case .network, .httpStatus, .modelUnavailable, .badResponse:
                    StatusBarController.shared.setRewriteActivity(.failure)
                    present([.rewriteError(failure.toastMessage)], caret)
                }
                return
            case .success(let value):
                parsed = value
            }

            let collapsed = RewriteResponseParser.collapseRuntimeDuplicates(parsed)
            if collapsed.count < parsedAxesCount(parsed) {
                RewriteCounters.increment(.rejectDup)
            }

            var rows: [Completion] = []
            var rejectedBadResponse = false
            for (tone, text) in collapsed {
                if self.command != nil {
                    let hasMyanmar = text.unicodeScalars.contains { (0x1000...0x102A).contains($0.value) }
                    if targetEnglish == hasMyanmar { continue }
                }
                guard RewriteMasking.isAcceptableVariant(text, sourceMasked: maskResult.masked) else {
                    if RewriteMasking.looksLikeZawgyi(text)
                        || RewriteMasking.exceedsRunawayLength(text, sourceMasked: maskResult.masked)
                        || !RewriteMasking.keepsKeyTerms(text, source: maskResult.masked) {
                        rejectedBadResponse = true
                    }
                    continue
                }
                guard let unmasked = RewriteMasking.unmask(text, map: maskResult.map, targetEnglish: targetEnglish) else {
                    continue
                }
                rows.append(.rewriteVariant(text: unmasked, tone: tone))
            }

            guard !rows.isEmpty else {
                RewriteCounters.increment(.rejectMask)
                self.phase = .idle
                StatusBarController.shared.setRewriteActivity(.failure)
                self.restorePasteboard(self.pendingSavedClipboard)
                self.pendingSavedClipboard = nil
                let msg = rejectedBadResponse
                    ? "Rewrite failed — try again"
                    : "Rewrite failed — placeholders mismatch"
                present([.rewriteError(msg)], caret)
                return
            }

            self.phase = .showingVariants(snapshot: snap, mask: maskResult, targetEnglish: targetEnglish)
            StatusBarController.shared.setRewriteActivity(.success)
            present(rows, caret)
        }
    }

    private func parsedAxesCount(_ v: RewriteAxisVariants) -> Int { 3 }

    private func insertVariant(
        _ text: String,
        client: IMKTextInput & NSObjectProtocol,
        present: @escaping ([Completion], NSRect) -> Void,
        caret: NSRect
    ) {
        guard case .showingVariants(let snap, _, _) = phase else {
            // Stale rows have no verified insertion target.
            cancel()
            CandidatesPanel.shared.hide()
            return
        }

        guard !InputPrivacy.blocked, snap.bundleID == frontmostBundleID() else {
            cancel()
            CandidatesPanel.shared.hide()
            return
        }
        switch snap.source {
        case .selection, .imeBuffer:
            if let range = snap.replacementRange, range.location != NSNotFound {
                // Revalidate: range must still contain the snapshotted draft text.
                if let current = readSubstring(client: client, range: range), current == snap.text {
                    client.insertText(text, replacementRange: range)
                } else {
                    phase = .idle
                    StatusBarController.shared.setRewriteActivity(.failure)
                    pendingSavedClipboard = nil
                    present([.rewriteError("Text changed — rewrite cancelled")], caret)
                    return
                }
            } else {
                // Fall back: replace tracked UTF-16 length before caret when possible.
                let sel = client.selectedRange()
                let len = (snap.text as NSString).length
                if sel.location != NSNotFound, sel.location >= len, len > 0 {
                    let rep = NSRange(location: sel.location - len, length: len)
                    if let current = readSubstring(client: client, range: rep), current == snap.text {
                        client.insertText(text, replacementRange: rep)
                    } else if snap.source == .imeBuffer {
                        // IME-owned buffer: host may not expose substring; insert at caret.
                        client.insertText(text, replacementRange: notFoundRange)
                    } else {
                        phase = .idle
                        StatusBarController.shared.setRewriteActivity(.failure)
                        pendingSavedClipboard = nil
                        present([.rewriteError("Text changed — rewrite cancelled")], caret)
                        return
                    }
                } else {
                    client.insertText(text, replacementRange: notFoundRange)
                }
            }
            RewriteCounters.increment(.accept)
            RewriteCounters.increment(.replace)
            restorePasteboard(pendingSavedClipboard)
            pendingSavedClipboard = nil
            phase = .idle
            StatusBarController.shared.setRewriteActivity(.idle)
            CandidatesPanel.shared.hide()

        case .clipboard:
            let saved = pendingSavedClipboard ?? []
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            let variantCount = pb.changeCount
            phase = .awaitingTierBPaste(variant: text, savedItems: saved, variantChangeCount: variantCount)
            RewriteCounters.increment(.accept)
            present([
                .rewriteGuidance("Paste (⌘V) to insert. Clipboard restores after.", actionID: "dismiss"),
            ], caret)
            // Best-effort restore after a short window so Paste can happen first.
            // Skip restore if the user copied something else (changeCount moved).
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self else { return }
                if case .awaitingTierBPaste(_, let items, let expectedCount) = self.phase {
                    if NSPasteboard.general.changeCount == expectedCount {
                        self.restorePasteboard(items)
                    }
                    self.pendingSavedClipboard = nil
                    self.phase = .idle
                    StatusBarController.shared.setRewriteActivity(.idle)
                }
            }
        }
    }

    // MARK: - Snapshot helpers

    func snapshotTierA(
        client: IMKTextInput & NSObjectProtocol,
        imeBuffer: String,
        bundleID: String
    ) -> RewriteSnapshot? {
        let cfg = RewriteStore.shared.config

        // 1) Host selection with readable substring.
        let sel = client.selectedRange()
        if sel.location != NSNotFound, sel.length > 0 {
            if let sub = readSubstring(client: client, range: sel), !sub.isEmpty {
                return RewriteSnapshot(
                    text: sub,
                    source: .selection,
                    replacementRange: sel,
                    bundleID: bundleID
                )
            }
        }

        // 2) IME-owned buffer (composition / english word / rolling).
        let buffer = imeBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !buffer.isEmpty {
            let utf16Len = (buffer as NSString).length
            var range: NSRange?
            if sel.location != NSNotFound, sel.location >= utf16Len {
                range = NSRange(location: sel.location - utf16Len, length: utf16Len)
            }
            return RewriteSnapshot(
                text: buffer,
                source: .imeBuffer,
                replacementRange: range,
                bundleID: bundleID
            )
        }

        // 3) Tier A hosts: caret-only after a prior replace — selection collapses and the
        // IME buffer was cleared on accept. Read the compose field via documentLength.
        if cfg.isTierA(bundleID: bundleID),
           sel.location != NSNotFound,
           let snap = snapshotTierADocument(client: client, bundleID: bundleID, caret: sel) {
            return snap
        }

        return nil
    }

    /// Full-field / caret-window snapshot for Tier A hosts when there is no selection
    /// and no IME-owned buffer. Returns nil when the host lies about length or is opaque.
    func snapshotTierADocument(
        client: IMKTextInput & NSObjectProtocol,
        bundleID: String,
        caret: NSRange
    ) -> RewriteSnapshot? {
        let docLen = Int(client.length())
        guard docLen > 0 else { return nil }

        let cfg = RewriteStore.shared.config
        let range = RewriteDocumentSnapshot.range(
            documentLength: docLen,
            caretLocation: Int(caret.location),
            maxScalars: cfg.maxSourceScalars
        )
        guard range.length > 0,
              let text = readSubstring(client: client, range: range) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return RewriteSnapshot(
            text: text,
            source: .selection,
            replacementRange: range,
            bundleID: bundleID
        )
    }

    private func readSubstring(client: IMKTextInput & NSObjectProtocol, range: NSRange) -> String? {
        if let attr = client.attributedSubstring(from: range)?.string,
           !attr.isEmpty {
            return attr
        }
        // Some hosts expose string via attributedSubstring only; nothing else portable.
        return nil
    }

    func frontmostBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    static func previewPrefix(_ text: String, max: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= max { return trimmed }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: max)
        return String(trimmed[..<idx]) + "…"
    }

    // MARK: - Pasteboard save/restore

    private func snapshotPasteboard(_ pb: NSPasteboard) -> [[String: Data]] {
        var items: [[String: Data]] = []
        for item in pb.pasteboardItems ?? [] {
            var map: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    map[type.rawValue] = data
                }
            }
            if !map.isEmpty { items.append(map) }
        }
        return items
    }

    private func restorePasteboard(_ items: [[String: Data]]?) {
        guard let items else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        guard !items.isEmpty else { return }
        var newItems: [NSPasteboardItem] = []
        for map in items {
            let item = NSPasteboardItem()
            for (type, data) in map {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            newItems.append(item)
        }
        pb.writeObjects(newItems)
    }

    private func restoreClipboardIfNeeded() {
        switch phase {
        case .awaitingClipboardCopy(_, let saved, _),
             .awaitingClipboardPreview(_, _, let saved, _):
            restorePasteboard(saved)
        case .awaitingTierBPaste(_, let saved, let expectedCount):
            // Only restore if pasteboard still holds our variant (user didn't overwrite).
            if NSPasteboard.general.changeCount == expectedCount {
                restorePasteboard(saved)
            }
        default:
            restorePasteboard(pendingSavedClipboard)
        }
        pendingSavedClipboard = nil
    }
}
