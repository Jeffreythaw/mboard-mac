import Foundation

@main struct ZawgyiTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }
        func z(_ v: [UInt32]) -> String { String(String.UnicodeScalarView(v.compactMap(Unicode.Scalar.init))) }

        // Zawgyi "မြန်မာ": ya-yit (U+103B) typed first, U+1039 as asat.
        let zMyanmar = z([0x103B, 0x1019, 0x1014, 0x1039, 0x1019, 0x102C])
        // Zawgyi "ကျောင်း": ေ first, U+103A as ya-pin, U+1039 as asat.
        let zSchool = z([0x1031, 0x1000, 0x103A, 0x102C, 0x1004, 0x1039, 0x1038])

        check("detect zawgyi myanmar", ZawgyiConverter.looksLikeZawgyi(zMyanmar))
        check("detect zawgyi school", ZawgyiConverter.looksLikeZawgyi(zSchool))
        check("detect Extended-A form", ZawgyiConverter.looksLikeZawgyi(z([0x1000, 0x1060])))

        for uni in ["မြန်မာ", "ကျောင်း", "မင်္ဂလာပါ", "သင်္ဘော", "နေကောင်းလား", "Hello မြန်မာ 123", "လိမ္မော်"] {
            check("unicode not flagged: \(uni)", !ZawgyiConverter.looksLikeZawgyi(uni))
        }

        check("empty selection", ZawgyiConverter.convertSelection("  ") == .empty)
        check("unicode refused", ZawgyiConverter.convertSelection("မြန်မာ") == .alreadyUnicode)

        let r1 = ZawgyiConverter.convertSelection(zMyanmar)
        check("convert မြန်မာ", r1 == .converted("မြန်မာ"), "\(r1)")
        let r2 = ZawgyiConverter.convertSelection(zSchool)
        check("convert ကျောင်း", r2 == .converted("ကျောင်း"), "\(r2)")
        let mixed = ZawgyiConverter.convertSelection("Hi " + zMyanmar + " 2026")
        check("mixed keeps latin + digits", mixed == .converted("Hi မြန်မာ 2026"), "\(mixed)")

        precondition(fails == 0, "\(fails) zawgyi test(s) failed")
        print("All zawgyi tests passed")
    }
}
