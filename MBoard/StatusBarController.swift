import AppKit
import Carbon
import Foundation

@MainActor
final class StatusBarController: NSObject {
    static let shared = StatusBarController()

    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var rewriteBadgeClearTimer: Timer?
    private var frameIndex = 0
    /// Colour frames per language (MM = Myanmar-flag palette, EN = blue/cyan/violet).
    private var colorFrames: [Language: [NSImage]] = [:]
    /// Original monochrome template frames — used when inactive, colour is off, or
    /// macOS asks to differentiate without colour.
    private var frames: [NSImage] = []
    private var lastTypeTime: Date = .distantPast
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
        let phases = KeyboardIconRenderer.phaseCount
        frames = (0..<phases).map { KeyboardIconRenderer.monochromeFrame(phase: $0) }
        for lang in [Language.burmese, Language.english] {
            colorFrames[lang] = (0..<phases).map { KeyboardIconRenderer.colorFrame(phase: $0, language: lang) }
        }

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
        restartTimer()

        // Reduce Motion / Differentiate Without Colour can change while MBoard is running.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.restartTimer()
                self?.updateAppearance()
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
        if !active { frameIndex = 0 }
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

    func pulseTyping() {
        lastTypeTime = Date()
    }

    /// Drive the menu-bar ✦ badge for AI Rewrite (sending / brief success / failure).
    /// Success and failure auto-clear to idle; sending stays until the next call.
    /// Reduce Motion / animation-off still show a static ✦ while sending.
    func setRewriteActivity(_ activity: RewriteActivity) {
        rewriteBadgeClearTimer?.invalidate()
        rewriteBadgeClearTimer = nil
        rewriteActivity = activity
        updateAppearance()
        guard activity == .success || activity == .failure else { return }
        let delay = RewriteActivityBadge.resultFlashSeconds
        rewriteBadgeClearTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.rewriteActivity == activity else { return }
                self.rewriteActivity = .idle
                self.rewriteBadgeClearTimer = nil
                self.updateAppearance()
            }
        }
        if let rewriteBadgeClearTimer {
            RunLoop.main.add(rewriteBadgeClearTimer, forMode: .common)
        }
    }

    func refreshMenu() {
        rebuildMenu()
    }

    /// Select the *mode* for the current language — not the parent IM.
    /// Parent `com.eimg.inputmethod.MBoard` is mode-enabled and `selectable=false`
    /// (`TISSelect` → -50). Only `.Burmese` / `.English` can become CURRENT.
    func selectMBoardInputSource() {
        let modeID = currentLanguage == .english
            ? "com.eimg.inputmethod.MBoard.English"
            : "com.eimg.inputmethod.MBoard.Burmese"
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
                ? "com.eimg.inputmethod.MBoard.Burmese"
                : "com.eimg.inputmethod.MBoard.English"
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

    private func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard animationEnabled, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            frameIndex = 0
            updateAppearance()
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActiveInputSource else { return }
                let recentlyTyped = Date().timeIntervalSince(self.lastTypeTime) < 1.5
                if recentlyTyped || self.frameIndex % 2 == 0 {
                    self.frameIndex = (self.frameIndex + 1) % max(1, self.frames.count)
                    self.updateAppearance()
                } else {
                    self.frameIndex = (self.frameIndex + 1) % max(1, self.frames.count)
                }
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func updateAppearance() {
        guard let button = statusItem?.button else { return }
        // Keep square / image-only every tick — AppKit can restore a title after menu rebuilds.
        statusItem?.length = NSStatusItem.squareLength
        button.imagePosition = .imageOnly
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        let useColor = shouldUseColorIcon
        let base: NSImage?
        if useColor, let set = colorFrames[currentLanguage], set.indices.contains(frameIndex) {
            base = set[frameIndex]
        } else if frames.indices.contains(frameIndex) {
            base = frames[frameIndex]
        } else {
            base = nil
        }
        if let base {
            let showBadge = RewriteActivityBadge.shouldShow(
                activity: rewriteActivity,
                isActiveInputSource: isActiveInputSource
            )
            if showBadge {
                let animateBadge = animationEnabled
                    && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                button.image = KeyboardIconRenderer.badged(
                    base,
                    activity: rewriteActivity,
                    language: currentLanguage,
                    colored: useColor,
                    phase: frameIndex,
                    animate: animateBadge
                )
            } else {
                button.image = base
            }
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

    private func rebuildMenu() {
        let m = NSMenu(title: "")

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
            title: "AI Rewrite… (\(hotkeyGlyph))",
            action: #selector(handleRewrite),
            keyEquivalent: ""
        )
        rewriteItem.target = self
        m.addItem(rewriteItem)

        let resetRewriteItem = NSMenuItem(
            title: "Reset Rewrite App Permissions",
            action: #selector(handleResetRewritePermissions),
            keyEquivalent: ""
        )
        resetRewriteItem.target = self
        m.addItem(resetRewriteItem)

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

    @objc private func handleRewrite() {
        if !AISuggester.shared.isReady {
            onOpenAIConfig?()
            return
        }
        onRewrite?()
    }

    @objc private func handleResetRewritePermissions() {
        RewriteStore.shared.resetAppPermissions()
    }

    @objc private func handleToggleAnimation() {
        UserDefaults.standard.set(!animationEnabled, forKey: "mboardAnimationEnabled")
        restartTimer()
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
private enum KeyboardIconRenderer {
    static let phaseCount = 8

    private static let size = NSSize(width: 22, height: 18)
    private static let bounceByPhase: [CGFloat] = [0.0, 0.5, 0.2, 0.0, 0.4, 0.1, 0.5, 0.2]
    /// (row, col) of the key pressed in each phase. Row 2 = space bar (col ignored).
    private static let activeKeyByPhase: [(Int, Int)] = [
        (0, 1), (1, 3), (2, 0), (0, 4), (1, 1), (0, 2), (1, 4), (2, 0)
    ]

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

    // MARK: Colour frame

    static func colorFrame(phase: Int, language: Language) -> NSImage {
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
                        color(row: row, language: language, dark: dark, alpha: 0.38).setFill()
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
                color(row: 2, language: language, dark: dark, alpha: 0.38).setFill()
                fillRounded(spaceRect.insetBy(dx: -0.9, dy: -0.9), radius: 1.0)
                pressedColor(row: 2, language: language, dark: dark).setFill()
            } else {
                bottom.setFill()
            }
            fillRounded(spaceRect)

            // Trail spark (previous key, small + faded) then the live spark.
            if prevRow < 2 {
                let c = sparkCenter(row: prevRow, col: prevCol, bounce: bounce)
                color(row: prevRow, language: language, dark: dark, alpha: 0.4).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 0.6, y: c.y - 0.6, width: 1.2, height: 1.2)).fill()
            }
            if activeRow < 2 {
                let c = sparkCenter(row: activeRow, col: activeCol, bounce: bounce)
                color(row: activeRow, language: language, dark: dark).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 0.95, y: c.y - 0.95, width: 1.9, height: 1.9)).fill()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    // MARK: Monochrome template frame (classic look)

    static func monochromeFrame(phase: Int) -> NSImage {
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
            fillRounded(keyRect(row: 2, col: 0, bounce: bounce, pressed: activeRow == 2))

            if activeRow < 2 {
                let c = sparkCenter(row: activeRow, col: activeCol, bounce: bounce)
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
