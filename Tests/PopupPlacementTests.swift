import Foundation

/// Suggestion bar placement: never on top of the caret line.
@main struct PopupPlacementTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }
        let screen = CGRect(x: 0, y: 80, width: 1512, height: 870)   // visibleFrame above the Dock
        let size = CGSize(width: 330, height: 44)
        func frame(_ caret: CGRect, above: Bool = false) -> CGRect {
            CGRect(origin: PopupPlacement.clampedOrigin(size: size, caret: caret, visible: screen, preferAbove: above), size: size)
        }

        let mid = CGRect(x: 600, y: 500, width: 2, height: 20)
        let f1 = frame(mid)
        check("below caret mid-screen", f1.maxY == mid.minY - PopupPlacement.gap, "\(f1)")
        check("mid-screen no overlap", !PopupPlacement.overlapsLine(f1, caret: mid))

        // Chat box at the bottom of the screen: no room below → flips above, not clamped onto the line.
        let low = CGRect(x: 900, y: 100, width: 2, height: 20)
        let f2 = frame(low)
        check("flip above near bottom", f2.minY == low.maxY + PopupPlacement.gap, "\(f2)")
        check("bottom no overlap", !PopupPlacement.overlapsLine(f2, caret: low))

        let top = CGRect(x: 40, y: 920, width: 2, height: 20)
        let f3 = frame(top, above: true)
        check("prefer-above falls back below at top", f3.maxY <= top.minY, "\(f3)")

        let right = CGRect(x: 1500, y: 500, width: 2, height: 20)
        let f4 = frame(right)
        check("clamped horizontally", f4.maxX <= screen.maxX && f4.minY < right.minY, "\(f4)")

        let off = CGRect(x: 100, y: -393090, width: 2, height: 20)
        let f5 = frame(off)
        check("off-screen caret stays on screen", screen.contains(f5), "\(f5)")

        // Stale Chromium caret one line above the composition (after a wrap).
        let stale = CGRect(x: 950, y: 140, width: 2, height: 22)
        let composing = CGRect(x: 40, y: 116, width: 30, height: 22)
        let anchored = PopupPlacement.anchor(caret: stale, composition: composing)
        check("anchor spans both lines", anchored.minY == 116 && anchored.maxY == 162, "\(anchored)")
        let f6 = frame(anchored)
        check("stale caret: bar clears composing line",
              !PopupPlacement.overlapsLine(f6, caret: composing.insetBy(dx: -2000, dy: 0)), "\(f6)")
        check("far-away caret replaced by composition",
              PopupPlacement.anchor(caret: CGRect(x: 0, y: 900, width: 2, height: 20), composition: composing) == composing)
        check("no composition keeps caret", PopupPlacement.anchor(caret: mid, composition: nil) == mid)

        // Large fonts: the caret answer covers only a 14 pt marked run inside a 36 pt / 58 pt line.
        for (pt, lineHeight) in [(30, 36.0), (48, 58.0)] {
            let line = CGRect(x: 100, y: 600, width: 400, height: lineHeight)
            let smallCaret = CGRect(x: 380, y: 600 + lineHeight - 30, width: 2, height: 16)  // near the top of the line
            let grown = PopupPlacement.expandToLine(caret: smallCaret, line: line)
            check("\(pt) pt caret grows to line", grown.minY == line.minY && grown.maxY == line.maxY, "\(grown)")
            let f = frame(grown)
            check("\(pt) pt bar clears the whole line", f.maxY <= line.minY - PopupPlacement.gap + 0.001, "\(f)")
            check("\(pt) pt bar does not cover the line", !PopupPlacement.overlapsLine(f, caret: line))
            let a = frame(grown, above: true)
            check("\(pt) pt bar above clears the line", a.minY >= line.maxY + PopupPlacement.gap - 0.001, "\(a)")
        }
        let caret12 = CGRect(x: 300, y: 500, width: 2, height: 15)
        check("12 pt unchanged by its own line", PopupPlacement.expandToLine(caret: caret12, line: CGRect(x: 0, y: 500, width: 300, height: 15)) == caret12)
        check("other line never used", PopupPlacement.expandToLine(caret: caret12, line: CGRect(x: 0, y: 540, width: 300, height: 36)) == caret12)
        check("stale far rect ignored", PopupPlacement.expandToLine(caret: caret12, line: CGRect(x: 0, y: -393090, width: 10, height: 36)) == caret12)
        check("huge rect ignored", PopupPlacement.expandToLine(caret: caret12, line: CGRect(x: 0, y: 0, width: 10, height: 2000)) == caret12)
        check("nil line keeps caret", PopupPlacement.expandToLine(caret: caret12, line: nil) == caret12)

        // Cocoa text views (TextEdit, NSTextView) give the caret rect with the line's top as origin.
        // Values measured on macOS in TextEdit (12 pt, 30 pt) and a plain NSTextView (30 pt).
        for (caret, line, name) in [
            (CGRect(x: 301, y: 949, width: 6.7, height: 14), CGRect(x: 301, y: 935, width: 1, height: 14), "TextEdit 12 pt"),
            (CGRect(x: 306, y: 949, width: 0, height: 36), CGRect(x: 306, y: 913, width: 1, height: 36), "TextEdit 30 pt"),
            (CGRect(x: 503, y: 720, width: 0, height: 35), CGRect(x: 433, y: 685, width: 1, height: 35), "NSTextView 30 pt"),
            (CGRect(x: 300, y: 900, width: 0, height: 58), CGRect(x: 300, y: 842, width: 1, height: 58), "48 pt"),
        ] {
            let fixed = PopupPlacement.correctTopOrigin(caret: caret, line: line)
            check("\(name): corrected onto the real line", fixed.minY == line.minY && fixed.maxY == line.maxY && fixed.minX == caret.minX, "\(fixed)")
            let f = frame(fixed)
            check("\(name): bar clears the drawn text", !PopupPlacement.overlapsLine(f, caret: line) && f.maxY <= line.minY - PopupPlacement.gap + 0.001, "\(f)")
            let unfixed = frame(caret)
            check("\(name): old placement did overlap or touch", unfixed.maxY > line.minY - PopupPlacement.gap, "\(unfixed)")
        }
        let webRect = CGRect(x: 406, y: 449, width: 1, height: 35)   // WebKit: already correct
        check("correct host unchanged", PopupPlacement.correctTopOrigin(caret: webRect, line: webRect) == webRect)
        check("no line rect unchanged", PopupPlacement.correctTopOrigin(caret: webRect, line: nil) == webRect)
        check("far line rect ignored", PopupPlacement.correctTopOrigin(caret: webRect, line: CGRect(x: 0, y: 100, width: 1, height: 35)) == webRect)
        check("different height ignored", PopupPlacement.correctTopOrigin(caret: CGRect(x: 0, y: 484, width: 0, height: 14), line: webRect) == CGRect(x: 0, y: 484, width: 0, height: 14))

        if fails > 0 { print("\(fails) popup placement test(s) FAILED"); exit(1) }
        print("All popup placement tests passed")
    }
}
