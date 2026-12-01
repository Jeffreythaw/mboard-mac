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

    enum HighlightState {
        case none
        case defaultTab
        case activeSelected
    }

    var highlight: HighlightState = .none {
        didSet { updateColors() }
    }
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5

        indexLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        indexLabel.alignment = .right
        indexLabel.translatesAutoresizingMaskIntoConstraints = false

        wordLabel.font = MBoardFont.candidateFont(size: 17)
        wordLabel.lineBreakMode = .byTruncatingTail
        wordLabel.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        hintLabel.alignment = .right
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(indexLabel)
        addSubview(wordLabel)
        addSubview(hintLabel)

        NSLayoutConstraint.activate([
            indexLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            indexLabel.widthAnchor.constraint(equalToConstant: 14),
            indexLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            wordLabel.leadingAnchor.constraint(equalTo: indexLabel.trailingAnchor, constant: 6),
            wordLabel.trailingAnchor.constraint(lessThanOrEqualTo: hintLabel.leadingAnchor, constant: -8),
            wordLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            hintLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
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

    private func updateColors() {
        switch highlight {
        case .activeSelected:
            layer?.backgroundColor = NSColor.selectedContentBackgroundColor.cgColor
            wordLabel.textColor = NSColor.selectedMenuItemTextColor
            indexLabel.textColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.85)
            hintLabel.textColor = NSColor.selectedMenuItemTextColor.withAlphaComponent(0.9)
        case .defaultTab:
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
            wordLabel.textColor = NSColor.labelColor
            indexLabel.textColor = NSColor.secondaryLabelColor
            hintLabel.textColor = NSColor.secondaryLabelColor
        case .none:
            layer?.backgroundColor = NSColor.clear.cgColor
            wordLabel.textColor = NSColor.labelColor
            indexLabel.textColor = NSColor.tertiaryLabelColor
            hintLabel.textColor = NSColor.secondaryLabelColor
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

    private let rowHeight: CGFloat = 34
    private let pad: CGFloat = 4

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
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var isShowing: Bool { isVisible && !items.isEmpty }

    func acceptTabCandidate() -> Completion? {
        guard !items.isEmpty else { return nil }
        let idx = selectedIndex ?? 0
        return items.indices.contains(idx) ? items[idx] : nil
    }

    func acceptExplicitSelection() -> Completion? {
        guard let idx = selectedIndex, items.indices.contains(idx) else { return nil }
        return items[idx]
    }

    func show(_ completions: [Completion], near caretScreenRect: NSRect, preserveSelection: Bool = false) {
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
        let maxWordWidth = capped
            .map { ($0.title as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 150
        let panelWidth = max(210, ceil(maxWordWidth) + 84)
        let panelHeight = CGFloat(capped.count) * rowHeight + pad * 2

        setContentSize(NSSize(width: panelWidth, height: panelHeight))
        container.frame = NSRect(origin: .zero, size: NSSize(width: panelWidth, height: panelHeight))
        container.layer?.borderColor = NSColor.separatorColor.cgColor

        for (index, item) in capped.enumerated() {
            let y = panelHeight - pad - CGFloat(index + 1) * rowHeight
            let row = CandidateRowView(frame: NSRect(
                x: pad,
                y: y,
                width: panelWidth - pad * 2,
                height: rowHeight
            ))
            row.indexLabel.stringValue = "\(index + 1)"
            row.wordLabel.stringValue = item.title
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
    }

    func hide() {
        orderOut(nil)
        items = []
        selectedIndex = nil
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

    private func refreshSelection() {
        for (i, row) in rowViews.enumerated() {
            let aiBadge = items.indices.contains(i) && items[i].isAI ? "✦ " : ""
            if let sel = selectedIndex {
                row.highlight = (i == sel) ? .activeSelected : .none
                row.hintLabel.stringValue = (i == sel) ? "\(aiBadge)⏎" : (items[i].isAI ? "✦" : "")
            } else {
                row.highlight = (i == 0) ? .defaultTab : .none
                row.hintLabel.stringValue = (i == 0) ? "\(aiBadge)⇥" : (items[i].isAI ? "✦" : "")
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
