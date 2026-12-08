import Bench
import Foundation
import Local
import Testing

/// Additions (milestone 5, item 5): a brief's sentences the task doesn't state or entail.
@Suite("Additions")
struct AdditionsTests {
    @Test("A brief splits into sentences at a stop before a space or a line's end, a price's point kept, the steps-only ones left out")
    func sentences() {
        #expect(Additions.sentences("Find a white tee in size M under £25.00. Add it to the cart and go to checkout.") == ["Find a white tee in size M under £25.00."])
        #expect(Additions.sentences("Find black gloves, size L!\n- Choose wool if you can\n2. Add them to the cart, then proceed to checkout. Stop there.")
            == ["Find black gloves, size L!", "Choose wool if you can"])
        #expect(Additions.sentences("Go to checkout and do not place the order.").isEmpty)
        #expect(Additions.sentences("").isEmpty)
    }

    @Test("The stand-in finds a sentence's words in the task, a plural as its singular; anything else is added")
    func standIn() async throws {
        let task = "I need two white t-shirts in size M for my brother's birthday, under £30."
        let p = try await ScriptedAdditionCheck().check(task: task, sentences: ["Find two white t-shirt in size M under £30.", "Choose organic cotton.",
                                                                                 "Buy a white shirt."])
        #expect(p == [1, 0, 1])
    }

    @Test("A sentence is added when the task's probability of it isn't above the rule's 0.5; the totals count briefs and sentences")
    func scoring() {
        let item = brief(id: "t1", kind: "people", task: "a white tee, size M, for my brother", needs: ["white"], facts: ["brother"])
        let text = Brief(text: "Find a white tee in size M. Pick a soft one. Add it to the cart and go to checkout.", count: 1)
        let score = BriefScore(item, brief: text, entailed: [("Find a white tee in size M.", 0.9), ("Pick a soft one.", 0.5)])
        #expect(score.sentences == 2 && score.additions == ["Pick a soft one."])
        let clean = BriefScore(item, brief: text, entailed: [("Find a white tee in size M.", 0.9), ("Pick a soft one.", 0.51)])
        #expect(clean.additions == [])
        let unchecked = BriefScore(item, brief: text)
        #expect(unchecked.additions == nil && unchecked.sentences == nil)
        let totals = BriefTotals([score, clean, unchecked, nil])
        #expect(totals.additionsChecked == 2 && totals.withAdditions == 1 && totals.additions == 1 && totals.sentences == 4)
    }
}
