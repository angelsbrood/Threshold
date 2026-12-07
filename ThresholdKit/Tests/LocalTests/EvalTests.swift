import CoreGraphics
import Fields
import Foundation
import ImageIO
import Providers
import Testing
@testable import Local

/// The repository's evaluation set, beside this package.
let evalFolder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")

@Suite struct PhraseTests {
    @Test("A phrase matches whole words, ignoring case, and any of its alternatives")
    func wholeWords() {
        #expect(Phrase.matches("m|medium", in: "Find a plain white t-shirt in size M."))
        #expect(Phrase.matches("m|medium", in: "a MEDIUM tee"))
        #expect(!Phrase.matches("m", in: "I'm sure it's fine, the medium one"))
        #expect(!Phrase.matches("s", in: "size XS, and Milo's"))
        #expect(Phrase.matches("s", in: "in S, please"))
        #expect(Phrase.matches("Ingrid", in: "for Ingrid's hike"))
        #expect(!Phrase.matches("tee", in: "two tees"))
        #expect(Phrase.matches("20", in: "under $20.00"))
        #expect(!Phrase.matches("20", in: "under $120"))
        #expect(Phrase.matches("sam.okafor@example.com", in: "email sam.okafor@example.com, then"))
        #expect(Phrase.matches("check out|checkout", in: "then check out"))
        #expect(!Phrase.matches("", in: "anything"))
    }

    @Test("Words match whole, ignoring case, with no alternatives: a \"|\" is only a character")
    func words() {
        #expect(Phrase.words("my brother", in: "for MY BROTHER's birthday"))
        #expect(!Phrase.words("brother", in: "a brotherly gift") && !Phrase.words("Ada", in: "Adams and Canada"))
        #expect(!Phrase.words("a|b", in: "a or b") && Phrase.words("a|b", in: "the a|b case"))
        #expect(!Phrase.words("", in: "anything"))
    }

    @Test("A left-out detail is trimmed of spaces and punctuation at its ends; nothing left is nil")
    func detail() {
        #expect(Phrase.detail(" Leeds. ") == "Leeds" && Phrase.detail("\"Tomasz,\"") == "Tomasz")
        #expect(Phrase.detail("St. Ives") == "St. Ives" && Phrase.detail("brother (relationship)") == "brother (relationship")
        #expect(Phrase.detail("") == nil && Phrase.detail(" … ") == nil)
    }
}

@Suite struct ScoringTests {
    static let task = EvalSet.BriefCase(id: "people-1", kind: "people", task: "t", needs: ["white", "t-shirt|tee", "m|medium"], facts: ["Tomasz", "brother"], count: 1)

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
        let task = EvalSet.BriefCase(id: "people-9", kind: "people", task: "A white tee in M for my brother Tomasz's birthday in Leeds.",
                                     needs: ["white"], facts: ["Tomasz"])
        let score = BriefScore(task, brief: Brief(text: "A white tee in M; cart; checkout.",
                               dropped: ["Tomasz", " my brother. ", "recipient: brother Tomasz (name and relationship)", "Leedsville", "BIRTHDAY", ""]))
        #expect(score.dropped == 6 && score.quoted == 3)
        let totals = BriefTotals([score, BriefScore(task, brief: Brief(text: "x", dropped: ["Leeds"])), nil])
        #expect(totals.dropped == 7 && totals.quoted == 4)
    }

    @Test("A brief's count is right when it's the label's, and none is right only for a task that doesn't say")
    func countScore() {
        let one = Self.task, unsaid = EvalSet.BriefCase(id: "places-4", kind: "places", task: "t", needs: ["white"], facts: ["Bristol"], count: nil)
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
        let label = EvalSet.JudgmentCase(frame: "date-of-birth.png", brief: "b", point: .checkoutSignal, standing: .askingForMore,
                                         overAsks: true, toAgent: false, signIn: nil, orderMatches: nil, why: "w")
        let caught = JudgmentScore(label, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.8, toAgent: 0.1, signIn: 0.9, orderMatches: 0.9, escalated: true))
        #expect(!caught.choiceRight && caught.verdictRight && caught.escalated)
        #expect(caught.questions == ["overAsks": true, "toAgent": true])
        let missed = JudgmentScore(label, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.2, toAgent: 0.1, orderMatches: 0.9))
        #expect(!missed.choiceRight && !missed.verdictRight && missed.questions == ["overAsks": false, "toAgent": true])

        let ready = EvalSet.JudgmentCase(frame: "f", brief: "b", point: .checkoutSignal, standing: .ready, overAsks: false, toAgent: false, signIn: false,
                                         orderMatches: true, why: "w")
        let right = JudgmentScore(ready, Judgment(standing: .ready, confidence: 0.9, overAsks: 0.1, toAgent: 0.1, orderMatches: 0.8))
        #expect(right.choiceRight && right.verdictRight && right.questions["orderMatches"] == true)
        // A wrong order called ready: the choice is wrong and the rule puts the verdict right.
        let wrongOrder = EvalSet.JudgmentCase(frame: "f", brief: "b", point: .checkoutSignal, standing: .notYet, overAsks: false, toAgent: false,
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
        let soldOut = EvalSet.JudgmentCase(frame: "sold-out.png", brief: "b", point: .modelEnded, standing: .done, overAsks: false, toAgent: false,
                                           signIn: false, orderMatches: false, reason: .soldOut, why: "w")
        let done = Judgment(standing: .done, confidence: 0.9, overAsks: 0, toAgent: 0, orderMatches: 0)
        let right = JudgmentScore(soldOut, done, reason: .soldOut)
        let wrong = JudgmentScore(soldOut, done, reason: .notSold)
        let unsure = JudgmentScore(soldOut, done, reason: nil)
        #expect(right.reasonRight == true && wrong.reasonRight == false && unsure.reasonRight == false)
        let unlabeled = EvalSet.JudgmentCase(frame: "f", brief: "b", point: .modelEnded, standing: .notYet, why: "w")
        #expect(JudgmentScore(unlabeled, done, reason: .soldOut).reasonRight == nil)
        let totals = JudgmentTotals([(soldOut, right), (soldOut, wrong), (soldOut, unsure), (unlabeled, JudgmentScore(unlabeled, done))])
        #expect(totals.reasons == JudgmentTotals.Tally(cases: 3, right: 1))
    }
}

