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

        if fails > 0 { print("\(fails) popup placement test(s) FAILED"); exit(1) }
        print("All popup placement tests passed")
    }
}
