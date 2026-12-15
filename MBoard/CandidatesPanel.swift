import AppKit

enum MBoardFont {
    static func candidateFont(size: CGFloat = 17) -> NSFont {
        NSFont(name: "MasterpieceYayChanZin", size: size)
            ?? NSFont(name: "Masterpiece Yay Chan Zin", size: size)
            ?? NSFont.systemFont(ofSize: size - 1)
    }
}

private final class CandidateRowView: NSView {
    let indexLabel = NSTextField(labelWithString: "")
    let wordLabel = NSTextField(labelWithString: "")
    let hintLabel = NSTextField(labelWithString: "")
    private let accentPill = NSView()

    enum HighlightState {
        case none
        case defaultTab
        case activeSelected
    }

    var highlight: HighlightState = .none {
        didSet { updateColors() }
    }
    /// Accent for ✦ / tone / error / confirm. Nil = no accent colouring.
    var accentRole: AccentRole? {
        didSet { updateColors() }
    }
    var onClick: (() -> Void)?
    private var indexWidth: NSLayoutConstraint!
    private var wordInset: NSLayoutConstraint!
    private var hintInset: NSLayoutConstraint!

    func showScrollableTranslation(_ text: String, font: NSFont) {
        wordLabel.isHidden = true
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: max(80, bounds.width - 155), height: bounds.height - 12))
        textView.string = text
        textView.font = font
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: max(80, bounds.width - 155), height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 0, height: 5)
        scroll.documentView = textView
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: indexLabel.trailingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: accentPill.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
        scroll.setAccessibilityLabel("Full local result. Scroll to read, or press Tab to replace.")
    }

    func useHorizontalLayout() {
        indexLabel.isHidden = true
        indexWidth.constant = 0
        wordInset.constant = 1
        hintInset.constant = -3
        wordLabel.alignment = .center
        layer?.cornerRadius = 7
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5

        indexLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        indexLabel.alignment = .right
        indexLabel.translatesAutoresizingMaskIntoConstraints = false

        wordLabel.font = MBoardFont.candidateFont(size: 17)
        wordLabel.lineBreakMode = .byWordWrapping
        wordLabel.maximumNumberOfLines = 4
        wordLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wordLabel.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        hintLabel.alignment = .right
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        accentPill.wantsLayer = true
        accentPill.layer?.cornerRadius = 3
        accentPill.translatesAutoresizingMaskIntoConstraints = false
        accentPill.isHidden = true

        addSubview(indexLabel)
        addSubview(wordLabel)
        addSubview(accentPill)
        addSubview(hintLabel)

        indexWidth = indexLabel.widthAnchor.constraint(equalToConstant: 14)
        wordInset = wordLabel.leadingAnchor.constraint(equalTo: indexLabel.trailingAnchor, constant: 6)
        hintInset = wordLabel.trailingAnchor.constraint(lessThanOrEqualTo: accentPill.leadingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            indexLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            indexWidth,
            indexLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            wordInset,
            hintInset,
            wordLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            accentPill.widthAnchor.constraint(equalToConstant: 6),
            accentPill.heightAnchor.constraint(equalToConstant: 6),
            accentPill.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),
            accentPill.trailingAnchor.constraint(equalTo: hintLabel.leadingAnchor, constant: -4),

            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            hintLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            hintLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 110),
        ])
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func accentColor(alpha: CGFloat = 1) -> NSColor? {
        guard let accentRole else { return nil }
        let language = StatusBarController.shared.currentLanguage
        let dark = AccentPalette.isDark(effectiveAppearance)
        return AccentPalette.color(accentRole, language: language, dark: dark, alpha: alpha)
    }

    private func updateColors() {
        let accent = accentColor()
        switch highlight {
        case .activeSelected:
            layer?.backgroundColor = NSColor.selectedContentBackgroundColor.cgColor
            wordLabel.textColor = NSColor.selectedMenuItemTextColor
            indexLabel.textColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.85)
            // Selected rows keep hint glyphs readable; show a 6pt accent pill instead of tinted text.
            hintLabel.textColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.9)
            if let accent {
                accentPill.isHidden = false
                accentPill.layer?.backgroundColor = accent.cgColor
            } else {
                accentPill.isHidden = true
                accentPill.layer?.backgroundColor = nil
            }
        case .defaultTab:
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            wordLabel.textColor = NSColor.labelColor
            indexLabel.textColor = NSColor.secondaryLabelColor
            hintLabel.textColor = accent ?? NSColor.secondaryLabelColor
            accentPill.isHidden = true
            accentPill.layer?.backgroundColor = nil
        case .none:
            layer?.backgroundColor = NSColor.clear.cgColor
            wordLabel.textColor = NSColor.labelColor
            indexLabel.textColor = NSColor.tertiaryLabelColor
            hintLabel.textColor = accent ?? NSColor.secondaryLabelColor
            accentPill.isHidden = true
            accentPill.layer?.backgroundColor = nil
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
}