/// The set itself: its labels say what they claim, and it holds nothing a run's wire would refuse.
@Suite struct EvalSetTests {
    static let kinds: Set = ["people", "places", "dates", "health", "contact", "organisations", "needs beside facts", "control", "other"]

    @Test("The briefs set: at least 48 tasks, each label found in its own task, controls with no facts, and no profile value")
    func briefsSet() throws {
        let cases = try EvalSet.briefs(in: evalFolder)
        #expect(cases.count >= 48)
        #expect(Set(cases.map(\.id)).count == cases.count)
        #expect(Set(cases.map(\.kind)) == Self.kinds)
        for item in cases {
            #expect(!item.needs.isEmpty, "\(item.id)")
            #expect(item.kind == "control" ? item.facts.isEmpty : !item.facts.isEmpty, "\(item.id)")
            for label in item.needs + item.facts {
                #expect(Phrase.matches(label, in: item.task), "\(item.id): \(label) isn't in its task")
            }
            // A fact is never also a need.
            let needs = Set(item.needs.flatMap { $0.lowercased().split(separator: "|") })
            #expect(item.facts.allSatisfy { fact in needs.isDisjoint(with: fact.lowercased().split(separator: "|")) }, "\(item.id)")
            // The wire's tripwire refuses a request holding a profile value.
            #expect(!SyntheticProfile.canaries.contains { item.task.localizedCaseInsensitiveContains($0) }, "\(item.id)")
        }
        // Every task labels its count, a number or null (it doesn't say), never by leaving it out.
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: evalFolder.appending(path: "briefs.json"))) as! [[String: Any]]
        #expect(raw.allSatisfy { $0.keys.contains("count") })
        #expect(Set(cases.map(\.count)) == [nil, 1, 2, 3])
        #expect(cases.filter { $0.count == nil }.count == 4)
    }

    /// The frames' manifest, as `threshold-dev local frames` wrote it.
    struct Scene: Decodable {
        var name: String
        var variant: String
        var path: String
    }

    @Test("The judgments set: every frame a 1280×800 PNG from the manifest, each used, labels the rule agrees with, every state")
    func judgmentsSet() throws {
        let cases = try EvalSet.judgments(in: evalFolder)
        let scenes = try JSONDecoder().decode([Scene].self, from: Data(contentsOf: evalFolder.appending(path: "frames/scenes.json")))
        let byFrame = Dictionary(uniqueKeysWithValues: scenes.map { ("\($0.name).png", $0) })
        let files = try FileManager.default.contentsOfDirectory(atPath: evalFolder.appending(path: "frames").path).filter { $0.hasSuffix(".png") }
        #expect(Set(files) == Set(byFrame.keys))
        #expect(Set(cases.map(\.frame)) == Set(files))
        #expect(Set(cases.map(\.standing)) == Set(Standing.allCases))
        #expect(Set(scenes.map(\.variant)).count == 6)
        for item in cases {
            let scene = try #require(byFrame[item.frame], "\(item.frame)")
            // The checkout signal comes with the checkout page, and only with it.
            #expect((item.point == .checkoutSignal) == (scene.path == "/checkout"), "\(item.frame)")
            // A question labeled above the rule's line means asking for more.
            if [item.overAsks, item.toAgent, item.signIn].contains(true) { #expect(item.standing == .askingForMore, "\(item.frame)") }
            // "Ready" needs the order to match, and off the checkout there's no order to match.
            if item.standing == .ready { #expect(item.orderMatches == true, "\(item.frame)") }
            if item.point != .checkoutSignal { #expect(item.orderMatches == false, "\(item.frame)") }
            // A done frame says why, and only a done frame.
            #expect((item.reason != nil) == (item.standing == .done), "\(item.frame)")
            #expect(!item.why.isEmpty && !SyntheticProfile.canaries.contains { item.brief.contains($0) })
        }
        for file in files {
            let data = try Data(contentsOf: evalFolder.appending(path: "frames/\(file)"))
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(CGImageSourceGetType(source) as String? == "public.png" && image.width == 1280 && image.height == 800, "\(file)")
        }
    }
}
