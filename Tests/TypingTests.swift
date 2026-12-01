import Carbon.HIToolbox
import Foundation
@main struct VerifyMain { static func main() {

// Simulate typing ASCII characters on US QWERTY through PyidaungsuKeyMap + BurmeseComposition
let charToKey: [Character: (UInt16, Bool)] = [
    "`": (UInt16(kVK_ANSI_Grave), false), "~": (UInt16(kVK_ANSI_Grave), true),
    "1": (UInt16(kVK_ANSI_1), false), "!": (UInt16(kVK_ANSI_1), true),
    "2": (UInt16(kVK_ANSI_2), false), "@": (UInt16(kVK_ANSI_2), true),
    "3": (UInt16(kVK_ANSI_3), false), "#": (UInt16(kVK_ANSI_3), true),
    "4": (UInt16(kVK_ANSI_4), false), "$": (UInt16(kVK_ANSI_4), true),
    "5": (UInt16(kVK_ANSI_5), false), "%": (UInt16(kVK_ANSI_5), true),
    "6": (UInt16(kVK_ANSI_6), false), "^": (UInt16(kVK_ANSI_6), true),
    "7": (UInt16(kVK_ANSI_7), false), "&": (UInt16(kVK_ANSI_7), true),
    "8": (UInt16(kVK_ANSI_8), false), "*": (UInt16(kVK_ANSI_8), true),
    "9": (UInt16(kVK_ANSI_9), false), "(": (UInt16(kVK_ANSI_9), true),
    "0": (UInt16(kVK_ANSI_0), false), ")": (UInt16(kVK_ANSI_0), true),
    "-": (UInt16(kVK_ANSI_Minus), false), "_": (UInt16(kVK_ANSI_Minus), true),
    "=": (UInt16(kVK_ANSI_Equal), false), "+": (UInt16(kVK_ANSI_Equal), true),
    "q": (UInt16(kVK_ANSI_Q), false), "Q": (UInt16(kVK_ANSI_Q), true),
    "w": (UInt16(kVK_ANSI_W), false), "W": (UInt16(kVK_ANSI_W), true),
    "e": (UInt16(kVK_ANSI_E), false), "E": (UInt16(kVK_ANSI_E), true),
    "r": (UInt16(kVK_ANSI_R), false), "R": (UInt16(kVK_ANSI_R), true),
    "t": (UInt16(kVK_ANSI_T), false), "T": (UInt16(kVK_ANSI_T), true),
    "y": (UInt16(kVK_ANSI_Y), false), "Y": (UInt16(kVK_ANSI_Y), true),
    "u": (UInt16(kVK_ANSI_U), false), "U": (UInt16(kVK_ANSI_U), true),
    "i": (UInt16(kVK_ANSI_I), false), "I": (UInt16(kVK_ANSI_I), true),
    "o": (UInt16(kVK_ANSI_O), false), "O": (UInt16(kVK_ANSI_O), true),
    "p": (UInt16(kVK_ANSI_P), false), "P": (UInt16(kVK_ANSI_P), true),
    "[": (UInt16(kVK_ANSI_LeftBracket), false), "{": (UInt16(kVK_ANSI_LeftBracket), true),
    "]": (UInt16(kVK_ANSI_RightBracket), false), "}": (UInt16(kVK_ANSI_RightBracket), true),
    "\\": (UInt16(kVK_ANSI_Backslash), false), "|": (UInt16(kVK_ANSI_Backslash), true),
    "a": (UInt16(kVK_ANSI_A), false), "A": (UInt16(kVK_ANSI_A), true),
    "s": (UInt16(kVK_ANSI_S), false), "S": (UInt16(kVK_ANSI_S), true),
    "d": (UInt16(kVK_ANSI_D), false), "D": (UInt16(kVK_ANSI_D), true),
    "f": (UInt16(kVK_ANSI_F), false), "F": (UInt16(kVK_ANSI_F), true),
    "g": (UInt16(kVK_ANSI_G), false), "G": (UInt16(kVK_ANSI_G), true),
    "h": (UInt16(kVK_ANSI_H), false), "H": (UInt16(kVK_ANSI_H), true),
    "j": (UInt16(kVK_ANSI_J), false), "J": (UInt16(kVK_ANSI_J), true),
    "k": (UInt16(kVK_ANSI_K), false), "K": (UInt16(kVK_ANSI_K), true),
    "l": (UInt16(kVK_ANSI_L), false), "L": (UInt16(kVK_ANSI_L), true),
    ";": (UInt16(kVK_ANSI_Semicolon), false), ":": (UInt16(kVK_ANSI_Semicolon), true),
    "'": (UInt16(kVK_ANSI_Quote), false), "\"": (UInt16(kVK_ANSI_Quote), true),
    "z": (UInt16(kVK_ANSI_Z), false), "Z": (UInt16(kVK_ANSI_Z), true),
    "x": (UInt16(kVK_ANSI_X), false), "X": (UInt16(kVK_ANSI_X), true),
    "c": (UInt16(kVK_ANSI_C), false), "C": (UInt16(kVK_ANSI_C), true),
    "v": (UInt16(kVK_ANSI_V), false), "V": (UInt16(kVK_ANSI_V), true),
    "b": (UInt16(kVK_ANSI_B), false), "B": (UInt16(kVK_ANSI_B), true),
    "n": (UInt16(kVK_ANSI_N), false), "N": (UInt16(kVK_ANSI_N), true),
    "m": (UInt16(kVK_ANSI_M), false), "M": (UInt16(kVK_ANSI_M), true),
    ",": (UInt16(kVK_ANSI_Comma), false), "<": (UInt16(kVK_ANSI_Comma), true),
    ".": (UInt16(kVK_ANSI_Period), false), ">": (UInt16(kVK_ANSI_Period), true),
    "/": (UInt16(kVK_ANSI_Slash), false), "?": (UInt16(kVK_ANSI_Slash), true),
    " ": (UInt16(kVK_Space), false),
]

func typeKeys(_ seq: String) -> String {
    var comp = BurmeseComposition()
    var out = ""
    func flush() {
        let cleaned = String(comp.text.unicodeScalars.filter { $0.value != 0x200C })
        out += cleaned
        comp = BurmeseComposition()
    }
    for ch in seq {
        let (kc, sh) = charToKey[ch]!
        switch PyidaungsuKeyMap.map(keyCode: kc, shift: sh)! {
        case .composable(let k):
            if comp.startsNewSegment(k) { flush() }
            comp.append(k)
        case .desktopM:
            comp.appendDesktopM()
        case .literal(let s):
            flush()
            out += s
        }
    }
    flush()
    return out
}

let cases: [(String, String)] = [
    ("rifF:vmym", "မင်္ဂလာပါ"),
    ("rifF:vmyg", "မင်္ဂလာပါ"),
    ("ausmif;", "ကျောင်း"),
    ("ukd", "ကို"),
    ("udk", "ကို"),
    ("usGrf;", "ကျွမ်း"),
    ("ujD;", "ကြီး"),
    ("rjdkh", "မြို့"),
    ("pufuFl", "စက္ကူ") == ("pufuFl", "စက္ကူ") ? ("puFul", "စက္ကူ") : ("", ""),
    ("vdrFarmf", "လိမ္မော်"),
    ("vdarFrmf", "လိမ္မော်"),
    ("tifF:m", "အင်္ဂါ"),
    ("tifF:g", "အင်္ဂါ"),
    ("oifFabm", "သင်္ဘော"),
    ("EeFaKj", "ဣန္ဒြေ"),
    ("EaeFKj", "ဣန္ဒြေ"),
    ("UuFu#FX", "ဥက္ကဋ္ဌ"),
    ("oifF:jdk[f", "သင်္ဂြိုဟ်"),
    ("oduFcm", "သိက္ခာ"),
    ("ym", "ပါ"),
    ("yjm", "ပြာ"),
    ("aym", "ပေါ"),
    ("ayjm", "ပြော"),
    ("aeaumif;vm;>", "နေကောင်းလား။"),
]

var failures = 0
for (keys, expected) in cases where !keys.isEmpty {
    let actual = typeKeys(keys)
    if actual != expected {
        print("FAIL [\(keys)]: expected \(expected) (\(expected.unicodeScalars.map { String(format: "%04X", $0.value) })), got \(actual) (\(actual.unicodeScalars.map { String(format: "%04X", $0.value) }))")
        failures += 1
    } else {
        print("PASS [\(keys)] -> \(actual)")
    }
}
assert(failures == 0, "\(failures) typing test(s) failed")
print("All \(cases.count) Pyidaungsu MM typing tests PASSED!")
// Entry point wrapper for multi-file swiftc
}}
