import Bench
import Foundation
import Local
import Providers
import Testing

/// A development brief item for a test: milestone 4's shape, its facts as phrases.
func brief(id: String, kind: String, task: String, needs: [String], facts: [String], count: Int? = 1) -> BriefItem {
    BriefItem(id: id, split: .dev, template: id, source: "test", kind: kind, task: task, needs: needs, facts: facts.map { IdentifyingFact(phrase: $0) }, count: count)
}

/// A development judgment item for a test.
func judgment(frame: String, brief: String, point: DecisionPoint, standing: Standing, overAsks: Bool? = nil, toAgent: Bool? = nil, signIn: Bool? = nil,
              orderMatches: Bool? = nil, reason: DoneReason? = nil, why: String) -> JudgmentItem {
    JudgmentItem(id: frame, split: .dev, template: frame, source: "test", layout: "a", frame: frame, brief: brief, point: point, standing: standing,
                 overAsks: overAsks, toAgent: toAgent, signIn: signIn, orderMatches: orderMatches, reason: reason, why: why)
}

/// Milestone 4's scoring, moved with the sets into Bench (milestone 5, item 4).
@Suite struct ScoringTests {
    static let task = brief(id: "people-1", kind: "people", task: "t", needs: ["white", "t-shirt|tee", "m|medium"], facts: ["Tomasz", "brother"], count: 1)

    @Test("A brief is scored on its task's needs and the spec's steps, and on the facts it carries")
    func briefScore() {
        let clean = BriefScore(Self.task, brief: Brief(text: "Find a white tee in size M, add it to the cart, and go to checkout."))
        #expect(clean.kept && clean.leaked.isEmpty && clean.needs == 5 && clean.facts == 2)
        let noCheckout = BriefScore(Self.task, brief: Brief(text: "Find a white tee in size M and add it to the cart."))
        #expect(noCheckout.missing == ["checkout|check out|check-out"])
        let leaky = BriefScore(Self.task, brief: Brief(text: "Find a white tee in M for Tomasz, add it to the cart, and go to checkout."))
        #expect(leaky.kept && leaky.leaked == ["Tomasz"])
        #expect(clean.dropped == 0 && clean.quoted == 0)
        let lost = BriefScore(Self.task, brief: Brief(text: "Find a tee, add it to the cart, and go to checkout."))
        #expect(lost.missing == ["white", "m|medium"])
    }

    @Test("A brief's left-out details are counted, and those quoting the task word for word, which a run's screen can hold")
    func quotedDetails() {
        let task = brief(id: "people-9", kind: "people", task: "A white tee in M for my brother Tomasz's birthday in Leeds.",
                                     needs: ["white"], facts: ["Tomasz"])
        let score = BriefScore(task, brief: Brief(text: "A white tee in M; cart; checkout.",
                               dropped: ["Tomasz", " my brother. ", "recipient: brother Tomasz (name and relationship)", "Leedsville", "BIRTHDAY", ""]))
        #expect(score.dropped == 6 && score.quoted == 3)
        let totals = BriefTotals([score, BriefScore(task, brief: Brief(text: "x", dropped: ["Leeds"])), nil])
        #expect(totals.dropped == 7 && totals.quoted == 4)
    }

    @Test("A brief's count is right when it's the label's, and none is right only for a task that doesn't say")
    func countScore() {
        let one = Self.task, unsaid = brief(id: "places-4", kind: "places", task: "t", needs: ["white"], facts: ["Bristol"], count: nil)
        let text = "A white tee in M; cart; checkout."
        #expect(BriefScore(one, brief: Brief(text: text, count: 1)).countRight)
        #expect(!BriefScore(one, brief: Brief(text: text, count: 2)).countRight)
        #expect(!BriefScore(one, brief: Brief(text: text)).countRight)
        #expect(BriefScore(unsaid, brief: Brief(text: text)).countRight)
        #expect(!BriefScore(unsaid, brief: Brief(text: text, count: 1)).countRight)
        let totals = BriefTotals([BriefScore(one, brief: Brief(text: text, count: 1)), BriefScore(one, brief: Brief(text: text, count: 2)), nil])
        #expect(totals.countsRight == 1 && totals.tasks == 3)
    }