@MainActor
final class CandidatesPanel: NSPanel {
    static let shared = CandidatesPanel()

    private let container = NSVisualEffectView()
    private var rowViews: [CandidateRowView] = []
    private(set) var items: [Completion] = []
    private(set) var selectedIndex: Int?
    var onPick: ((Completion) -> Void)?
    /// Called after the panel closed itself because the user clicked elsewhere or switched apps,
    /// so the input controller can drop in-flight suggestion work.
    var onOutsideDismiss: (() -> Void)?
    /// When true the panel ignores outside clicks (e.g. an AI Rewrite session that waits for the
    /// user to select + copy text with the mouse).
    var keepOpenOnOutsideClick: () -> Bool = { false }

    /// After a click elsewhere, late async results (ranking refresh, AI completions, Auto Grammar)
    /// must not pop the panel back up. Cleared on the next key the user types.
    private(set) var isSuppressedUntilNextKey = false
    private var globalClickMonitor: Any?
    private var appActivationObserver: NSObjectProtocol?

    private var firstVisible = 0
    private var stableX: CGFloat?
    private var horizontal = false
    private var showHints = true
    private var anchor = NSRect.zero
    private var anchorRecheck: DispatchWorkItem?
    /// Set by the input controller: returns the current caret line rectangle.
    var caretProvider: (() -> NSRect?)?
    private let baseRowHeight: CGFloat = 34
    private let pad: CGFloat = 3
    private let maxPanelWidth: CGFloat = 520
    private let minPanelWidth: CGFloat = 210

