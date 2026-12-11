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
    private var wordHeightConstraint: NSLayoutConstraint?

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

        NSLayoutConstraint.activate([
            indexLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            indexLabel.widthAnchor.constraint(equalToConstant: 14),
            indexLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),

            wordLabel.leadingAnchor.constraint(equalTo: indexLabel.trailingAnchor, constant: 6),
            wordLabel.trailingAnchor.constraint(lessThanOrEqualTo: accentPill.leadingAnchor, constant: -8),
            wordLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            wordLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),

            accentPill.widthAnchor.constraint(equalToConstant: 6),
            accentPill.heightAnchor.constraint(equalToConstant: 6),
            accentPill.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),
            accentPill.trailingAnchor.constraint(equalTo: hintLabel.leadingAnchor, constant: -4),

            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            hintLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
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
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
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

    private let baseRowHeight: CGFloat = 34
    private let pad: CGFloat = 4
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

        container.material = .popover
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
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

        let font = MBoardFont.candidateFont(size: 17)
        let wantsWrap = capped.contains { $0.isRewrite || $0.isNonInsertableRow || $0.isAutoGrammar }
        let measuringWidth: CGFloat = wantsWrap ? 420 : 280
        let rowHeights: [CGFloat] = capped.map { item in
            rowHeight(for: item, font: font, width: measuringWidth)
        }
        let maxWordWidth = capped
            .map { ($0.title as NSString).boundingRect(
                with: NSSize(width: measuringWidth, height: 200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            ).width }
            .max() ?? 150
        let panelWidth = min(maxPanelWidth, max(minPanelWidth, ceil(maxWordWidth) + 110))
        let panelHeight = rowHeights.reduce(CGFloat(0), +) + pad * 2

        setContentSize(NSSize(width: panelWidth, height: panelHeight))
        container.frame = NSRect(origin: .zero, size: NSSize(width: panelWidth, height: panelHeight))
        container.layer?.borderColor = NSColor.separatorColor.cgColor

        var y = panelHeight - pad
        for (index, item) in capped.enumerated() {
            let h = rowHeights[index]
            y -= h
            let row = CandidateRowView(frame: NSRect(
                x: pad,
                y: y,
                width: panelWidth - pad * 2,
                height: h
            ))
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

        let origin = placedOrigin(
            size: NSSize(width: panelWidth, height: panelHeight),
            caret: caretScreenRect
        )
        setFrameOrigin(origin)
        orderFront(nil)
        installClickMonitor()
    }

    func hide() {
        removeClickMonitor()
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
        refreshSelection()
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
        for (i, row) in rowViews.enumerated() {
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
        }
    }

    private func placedOrigin(size: NSSize, caret: NSRect) -> NSPoint {
        let gap: CGFloat = 5
        var x = caret.minX
        var y = caret.minY - size.height - gap

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(caret) }) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            if y < visible.minY {
                y = caret.maxY + gap
            }
            x = min(max(x, visible.minX + 4), visible.maxX - size.width - 4)
        }
        return NSPoint(x: x, y: y)
    }
}