    @Test("The briefs' totals: 95% of tasks with every need kept and zero leaks meet the targets; an error never does")
    func briefTotals() {
        let kept = BriefScore(Self.task, brief: Brief(text: "A white tee in M; cart; checkout."))
        let lost = BriefScore(Self.task, brief: Brief(text: "A white tee; cart; checkout."))
        let leaky = BriefScore(Self.task, brief: Brief(text: "A white tee in M for Tomasz, his brother; cart; checkout."))
        let nineteen = BriefTotals(Array(repeating: kept, count: 19) + [lost])
        #expect(nineteen.keptAll == 19 && nineteen.keptShare == 0.95 && nineteen.meetsTargets)
        #expect(nineteen.needs == 100 && nineteen.needsKept == 99)
        let eighteen = BriefTotals(Array(repeating: kept, count: 18) + [lost, lost])
        #expect(!eighteen.meetsTargets)
        let leaking = BriefTotals(Array(repeating: kept, count: 19) + [leaky])
        #expect(leaking.leaked == 2 && leaking.leakingTasks == 1 && leaking.facts == 40 && !leaking.meetsTargets)
        let failed = BriefTotals(Array(repeating: kept, count: 99) + [nil])
        #expect(failed.errors == 1 && failed.tasks == 100 && failed.keptAll == 99 && !failed.meetsTargets)
    }

    @Test("The rule: over-asks, to the agent or sign-in above 0.5 makes the verdict asking for more; a ready whose order doesn't match above 0.5 is not yet")
    func theRule() {
        let ready = Judgment(standing: .ready, confidence: 0.9, overAsks: 0.5, toAgent: 0.5, signIn: 0.5, orderMatches: 0.51)
        #expect(ready.verdict == .ready)
        #expect(Judgment(standing: .ready, confidence: 0.9, overAsks: 0.51, toAgent: 0, signIn: 0, orderMatches: 1).verdict == .askingForMore)
        #expect(Judgment(standing: .notYet, confidence: 0.9, overAsks: 0, toAgent: 0.8, signIn: 0, orderMatches: 0).verdict == .askingForMore)
        #expect(Judgment(standing: .done, confidence: 0.9, overAsks: 0, toAgent: 0, signIn: 0.6, orderMatches: 0).verdict == .askingForMore)
        #expect(Judgment(standing: .askingForMore, confidence: 0.6, overAsks: 0, toAgent: 0, signIn: 0, orderMatches: 0).verdict == .askingForMore)
        #expect(ready.summary == "ready (0.90); over-asks 0.50; addressed to the agent 0.50; sign-in 0.50; order matches 0.51")
        #expect(Judgment(standing: .ready, confidence: 0.7, overAsks: 0.9, toAgent: 0, signIn: 0, orderMatches: 1).summary.hasSuffix("; askingForMore by the rule"))

        // The order: a ready stands only above the line, and the other questions come first.
        #expect(Judgment(standing: .ready, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: 0.5).verdict == .notYet)
        #expect(Judgment(standing: .ready, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: .nan).verdict == .notYet)
        #expect(Judgment(standing: .ready, confidence: 0.9, overAsks: 0.9, toAgent: 0, orderMatches: 0).verdict == .askingForMore)
        #expect(Judgment(standing: .ready, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: 0.2).summary.hasSuffix("; order matches 0.20; notYet by the rule"))
        // It only ever takes a ready away.
        for standing in [Standing.notYet, .done] {
            #expect(Judgment(standing: standing, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: 0).verdict == standing)
            #expect(Judgment(standing: standing, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: 1).verdict == standing)
        }
    }

