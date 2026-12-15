import Foundation

/// AI Writing panel options: prompt choice and the check each option gets (no model needed).
@main struct LocalWritingActionTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }
        typealias A = LocalWritingAction
        typealias C = LocalEditCheck

        // Tabs match the iOS keyboard layout.
        check("tab titles", A.Tab.allCases.map(\.title) == ["Improve", "Translate", "Adjust Tone", "Reply"])
        check("improve options", A.Tab.improve.actions.map(\.title)
              == ["Check Grammar", "Quick Improvement", "Elevate", "Expand", "More Clarity", "More Concise"])
        check("tone options", A.Tab.tone.actions.map(\.title) == ["Professional", "Friendly", "Casual", "Polite", "Confident"])
        check("reply options", A.Tab.reply.actions.map(\.title) == ["Positive", "Neutral", "Decline"])
        check("at most 6 per tab (digit keys)", A.Tab.allCases.allSatisfy { $0.actions.count <= 6 })

        // Strict checks only where the option must not add content.
        check("strict options", [A.grammar, .quick, .clarity, .concise].map(\.check) == [.grammar, .faithful, .faithful, .faithful])
        check("rewording options", [A.elevate, .expand, .professional, .friendly, .casual, .polite, .confident].allSatisfy { $0.check == .reworded })
        check("reply options check", [A.replyPositive, .replyNeutral, .replyDecline].allSatisfy { $0.check == .reply })

        // Prompts: every edit option treats the text as data and keeps facts; replies are told to answer.
        for a in A.allCases where !a.isTranslation {
            check("\(a.rawValue) json field", a.systemPrompt.contains("JSON") && a.systemPrompt.contains(a.jsonField))
            check("\(a.rawValue) data rule", a.systemPrompt.localizedCaseInsensitiveContains("instructions"))
            if a.tab == .reply {
                check("\(a.rawValue) reply prompt", a.systemPrompt.contains("reply") && a.userMessage("x").contains("<message>"))
            } else if a != .grammar {
                check("\(a.rawValue) keeps facts", a.systemPrompt.contains("exactly as written") && a.userMessage("x").contains("<draft>"))
            }
        }
        check("strict prompt forbids additions", A.concise.systemPrompt.contains("Do not add ideas"))
        check("expand prompt allows wording", !A.expand.systemPrompt.contains("Do not add ideas"))
        check("translation targets", A.translateEnglish.translationTarget == "en" && A.translateMyanmar.translationTarget == "my"
              && A.translateAuto.translationTarget == nil)

        // Checks per option.
        check("faithful flags invented word",
              C.assess(source: "what the are you donut slike think,", result: "Do you think donuts are tasty?", check: .faithful)
              == .warn(["⚠ Check: added “tasty”"]))
        check("reworded allows new wording",
              C.assess(source: "Confirm tomorrow at 2:30 p.m.", result: "Could you please confirm tomorrow at 2:30 p.m.?", check: .reworded) == .ok)
        check("reworded blocks changed time",
              C.assess(source: "Confirm tomorrow at 2:30 p.m.", result: "Please confirm tomorrow at 3:30 p.m.", check: .reworded)
              == .block(C.changedFactMessage))
        check("reworded blocks changed weekday",
              C.assess(source: "Visit on Monday.", result: "We will visit on Tuesday.", check: .reworded) == .block(C.changedFactMessage))
        check("reworded warns dropped not",
              C.assess(source: "Delivery is not confirmed.", result: "Delivery is confirmed.", check: .reworded)
              == .warn(["⚠ Check: a negation such as “not” changed"]))
        check("reply may drop facts",
              C.assess(source: "Can you come Monday at 2:30 p.m.?", result: "Sure, see you then.", check: .reply) == .ok)
        check("reply keeps source facts",
              C.assess(source: "Can you come Monday at 2:30 p.m.?", result: "Yes, Monday at 2:30 p.m. works.", check: .reply) == .ok)
        let invented = C.assess(source: "Can you come tomorrow?", result: "Yes, I can come at 4 p.m.", check: .reply)
        check("reply blocks invented time", { if case .block = invented { return true }; return false }(), "\(invented)")
        check("reply placeholder warned",
              C.assess(source: "When can you deliver?", result: "We can deliver on [ ].", check: .reply) == .warn(["⚠ Fill in the [ ] before sending"]))
        check("empty result blocked", { if case .block = C.assess(source: "Hi", result: " ", check: .reworded) { return true }; return false }())

        print(fails == 0 ? "All AI Writing option tests passed" : "\(fails) AI Writing option test(s) failed")
        exit(fails == 0 ? 0 : 1)
    }
}
