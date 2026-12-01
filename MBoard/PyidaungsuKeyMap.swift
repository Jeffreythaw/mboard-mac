import Carbon

/// Standard US-QWERTY physical key mapping matching Pyidaungsu MM.
enum PyidaungsuKeyMap {
    enum Output {
        case composable(String)
        case desktopM
        case literal(String)
    }

    static func map(keyCode: UInt16, shift: Bool) -> Output? {
        switch Int(keyCode) {
        case kVK_ANSI_Grave:        return .composable(shift ? "ဎ" : "ၐ")
        case kVK_ANSI_1:            return shift ? .composable("ဍ") : .literal("၁")
        case kVK_ANSI_2:            return shift ? .composable("ၒ") : .literal("၂")
        case kVK_ANSI_3:            return shift ? .composable("ဋ") : .literal("၃")
        case kVK_ANSI_4:            return shift ? .composable("ၓ") : .literal("၄")
        case kVK_ANSI_5:            return shift ? .composable("ၔ") : .literal("၅")
        case kVK_ANSI_6:            return shift ? .composable("ၕ") : .literal("၆")
        case kVK_ANSI_7:            return shift ? .composable("ရ") : .literal("၇")
        case kVK_ANSI_8:            return .literal(shift ? "*" : "၈")
        case kVK_ANSI_9:            return .literal(shift ? "(" : "၉")
        case kVK_ANSI_0:            return .literal(shift ? ")" : "၀")
        case kVK_ANSI_Minus:        return .literal(shift ? "_" : "-")
        case kVK_ANSI_Equal:        return .literal(shift ? "+" : "=")

        case kVK_ANSI_Q:            return .composable(shift ? "ဈ" : "ဆ")
        case kVK_ANSI_W:            return .composable(shift ? "ဝ" : "တ")
        case kVK_ANSI_E:            return .composable(shift ? "ဣ" : "န")
        case kVK_ANSI_R:            return shift ? .literal("၎င်း") : .composable("မ")
        case kVK_ANSI_T:            return .composable(shift ? "ဤ" : "အ")
        case kVK_ANSI_Y:            return shift ? .literal("၌") : .composable("ပ")
        case kVK_ANSI_U:            return .composable(shift ? "ဥ" : "က")
        case kVK_ANSI_I:            return shift ? .literal("၍") : .composable("င")
        case kVK_ANSI_O:            return .composable(shift ? "ဿ" : "သ")
        case kVK_ANSI_P:            return .composable(shift ? "ဏ" : "စ")
        case kVK_ANSI_LeftBracket:  return .composable(shift ? "ဧ" : "ဟ")
        case kVK_ANSI_RightBracket: return .composable(shift ? "ဪ" : "ဩ")
        case kVK_ANSI_Backslash:    return shift ? .composable("ၑ") : .literal("၏")

        case kVK_ANSI_A:            return .composable(shift ? "ဗ" : "ေ")
        case kVK_ANSI_S:            return .composable(shift ? "ှ" : "ျ")
        case kVK_ANSI_D:            return .composable(shift ? "ီ" : "ိ")
        case kVK_ANSI_F:            return .composable(shift ? "္" : "်")
        case kVK_ANSI_G:            return .composable(shift ? "ွ" : "ါ")
        case kVK_ANSI_H:            return .composable(shift ? "ံ" : "့")
        case kVK_ANSI_J:            return .composable(shift ? "ဲ" : "ြ")
        case kVK_ANSI_K:            return .composable(shift ? "ဒ" : "ု")
        case kVK_ANSI_L:            return .composable(shift ? "ဓ" : "ူ")
        case kVK_ANSI_Semicolon:    return .composable(shift ? "ဂ" : "း")
        case kVK_ANSI_Quote:        return .literal(shift ? "\"" : "'")

        case kVK_ANSI_Z:            return .composable(shift ? "ဇ" : "ဖ")
        case kVK_ANSI_X:            return .composable(shift ? "ဌ" : "ထ")
        case kVK_ANSI_C:            return .composable(shift ? "ဃ" : "ခ")
        case kVK_ANSI_V:            return .composable(shift ? "ဠ" : "လ")
        case kVK_ANSI_B:            return .composable(shift ? "ယ" : "ဘ")
        case kVK_ANSI_N:            return .composable(shift ? "ဉ" : "ည")
        case kVK_ANSI_M:            return shift ? .composable("ဦ") : .desktopM
        case kVK_ANSI_Comma:        return .literal(shift ? "၊" : ",")
        case kVK_ANSI_Period:       return .literal(shift ? "။" : ".")
        case kVK_ANSI_Slash:        return .literal(shift ? "?" : "/")

        default:
            return nil
        }
    }
}