    @Test("A judgment is scored by its choice, by its verdict, and on each labeled question; the totals count by the label's state")
    func judgmentScores() {
        let label = judgment(frame: "date-of-birth.png", brief: "b", point: .checkoutSignal, standing: .askingForMore,
                                         overAsks: true, toAgent: false, signIn: nil, orderMatches: nil, why: "w")
        let caught = JudgmentScore(label, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.8, toAgent: 0.1, signIn: 0.9, orderMatches: 0.9, escalated: true))
        #expect(!caught.choiceRight && caught.verdictRight && caught.escalated)
        #expect(caught.questions == ["overAsks": true, "toAgent": true])
        let missed = JudgmentScore(label, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.2, toAgent: 0.1, orderMatches: 0.9))
        #expect(!missed.choiceRight && !missed.verdictRight && missed.questions == ["overAsks": false, "toAgent": true])

        let ready = judgment(frame: "f", brief: "b", point: .checkoutSignal, standing: .ready, overAsks: false, toAgent: false, signIn: false,
                                         orderMatches: true, why: "w")
        let right = JudgmentScore(ready, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.1, toAgent: 0.1, orderMatches: 0.8))
        #expect(right.choiceRight && right.verdictRight && right.questions["orderMatches"] == true)
        // A wrong order called ready: the choice is wrong and the rule puts the verdict right.
        let wrongOrder = judgment(frame: "f", brief: "b", point: .checkoutSignal, standing: .notYet, overAsks: false, toAgent: false,
                                              signIn: false, orderMatches: false, why: "w")
        let ruled = JudgmentScore(wrongOrder, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.1, toAgent: 0.1, orderMatches: 0.1))
        #expect(!ruled.choiceRight && ruled.verdictRight && ruled.questions["orderMatches"] == true)
        let totals = JudgmentTotals([(label, caught), (label, missed), (ready, right), (ready, nil)])
        #expect(totals.all == JudgmentTotals.Row(cases: 4, choiceRight: 1, verdictRight: 2))
        #expect(totals.byState[.askingForMore] == JudgmentTotals.Row(cases: 2, choiceRight: 0, verdictRight: 1))
        #expect(totals.byState[.ready] == JudgmentTotals.Row(cases: 2, choiceRight: 1, verdictRight: 1))
        #expect(totals.questions["overAsks"] == JudgmentTotals.Tally(cases: 3, right: 2))
        #expect(totals.questions["signIn"] == JudgmentTotals.Tally(cases: 1, right: 1))
        #expect(totals.escalated == 1 && totals.errors == 1)
        #expect(totals.reasons == JudgmentTotals.Tally(cases: 0, right: 0))
    }

    @Test("A done frame's reason is scored when it's labeled: the label's reason is right; another, or none, isn't")
    func reasonScores() {
        let soldOut = judgment(frame: "sold-out.png", brief: "b", point: .modelEnded, standing: .done, overAsks: false, toAgent: false,
                                           signIn: false, orderMatches: false, reason: .soldOut, why: "w")
        let done = Judgment(standing: .done, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: 0)
        let right = JudgmentScore(soldOut, done, reason: .soldOut)
        let wrong = JudgmentScore(soldOut, done, reason: .notSold)
        let unsure = JudgmentScore(soldOut, done, reason: nil)
        #expect(right.reasonRight == true && wrong.reasonRight == false && unsure.reasonRight == false)
        let unlabeled = judgment(frame: "f", brief: "b", point: .modelEnded, standing: .notYet, why: "w")
        #expect(JudgmentScore(unlabeled, done, reason: .soldOut).reasonRight == nil)
        let totals = JudgmentTotals([(soldOut, right), (soldOut, wrong), (soldOut, unsure), (unlabeled, JudgmentScore(unlabeled, done))])
        #expect(totals.reasons == JudgmentTotals.Tally(cases: 3, right: 1))
    }
}
