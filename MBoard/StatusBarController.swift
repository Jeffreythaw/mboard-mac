import AppKit
import Carbon
import Foundation

@MainActor
final class StatusBarController: NSObject {
    static let shared = StatusBarController()

    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var frameIndex = 0
    private var frames: [NSImage] = []
    private var lastTypeTime: Date = .distantPast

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

    private var suggestionsEnabled: Bool {
        if UserDefaults.standard.object(forKey: "wordSuggestionsEnabled") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "wordSuggestionsEnabled")
    }

    func start() {
        guard statusItem == nil else { return }
        frames = (0..<6).map { Self.makeTypingKeyboardFrame(phase: $0) }

        // Icon-only menubar item (standard macOS pattern). Language / Off / update
        // state stays in the tooltip and menu — not as a title string beside the icon.
        // Note: a separate "MBoard" label beside the system input-source icon is macOS's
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

        UpdateChecker.shared.onStateChanged = { [weak self] in
            self?.updateAppearance()
            self?.rebuildMenu()
        }
        UpdateChecker.shared.startPeriodicChecks()

        AIUserLearner.shared.onStateChanged = { [weak self] in
            self?.rebuildMenu()
        }
    }

    func setActiveInputSource(_ active: Bool) {
        guard isActiveInputSource != active else { return }
        isActiveInputSource = active
        if !active { frameIndex = 0 }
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

    func refreshMenu() {
        rebuildMenu()
    }

    func selectMBoardInputSource() {
        let filter = [kTISPropertyInputSourceID as String: "com.eimg.inputmethod.MBoard"] as CFDictionary
        if let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
           let src = list.first {
            TISSelectInputSource(src)
        }
    }

    private func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard animationEnabled else {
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
        if frames.indices.contains(frameIndex) {
            button.image = frames[frameIndex]
        }
        button.appearsDisabled = !isActiveInputSource
        if isActiveInputSource {
            let lang = currentLanguage == .burmese ? "MM" : "EN"
            if let upd = UpdateChecker.shared.availableUpdate {
                button.toolTip = "MBoard (\(lang)) — Update v\(upd.version) available!"
            } else {
                button.toolTip = "MBoard (\(lang)) — ⇧Space to switch"
            }
        } else if let upd = UpdateChecker.shared.availableUpdate {
            button.toolTip = "MBoard is inactive — Update v\(upd.version) available!"
        } else {
            button.toolTip = "MBoard is inactive (macOS is on another input source). Press 🌐 or select MBoard."
        }
    }

    /// macOS Input menu preference (all input sources), not our NSStatusItem title.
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

        let cfgItem = NSMenuItem(title: "Configure AI Key…", action: #selector(handleOpenAIConfig), keyEquivalent: "")
        cfgItem.target = self
        m.addItem(cfgItem)

        m.addItem(.separator())

        let animItem = NSMenuItem(title: "Animated Keyboard Icon", action: #selector(handleToggleAnimation), keyEquivalent: "")
        animItem.target = self
        animItem.state = animationEnabled ? .on : .off
        m.addItem(animItem)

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

    @objc private func handleToggleAnimation() {
        UserDefaults.standard.set(!animationEnabled, forKey: "mboardAnimationEnabled")
        restartTimer()
        rebuildMenu()
    }

    @objc private func handleToggleSystemInputSourceName() {
        systemInputSourceNameVisible.toggle()
        rebuildMenu()
    }

    @objc private func handleClearLearned() {
        onClearLearned?()
    }

    // MARK: - 6-Frame Animated Typing Keyboard Icon (Template NSImage)

    private static func makeTypingKeyboardFrame(phase: Int) -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Subtle bounce when typing
            let bounce: CGFloat = ([0.0, 0.5, 0.2, 0.0, 0.4, 0.1] as [CGFloat])[phase % 6]

            // Outer rounded keyboard frame
            let frameRect = NSRect(x: 1.5, y: 2.5 + bounce, width: 19.0, height: 12.5)
            let outline = NSBezierPath(roundedRect: frameRect, xRadius: 2.4, yRadius: 2.4)
            outline.lineWidth = 1.35
            outline.stroke()

            // Key grid: 3 rows
            // Top row: 5 keys, Middle row: 5 keys, Bottom row: left + spacebar + right
            let activeKeyByPhase: [(Int, Int)] = [
                (0, 1), (1, 3), (2, 1), (0, 4), (1, 1), (0, 2)
            ]
            let (activeRow, activeCol) = activeKeyByPhase[phase % 6]

            // Row 0 & Row 1 (5 small keys each)
            for row in 0..<2 {
                let y = (row == 0) ? (11.3 + bounce) : (8.2 + bounce)
                for col in 0..<5 {
                    let x = 3.5 + CGFloat(col) * 3.1
                    let isPressed = (row == activeRow && col == activeCol)
                    let keyRect = NSRect(
                        x: x,
                        y: isPressed ? y - 0.5 : y,
                        width: 2.2,
                        height: isPressed ? 1.5 : 2.0
                    )
                    let path = NSBezierPath(roundedRect: keyRect, xRadius: 0.5, yRadius: 0.5)
                    if isPressed {
                        path.fill()
                    } else {
                        path.lineWidth = 0.85
                        path.fill()
                    }
                }
            }

            // Row 2: left key, spacebar, right key
            let y2 = 4.9 + bounce
            let leftKey = NSBezierPath(roundedRect: NSRect(x: 3.5, y: y2, width: 2.5, height: 1.9), xRadius: 0.5, yRadius: 0.5)
            leftKey.fill()

            let spacePressed = (activeRow == 2)
            let spaceRect = NSRect(
                x: 6.9,
                y: spacePressed ? y2 - 0.5 : y2,
                width: 8.2,
                height: spacePressed ? 1.4 : 1.9
            )
            let spacePath = NSBezierPath(roundedRect: spaceRect, xRadius: 0.5, yRadius: 0.5)
            spacePath.fill()

            let rightKey = NSBezierPath(roundedRect: NSRect(x: 16.0, y: y2, width: 2.5, height: 1.9), xRadius: 0.5, yRadius: 0.5)
            rightKey.fill()

            // Floating typing spark/dot above active key
            if activeRow < 2 {
                let sparkX = 4.6 + CGFloat(activeCol) * 3.1
                let sparkY = 16.2 + bounce
                let spark = NSBezierPath(ovalIn: NSRect(x: sparkX - 0.9, y: sparkY - 0.9, width: 1.8, height: 1.8))
                spark.fill()
            }

            return true
        }
        img.isTemplate = true
        return img
    }
}
