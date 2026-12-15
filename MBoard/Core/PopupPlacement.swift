import CoreGraphics
import Foundation

/// Pure geometry for the suggestion bar (screen coordinates, y grows upwards).
enum PopupPlacement {
    static let gap: CGFloat = 12

    /// Combines the caret rectangle with the rectangle of the text being composed.
    /// Chromium/Electron hosts (Claude, Slack, browsers…) answer the caret query from a cache
    /// that lags one keystroke behind, so after a line wraps it still points at the previous
    /// line while the composition is already on the next one. The composition rectangle is
    /// current, so the bar is anchored to both: it never covers the line being typed.
    static func anchor(caret: CGRect, composition: CGRect?) -> CGRect {
        guard let composition, composition.height >= 4, composition.height <= 120 else { return caret }
        let lines = max(caret.height, composition.height)
        let apart = max(composition.minY - caret.maxY, caret.minY - composition.maxY)
        if apart > 3 * lines { return composition }  // the caret answer is about another place
        var anchored = caret
        anchored.origin.y = min(caret.minY, composition.minY)
        anchored.size.height = max(caret.maxY, composition.maxY) - anchored.origin.y
        return anchored
    }

    /// Cocoa text views report the caret rectangle with the line's *top* edge as its origin, so the
    /// rectangle sits exactly one line above the text. When the host's line-height rectangle (which
    /// is right) lies directly below the caret answer with the same height, use its vertical
    /// position. Any other relation leaves the caret answer alone.
    static func correctTopOrigin(caret: CGRect, line: CGRect?) -> CGRect {
        guard let line, line.height >= 4, caret.height >= 4,
              abs(caret.minY - line.maxY) <= 1.5,
              abs(caret.height - line.height) <= max(2, 0.1 * line.height) else { return caret }
        var fixed = caret
        fixed.origin.y = line.minY
        fixed.size.height = line.height
        return fixed
    }

    /// Grows the caret rectangle to the full height of its line. With a large font (30–48 pt in
    /// TextEdit) the caret query can describe only the small composition run, so the bar was
    /// placed inside the tall line. `line` is the host's line-height rectangle or the rectangle of
    /// the character before the caret; it is used only when it is on the same line (overlaps the
    /// caret vertically), so a stale or far-away answer never moves the bar.
    static func expandToLine(caret: CGRect, line: CGRect?) -> CGRect {
        guard let line, line.height >= 4, line.height <= 400,
              line.minY.isFinite, line.maxY.isFinite,
              line.minY < caret.maxY, line.maxY > caret.minY,
              line.height > caret.height else { return caret }
        var grown = caret
        grown.origin.y = min(caret.minY, line.minY)
        grown.size.height = max(caret.maxY, line.maxY) - grown.origin.y
        return grown
    }

    /// Below the caret line when it fits, otherwise above it. Only x is clamped freely; y is
    /// clamped only when neither side fits, so the bar never sits on top of the caret line.
    static func origin(size: CGSize, caret: CGRect, visible: CGRect,
                       preferAbove: Bool = false, anchorX: CGFloat? = nil) -> CGPoint {
        let x = max(visible.minX, min(anchorX ?? caret.minX, visible.maxX - size.width))
        let below = caret.minY - gap - size.height
        let above = caret.maxY + gap
        let fitsBelow = below >= visible.minY
        let fitsAbove = above + size.height <= visible.maxY
        if preferAbove && fitsAbove { return CGPoint(x: x, y: above) }
        if fitsBelow { return CGPoint(x: x, y: below) }
        if fitsAbove { return CGPoint(x: x, y: above) }
        // Large rewrites on small screens: neither side fits, so use the side with more room
        // and move sideways away from the caret.
        let right = visible.maxX - caret.maxX
        let left = caret.minX - visible.minX
        let side = right > left ? visible.maxX - size.width : visible.minX
        let roomBelow = caret.minY - visible.minY, roomAbove = visible.maxY - caret.maxY
        let y = roomBelow >= roomAbove ? visible.minY : visible.maxY - size.height
        return CGPoint(x: side, y: max(visible.minY, min(y, visible.maxY - size.height)))
    }

    /// Off-screen carets (seen in some hosts at y = −393090) still give an on-screen bar.
    static func clampedOrigin(size: CGSize, caret: CGRect, visible: CGRect,
                              preferAbove: Bool = false, anchorX: CGFloat? = nil) -> CGPoint {
        let p = origin(size: size, caret: caret, visible: visible, preferAbove: preferAbove, anchorX: anchorX)
        return CGPoint(x: max(visible.minX, min(p.x, visible.maxX - size.width)),
                       y: max(visible.minY, min(p.y, visible.maxY - size.height)))
    }

    static func overlapsLine(_ frame: CGRect, caret: CGRect) -> Bool {
        frame.minY < caret.maxY && frame.maxY > caret.minY
            && frame.minX < caret.maxX + 1 && frame.maxX > caret.minX - 1
    }
}
