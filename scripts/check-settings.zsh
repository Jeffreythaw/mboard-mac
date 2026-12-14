#!/bin/zsh
set -euo pipefail
setopt extendedglob
cd "$(dirname "$0")/.."
mkdir -p build
scratch=$(mktemp -d "$PWD/build/smoke-home.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
# Append the harness in a disposable copy to access the private SwiftUI view.

cat MBoard/KeyboardSettings.swift > "$scratch/Smoke.swift"
cat >> "$scratch/Smoke.swift" <<'SWIFT'
@main struct LocalSmoke {
    @MainActor static func main() {
        precondition(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path.contains("/build/smoke-home."))
        // cfprefsd can cache preferences by executable name across scratch homes.
        let keys = ["popupLayout", "popupSize", "popupHints", "popupSmart", "popupPosition", "popupFade",
                    "popupTheme", "engineeringDictionary", "myShortcuts", "appStyles"]
        let saved = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        defer { for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) } }
        _ = NSApplication.shared
        for page in 0..<8 {
            let host = NSHostingView(rootView: SettingsView(page: page))
            host.frame = NSRect(x:0,y:0,width:740,height:490)
            host.layoutSubtreeIfNeeded()
            precondition(host.fittingSize.width == 740 && host.fittingSize.height == 490)
            print("PASS settings", page)
        }
        UserDefaults.standard.set(true, forKey: "engineeringDictionary")
        UserDefaults.standard.set("srpt=Service Report", forKey: "myShortcuts")
        UserDefaults.standard.set(true, forKey: "appStyles")
        let engine = SmartSuggester.shared
        let items = engine.englishSuggestions(wordPrefix: "chw", previousWord: nil, learned: [])
        precondition(items.prefix(3).map(\.title) == ["CHWP", "CHWS", "CHWR"])
        let snippet = engine.englishSuggestions(wordPrefix: "srpt", previousWord: nil, learned: []).first
        precondition(snippet?.title == "Service Report" && snippet?.isShortcut == true)
        precondition(TypingOptions.appCommand("org.mozilla.thunderbird") == .email)
        func formula(_ offset: Int, _ first: String?, previous: Bool = false, equals: Bool = false) -> Bool {
            MBoardInputController.isExcelFormula(previous: previous, selection: NSRange(location: offset, length: 0),
                                                  typingEquals: equals) { first }
        }
        precondition(formula(0, nil, equals: true))
        precondition(formula(7, "="))
        precondition(formula(NSNotFound, nil, previous: true))
        precondition(!formula(0, nil, previous: true))
        precondition(!formula(3, "က", previous: true))
        precondition(!formula(4, "2", equals: true))
        print("PASS Excel formula start, continuation, exit, Myanmar and ordinary arithmetic")
        let screen = NSRect(x: -1200, y: 25, width: 1200, height: 760)
        let size = NSSize(width: 200, height: 99)
        for y in [26.0, 140.0, 370.0, 760.0] {
            let caret = NSRect(x: -12, y: y, width: 0, height: 22)
            let point = CandidatesPanel.popupOrigin(size: size, caret: caret, visible: screen)
            let panel = NSRect(origin: point, size: size)
            precondition(screen.contains(panel))
            precondition(panel.maxY <= caret.minY - 12 || panel.minY >= caret.maxY + 12)
        }
        for caret in [NSRect(x: 4, y: -393000, width: 0, height: 22), NSRect(x: 90000, y: 90000, width: 0, height: 22)] {
            let point = CandidatesPanel.popupOrigin(size: size, caret: caret, visible: screen)
            precondition(screen.contains(NSRect(origin: point, size: size)))
        }
        print("PASS Thunderbird email style, popup line clearance and off-screen caret")
        let popup = CandidatesPanel.shared
        let words = ["CHWP", "CHWS", "CHWR", "Chiller Plant", "Chilled Water"]
        let rows = words.map { Completion(title: $0, suffix: "") }
        let focus = NSRect(x: 50, y: 32, width: 0, height: 20)
        popup.show(rows, near: focus)
        precondition(popup.acceptTabCandidate()?.title == words[0])
        precondition(popup.acceptExplicitSelection() == nil)
        precondition(popup.frame.height == 36 && popup.frame.width <= 300)
        print("PASS compact dimensions", popup.frame.size)
        for i in [0,1,2,3,4,0] {
            popup.moveSelection(1)
            precondition(popup.acceptExplicitSelection()?.title == words[i])
            precondition(popup.contentView?.subviews.count == 3)
        }
        popup.moveSelection(-1)
        precondition(popup.acceptTabCandidate()?.title == words[4])
        popup.hide()
        let prefs = UserDefaults.standard
        let point = NSRect(x: 160, y: 320, width: 1, height: 20)
        let mixed = ["မင်္ဂလာပါ", "ကျေးဇူးတင်ပါတယ်", "CHWP"].map { Completion(title: $0, suffix: "") }
        popup.show(mixed, near: point)
        let initialX = popup.frame.minX
        let cells = popup.contentView!.subviews
        precondition(cells.count == 3 && cells[0].frame.maxX < cells[1].frame.minX)
        precondition(popup.frame.height == 36)
        popup.contentView!.layoutSubtreeIfNeeded()
        for row in cells {
            let word = row.subviews.compactMap { $0 as? NSTextField }.first { label in
                mixed.contains { $0.title == label.stringValue }
            }!
            print("PASS label", word.frame, word.font!.pointSize)
            precondition(word.frame.height <= row.frame.height && word.frame.width > 0)
        }
        popup.show(mixed, near: point.offsetBy(dx: 14, dy: 0))
        precondition(popup.frame.minX == initialX, "Anchor moved from \(initialX) to \(popup.frame.minX)")
        popup.dismissUntilNextKey()
        popup.show(rows, near: point)
        precondition(!popup.isShowing)
        popup.noteKeyTyped()
        prefs.set("Above", forKey: "popupPosition")
        prefs.set(false, forKey: "popupHints")
        prefs.set(false, forKey: "popupFade")
        prefs.set(false, forKey: "popupSmart")
        prefs.set("Regular", forKey: "popupSize")
        popup.show(rows, near: point)
        precondition(popup.frame.height == 42 && popup.frame.minY >= point.maxY + 12)
        precondition(!popup.contentView!.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("⇥") })
        prefs.set("Below", forKey: "popupPosition")
        prefs.set("Vertical", forKey: "popupLayout")
        prefs.set("Compact", forKey: "popupSize")
        popup.show(rows, near: point)
        precondition(popup.frame.maxY <= point.minY - 12 && popup.frame.height == 96)
        for _ in 0..<5 { popup.moveSelection(1) }
        precondition(popup.acceptTabCandidate()?.title == words[4])
        prefs.set("Horizontal", forKey: "popupLayout")
        popup.show([.rewriteVariant(text:"First sentence", tone:"Friendly"),
                    .rewriteVariant(text:"Second sentence", tone:"Brief")], near: point)
        precondition(popup.isShowingRewriteSession && popup.frame.height >= 74)
        precondition(popup.acceptRewriteDigit(2)?.title == "Second sentence")
        popup.show([], near: point)
        precondition(!popup.isShowing)
        print("PASS mixed labels, stable anchor, suppression, hints, size, vertical, placement and rewrite")
        print("PASS all five candidates, wraparound, Tab and Enter")

        precondition(TypingOptions.appCommand("com.microsoft.Outlook") == .email)
        precondition(TypingOptions.appCommand("net.whatsapp.WhatsApp") == .chat)
        precondition(TypingOptions.appCommand("com.microsoft.Word") == .professional)
        precondition(!AISuggester.shared.isReady)
        print("PASS integration for glossary, shortcuts, app styles, AI off")
    }
}
SWIFT
swiftc -parse-as-library MBoard/*.swift~MBoard/(main|KeyboardSettings).swift MBoard/Core/*.swift "$scratch/Smoke.swift" -o "$scratch/MBoardPanelSmoke"
CFFIXED_USER_HOME="$scratch" "$scratch/MBoardPanelSmoke"
