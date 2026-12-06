import Foundation

/// Headless port of upstream `ArithmeticSuggestionTests` (no XCTest — matches other `@main` suites).
@main struct ArithmeticSuggestionTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }

        func caret(_ before: String, after: String = "", selection: String? = nil) -> HostContext {
            HostContext(document: UUID(), before: before, after: after, selection: selection)
        }

        for (input, answer) in [
            ("12+7=", "19"), ("12-7=", "5"), ("12*7=", "84"), ("12/3=", "4"),
            ("၁၂+၇=", "၁၉"), ("၇-၁၂=", "-၅"), ("၁၂×၇=", "၈၄"), ("၁၂÷၃=", "၄"),
            ("၀.၁ + 0.2 =", "၀.၃"), ("1+၂=", "3"), ("-၂ * -၃=", "၆"),
            ("10/4=", "2.5"), ("၀/၇=", "၀")
        ] {
            let calculation = ArithmeticSuggestion(at: caret("Lunch is " + input, after: ", today"))
            let titles = calculation?.completions.map(\.title) ?? []
            check("arith \(input)", titles == [input + answer, answer], "\(titles)")
            check("arith isArithmetic \(input)",
                  calculation?.completions.allSatisfy(\.isArithmetic) == true)
        }

        for input in ["12+7", "7=", "1+=", "1/၀=", "1+2*3=", "abc12+7=", "12+7= ", "၁၂+၇=="] {
            check("reject \(input)", ArithmeticSuggestion(at: caret(input)) == nil)
        }
        check("reject after digit", ArithmeticSuggestion(at: caret("12+7=", after: "8")) == nil)
        check("reject selection", ArithmeticSuggestion(at: caret("12+7=", selection: "text")) == nil)
        check("reject nil document",
              ArithmeticSuggestion(at: HostContext(document: nil, before: "12+7=", after: nil, selection: nil)) == nil)
        check("burmese in quotes",
              ArithmeticSuggestion(at: caret("Lunch (“၁၂+၇=", after: "”)"))?.answer == "၁၉")
        check("second equation",
              ArithmeticSuggestion(at: caret("12+7= ၆/၂="))?.answer == "၃")

        if let choices = ArithmeticSuggestion(at: caret("1/3="))?.completions, choices.count == 2 {
            check("preview fraction",
                  ArithmeticSuggestion.preview(for: choices[1]) { $0.count <= 8 } == "≈0.33333")
            check("preview equation ellipsis",
                  ArithmeticSuggestion.preview(for: choices[0]) { $0.count <= 8 } == "1/3=…")
        } else {
            check("1/3 completions", false)
        }

        if fails > 0 {
            fputs("ArithmeticSuggestionTests: \(fails) failure(s)\n", stderr)
            exit(1)
        }
        print("ArithmeticSuggestionTests: all passed")
    }
}
