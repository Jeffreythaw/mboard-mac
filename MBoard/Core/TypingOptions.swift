import Foundation

enum TypingOptions {
    static func appCommand(_ id: String) -> WritingCommand? {
        guard enabled("appStyles") else { return nil }
        switch id.lowercased() {
        case "net.whatsapp.whatsapp", "net.whatsapp.whatsappsm": return .chat
        case "org.mozilla.thunderbird", "com.microsoft.outlook", "com.apple.mail": return .email
        case "com.microsoft.word": return .professional
        default: return nil
        }
    }
    static let engineering = """
    acm=ACMV
    chw=CHWP
    chw=CHWS
    chw=CHWR
    ah=AHU
    ah=AHU Schedule
    fc=FCU
    vr=VRF
    vr=VRV
    bm=BMS
    hv=HVAC
    quo=Quotation
    quo=Quotation Reference
    tes=Testing & Commissioning
    met=Method Statement
    chi=Chiller Plant
    ser=Service Report
    """
    /// Options that are on until the user turns them off in MBoard Settings.
    /// Keep in sync with the @AppStorage defaults in KeyboardSettings.swift.
    static let defaultOn: Set<String> = ["mixedTyping", "engineeringDictionary"]
    static func enabled(_ key: String, default fallback: Bool? = nil) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback ?? defaultOn.contains(key)
    }
    static func text(_ key: String, default fallback: String = "") -> String {
        UserDefaults.standard.string(forKey: key) ?? fallback
    }
    static func excluded(_ id: String, list: String) -> Bool {
        list.split(whereSeparator: { $0.isWhitespace || $0 == "," }).contains { $0.lowercased() == id.lowercased() }
    }
    static let terminals = "com.apple.Terminal\ncom.googlecode.iterm2\ncom.mitchellh.ghostty"
    static func entries(_ raw: String) -> [(String,String)] {
        raw.components(separatedBy: .newlines).compactMap { line in
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { return nil }
            return (pair[0].lowercased(), pair[1])
        }
    }
    static func lookup(_ typed: String, entries: [(String,String)], exact: Bool) -> [String] {
        let key = typed.lowercased()
        guard !key.isEmpty else { return [] }
        return entries.compactMap { trigger, value in
            guard typed != value else { return nil }
            if trigger == key || (!exact && value.lowercased().hasPrefix(key)) { return value }
            return nil
        }
    }
    static func reconciledPrefix(_ word: String, start: Int, selection: NSRange, read: (NSRange) -> String?) -> String {
        guard start >= 0, selection.length == 0, selection.location != NSNotFound,
              selection.location > start, selection.location - start < word.utf16.count else { return "" }
        let range = NSRange(location: start, length: selection.location - start)
        guard let kept = read(range), kept.utf16.count == range.length,
              word.utf16.starts(with: kept.utf16) else { return "" }
        return kept
    }
    static func checkedRange(_ typed: String, selection: NSRange, read: (NSRange) -> String?) -> NSRange? {
        let n = typed.utf16.count
        guard n > 0, selection.length == 0, selection.location != NSNotFound, selection.location >= n else { return nil }
        let range = NSRange(location: selection.location - n, length: n)
        guard let actual = read(range), actual.utf16.elementsEqual(typed.utf16) else { return nil }
        return range
    }

    static var glossary: [(String,String)] {
        guard enabled("engineeringDictionary") else { return [] }
        return entries(text("myDictionary", default: engineering))
    }
    static var shortcuts: [(String,String)] { entries(text("myShortcuts")) }
    static func protects(_ token: String) -> Bool {
        let key = token.lowercased()
        return (glossary + shortcuts).contains { $0.0 == key || $0.1.lowercased() == key }
    }
    static let conversational = [
        "မနက်ဖြန်", "မနက်ပိုင်း", "မနက်က", "အဆင်ပြေပါတယ်", "အဆင်ပြေလား",
        "စစ်ပေးပါဦး", "စစ်ပေးလိုက်ပါ", "ရောက်ပြီလား", "ရောက်နေပြီ",
        "ကျွန်တော်တို့", "ကျွန်တော်ထင်တာတော့", "ပြန်ပြောပေးပါ", "ပို့ပေးပါဦး",
        "လုပ်ပေးပါ", "အတည်ပြုပေးပါ", "ကျေးဇူးတင်ပါတယ်"
    ]
    static func correction(_ raw: String) -> String? {
        let spellings = ["တာဝံ":"တာဝန်", "ကျေးဇူးတင်ပါတယ":"ကျေးဇူးတင်ပါတယ်",
                         "အဆင်ပြေပါတယ":"အဆင်ပြေပါတယ်", "မနက်ဖန်":"မနက်ဖြန်",
                         "ကျနော်":"ကျွန်တော်", "အဆင်ပြေလာ":"အဆင်ပြေလား"]
        if let fixed = spellings[raw] { return fixed }
        var result = ""
        for scalar in raw.unicodeScalars {
            if scalar == result.unicodeScalars.last,
               (0x102B...0x103E).contains(scalar.value) { continue }
            result.unicodeScalars.append(scalar)
        }
        result = result.replacingOccurrences(of: "\u{103A}\u{1037}", with: "\u{1037}\u{103A}", options: .literal)
        return result.utf16.elementsEqual(raw.utf16) ? nil : result
    }
}
