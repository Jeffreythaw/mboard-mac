import Foundation

/// Local Grammar / Local Rewrite preview checks (no model needed).
@main struct LocalEditCheckTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }
        typealias C = LocalEditCheck

        // Jeffrey's short selection: rewrites of short text are no longer blocked by length.
        let short = C.assess(source: "What the hell is", result: "What is it?", rewrite: true)
        check("short rewrite not blocked", { if case .block = short { return false }; return true }(), "\(short)")
        check("short grammar allowed", C.assess(source: "What the hell is", result: "What the hell is it?", rewrite: false) == .ok)

        // Invented content is flagged, not silently accepted.
        let donut = C.assess(source: "what the are you donut slike think,", result: "Do you think donuts are tasty?", rewrite: true)
        check("invented word flagged", donut == .warn(["⚠ Check: added “tasty”"]), "\(donut)")
        check("spelling fix not flagged",
              C.addedWords(source: "i recieve the quotaion", result: "I received the quotation.") == [])
        check("word form not flagged", C.addedWords(source: "donut", result: "donuts") == [])

        // Numbers / codes / weekdays block in every mode.
        check("number change blocked", C.assess(source: "Quote is SGD 12,500 for AHU-3.", result: "Quote is SGD 12,000 for AHU-3.", rewrite: true)
              == .block(C.changedFactMessage))
        check("weekday change blocked", C.assess(source: "Visit on Monday.", result: "Visit on Tuesday.", rewrite: true)
              == .block(C.changedFactMessage))
        check("code change blocked", C.assess(source: "Check FCU-2/B now", result: "Check FCU-2 now", rewrite: false)
              == .block(C.changedFactMessage))

        // Qualifiers: grammar blocks, rewrite warns.
        check("grammar qualifier blocked", C.assess(source: "Delivery is not confirmed yet.", result: "Delivery is confirmed.", rewrite: false)
              == .block(C.changedQualifierMessage))
        let q = C.assess(source: "Delivery is not confirmed yet.", result: "Delivery is confirmed.", rewrite: true)
        check("rewrite qualifier warned", q == .warn(["⚠ Check: changed “not”"]), "\(q)")

        // Long grammar edits still keep the length ratio.
        let long = "We have sent the revised quotation to the client yesterday and are waiting for the reply."
        check("long grammar ratio blocked", C.assess(source: long, result: "Quote sent.", rewrite: false)
              == .block(C.changedQualifierMessage))
        check("clean rewrite ok", C.assess(source: "Just to let you know we sent the quotation yesterday.",
                                           result: "We sent the quotation yesterday.", rewrite: true) == .ok)
        check("empty blocked", { if case .block = C.assess(source: "x", result: " ", rewrite: true) { return true }; return false }())

        if fails > 0 { print("\(fails) local edit check test(s) FAILED"); exit(1) }
        print("All local edit check tests passed")
    }
}
