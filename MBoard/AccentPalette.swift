import AppKit

/// Shared sRGB accents for the menu-bar keyboard icon and CandidatesPanel tone hints.
enum AccentPalette {
    /// MM = Myanmar flag stripes; EN = blue / cyan / violet.
    static func hexes(for language: Language) -> [UInt32] {
        switch language {
        case .burmese: return [0xFFC93C, 0x34B233, 0xEA2839]
        case .english: return [0x4FA3FF, 0x22D3EE, 0xA78BFA]
        }
    }

    static func color(
        _ role: AccentRole,
        language: Language,
        dark: Bool,
        alpha: CGFloat = 1
    ) -> NSColor {
        switch role {
        case .row0:
            return hexColor(hexes(for: language)[0], dark: dark, alpha: alpha)
        case .row1:
            return hexColor(hexes(for: language)[1], dark: dark, alpha: alpha)
        case .row2:
            return hexColor(hexes(for: language)[2], dark: dark, alpha: alpha)
        case .ai:
            return color(.row0, language: language, dark: dark, alpha: alpha)
        case .error:
            return NSColor.systemRed.withAlphaComponent(alpha)
        case .confirm:
            return NSColor.systemOrange.withAlphaComponent(alpha)
        }
    }

    /// Slightly deeper tones on a light menu bar / panel so yellow / cyan stay readable.
    static func hexColor(_ hex: UInt32, dark: Bool, alpha: CGFloat = 1) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        let k: CGFloat = dark ? 1.0 : 0.82
        return NSColor(srgbRed: r * k, green: g * k, blue: b * k, alpha: alpha)
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
