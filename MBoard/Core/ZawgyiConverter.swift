import Foundation

/// Offline Zawgyi → Myanmar Unicode conversion for selected text.
///
/// Conversion uses ICU's built-in `Zawgyi-my` transliterator (shipped in Apple's ICU since
/// ICU 58), so there are no rule tables to maintain here. Detection is a conservative
/// heuristic: it only reports Zawgyi for byte patterns that are invalid in Unicode Myanmar,
/// so converting is refused for text that is already Unicode (converting Unicode text with
/// the Zawgyi transform would corrupt it).
enum ZawgyiConverter {
    static let transformID = "Zawgyi-my"

    private static func isConsonant(_ v: UInt32) -> Bool { (0x1000...0x1021).contains(v) }
    private static func isMyanmar(_ v: UInt32) -> Bool { (0x1000...0x109F).contains(v) }

    /// True when the text contains patterns that only occur in Zawgyi-encoded Burmese.
    static func looksLikeZawgyi(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars.map(\.value))
        for (i, v) in scalars.enumerated() {
            // Zawgyi presentation forms live in the Myanmar Extended-A/B code points.
            if (0x1060...0x1097).contains(v) { return true }
            let prev: UInt32? = i > 0 ? scalars[i - 1] : nil
            let prevIsMyanmarLetter = prev.map { isMyanmar($0) } ?? false
            // ေ (U+1031) or a medial (U+103B…U+103E) at the start of a word: Zawgyi types
            // them before the consonant; Unicode always stores them after it.
            if v == 0x1031 || (0x103B...0x103E).contains(v) {
                if !prevIsMyanmarLetter { return true }
            }
            // Zawgyi uses U+1039 (virama) as the visible asat. In Unicode a virama must be
            // followed by a consonant (stacking); followed by anything else it is Zawgyi.
            if v == 0x1039 {
                let next: UInt32? = i + 1 < scalars.count ? scalars[i + 1] : nil
                if next.map({ !isConsonant($0) }) ?? true { return true }
            }
        }
        return false
    }

    /// Converts Zawgyi text to Unicode. Returns nil when the ICU transform is unavailable.
    static func toUnicode(_ text: String) -> String? {
        let ns = NSMutableString(string: text)
        guard CFStringTransform(ns, nil, transformID as CFString, false) else { return nil }
        return ns as String
    }

    enum Result: Equatable {
        case converted(String)
        case alreadyUnicode
        case empty
        case unavailable
    }

    static func convertSelection(_ text: String) -> Result {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        guard looksLikeZawgyi(text) else { return .alreadyUnicode }
        guard let out = toUnicode(text) else { return .unavailable }
        return .converted(out)
    }
}
