import AppKit
import Carbon
import Foundation

@MainActor
final class StatusBarController: NSObject {
    static let shared = StatusBarController()

    private var statusItem: NSStatusItem?
    /// Fires after `KeyboardIconAnimation.idleTimeout` without typing — freezes on frame 0.
    private var idleTimer: Timer?
    private var rewriteBadgeClearTimer: Timer?
    private var frameIndex = 0
    private var lastTypeTime: Date = .distantPast
    private var lastAdvanceTime: Date = .distantPast
    /// Recent `pulseTyping` timestamps inside the rate window (for glow).
    private var pulseTimestamps: [Date] = []
    private(set) var rewriteActivity: RewriteActivity = .idle

    private(set) var currentLanguage: Language = .burmese
    private(set) var isActiveInputSource: Bool = false
    var onToggleLanguage: (() -> Void)?
    var onToggleSuggestions: (() -> Void)?
    var onToggleAI: (() -> Void)?
    var onOpenAIConfig: (() -> Void)?
    var onClearLearned: (() -> Void)?
    var onRefreshAIProfile: (() -> Void)?
    var onRewrite: (() -> Void)?
    var onLocalTranslate: ((Bool) -> Void)?
    var onLocalGrammar: (() -> Void)?
    private var downloadingLocalModel = false
    private var downloadingRewriteModel = false
    private weak var rewriteModelHeader: NSMenuItem?
    private var rewriteProgressTimer: Timer?
    private var localTranslateKey: EventHotKeyRef?
    private var localTranslateHandler: EventHandlerRef?

