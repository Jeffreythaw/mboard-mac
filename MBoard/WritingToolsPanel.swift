import AppKit

/// AI Writing panel, iOS keyboard style: tabs (Improve / Translate / Adjust Tone / Reply) over
/// option buttons. Keyboard: ←/→ tab, ↑/↓ option, 1–6 or Return pick, Esc close. Clicks work too.
/// The panel never takes focus; the input controller forwards keys while it is showing.
@MainActor
final class WritingToolsPanel: NSPanel {
    static let shared = WritingToolsPanel()

    enum Setup { case none, needsDownload, downloading, unsupported }

    private let container = NSVisualEffectView()
    private var currentTab: LocalWritingAction.Tab = .improve
    private var selected = 0
    private var setup: Setup = .none
    private var anchor = NSRect.zero
    private var onPick: ((LocalWritingAction) -> Void)?
    private var onSetup: ((Bool) -> Void)?
    private var onClose: (() -> Void)?

    private let width: CGFloat = 372
    private let pad: CGFloat = 10
    private let tabHeight: CGFloat = 28
    private let buttonHeight: CGFloat = 32

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 372, height: 160),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.separatorColor.cgColor
        contentView = container
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var isShowing: Bool { isVisible }

    /// `setup` replaces the options with a Download / Skip row when no engine is ready.
    func show(near caret: NSRect, tab: LocalWritingAction.Tab = .improve, setup: Setup = .none,
              onPick: @escaping (LocalWritingAction) -> Void,
              onSetup: @escaping (_ download: Bool) -> Void,
              onClose: @escaping () -> Void) {
        CandidatesPanel.shared.hide()
        self.onPick = onPick
        self.onSetup = onSetup
        self.onClose = onClose
        self.currentTab = tab
        self.setup = setup
        selected = 0
        anchor = caret
        rebuild()
        orderFront(nil)
    }

    func close(notify: Bool = true) {
        guard isVisible else { return }
        orderOut(nil)
        let callback = onClose
        onPick = nil; onSetup = nil; onClose = nil
        if notify { callback?() }
    }

    // MARK: Keys (forwarded by the input controller). Returns true when consumed.

    func handleKey(_ keyCode: Int, characters: String?) -> Bool {
        let count = optionCount
        switch keyCode {
        case 123: switchTab(-1); return true            // ←
        case 124: switchTab(1); return true             // →
        case 125: selected = min(count - 1, selected + 1); rebuild(); return true   // ↓
        case 126: selected = max(0, selected - 1); rebuild(); return true           // ↑
        case 36, 76, 48: choose(selected); return true  // Return, Enter, Tab
        case 53: close(); return true                   // Esc
        default:
            if let c = characters, let n = Int(c), (1...max(1, count)).contains(n) {
                choose(n - 1)
                return true
            }
            return false
        }
    }

    private var optionCount: Int { setup == .none ? currentTab.actions.count : (setup == .needsDownload ? 2 : 1) }

    private func switchTab(_ delta: Int) {
        let all = LocalWritingAction.Tab.allCases
        let i = (all.firstIndex(of: currentTab) ?? 0) + delta
        currentTab = all[(i + all.count) % all.count]
        selected = 0
        rebuild()
    }

    private func choose(_ index: Int) {
        if needsSetup(currentTab) {
            let download = setup == .needsDownload && index == 0
            let callback = onSetup
            close(notify: false)
            callback?(download)
            return
        }
        let actions = currentTab.actions
        guard actions.indices.contains(index) else { return }
        let callback = onPick
        close(notify: false)
        callback?(actions[index])
    }

    /// Translation uses its own model, so the rewrite setup row never blocks the Translate tab.
    private func needsSetup(_ tab: LocalWritingAction.Tab) -> Bool { setup != .none && tab != .translate }

    // MARK: Layout

    private func rebuild() {
        container.subviews.forEach { $0.removeFromSuperview() }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = AccentPalette.color(.row0, language: .english, dark: dark)

        let rows: [String]
        if needsSetup(currentTab) {
            switch setup {
            case .needsDownload: rows = ["Download Qwen 4B (2.5 GB) for offline AI Writing", "Skip"]
            case .downloading: rows = ["Downloading Qwen 4B… see MBoard → Local Models"]
            case .unsupported: rows = ["AI Writing needs a Mac with Apple silicon"]
            case .none: rows = []
            }
        } else {
            rows = currentTab.actions.map(\.title)
        }
        selected = min(selected, max(0, rows.count - 1))
        let columns = needsSetup(currentTab) ? 1 : 2
        let lines = Int(ceil(Double(rows.count) / Double(columns)))
        let footer: CGFloat = 16
        let height = pad + tabHeight + 8 + CGFloat(lines) * (buttonHeight + 6) + footer + pad - 6
        setContentSize(NSSize(width: width, height: height))
        container.frame = NSRect(x: 0, y: 0, width: width, height: height)

        // Tabs
        var x = pad
        let tabs = LocalWritingAction.Tab.allCases
        let tabWidth = (width - pad * 2 - CGFloat(tabs.count - 1) * 4) / CGFloat(tabs.count)
        for t in tabs {
            let b = pill(t.title, frame: NSRect(x: x, y: height - pad - tabHeight, width: tabWidth, height: tabHeight),
                         filled: t == currentTab, accent: accent, bold: true)
            b.target = self
            b.action = #selector(tabClicked(_:))
            b.tag = t.rawValue
            container.addSubview(b)
            x += tabWidth + 4
        }

        // Options
        let colWidth = (width - pad * 2 - CGFloat(columns - 1) * 6) / CGFloat(columns)
        for (i, title) in rows.enumerated() {
            let col = i % columns, line = i / columns
            let y = height - pad - tabHeight - 8 - CGFloat(line + 1) * (buttonHeight + 6) + 6
            let label = columns == 2 ? "\(i + 1)  \(title)" : title
            let b = pill(label, frame: NSRect(x: pad + CGFloat(col) * (colWidth + 6), y: y, width: colWidth, height: buttonHeight),
                         filled: false, accent: accent, bold: false, highlighted: i == selected)
            b.target = self
            b.action = #selector(optionClicked(_:))
            b.tag = i
            container.addSubview(b)
        }

        let hint = NSTextField(labelWithString: "←/→ tabs · 1–6 or ↩ choose · esc close · on this Mac")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .tertiaryLabelColor
        hint.frame = NSRect(x: pad, y: 4, width: width - pad * 2, height: 13)
        container.addSubview(hint)

        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) } ?? NSScreen.main
        let visible = (screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)).insetBy(dx: 4, dy: 4)
        setFrameOrigin(PopupPlacement.clampedOrigin(size: NSSize(width: width, height: height), caret: anchor, visible: visible))
    }

    private func pill(_ title: String, frame: NSRect, filled: Bool, accent: NSColor, bold: Bool,
                      highlighted: Bool = false) -> NSButton {
        let b = NSButton(frame: frame)
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = frame.height / 2
        b.layer?.backgroundColor = filled ? accent.withAlphaComponent(0.85).cgColor
            : highlighted ? accent.withAlphaComponent(0.28).cgColor
            : NSColor.labelColor.withAlphaComponent(0.08).cgColor
        b.layer?.borderWidth = highlighted ? 1 : 0
        b.layer?.borderColor = accent.cgColor
        let font: NSFont = bold ? .systemFont(ofSize: 12, weight: .semibold) : .systemFont(ofSize: 12.5)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: font, .paragraphStyle: style,
            .foregroundColor: filled ? NSColor.black : NSColor.labelColor,
        ])
        return b
    }

    @objc private func tabClicked(_ sender: NSButton) {
        guard let t = LocalWritingAction.Tab(rawValue: sender.tag) else { return }
        currentTab = t
        selected = 0
        rebuild()
    }

    @objc private func optionClicked(_ sender: NSButton) { choose(sender.tag) }
}