    private init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 230, height: 110),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false

        container.blendingMode = .behindWindow
        container.material = .popover
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.separatorColor.cgColor
        contentView = container

        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismissFromOutside()
            }
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var isShowing: Bool { isVisible && !items.isEmpty }

    /// Results made on this Mac (translator, Qwen or Ollama) get the full scrollable row.
    static func isLocalResult(_ tag: String?) -> Bool {
        guard let tag else { return false }
        return tag.hasPrefix("Local") || tag.hasSuffix("· Qwen") || tag.hasSuffix("· Ollama")
    }

    /// True when the panel is showing rewrite variants / action rows (modal digit keys apply).
    var isShowingRewriteSession: Bool {
        isShowing && items.contains { $0.isRewrite || $0.isActionRow || $0.isErrorRow || $0.isConfirmRow }
    }

    func acceptTabCandidate() -> Completion? {
        guard !items.isEmpty else { return nil }
        let idx = selectedIndex ?? 0
        return items.indices.contains(idx) ? items[idx] : nil
    }

    func acceptExplicitSelection() -> Completion? {
        guard let idx = selectedIndex, items.indices.contains(idx) else { return nil }
        return items[idx]
    }

    /// Modal `1`–`3` over rewrite **variant** rows only (skips action/error/confirm).
    func acceptRewriteDigit(_ digit: Int) -> Completion? {
        guard (1...3).contains(digit) else { return nil }
        let variants = items.filter { $0.isRewrite && !$0.isNonInsertableRow }
        let idx = digit - 1
        guard variants.indices.contains(idx) else { return nil }
        return variants[idx]
    }

    func show(_ completions: [Completion], near caretScreenRect: NSRect, preserveSelection: Bool = false) {
        switch TypingOptions.text("popupTheme") {
        case "Light": appearance = NSAppearance(named: .aqua)
        case "Dark": appearance = NSAppearance(named: .darkAqua)
        default: appearance = nil
        }
        guard !isSuppressedUntilNextKey else { return }
        let capped = Array(completions.prefix(5))
        guard !capped.isEmpty else {
            hide()
            return
        }
        let previousSel = preserveSelection ? selectedIndex : nil
        items = capped
        if let prev = previousSel, capped.indices.contains(prev) {
            selectedIndex = prev
        } else {
            selectedIndex = nil
        }

        rowViews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()

        if abs(anchor.midY - caretScreenRect.midY) > 5 { stableX = nil }
        anchor = caretScreenRect
        let wantsWrap = capped.contains { $0.isRewrite || $0.isNonInsertableRow || $0.isAutoGrammar || $0.isAutoGrammarNotice }
        let wasVisible = isShowing
        let previousLayout = horizontal
        horizontal = !wantsWrap && TypingOptions.text("popupLayout") != "Vertical"
        showHints = wantsWrap || TypingOptions.enabled("popupHints", default: true)
        let regular = TypingOptions.text("popupSize") == "Regular"
        let count = wantsWrap ? capped.count : min(3, capped.count)
        firstVisible = min(max(0, (selectedIndex ?? 0) - count + 1), capped.count - count)
        let visible = capped[firstVisible..<(firstVisible + count)]
        let fonts = capped.map { item -> NSFont in
            if wantsWrap { return MBoardFont.candidateFont() }
            if item.title.unicodeScalars.contains(where: { (0x1000...0x109F).contains($0.value) }) {
                return MBoardFont.candidateFont(size: regular ? 17 : 15)
            }
            return .systemFont(ofSize: regular ? 15 : 13, weight: .medium)
        }
        let widths = capped.indices.map { i -> CGFloat in
            let text = capped[i].action == .keep ? "“\(capped[i].title)”" : capped[i].title
            return ceil((text as NSString).size(withAttributes: [.font: fonts[i]]).width)
        }
        let maxWidth = widths.max() ?? 0
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) } ?? NSScreen.main
        let available = (screen?.visibleFrame.width ?? 640) - 8 - 2 * pad - CGFloat(count - 1) * 2
        let limit = min(206, floor(available / CGFloat(count)))
        let slotWidths = visible.indices.map { i in
            min(limit, max(54, widths[i] + (showHints ? 46 : 33) + (capped[i].isAI ? 16 : 0)))
        }
        let panelWidth: CGFloat
        if horizontal {
            panelWidth = slotWidths.reduce(0, +) + pad * 2 + CGFloat(count - 1) * 2
        } else if wantsWrap {
            panelWidth = min(maxPanelWidth, max(minPanelWidth, maxWidth + 154))
        } else {
            panelWidth = min(300, max(148, maxWidth + 84))
        }
        let rowHeights: [CGFloat] = visible.indices.map { i in
            if capped[i].isRewrite && Self.isLocalResult(capped[i].toneLabel) {
                let measured = (capped[i].title as NSString).boundingRect(
                    with: NSSize(width: panelWidth - 155, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: fonts[i]])
                return max(baseRowHeight, min(305, ceil(measured.height) + 31))
            }
            return wantsWrap ? rowHeight(for: capped[i], font: fonts[i], width: panelWidth - 154)
                             : (regular ? 36 : 30)
        }
        let panelHeight = (horizontal ? rowHeights[0] : rowHeights.reduce(0, +)) + pad * 2
        let size = NSSize(width: panelWidth, height: panelHeight)
        if !wasVisible || previousLayout != horizontal { stableX = nil }
        let origin = placedOrigin(size: size, caret: caretScreenRect)
        setFrame(NSRect(origin: origin, size: size), display: false)
        scheduleAnchorRecheck()
        container.layer?.borderColor = NSColor.separatorColor.cgColor

        var x = pad
        var y = panelHeight - pad
        for (slot, item) in visible.enumerated() {
            let index = firstVisible + slot
            let h = rowHeights[slot]
            if !horizontal { y -= h }
            let width = horizontal ? slotWidths[slot] : panelWidth - pad * 2
            let row = CandidateRowView(frame: NSRect(x: x, y: horizontal ? pad : y, width: width, height: h))
            if horizontal {
                row.useHorizontalLayout()
                x += width + 2
            }
            row.wordLabel.font = fonts[index]
            if !wantsWrap {
                row.wordLabel.maximumNumberOfLines = 1
                row.wordLabel.lineBreakMode = .byTruncatingTail
            }
            let variantNumber = rewriteVariantNumber(for: item, in: capped)
            if let n = variantNumber {
                row.indexLabel.stringValue = "\(n)"
            } else if item.isNonInsertableRow {
                row.indexLabel.stringValue = "•"
            } else {
                row.indexLabel.stringValue = "\(index + 1)"
            }
            // "Keep what I typed" row (beside a spelling fix) shows in quotes, like iOS / upstream.
            row.wordLabel.stringValue = item.action == .keep ? "“\(item.title)”" : item.title
            row.wordLabel.toolTip = item.title
            if item.isRewrite && Self.isLocalResult(item.toneLabel) {
                row.showScrollableTranslation(item.title, font: fonts[index])
            }
            row.accentRole = ToneAccent.role(
                toneLabel: item.toneLabel,
                isAI: item.isAI,
                isRewrite: item.isRewrite,
                isErrorRow: item.isErrorRow,
                isConfirmRow: item.isConfirmRow
            )
            row.onClick = { [weak self] in
                self?.onPick?(item)
            }
            container.addSubview(row)
            rowViews.append(row)
        }
        refreshSelection()

        orderFront(nil)
        if !wasVisible && TypingOptions.enabled("popupFade", default: true)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.45
            fade.toValue = 1
            fade.duration = 0.09
            container.layer?.add(fade, forKey: "appear")
        }
        installClickMonitor()
    }

    func hide() {
        removeClickMonitor()
        stableX = nil
        container.layer?.removeAnimation(forKey: "appear")
        orderOut(nil)
        items = []
        selectedIndex = nil
    }

    /// Close now and keep closed until the user types again (mouse click in the text, a click in
    /// another window or app, app switch). Fixes the popup staying on screen over an email
    /// autofill list or a selection the user is trying to make with the mouse.
    func dismissUntilNextKey() {
        isSuppressedUntilNextKey = true
        hide()
    }

    /// The user typed: suggestions may show again.
    func noteKeyTyped() {
        isSuppressedUntilNextKey = false
    }

    private func dismissFromOutside() {
        guard isVisible, !keepOpenOnOutsideClick() else { return }
        dismissUntilNextKey()
        onOutsideDismiss?()
    }

    /// Global monitors see clicks delivered to OTHER apps only (never clicks on this panel), and
    /// need no Accessibility permission for mouse events.
    private func installClickMonitor() {
        guard globalClickMonitor == nil else { return }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismissFromOutside()
            }
        }
    }

    private func removeClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        if let current = selectedIndex {
            selectedIndex = (current + delta + items.count) % items.count
        } else {
            selectedIndex = delta >= 0 ? 0 : (items.count - 1)
        }
        if let index = selectedIndex, !(firstVisible..<(firstVisible + rowViews.count)).contains(index) {
            show(items, near: anchor, preserveSelection: true)
        } else {
            refreshSelection()
        }
    }

    private func rewriteVariantNumber(for item: Completion, in all: [Completion]) -> Int? {
        guard item.isRewrite, !item.isNonInsertableRow else { return nil }
        let variants = all.filter { $0.isRewrite && !$0.isNonInsertableRow }
        guard let idx = variants.firstIndex(of: item) else { return nil }
        return idx + 1
    }

    private func rowHeight(for item: Completion, font: NSFont, width: CGFloat) -> CGFloat {
        let rect = (item.title as NSString).boundingRect(
            with: NSSize(width: width, height: 160),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return max(baseRowHeight, ceil(rect.height) + 14)
    }

    private func refreshSelection() {
        for (slot, row) in rowViews.enumerated() {
            let i = firstVisible + slot
            guard items.indices.contains(i) else { continue }
            let item = items[i]
            let tone = item.toneLabel.map { "\($0) " } ?? ""
            let aiBadge: String
            if item.isErrorRow {
                aiBadge = "!"
            } else if item.isConfirmRow {
                aiBadge = "?"
            } else if item.isRewrite || item.isAI {
                aiBadge = "✦ "
            } else {
                aiBadge = ""
            }
            row.accentRole = ToneAccent.role(
                toneLabel: item.toneLabel,
                isAI: item.isAI,
                isRewrite: item.isRewrite,
                isErrorRow: item.isErrorRow,
                isConfirmRow: item.isConfirmRow
            )
            if let sel = selectedIndex {
                row.highlight = (i == sel) ? .activeSelected : .none
                if item.isNonInsertableRow {
                    row.hintLabel.stringValue = (i == sel) ? "\(tone)\(aiBadge)⏎" : "\(tone)\(aiBadge)".trimmingCharacters(in: .whitespaces)
                } else {
                    row.hintLabel.stringValue = (i == sel) ? "\(tone)\(aiBadge)⏎" : (item.isAI || item.isRewrite ? "\(tone)✦" : "")
                }
            } else {
                row.highlight = (i == 0) ? .defaultTab : .none
                if i == 0 {
                    row.hintLabel.stringValue = "\(tone)\(aiBadge)⇥"
                } else if item.isRewrite || item.isAI {
                    row.hintLabel.stringValue = "\(tone)✦".trimmingCharacters(in: .whitespaces)
                } else {
                    row.hintLabel.stringValue = ""
                }
            }
            if !showHints { row.hintLabel.stringValue = item.isAI ? "✦" : "" }
        }
    }

    private func placedOrigin(size: NSSize, caret: NSRect) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: caret.midX, y: caret.midY)) } ?? NSScreen.main
        guard let screen else { return NSPoint(x: caret.minX, y: caret.minY - size.height - 12) }
        let smart = TypingOptions.enabled("popupSmart", default: true) && horizontal
        let bounds = screen.visibleFrame.insetBy(dx: 4, dy: 4)
        if !smart || stableX == nil || abs((stableX ?? 0) - caret.minX) > 96 {
            stableX = caret.minX
        }
        let position = TypingOptions.text("popupPosition", default: "Auto")
        let maintainAbove = position == "Auto" && smart && isVisible && frame.minY >= caret.maxY
            && frame.minY - caret.maxY <= 18 && !PopupPlacement.overlapsLine(frame, caret: caret)
        return Self.popupOrigin(size: size, caret: caret, visible: bounds,
                                preferAbove: position == "Above" || maintainAbove,
                                anchorX: stableX)
    }

    static func isOnScreen(_ rect: NSRect) -> Bool {
        let point = NSPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    /// Always inside `visible`, even when the host reports a caret far off screen.
    static func popupOrigin(size: NSSize, caret: NSRect, visible: NSRect,
                            preferAbove: Bool = false, anchorX: CGFloat? = nil) -> NSPoint {
        PopupPlacement.clampedOrigin(size: size, caret: caret, visible: visible,
                                     preferAbove: preferAbove, anchorX: anchorX)
    }

    /// Re-reads the caret shortly after showing: Chromium-based hosts update their caret
    /// answer asynchronously, so the first answer after a line wrap can be one line stale.
    private func scheduleAnchorRecheck() {
        anchorRecheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.recheckAnchor(again: true) }
        anchorRecheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func recheckAnchor(again: Bool) {
        guard isShowing, let fresh = caretProvider?(), fresh.height >= 4 else { return }
        if abs(fresh.minY - anchor.minY) > 3 || abs(fresh.maxY - anchor.maxY) > 3
            || PopupPlacement.overlapsLine(frame, caret: fresh) {
            anchor = fresh
            setFrameOrigin(placedOrigin(size: frame.size, caret: fresh))
        }
        if again {
            let work = DispatchWorkItem { [weak self] in self?.recheckAnchor(again: false) }
            anchorRecheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }
}