    private func setLocalTranslateHotkey(_ active: Bool) {
        if !active {
            if let ref = localTranslateKey { UnregisterEventHotKey(ref) }
            localTranslateKey = nil
            return
        }
        if localTranslateHandler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.signature == 0x4d424c54, id.id == 1 else { return OSStatus(eventNotHandledErr) }
                // Carbon can reach this key even if the editor doesn't send modified keyDown to IMK.
                DispatchQueue.main.async {
                    let controller = StatusBarController.shared
                    guard controller.isActiveInputSource, !InputPrivacy.blocked else { return }
                    controller.onLocalTranslate?(true)
                }
                return noErr
            }, 1, &kind, nil, &localTranslateHandler)
            guard result == noErr else { return }
        }
        if localTranslateKey == nil {
            _ = RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey),
                 EventHotKeyID(signature: 0x4d424c54, id: 1), GetApplicationEventTarget(),
                 UInt32(kEventHotKeyExclusive), &localTranslateKey)
        }
    }

    private var animationEnabled: Bool {
        if UserDefaults.standard.object(forKey: "mboardAnimationEnabled") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "mboardAnimationEnabled")
    }

    /// Colourful icon is on by default; the menu toggle falls back to the classic template icon.
    private var colorEnabled: Bool {
        if UserDefaults.standard.object(forKey: "mboardIconColorEnabled") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "mboardIconColorEnabled")
    }

    private var shouldUseColorIcon: Bool {
        colorEnabled
            && isActiveInputSource
            && !NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    }

    private var suggestionsEnabled: Bool {
        if UserDefaults.standard.object(forKey: "wordSuggestionsEnabled") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "wordSuggestionsEnabled")
    }

    func start() {
        guard statusItem == nil else { return }
        // Preconditions for phase tables run once when the renderer is first touched.
        _ = KeyboardIconRenderer.phaseCount

        // Icon-only menubar item (animated keyboard). Language M/E for the *system*
        // Input menu comes from ComponentInputModeDict icons — not this NSStatusItem.
        // A separate "MBoard" label beside the system input-source icon is macOS's
        // Input menu (ModeNameVisible), not this NSStatusItem — toggle it from our menu.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.title = ""
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
        }
        statusItem = item

        updateAppearance()
        rebuildMenu()
        // No animation timer until the first pulseTyping (battery).

        // Reduce Motion / Differentiate Without Colour can change while MBoard is running.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAccessibilityDisplayOptionsChanged()
            }
        }

        UpdateChecker.shared.onStateChanged = { [weak self] in
            self?.updateAppearance()
            self?.rebuildMenu()
        }
        UpdateChecker.shared.startPeriodicChecks()

        AIUserLearner.shared.onStateChanged = { [weak self] in
            self?.rebuildMenu()
        }

        // Phase-2 AI Smart Suggestions ✦: arm only when Rewrite is idle
        // (and not during a success/failure flash).
        AISuggester.shared.shouldArmSuggestionBadge = { [weak self] in
            guard let self else { return false }
            return !RewriteController.shared.isActive && self.rewriteActivity == .idle
        }
        AISuggester.shared.onSuggestionBadge = { [weak self] arm in
            guard let self else { return }
            if arm {
                self.setRewriteActivity(.sending)
            } else if self.rewriteActivity == .sending, !RewriteController.shared.isActive {
                self.setRewriteActivity(.idle)
            }
        }
    }

    func setActiveInputSource(_ active: Bool) {
        guard isActiveInputSource != active else { return }
        isActiveInputSource = active
        setLocalTranslateHotkey(active)
        if !active {
            frameIndex = 0
            stopIdleTimer(resetFrame: true)
        }
        // Inactive never draws a badge (see RewriteActivityBadge.shouldShow); state stays
        // so a mid-flight rewrite can re-show ✦ when MBoard becomes active again.
        updateAppearance()
        rebuildMenu()
    }

    func setLanguage(_ lang: Language) {
        currentLanguage = lang
        updateAppearance()
        rebuildMenu()
    }

    /// Drive icon animation from key activity: rate-limited phase advance + idle arm.
    func pulseTyping() {
        let now = Date()
        lastTypeTime = now
        pulseTimestamps.append(now)
        pulseTimestamps = KeyboardIconAnimation.prunedTimestamps(pulseTimestamps, now: now)

        guard animationAllowed else {
            frameIndex = 0
            updateAppearance()
            return
        }
        guard isActiveInputSource else { return }

        if KeyboardIconAnimation.shouldAdvance(now: now, lastAdvance: lastAdvanceTime) {
            frameIndex = (frameIndex + 1) % KeyboardIconRenderer.phaseCount
            lastAdvanceTime = now
        }
        armIdleTimer()
        updateAppearance()
    }

    /// Drive the menu-bar ✦ badge for AI Rewrite (sending / brief success / failure).
    /// Success and failure auto-clear to idle; sending stays until the next call.
    /// Reduce Motion / animation-off still show a static ✦ while sending.
    func setRewriteActivity(_ activity: RewriteActivity) {
        rewriteBadgeClearTimer?.invalidate()
        rewriteBadgeClearTimer = nil
        rewriteActivity = activity
        updateAppearance()
        if activity == .idle {
            // If typing already went idle while a badge was held, freeze now.
            let quiet = Date().timeIntervalSince(lastTypeTime) >= KeyboardIconAnimation.idleTimeout
            if quiet { enterIdleIconState() }
            return
        }
        guard activity == .success || activity == .failure else { return }
        let delay = RewriteActivityBadge.resultFlashSeconds
        rewriteBadgeClearTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.rewriteActivity == activity else { return }
                self.rewriteActivity = .idle
                self.rewriteBadgeClearTimer = nil
                self.updateAppearance()
                let quiet = Date().timeIntervalSince(self.lastTypeTime) >= KeyboardIconAnimation.idleTimeout
                if quiet { self.enterIdleIconState() }
            }
        }
        if let rewriteBadgeClearTimer {
            RunLoop.main.add(rewriteBadgeClearTimer, forMode: .common)
        }
    }

    func refreshMenu() {
        updateAppearance()
        rebuildMenu()
    }

    /// Select the *mode* for the current language — not the parent IM.
    /// Parent `com.jeffreythaw.inputmethod.MBoard` is mode-enabled and `selectable=false`
    /// (`TISSelect` → -50). Only `.Burmese` / `.English` can become CURRENT.
    func selectMBoardInputSource() {
        let modeID = currentLanguage == .english
            ? "com.jeffreythaw.inputmethod.MBoard.English"
            : "com.jeffreythaw.inputmethod.MBoard.Burmese"
        Self.selectInputSource(id: modeID)
    }

    /// Select a TIS source by id. Never enables.
    ///
    /// `TISEnableInputSource` — even on a source that already looks enabled — can create
    /// extra enabled Input Mode instances with the same id (duplicate “English (MBoard)”
    /// in the system Input menu). `enableInputSourceIfNeeded` used to gate on
    /// `list.first`’s IsEnabled flag, which is wrong once phantoms exist: a disabled
    /// phantom can sit ahead of an already-enabled real mode, so ⇧Space re-enables and
    /// multiplies entries. Install scripts do one-time Enable; the hot path must only
    /// `TISSelect`.
    ///
    /// Calling Enable from inside the IM also opens System Settings → Keyboard and the
    /// “Allow MBoard to enable MBoard?” sheet (⇧Space MM→EN regression after PR #18).
    ///
    /// After select-only, TextInputMenuAgent often keeps the previous M/E glyph even when
    /// TIS CURRENT is already the new mode. Posting
    /// `AppleSelectedInputSourcesChangedNotification` refreshes the menu icon without
    /// `killall TextInputMenuAgent`. When CURRENT sticks on the parent IM, bounce via
    /// the other MBoard mode then re-select (still no Enable).
    static func selectInputSource(id: String) {
        guard tisSelect(id: id) else { return }

        if currentKeyboardSourceID() != id,
           id.hasSuffix(".Burmese") || id.hasSuffix(".English") {
            let other = id.hasSuffix(".English")
                ? "com.jeffreythaw.inputmethod.MBoard.Burmese"
                : "com.jeffreythaw.inputmethod.MBoard.English"
            _ = tisSelect(id: other)
            _ = tisSelect(id: id)
        }

        if currentKeyboardSourceID() == id {
            notifyInputSourceMenuIconChanged()
        }
    }

    @discardableResult
    private static func tisSelect(id: String) -> Bool {
        // Prefer an already-enabled instance so we do not select a phantom copy.
        if let enabled = enabledSources(id: id).first {
            return TISSelectInputSource(enabled) == noErr
        }
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let src = list.first else { return false }
        return TISSelectInputSource(src) == noErr
    }

    /// Sources with this id that appear in the enabled-only TIS list.
    private static func enabledSources(id: String) -> [TISInputSource] {
        let enabled = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return enabled.filter { src in
            guard let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return false }
            let sid = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
            return sid == id
        }
    }

    private static func currentKeyboardSourceID() -> String? {
        guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(cur, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? String
    }

    /// Soft-refresh TextInputMenuAgent’s M↔E glyph after a mode select-only path.
    private static func notifyInputSourceMenuIconChanged() {
        let center = DistributedNotificationCenter.default()
        center.postNotificationName(
            NSNotification.Name("AppleSelectedInputSourcesChangedNotification"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    /// Animation may run only when the user toggle is on and Reduce Motion is off.
    private var animationAllowed: Bool {
        animationEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func handleAccessibilityDisplayOptionsChanged() {
        if !animationAllowed {
            stopIdleTimer(resetFrame: true)
        }
        updateAppearance()
    }

    /// Restart the ~10s idle watchdog; when it fires, freeze on frame 0 (no repeating tick).
    private func armIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard animationAllowed, isActiveInputSource else { return }
        let timeout = KeyboardIconAnimation.idleTimeout
        idleTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.enterIdleIconState()
            }
        }
        if let idleTimer {
            RunLoop.main.add(idleTimer, forMode: .common)
        }
    }

    private func stopIdleTimer(resetFrame: Bool) {
        idleTimer?.invalidate()
        idleTimer = nil
        if resetFrame {
            frameIndex = 0
            pulseTimestamps.removeAll(keepingCapacity: false)
        }
    }

    private func enterIdleIconState() {
        idleTimer?.invalidate()
        idleTimer = nil
        // Hold frame during an in-flight Rewrite badge so we don't snap mid-✦.
        if rewriteActivity != .idle { return }
        frameIndex = 0
        pulseTimestamps.removeAll(keepingCapacity: false)
        updateAppearance()
    }

    private var currentGlowAlpha: CGFloat {
        let now = Date()
        let count = KeyboardIconAnimation.pulseCount(in: pulseTimestamps, now: now)
        if count == 0 { return CGFloat(KeyboardIconAnimation.glowAlpha(pulseCountInWindow: 0)) }
        return CGFloat(KeyboardIconAnimation.glowAlpha(pulseCountInWindow: count))
    }

    private func updateAppearance() {
        guard let button = statusItem?.button else { return }
        // Keep square / image-only every tick — AppKit can restore a title after menu rebuilds.
        statusItem?.length = NSStatusItem.squareLength
        button.imagePosition = .imageOnly
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        let useColor = shouldUseColorIcon
        let glow = (animationAllowed && isActiveInputSource) ? currentGlowAlpha : 0.35
        let phase = animationAllowed ? frameIndex : 0
        let base: NSImage = useColor
            ? KeyboardIconRenderer.colorFrame(
                phase: phase,
                language: currentLanguage,
                glowAlpha: glow
            )
            : KeyboardIconRenderer.monochromeFrame(
                phase: phase,
                language: currentLanguage,
                glowAlpha: glow
            )
        let showBadge = RewriteActivityBadge.shouldShow(
            activity: rewriteActivity,
            isActiveInputSource: isActiveInputSource
        )
        if showBadge {
            let animateBadge = animationAllowed
            button.image = KeyboardIconRenderer.badged(
                base,
                activity: rewriteActivity,
                language: currentLanguage,
                colored: useColor,
                phase: phase,
                animate: animateBadge
            )
        } else {
            button.image = base
        }
        button.appearsDisabled = !isActiveInputSource
        if isActiveInputSource {
            let lang = currentLanguage == .burmese ? "MM" : "EN"
            let activityHint: String
            switch rewriteActivity {
            case .idle:
                activityHint = ""
            case .sending:
                activityHint = " — Rewriting…"
            case .success:
                activityHint = " — Rewrite ready"
            case .failure:
                activityHint = " — Rewrite failed"
            }
            if let upd = UpdateChecker.shared.availableUpdate {
                button.toolTip = "MBoard (\(lang)) — Update v\(upd.version) available!"
            } else {
                button.toolTip = "MBoard (\(lang)) — ⇧Space to switch\(activityHint)"
            }
        } else if let upd = UpdateChecker.shared.availableUpdate {
            button.toolTip = "MBoard is inactive — Update v\(upd.version) available!"
        } else {
            button.toolTip = "MBoard is inactive (macOS is on another input source). Press 🌐 or select MBoard."
        }
    }

    /// macOS Input menu preference (all input sources), not our NSStatusItem title.
    /// Install scripts no longer force this off — users control it here.
    private var systemInputSourceNameVisible: Bool {
        get {
            UserDefaults(suiteName: "com.apple.menuextra.textinput")?
                .object(forKey: "ModeNameVisible") as? Bool ?? true
        }
        set {
            let defaults = UserDefaults(suiteName: "com.apple.menuextra.textinput") ?? .standard
            defaults.set(newValue, forKey: "ModeNameVisible")
            defaults.synchronize()
            // TextInputMenuAgent only reloads the name visibility on relaunch.
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            task.arguments = ["TextInputMenuAgent"]
            try? task.run()
        }
    }

    @objc private func openSettings() { KeyboardSettings.shared.show() }

    private func rebuildMenu() {
        let m = NSMenu(title: "")
        let versionItem = NSMenuItem(title: "MBoard \(UpdateChecker.shared.versionLabel)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        m.addItem(versionItem)
        let settings = NSMenuItem(title: "MBoard Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        m.addItem(settings)
        m.addItem(.separator())

        if let upd = UpdateChecker.shared.availableUpdate {
            let title = UpdateChecker.shared.isInstalling
                ? "Installing v\(upd.version)…"
                : "⬆ Update Available: v\(upd.version) — Download & Install…"
            let updItem = NSMenuItem(title: title, action: #selector(handleInstallUpdate), keyEquivalent: "")
            updItem.target = self
            updItem.isEnabled = !UpdateChecker.shared.isInstalling
            m.addItem(updItem)
            m.addItem(.separator())
        }

        if !isActiveInputSource {
            let actItem = NSMenuItem(title: "Activate MBoard Input Source", action: #selector(handleActivateMBoard), keyEquivalent: "")
            actItem.target = self
            m.addItem(actItem)
            m.addItem(.separator())
        }

        let modeTitle = (currentLanguage == .burmese)
            ? "Mode: MM (Burmese) → Switch to EN (⇧Space)"
            : "Mode: EN (English) → Switch to MM (⇧Space)"
        let switchItem = NSMenuItem(title: modeTitle, action: #selector(handleToggleLanguage), keyEquivalent: "")
        switchItem.target = self
        m.addItem(switchItem)

        m.addItem(.separator())

        let sugItem = NSMenuItem(title: "Word Suggestions", action: #selector(handleToggleSuggestions), keyEquivalent: "")
        sugItem.target = self
        sugItem.state = suggestionsEnabled ? .on : .off
        m.addItem(sugItem)

        let autocorrectItem = NSMenuItem(title: "Auto-correct Spelling (English)", action: #selector(handleToggleAutocorrect), keyEquivalent: "")
        autocorrectItem.target = self
        autocorrectItem.state = EnglishAutocorrect.isEnabled ? .on : .off
        autocorrectItem.toolTip = "Fixes a misspelled English word as soon as you press Space, Return or punctuation. Backspace right after restores what you typed."
        m.addItem(autocorrectItem)

        let aiItem = NSMenuItem(title: "AI Smart Suggestions (✦)", action: #selector(handleToggleAI), keyEquivalent: "")
        aiItem.target = self
        aiItem.state = AISuggester.shared.isReady ? .on : .off
        m.addItem(aiItem)

        // Opt-in: when enabled, frequent words may be sent to the configured AI provider for style distillation.
        let aiLearnItem = NSMenuItem(
            title: "AI Personal Learning (opt-in)",
            action: #selector(handleToggleAILearning),
            keyEquivalent: ""
        )
        aiLearnItem.target = self
        aiLearnItem.state = AIUserLearner.shared.isEnabled ? .on : .off
        m.addItem(aiLearnItem)

        let refreshTitle = AIUserLearner.shared.isDistilling
            ? "Learning Your Style…"
            : "Refresh AI Style Profile Now"
        let refreshItem = NSMenuItem(title: refreshTitle, action: #selector(handleRefreshAIProfile), keyEquivalent: "")
        refreshItem.target = self
        // Disabled while Personal Learning is off (opt-in) or a distill is already running.
        refreshItem.isEnabled = AIUserLearner.shared.isEnabled && !AIUserLearner.shared.isDistilling
        m.addItem(refreshItem)

        let hotkeyGlyph = RewriteStore.shared.rewriteBinding().menuGlyph
        let rewriteItem = NSMenuItem(
            title: "AI Rewrite · Local… (\(hotkeyGlyph))",
            action: #selector(handleRewrite),
            keyEquivalent: ""
        )
        rewriteItem.target = self
        m.addItem(rewriteItem)

        let local = NSMenuItem(title: "Local Translate… (⌃⌥L)", action: #selector(handleLocalTranslate), keyEquivalent: "")
        local.target = self
        m.addItem(local)
        let grammar = NSMenuItem(title: "Local Grammar Check…", action: #selector(handleLocalGrammar), keyEquivalent: "")
        grammar.target = self
        m.addItem(grammar)
        let model = NSMenuItem(title: "Local Models", action: nil, keyEquivalent: "")
        let list = NSMenu(title: "Local Models")
        let description = downloadingLocalModel ? "Downloading Myanmar Translator…" :
            LocalTranslation.ready ? "Myanmar Translator 210M Pro · Ready offline" : "Myanmar Translator 210M Pro · 424 MB"
        let header = NSMenuItem(title: description, action: nil, keyEquivalent: "")
        list.addItem(header)
        if !downloadingLocalModel {
            let ready = LocalTranslation.ready
            let manage = NSMenuItem(title: ready ? "Remove Download" : "Download English ↔ Myanmar (424 MB)",
                action: ready ? #selector(handleRemoveLocalModel) : #selector(handleDownloadLocalModel), keyEquivalent: "")
            manage.target = self
            list.addItem(manage)
        }
        list.addItem(.separator())
        for (value,title) in [("auto","Target: Automatic"),("en","Target: English"),("my","Target: Myanmar")] {
            let item = NSMenuItem(title: title, action: #selector(handleTranslationTarget(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = (UserDefaults.standard.string(forKey: LocalTranslation.targetKey) ?? "auto") == value ? .on : .off
            list.addItem(item)
        }
        // Rewrite / grammar engine: Apple Intelligence → bundled Qwen 4B → Ollama.
        list.addItem(.separator())
        let rewriteHeader = NSMenuItem(title: rewriteModelTitle(), action: nil, keyEquivalent: "")
        rewriteModelHeader = rewriteHeader
        list.addItem(rewriteHeader)
        let setup = NSMenuItem(title: "Set Up Local Rewrite…", action: #selector(handleRewriteSetup), keyEquivalent: "")
        setup.target = self
        list.addItem(setup)
        if !downloadingRewriteModel && (LocalRewrite.qwenSupported || LocalRewrite.modelReady) {
            let ready = LocalRewrite.modelReady
            let manage = NSMenuItem(
                title: ready ? "Remove Rewrite Download" : "Download Rewrite Model (2.5 GB)",
                action: ready ? #selector(handleRemoveRewriteModel) : #selector(handleDownloadRewriteModel), keyEquivalent: "")
            manage.target = self
            list.addItem(manage)
        }
        list.addItem(.separator())
        let licences = NSMenuItem(title: "Local Model Licences…", action: #selector(handleLocalLicences), keyEquivalent: "")
        licences.target = self
        list.addItem(licences)
        refreshOllamaStatus()
        model.submenu = list
        m.addItem(model)

        let resetRewriteItem = NSMenuItem(
            title: "Reset Rewrite App Permissions",
            action: #selector(handleResetRewritePermissions),
            keyEquivalent: ""
        )
        resetRewriteItem.target = self
        m.addItem(resetRewriteItem)

        // Auto Grammar (opt-in, per app). Off by default; an empty app list sends nothing.
        let autoGrammarItem = NSMenuItem(
            title: "Auto Grammar (opt-in)",
            action: #selector(handleToggleAutoGrammar),
            keyEquivalent: ""
        )
        autoGrammarItem.target = self
        autoGrammarItem.state = AutoGrammarController.shared.isEnabled ? .on : .off
        m.addItem(autoGrammarItem)

        let lastApp = AutoGrammarController.shared.lastBundleID
        let appName = lastApp.isEmpty ? "this app" : RewriteAppNaming.shortAppName(lastApp)
        let allowItem = NSMenuItem(
            title: "    Allow Auto Grammar in \(appName)",
            action: #selector(handleToggleAutoGrammarApp),
            keyEquivalent: ""
        )
        allowItem.target = self
        allowItem.isEnabled = AutoGrammarController.shared.isEnabled
            && AutoGrammarController.shared.canBeAllowed(bundleID: lastApp)
        allowItem.state = AutoGrammarController.shared.isAllowed(bundleID: lastApp) ? .on : .off
        allowItem.toolTip = "When on, the sentence you are typing in this app is sent to your AI provider after a short pause and corrected."
        m.addItem(allowItem)

        let undoGlyph = RewriteStore.shared.undoBinding().menuGlyph
        let applyItem = NSMenuItem(
            title: "    Fix Automatically (\(undoGlyph) to undo)",
            action: #selector(handleToggleAutoGrammarApply),
            keyEquivalent: ""
        )
        applyItem.target = self
        applyItem.isEnabled = AutoGrammarController.shared.isEnabled
        applyItem.state = AutoGrammarController.shared.applyMode == .auto ? .on : .off
        applyItem.toolTip = "On: corrections replace your text after a pause. Off: a suggestion row appears and Tab applies it."
        m.addItem(applyItem)

        // Why Auto Grammar is (not) working here — it used to skip silently.
        let grammarStatusItem = NSMenuItem(
            title: "    " + AutoGrammarController.shared.statusLine(bundleID: lastApp, appName: appName),
            action: nil,
            keyEquivalent: ""
        )
        grammarStatusItem.isEnabled = false
        m.addItem(grammarStatusItem)

        let cfgItem = NSMenuItem(title: "Configure AI Key…", action: #selector(handleOpenAIConfig), keyEquivalent: "")
        cfgItem.target = self
        m.addItem(cfgItem)

        m.addItem(.separator())

        let animItem = NSMenuItem(title: "Animated Keyboard Icon", action: #selector(handleToggleAnimation), keyEquivalent: "")
        animItem.target = self
        animItem.state = animationEnabled ? .on : .off
        m.addItem(animItem)

        let colorItem = NSMenuItem(title: "Colorful Keyboard Icon", action: #selector(handleToggleIconColor), keyEquivalent: "")
        colorItem.target = self
        colorItem.state = colorEnabled ? .on : .off
        m.addItem(colorItem)

        let inputNameItem = NSMenuItem(
            title: "Show System Input Source Name",
            action: #selector(handleToggleSystemInputSourceName),
            keyEquivalent: ""
        )
        inputNameItem.target = self
        inputNameItem.state = systemInputSourceNameVisible ? .on : .off
        m.addItem(inputNameItem)

        let clearItem = NSMenuItem(title: "Clear Learned Words", action: #selector(handleClearLearned), keyEquivalent: "")
        clearItem.target = self
        m.addItem(clearItem)

        m.addItem(.separator())

        let checkTitle = UpdateChecker.shared.isChecking
            ? "Checking for Updates…"
            : "Check for Updates… (v\(UpdateChecker.shared.currentVersion))"
        let checkItem = NSMenuItem(title: checkTitle, action: #selector(handleCheckForUpdates), keyEquivalent: "")
        checkItem.target = self
        checkItem.isEnabled = !UpdateChecker.shared.isChecking && !UpdateChecker.shared.isInstalling
        m.addItem(checkItem)

        let autoItem = NSMenuItem(title: "Automatic Update Checks", action: #selector(handleToggleAutoCheck), keyEquivalent: "")
        autoItem.target = self
        autoItem.state = UpdateChecker.shared.autoCheckEnabled ? .on : .off
        m.addItem(autoItem)

        statusItem?.menu = m
    }

    @objc private func handleInstallUpdate() {
        UpdateChecker.shared.promptAndInstall()
    }

    @objc private func handleCheckForUpdates() {
        UpdateChecker.shared.checkForUpdates(userInitiated: true)
    }

    @objc private func handleToggleAutoCheck() {
        UpdateChecker.shared.autoCheckEnabled.toggle()
    }

    @objc private func handleActivateMBoard() {
        selectMBoardInputSource()
    }

    @objc private func handleToggleLanguage() {
        if !isActiveInputSource {
            selectMBoardInputSource()
        }
        onToggleLanguage?()
    }

    @objc private func handleToggleAutocorrect() {
        EnglishAutocorrect.isEnabled.toggle()
        rebuildMenu()
    }

    @objc private func handleToggleSuggestions() {
        onToggleSuggestions?()
        rebuildMenu()
    }

    @objc private func handleToggleAI() {
        onToggleAI?()
        rebuildMenu()
    }

    @objc private func handleToggleAILearning() {
        AIUserLearner.shared.isEnabled.toggle()
        rebuildMenu()
    }

    @objc private func handleRefreshAIProfile() {
        guard AIUserLearner.shared.isEnabled else {
            rebuildMenu()
            return
        }
        onRefreshAIProfile?()
    }

    @objc private func handleOpenAIConfig() {
        onOpenAIConfig?()
    }

    @objc private func handleLocalGrammar() { onLocalGrammar?() }

    @objc private func handleLocalTranslate() { onLocalTranslate?(false) }

    @objc private func handleTranslationTarget(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String else { return }
        UserDefaults.standard.set(value, forKey: LocalTranslation.targetKey)
        rebuildMenu()
    }

    @objc private func handleDownloadLocalModel() {
        guard !downloadingLocalModel else { return }
        downloadingLocalModel = true
        rebuildMenu()
        Task { @MainActor in
            do { try await LocalTranslation.download() }
            catch {
                let alert = NSAlert()
                alert.messageText = "Could not download the local model"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            downloadingLocalModel = false
            rebuildMenu()
        }
    }

    @objc private func handleRemoveLocalModel() {
        guard !downloadingLocalModel else { return }
        let alert = NSAlert()
        alert.messageText = "Remove downloaded Myanmar Translator?"
        alert.informativeText = "You can download the 424 MB model again. Keyboard and AI provider settings will stay unchanged."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { try FileManager.default.removeItem(at: LocalTranslation.pack) }
        catch {
            alert.messageText = "Could not remove download"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        rebuildMenu()
    }

    private func rewriteModelTitle() -> String {
        if downloadingRewriteModel {
            let pct = Int(((LocalRewrite.downloadProgress ?? 0) * 100).rounded(.down))
            return pct >= 100 ? "Verifying Qwen 4B…" : "Downloading Qwen 4B… \(pct)%"
        }
        switch LocalRewrite.activeEngine {
        case .apple?: return "Rewrite: Apple Intelligence · Ready"
        case .qwen?: return "Rewrite: Qwen 4B · Ready offline"
        case .ollama?: return "Rewrite: Ollama · Ready"
        case nil: return "Rewrite: Not set up"
        }
    }

    /// Probes Ollama off the main thread; rebuilds the menu only when the answer changes.
    private func refreshOllamaStatus() {
        Task { @MainActor in
            let seen = await LocalRewrite.ollamaReachable()
            guard seen != LocalRewrite.ollamaSeen else { return }
            LocalRewrite.ollamaSeen = seen
            rebuildMenu()
        }
    }

    static let skipRewriteSetupKey = "skipLocalRewriteSetup"

    @objc private func handleRewriteSetup() { presentRewriteSetup(automatic: false) }

    /// First-use panel for AI Rewrite / Local Grammar: shows each engine's state and offers the
    /// next step. `automatic` is a Rewrite press with no engine; the user can skip it for good.
    func presentRewriteSetup(automatic: Bool) {
        if automatic && UserDefaults.standard.bool(forKey: Self.skipRewriteSetupKey) { return }
        Task { @MainActor in
            let ollama = await LocalRewrite.ollamaReachable()
            LocalRewrite.ollamaSeen = ollama
            let apple = LocalRewrite.appleStatus
            let qwenText: String
            if !LocalRewrite.qwenSupported { qwenText = "Requires a Mac with Apple silicon" }
            else if downloadingRewriteModel { qwenText = "Downloading…" }
            else if LocalRewrite.qwenReady { qwenText = "Ready offline" }
            else if LocalRewrite.helper == nil { qwenText = "Engine missing from this MBoard build" }
            else { qwenText = "Not downloaded (2.5 GB)" }
            let ready = apple.ready || LocalRewrite.qwenReady || ollama
            let alert = NSAlert()
            alert.messageText = ready ? "Local Rewrite is ready" : "Set Up Local Rewrite"
            alert.informativeText = """
            AI Rewrite and Local Grammar run only on this Mac. MBoard uses the first engine that is ready:

            1. Apple Intelligence: \(apple.text)
            2. Qwen 4B offline model: \(qwenText)
            3. Ollama: \(ollama ? "Ready" : "Not running (optional)")

            \(ready ? "No further setup needed." : "Typing, suggestions and Translate work without this. You can set it up later in MBoard → Local Models.")
            """
            var actions: [() -> Void] = []
            if LocalRewrite.qwenSupported && !LocalRewrite.qwenReady && !downloadingRewriteModel && LocalRewrite.helper != nil {
                alert.addButton(withTitle: "Download Qwen 4B (2.5 GB)")
                actions.append { self.startRewriteDownload() }
            }
            if apple.canEnable {
                alert.addButton(withTitle: "Open Apple Intelligence Settings")
                actions.append {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            alert.addButton(withTitle: ready ? "OK" : "Skip")
            actions.append {}
            if automatic {
                alert.showsSuppressionButton = true
                alert.suppressionButton?.title = "Don’t show this again"
            }
            let host = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
            let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if let host, host.processIdentifier != ProcessInfo.processInfo.processIdentifier { host.activate() }
            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(true, forKey: Self.skipRewriteSetupKey)
            }
            if actions.indices.contains(index) { actions[index]() }
            rebuildMenu()
        }
    }

    @objc private func handleDownloadRewriteModel() {
        guard !downloadingRewriteModel else { return }
        let confirm = NSAlert()
        confirm.messageText = "Download the offline rewrite model?"
        confirm.informativeText = "Qwen 4B (2.5 GB) lets AI Rewrite and Local Grammar run on this Mac without Ollama or a cloud service. "
            + (LocalRewrite.appleAvailable ? "Apple Intelligence is available and will still be used first. " : "")
            + "The file is checked before it is used."
        confirm.addButton(withTitle: "Download")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        startRewriteDownload()
    }

    private func startRewriteDownload() {
        guard !downloadingRewriteModel else { return }
        downloadingRewriteModel = true
        rebuildMenu()
        rewriteProgressTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.rewriteModelHeader?.title = self.rewriteModelTitle()
            }
        }
        RunLoop.main.add(rewriteProgressTimer!, forMode: .eventTracking)
        Task { @MainActor in
            do { try await LocalRewrite.download() }
            catch {
                let alert = NSAlert()
                alert.messageText = "Could not download the rewrite model"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            rewriteProgressTimer?.invalidate()
            rewriteProgressTimer = nil
            downloadingRewriteModel = false
            rebuildMenu()
        }
    }

    @objc private func handleRemoveRewriteModel() {
        guard !downloadingRewriteModel else { return }
        let alert = NSAlert()
        alert.messageText = "Remove downloaded Qwen 4B rewrite model?"
        alert.informativeText = "This frees 2.5 GB. You can download it again. "
            + (LocalRewrite.appleAvailable ? "Apple Intelligence will keep handling Local Rewrite." : "Local Rewrite will use Ollama if it is running, otherwise it will ask you to set it up again.")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { try LocalRewrite.remove() }
        catch {
            alert.messageText = "Could not remove download"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        rebuildMenu()
    }

    @objc private func handleLocalLicences() {
        let alert = NSAlert()
        alert.messageText = "Local model licences"
        alert.informativeText = LocalRewrite.licenseNotice
        alert.runModal()
    }

    @objc private func handleRewrite() {
        onRewrite?()
    }

    @objc private func handleToggleAutoGrammar() {
        AutoGrammarController.shared.setEnabled(!AutoGrammarController.shared.isEnabled)
        rebuildMenu()
    }

    @objc private func handleToggleAutoGrammarApply() {
        let next: AutoGrammarApplyMode = AutoGrammarController.shared.applyMode == .auto ? .suggest : .auto
        AutoGrammarController.shared.setApplyMode(next)
        rebuildMenu()
    }

    @objc private func handleToggleAutoGrammarApp() {
        let app = AutoGrammarController.shared.lastBundleID
        AutoGrammarController.shared.setAllowed(!AutoGrammarController.shared.isAllowed(bundleID: app), bundleID: app)
        rebuildMenu()
    }

    @objc private func handleResetRewritePermissions() {
        RewriteStore.shared.resetAppPermissions()
    }

    @objc private func handleToggleAnimation() {
        UserDefaults.standard.set(!animationEnabled, forKey: "mboardAnimationEnabled")
        if !animationAllowed {
            stopIdleTimer(resetFrame: true)
        }
        updateAppearance()
        rebuildMenu()
    }

    @objc private func handleToggleIconColor() {
        UserDefaults.standard.set(!colorEnabled, forKey: "mboardIconColorEnabled")
        updateAppearance()
        rebuildMenu()
    }

    @objc private func handleToggleSystemInputSourceName() {
        systemInputSourceNameVisible.toggle()
        rebuildMenu()
    }

    @objc private func handleClearLearned() {
        onClearLearned?()
    }
}

// MARK: - Animated typing keyboard icon

/// Draws the 8-phase menu bar keyboard. Two flavours share one geometry:
/// - `monochromeFrame`: the classic template image (adapts to light/dark menu bar by itself).
/// - `colorFrame`: non-template, per-row colour. MM uses the Myanmar flag stripes
///   (yellow / green / red); EN uses blue / cyan / violet. The pressed key glows, and the
///   previous key leaves a fading trail spark so typing looks like a ripple.
/// Language shape cue (not colour-only): MM = three tiny dots on the space bar;
/// EN = one centered dot. Glow halo alpha scales with recent typing rate.
private enum KeyboardIconRenderer {
    static let phaseCount = 8

    private static let size = NSSize(width: 22, height: 18)
    private static let bounceByPhase: [CGFloat] = [0.0, 0.5, 0.2, 0.0, 0.4, 0.1, 0.5, 0.2]
    /// (row, col) of the key pressed in each phase. Row 2 = space bar (col ignored).
    private static let activeKeyByPhase: [(Int, Int)] = [
        (0, 1), (1, 3), (2, 0), (0, 4), (1, 1), (0, 2), (1, 4), (2, 0)
    ]

    /// Run once when the type is first used — keeps phase tables in sync with `phaseCount`.
    private static let phaseTablesValidated: Void = {
        precondition(
            activeKeyByPhase.count == phaseCount && bounceByPhase.count == phaseCount,
            "KeyboardIconRenderer phase tables must match phaseCount"
        )
    }()

    // MARK: Palettes — shared AccentPalette (MM flag / EN blue-cyan-violet).

    private static func rowRole(_ row: Int) -> AccentRole {
        switch row {
        case 0: return .row0
        case 1: return .row1
        default: return .row2
        }
    }

    private static func color(row: Int, language: Language, dark: Bool, alpha: CGFloat = 1) -> NSColor {
        AccentPalette.color(rowRole(row), language: language, dark: dark, alpha: alpha)
    }

    /// Pressed key = brighter than the resting key (mixed toward white on a dark bar).
    private static func pressedColor(row: Int, language: Language, dark: Bool) -> NSColor {
        let base = color(row: row, language: language, dark: dark)
        guard dark else { return base }
        return base.blended(withFraction: 0.35, of: .white) ?? base
    }

    private static func isDarkMenuBar() -> Bool {
        AccentPalette.isDark(NSAppearance.currentDrawing())
    }

    // MARK: Geometry helpers

    private static func keyRect(row: Int, col: Int, bounce: CGFloat, pressed: Bool) -> NSRect {
        switch row {
        case 0, 1:
            let y = (row == 0 ? 11.3 : 8.2) + bounce
            return NSRect(
                x: 3.5 + CGFloat(col) * 3.1,
                y: pressed ? y - 0.5 : y,
                width: 2.2,
                height: pressed ? 1.5 : 2.0
            )
        default:
            let y = 4.9 + bounce
            return NSRect(x: 6.9, y: pressed ? y - 0.5 : y, width: 8.2, height: pressed ? 1.4 : 1.9)
        }
    }

    private static func sparkCenter(row: Int, col: Int, bounce: CGFloat) -> NSPoint {
        NSPoint(x: 4.6 + CGFloat(col) * 3.1, y: 16.2 + bounce)
    }

    private static func fillRounded(_ rect: NSRect, radius: CGFloat = 0.5) {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// MM = three tiny dots; EN = one centered dot. Drawn on top of the space bar.
    private static func drawSpaceBarLanguageCue(
        language: Language,
        spaceRect: NSRect,
        fill: NSColor
    ) {
        let cy = spaceRect.midY
        let r: CGFloat = 0.45
        fill.setFill()
        switch language {
        case .burmese:
            let xs: [CGFloat] = [
                spaceRect.minX + spaceRect.width * 0.28,
                spaceRect.midX,
                spaceRect.minX + spaceRect.width * 0.72
            ]
            for x in xs {
                NSBezierPath(ovalIn: NSRect(x: x - r, y: cy - r, width: r * 2, height: r * 2)).fill()
            }
        case .english:
            let x = spaceRect.midX
            NSBezierPath(ovalIn: NSRect(x: x - r, y: cy - r, width: r * 2, height: r * 2)).fill()
        }
    }

    // MARK: Colour frame

    static func colorFrame(
        phase: Int,
        language: Language,
        glowAlpha: CGFloat = 0.35
    ) -> NSImage {
        _ = phaseTablesValidated
        let glow = max(0, min(1, glowAlpha))
        let img = NSImage(size: size, flipped: false) { _ in
            let dark = isDarkMenuBar()
            let p = phase % phaseCount
            let bounce = bounceByPhase[p]
            let (activeRow, activeCol) = activeKeyByPhase[p]
            let (prevRow, prevCol) = activeKeyByPhase[(p + phaseCount - 1) % phaseCount]

            // Keyboard body: soft tint of the top-row colour + neutral outline.
            let frameRect = NSRect(x: 1.5, y: 2.5 + bounce, width: 19.0, height: 12.5)
            let body = NSBezierPath(roundedRect: frameRect, xRadius: 2.4, yRadius: 2.4)
            color(row: 0, language: language, dark: dark, alpha: dark ? 0.16 : 0.12).setFill()
            body.fill()
            NSColor.labelColor.withAlphaComponent(dark ? 0.85 : 0.78).setStroke()
            body.lineWidth = 1.35
            body.stroke()

            // Keys (rows 0–1), one colour per row.
            for row in 0..<2 {
                let base = color(row: row, language: language, dark: dark, alpha: 0.88)
                for col in 0..<5 {
                    let pressed = (row == activeRow && col == activeCol)
                    let rect = keyRect(row: row, col: col, bounce: bounce, pressed: pressed)
                    if pressed {
                        color(row: row, language: language, dark: dark, alpha: 0.38 * glow).setFill()
                        fillRounded(rect.insetBy(dx: -0.9, dy: -0.9), radius: 1.0)
                        pressedColor(row: row, language: language, dark: dark).setFill()
                    } else {
                        base.setFill()
                    }
                    fillRounded(rect)
                }
            }

            // Row 2: side keys + space bar in the bottom-row colour.
            let y2 = 4.9 + bounce
            let bottom = color(row: 2, language: language, dark: dark, alpha: 0.88)
            bottom.setFill()
            fillRounded(NSRect(x: 3.5, y: y2, width: 2.5, height: 1.9))
            fillRounded(NSRect(x: 16.0, y: y2, width: 2.5, height: 1.9))
            let spacePressed = (activeRow == 2)
            let spaceRect = keyRect(row: 2, col: 0, bounce: bounce, pressed: spacePressed)
            if spacePressed {
                color(row: 2, language: language, dark: dark, alpha: 0.38 * glow).setFill()
                fillRounded(spaceRect.insetBy(dx: -0.9, dy: -0.9), radius: 1.0)
                pressedColor(row: 2, language: language, dark: dark).setFill()
            } else {
                bottom.setFill()
            }
            fillRounded(spaceRect)

            // Language shape cue on the space bar (contrast against the bar fill).
            let cue: NSColor
            if dark {
                cue = NSColor.white.withAlphaComponent(0.55)
            } else {
                cue = NSColor.black.withAlphaComponent(0.35)
            }
            drawSpaceBarLanguageCue(language: language, spaceRect: spaceRect, fill: cue)

            // Trail spark (previous key, small + faded) then the live spark.
            if prevRow < 2 {
                let c = sparkCenter(row: prevRow, col: prevCol, bounce: bounce)
                color(row: prevRow, language: language, dark: dark, alpha: 0.4 * glow).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 0.6, y: c.y - 0.6, width: 1.2, height: 1.2)).fill()
            }
            if activeRow < 2 {
                let c = sparkCenter(row: activeRow, col: activeCol, bounce: bounce)
                color(row: activeRow, language: language, dark: dark, alpha: glow).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 0.95, y: c.y - 0.95, width: 1.9, height: 1.9)).fill()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    // MARK: Monochrome template frame (classic look)

    static func monochromeFrame(
        phase: Int,
        language: Language,
        glowAlpha: CGFloat = 0.35
    ) -> NSImage {
        _ = phaseTablesValidated
        let glow = max(0, min(1, glowAlpha))
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let p = phase % phaseCount
            let bounce = bounceByPhase[p]
            let (activeRow, activeCol) = activeKeyByPhase[p]

            let outline = NSBezierPath(
                roundedRect: NSRect(x: 1.5, y: 2.5 + bounce, width: 19.0, height: 12.5),
                xRadius: 2.4, yRadius: 2.4
            )
            outline.lineWidth = 1.35
            outline.stroke()

            for row in 0..<2 {
                for col in 0..<5 {
                    let pressed = (row == activeRow && col == activeCol)
                    fillRounded(keyRect(row: row, col: col, bounce: bounce, pressed: pressed))
                }
            }
            let y2 = 4.9 + bounce
            fillRounded(NSRect(x: 3.5, y: y2, width: 2.5, height: 1.9))
            fillRounded(NSRect(x: 16.0, y: y2, width: 2.5, height: 1.9))
            let spaceRect = keyRect(row: 2, col: 0, bounce: bounce, pressed: activeRow == 2)
            fillRounded(spaceRect)

            // Clear dots into the filled space bar (template = black ink).
            NSGraphicsContext.current?.compositingOperation = .clear
            drawSpaceBarLanguageCue(
                language: language,
                spaceRect: spaceRect,
                fill: NSColor.black
            )
            NSGraphicsContext.current?.compositingOperation = .sourceOver

            if activeRow < 2 {
                let c = sparkCenter(row: activeRow, col: activeCol, bounce: bounce)
                NSColor.black.withAlphaComponent(glow).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 0.9, y: c.y - 0.9, width: 1.8, height: 1.8)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: Rewrite ✦ badge overlay

    /// Composites a ✦ badge onto a keyboard frame. Colored icons use AccentPalette;
    /// monochrome / Differentiate Without Colour still draw ✦ in black so the glyph
    /// remains when colour is unavailable. Sending can pulse when `animate` is true.
    static func badged(
        _ base: NSImage,
        activity: RewriteActivity,
        language: Language,
        colored: Bool,
        phase: Int,
        animate: Bool
    ) -> NSImage {
        guard let role = RewriteActivityBadge.accentRole(for: activity) else { return base }
        let alpha = RewriteActivityBadge.badgeAlpha(
            activity: activity,
            phase: phase,
            phaseCount: phaseCount,
            animate: animate
        )
        let img = NSImage(size: size, flipped: false) { _ in
            let rect = NSRect(origin: .zero, size: size)
            base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)

            let dark = isDarkMenuBar()
            let color: NSColor
            if colored {
                color = AccentPalette.color(role, language: language, dark: dark, alpha: CGFloat(alpha))
            } else {
                // Keep the glyph when Differentiate Without Colour / color toggle is off.
                color = NSColor.black.withAlphaComponent(CGFloat(alpha))
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8.5, weight: .bold),
                .foregroundColor: color,
            ]
            let glyph = "✦" as NSString
            let glyphSize = glyph.size(withAttributes: attrs)
            let origin = NSPoint(
                x: size.width - glyphSize.width - 0.5,
                y: size.height - glyphSize.height - 0.2
            )
            glyph.draw(at: origin, withAttributes: attrs)
            return true
        }
        // Colored badge (or colored base) must not be a template; black-on-mono stays template.
        img.isTemplate = base.isTemplate && !colored
        return img
    }
}
