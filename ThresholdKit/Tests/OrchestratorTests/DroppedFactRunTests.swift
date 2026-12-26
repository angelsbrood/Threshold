import Fields
import Foundation
import Handoff
import Household
import Link
import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9, B4 (the planner, 2026-12-18): a fact the writer wrote that grounding drops stops the
/// rule at the signal in a run, not only in the rule's own check: the hand-off from the brief to the
/// run's rule, which the eval passes never reach. A scripted run with the stand-ins' facts layer. It
/// runs `Orchestrator.run`, whose scans plant their controls in Threshold's folder, so its name
/// starts with "orchestrator".
@Suite("A fact grounding dropped, in a run (milestone 9, B4)", .serialized)
@MainActor
struct DroppedFactRunTests {
    /// What the shop's page holds for the task, in the task's own words: they ground.
    static let written = [WrittenFact(label: "Item", relation: .equal, type: .text, value: "plain white t-shirt"),
                          WrittenFact(label: "Size", relation: .equal, type: .option, value: "M")]
    /// A limit the task doesn't say: grounding drops it.
    static let unsaid = WrittenFact(label: "Delivery time", relation: .atMost, type: .clock, value: "11:59")

    /// The stand-in's approvals, each request's facts the page has no place for noted.
    final class Noting: Authorizer {
        let stub = StubAuthorizer()
        var notHeld: [[DecidedFact]] = []
        /// The facts each request marks as chosen with nothing deciding them, by label, and those
        /// it marks as decided by a note.
        var undecided: [[String]] = [], noted: [[String]] = []
        /// What each says beside the site's own commitment.
        var beside: [SheetLines?] = []
        var choices: ReleaseChoices? { stub.choices }
        var asked: [Authorization.Asked] { stub.asked }
        var releaseKey: Data? { stub.releaseKey }
        func choose(_ choices: ReleaseChoices) throws { try stub.choose(choices) }
        func authorize(_ request: AuthorizationRequest) async throws -> Release {
            notHeld.append(request.notHeld)
            beside.append(request.beside)
            undecided.append(request.undecided.compactMap { request.commitment?.facts[$0].label })
            noted.append(request.noted.compactMap { request.commitment?.facts[$0].label })
            return try await stub.authorize(request)
        }
    }

    static func run(_ facts: [WrittenFact]) async throws -> (lines: [RunJudgment.Line], report: String, stop: Footprint.Stop?, unconfirmed: String?) {
        let (record, report, out) = try await AgentRunTests.run("L·–·S") { options in
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [AgentRunTests.task: DecidedTask(action: "buy", facts: facts)]))
        }
        defer { try? FileManager.default.removeItem(at: out) }
        return (try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")), report, record.footprint?.stop, record.footprint?.unconfirmed)
    }

    @Test("Orchestrator: the stop card names a decided fact only where its held value fails its relation; a needed fact paired with nothing, a dropped fact, or a rule that holds names none (the planner, 2026-12-18, from track C)")
    func orchestratorStopCardNamesOnlyAFailedRelation() async throws {
        let holds = try await Self.run(Self.written)
        #expect(holds.stop == nil && holds.unconfirmed == nil, "it holds: nothing stopped")
        // The item in other words: paired with the page's, and the stand-in's judgment says it differs.
        // No code found it wrong, so the card says only that it couldn't be confirmed.
        let other = try await Self.run([WrittenFact(label: "Item", relation: .equal, type: .text, value: "white t-shirt"), Self.written[1]])
        #expect(other.lines.compactMap(\.rule).last?.failure == .decided(index: 0, label: "Item", relation: .equal, paired: true))
        #expect(other.stop == nil && other.unconfirmed == "Item" && other.report.contains("the card says \"A detail couldn't be confirmed on the last page\""))
        // A needed fact the page has no place for: paired with nothing, it stops the run, and the card names nothing.
        let nowhere = try await Self.run(Self.written + [WrittenFact(label: "Colour", relation: .equal, type: .text, value: "white")])
        #expect(nowhere.lines.compactMap(\.rule).last?.failure == .decided(index: 2, label: "Colour", relation: .equal, paired: false))
        #expect(nowhere.stop == nil && nowhere.unconfirmed == "Colour")
        let dropped = try await Self.run(Self.written + [Self.unsaid])
        #expect(dropped.lines.compactMap(\.rule).last?.failure == .dropped(label: "Delivery time", type: "clock time") && dropped.stop == nil && dropped.unconfirmed == "Delivery time")
    }

    @Test("Orchestrator: a stand-in's run with no facts layer meets the rule at the signal too, held to what the run is to commit to: its own walk's order goes on and completes, and one item more than it stops before the ask (milestone 9, DoD 3)")
    func orchestratorHoldsAStandInToTheRule() async throws {
        for extra in [false, true] {
            let noting = Noting()
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { $0.extraItem = extra }
            defer { try? FileManager.default.removeItem(at: out) }
            let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last, "the rule acted at the signal")
            #expect(check.pairs.count == 3 && check.failure == (extra ? .decided(index: 2, label: "Quantity", relation: .equal, paired: true) : nil), "\(String(describing: check.failure))")
            #expect(noting.notHeld.isEmpty == extra, "the phone is asked only when the rule holds")
            if extra {
                guard case .judged(let judged)? = record.endState else { Issue.record("\(String(describing: record.endState))"); continue }
                #expect(judged.reason == .ruleDidNotHold && record.footprint?.stop == Footprint.Stop(label: "Quantity", relation: .equal))
                // Code finds the count wrong, so the card may say so.
                #expect(record.footprint?.unconfirmed == nil && report.contains("the card says \"The last page isn't what was decided\""))
            } else {
                guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
            }
            #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        }
    }

    @Test("Orchestrator: a needed fact the page has no place for goes on to the approval, whose request carries it as decided, and the run completes; with a fact on the page nothing decided, the same fact stops the run before any approval (the person's yes to C2's sheet question, 2026-12-18)")
    func orchestratorHandsOnAFactThePageHasNoPlaceFor() async throws {
        // The task says how many, so the whole order's line is decided and grounded; the shop's page holds no colour.
        let task = "Buy one plain white t-shirt, size M"
        let colour = WrittenFact(label: "Colour", relation: .equal, type: .text, value: "white")
        let quantity = WrittenFact(label: "Quantity", relation: .equal, type: .count, value: "1")
        for (facts, goesOn) in [(Self.written + [quantity, colour], true), (Self.written + [colour], false)] {
            let noting = Noting()
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
                options.task = task
                options.facts = .scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "buy", facts: facts)]))
            }
            defer { try? FileManager.default.removeItem(at: out) }
            let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last)
            #expect(check.holds == goesOn && (check.notOnPage != nil) == goesOn, "\(String(describing: check.failure))")
            if goesOn {
                #expect(noting.notHeld.map { $0.map(\.label) } == [["Colour"]], "one approval, told the one fact")
                guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
                #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
            } else {
                #expect(noting.notHeld.isEmpty, "no approval was asked")
                guard case .judged? = record.endState else { Issue.record("\(String(describing: record.endState))"); continue }
            }
        }
    }

    @Test("Orchestrator: a size nobody named goes on to the approval, whose request marks it as chosen, and the run completes; named in the task, nothing is marked")
    func orchestratorMarksWhatNobodyDecided() async throws {
        var shop = try GroundKitTests.original("shop")
        shop.host = "shirts.threshold.test"
        let family = try GroundFamily.kit(shop, expect: GroundKitTests.expect(shop, KitTarget(lines: [KitLine(item: "plain-white-t-shirt", option: "M", quantity: 1)])))
        for (facts, marked) in [([Self.written[0]], ["Size"]), (Self.written, [])] {
            let noting = Noting()
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
                (options.ground, options.family) = (Ground.standard.adding(family), family.name)
                options.facts = .scripted(ScriptedDecidedWriter(fixtures: [AgentRunTests.task: DecidedTask(action: "buy", facts: facts)]))
            }
            defer { try? FileManager.default.removeItem(at: out) }
            #expect(noting.undecided == [marked], "one approval, and its marks")
            #expect(report.contains("marked on the sheet: \"Size\"") == !marked.isEmpty, "the report names it by label")
            guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
            #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        }
    }

    /// The synthetic household whose notes on size ask first, or don't.
    struct Sized: ContextSource {
        let answering: Answering, askFirst: Bool
        func compartment() async throws -> Compartment {
            var compartment = try await answering.compartment()
            for place in compartment.entries.indices where compartment.entries[place].kind == .size { compartment.entries[place].sensitive = askFirst }
            return compartment
        }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { try await answering.ask(question) }
        func show(_ line: DrawLine) async { await answering.show(line) }
    }

    @Test("Orchestrator: a size only a note of the person's decided is marked in the approval as from their note, and not as nobody's; a note that asks first and was let go the same", arguments: [false, true])
    func orchestratorMarksWhatANoteDecided(askFirst: Bool) async throws {
        var shop = try GroundKitTests.original("shop")
        shop.host = "shirts.threshold.test"
        let family = try GroundFamily.kit(shop, expect: GroundKitTests.expect(shop, KitTarget(lines: [KitLine(item: "plain-white-t-shirt", option: "M", quantity: 1)])))
        let task = "Buy a plain white t-shirt", noting = Noting(), answering = try Answering("sensitive:yes")
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
            (options.ground, options.family, options.task) = (Ground.standard.adding(family), family.name, task)
            options.context = Sized(answering: answering, askFirst: askFirst)
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "buy", facts: Self.written)]))
        }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(answering.asked.withLock { $0.contains { !$0.sensitive.isEmpty } } == askFirst, "asked before the note was used")
        #expect(noting.noted == [["Size"]] && noting.undecided == [[]], "\(noting.noted) \(noting.undecided)")
        #expect(report.contains("decided by a note, marked on the sheet as the person's: \"Size\""))
        guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); return }
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
    }

    /// The synthetic household with one plain note more.
    struct WithANote: ContextSource {
        let answering: Answering, text: String
        func compartment() async throws -> Compartment {
            var compartment = try await answering.compartment()
            compartment.entries.append(Compartment.Entry(id: UUID(), text: text, kind: .preference, sensitive: false, written: .distantPast, profile: nil))
            return compartment
        }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { try await answering.ask(question) }
        func show(_ line: DrawLine) async { await answering.show(line) }
    }

    @Test("Orchestrator: who a message goes to is marked as from the note that names them, unless the person picked them on the phone", arguments: [false, true])
    func orchestratorMarksNoPickAsANotes(picks: Bool) async throws {
        let spec = try MessageBoxTests.messenger(), task = MessageBoxTests.task, expects = GroundKitTests.expect(spec, KitTarget(item: "rowan", text: MessageBoxTests.words))
        let name = try #require(spec.items.first { $0.id == "rowan" }?.name), label = try #require(spec.commitment.first { $0.sources == ["item.name"] }?.label)
        let family = try GroundFamily.kit(spec, expect: expects), noting = Noting(), phone = ScriptedPhoneChooser(pick: "rowan", now: Date())
        let note = WithANote(answering: try Answering(), text: "Of my neighbours, \(name) looks after the parcels.")
        let written = [WrittenFact(label: label, relation: .equal, type: .party, value: name)]
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
            options.task = task
            (options.ground, options.family, options.kitExpect) = (Ground.standard.adding(family), family.name, expects)
            options.keepsThePick = { _ in picks }
            (options.chooser, options.context) = (phone, note)
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "message a neighbour", facts: written)]))
        }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(phone.answers.count == (picks ? 1 : 0) && noting.noted == [picks ? [] : [label]], "\(noting.noted)")
        guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); return }
    }

    /// Reads a name in other words as any of the site's, as the local layer does "my dentist" and a
    /// stranger who is one.
    struct Trusting: Pairer {
        let name = "trusting"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0.9 } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in items.map { _ in 1 / Double(items.count) } + [0] } }
    }

    /// The synthetic household with one note more, a plain preference that says who the dentist is.
    struct WithADentist: ContextSource {
        let answering: Answering
        func compartment() async throws -> Compartment {
            var compartment = try await answering.compartment()
            compartment.entries.append(Compartment.Entry(id: UUID(), text: "My dentist is Ferncroft Dental.", kind: .preference, sensitive: false, written: .distantPast, profile: nil))
            return compartment
        }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { try await answering.ask(question) }
        func show(_ line: DrawLine) async { await answering.show(line) }
    }

    @Test("Orchestrator: a dentist the ask names only by what they are to the person is marked in the approval, the stranger of nearly the same name as well as the right one; read any other way, they aren't; one a note names is marked as from the note")
    func orchestratorMarksWhoARoleNames() async throws {
        let file = try RunOfferedTests.clinic("ferncroft-dental")
        let task = "Can you book me a check-up at my dentist?"
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "check-up"), WrittenFact(label: "Where", relation: .equal, type: .party, value: "my dentist")]
        let named = WrittenFact(label: "Where", relation: .equal, type: .party, value: "Ferncroft Dental"), household = WithADentist(answering: try Answering())
        for (item, asks, note) in [(0, ScriptedAskReader(roles: [task]), false), (1, ScriptedAskReader(roles: [task]), false), (1, ScriptedAskReader(), false), (0, ScriptedAskReader(roles: [task]), true), (0, ScriptedAskReader(), true)] {
            let dentist = file.site.items[item]
            let target = KitTarget(item: dentist.id, service: dentist.services?.first?.id)
            let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar), noting = Noting()
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
                (options.ground, options.family, options.task) = (Ground.standard.adding(family), family.name, task)
                options.today = file.calendar.today
                if note { options.context = household }
                options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book a check-up", facts: written + (note ? [named] : []))]), needs: ScriptedFactNeeds(),
                                           pairer: Trusting(), asks: asks)
            }
            defer { try? FileManager.default.removeItem(at: out) }
            let marked = record.counterparty == .role && !note, noted = record.counterparty == .role && note
            #expect(noting.noted == [noted ? ["Where"] : []], "\(noting.noted)")
            #expect(report.contains("decided by a note, marked on the sheet as the person's: \"Where\"") == noted)
            #expect(noting.undecided == [marked ? ["When", "Where"] : ["When"]], "\(dentist.name): \(noting.undecided)")
            #expect(report.contains(marked ? "marked on the sheet: \"When\", \"Where\"" : "marked on the sheet: \"When\"") && report.contains("sheet: \"When\", ") == marked, "the report names it by label")
            guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
        }
    }

    @Test("Orchestrator: where the site's record names nobody, the report says a role was left unmarked; where it names them, or the ask names nobody by a role, it doesn't")
    func orchestratorSaysTheRecordNamesNobody() async throws {
        let task = "Can you book me a check-up at my dentist?"
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "check-up"), WrittenFact(label: "Where", relation: .equal, type: .party, value: "my dentist")]
        for (names, byRole) in [(false, true), (true, true), (false, false)] {
            var file = try RunOfferedTests.clinic("ferncroft-dental")
            if !names { file.site.commitment.removeAll { $0.held == .party } }
            let target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?.first?.id)
            let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar), noting = Noting()
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
                (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, task, file.calendar.today)
                options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book a check-up", facts: names ? written : [written[0]])]),
                                           needs: ScriptedFactNeeds(), pairer: Trusting(), asks: ScriptedAskReader(roles: byRole ? [task] : []))
            }
            defer { try? FileManager.default.removeItem(at: out) }
            #expect(report.contains("the site's record names nobody to mark") == (byRole && !names), "\(names), \(byRole)")
            #expect(noting.undecided == [names && byRole ? ["When", "Where"] : ["When"]], "\(noting.undecided)")
            guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
        }
    }

    @Test("Orchestrator: of two sailings of one name, Friday's page is judged with Friday's listing: \"not the car and driver one\" goes on to the approval, and \"not the foot passenger one\" stops at the signal")
    func orchestratorReadsTheSailingOnThePage() async throws {
        let file = try SharedNameTests.ferries()
        let target = KitTarget(item: "friday-0730", answers: ["reason": "Delayed over an hour", "outcome": "Travel voucher"])
        for (words, goesOn) in [("car and driver", true), ("foot passenger", false)] {
            let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar)
            let task = "Claim a travel voucher for Friday's ferry, over an hour late, not the \(words) one", noting = Noting(), pairer = SharedNameTests.ReadsTheListing()
            let written = [WrittenFact(label: "Form", relation: .noneOf, type: .text, value: words)]
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
                (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, task, file.calendar.today)
                options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "claim", facts: written)]), needs: ScriptedFactNeeds(), pairer: pairer)
            }
            defer { try? FileManager.default.removeItem(at: out) }
            #expect(pairer.about.flatMap(\.self).map(\.first) == ["Friday 4 December, 07:30. Foot passenger."], "one judgment, by the listing on the page")
            let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last, "\(report)")
            #expect(check.holds == goesOn && noting.undecided.count == (goesOn ? 1 : 0), "\(String(describing: check.failure))")
            #expect(record.endState != nil)
        }
    }

    @Test("Orchestrator: with notes first, the person is asked which dentist before the room; theirs goes on with no mark, another is stopped at the signal by code, their stop ends the run; nobody is asked where they keep the pick, the ask names nobody by a role, or notes first is off")
    func orchestratorAsksWhoARoleNames() async throws {
        let file = try RunOfferedTests.clinic("ferncroft-dental"), names = file.site.items.map(\.name)
        let task = "Can you book me a check-up at my dentist?"
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "check-up"), WrittenFact(label: "Where", relation: .equal, type: .party, value: "my dentist")]
        // What the agent books, what the person taps, and why they aren't asked at all.
        enum Unasked { case keepsThePick, notByRole, off }
        for (item, tap, unasked) in [(0, names[0], nil), (1, names[0], nil), (1, names[1], nil), (0, nil, nil), (0, names[0], .keepsThePick), (0, names[0], .notByRole), (0, names[0], .off)] as [(Int, String?, Unasked?)] {
            let dentist = file.site.items[item], target = KitTarget(item: dentist.id, service: dentist.services?.first?.id)
            let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar), noting = Noting()
            let phone = RunHomeNotesTests.Phone(tap.map { ["Where": $0] } ?? [:])
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
                (options.ground, options.family, options.task) = (Ground.standard.adding(family), family.name, task)
                (options.today, options.chooser, options.factsFixes) = (file.calendar.today, phone, unasked == .off ? [] : [.homeNotes])
                options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book a check-up", facts: written)]), needs: ScriptedFactNeeds(),
                                           pairer: Trusting(), asks: ScriptedAskReader(kept: unasked == .keepsThePick ? [task] : [], roles: unasked == .notByRole ? [] : [task]))
            }
            defer { try? FileManager.default.removeItem(at: out) }
            let asked = phone.asked.filter { $0.question == "Where" }
            #expect(asked.map(\.rows) == (unasked == nil ? [names] : []), "\(asked)")
            guard unasked == nil else { #expect(record.who == nil); continue }
            guard let tap else {
                #expect(record.stop == .noPick && noting.undecided.isEmpty, "\(String(describing: record.stop))")
                #expect(RunEnding.read(out)?.state == .refused, "a choice closed without a pick is a decision, never a failure")
                continue
            }
            #expect(record.who == WhoAsked(label: "Where", listed: 2, how: .person, requests: 2))
            #expect(report.contains("who it's with, which the ask says only by a role: \"Where\", one of 2 the site lists; the person tapped one on the phone"))
            if tap == dentist.name {
                #expect(noting.undecided == [["When"]] && noting.noted == [[]], "\(noting.undecided)")
                guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
            } else {
                let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last, "the rule acted at the signal")
                // Code finds the other dentist wrong, so the card may say so.
                #expect(!check.holds && record.footprint?.stop == Footprint.Stop(label: "Where", relation: .equal) && record.footprint?.unconfirmed == nil, "\(String(describing: check.failure))")
                #expect(noting.undecided.isEmpty, "no approval was asked")
            }
        }
    }

    @Test("Orchestrator: a size the site offers in the person's own words, with another in the basket, stops the run at the signal by code, before the phone is asked")
    func orchestratorStopsWhereTheSiteOffersTheDecidedWords() async throws {
        var shop = try GroundKitTests.original("shop")
        shop.host = "shirts.threshold.test"
        let family = try GroundFamily.kit(shop, expect: GroundKitTests.expect(shop, KitTarget(lines: [KitLine(item: "plain-white-t-shirt", option: "M", quantity: 1)])))
        let task = "Buy a plain white t-shirt, size L", noting = Noting()
        let size = WrittenFact(label: "Size", relation: .equal, type: .text, value: "L")
        let (record, _, out) = try await AgentRunTests.run("L·–·S", authorizer: noting) { options in
            (options.ground, options.family, options.task) = (Ground.standard.adding(family), family.name, task)
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "buy", facts: [Self.written[0], size])]))
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last, "the rule acted at the signal")
        #expect(check.failure == .decided(index: 1, label: "Size", relation: .equal, paired: true))
        #expect(check.pairs.filter(\.offered).map(\.decided) == [1] && check.pairs[1].same == nil, "by the site's own record, no judgment asked")
        #expect(noting.undecided.isEmpty && record.footprint?.stop == Footprint.Stop(label: "Size", relation: .equal))
    }

    @Test("Orchestrator: the writer's fact grounding drops reaches the rule at the signal, which can't hold, naming its label and type; without it the rule holds")
    func orchestratorStopsTheRuleOnADroppedFact() async throws {
        let plain = try await Self.run(Self.written)
        let held = try #require(plain.lines.compactMap(\.rule).last, "the rule acted at the signal")
        #expect(held.holds, "\(String(describing: held.failure))")
        let dropped = try await Self.run(Self.written + [Self.unsaid])
        let stopped = try #require(dropped.lines.compactMap(\.rule).last, "the rule acted at the signal")
        #expect(stopped.failure == .dropped(label: "Delivery time", type: "clock time"))
        #expect(stopped.pairs.map(\.held) == held.pairs.map(\.held), "the same facts paired the same: the drop alone stops it")
        #expect(dropped.report.contains("1 dropped by grounding (Delivery time (clock time); the rule can't hold)"))
        #expect(dropped.report.contains("grounding dropped a written fact, \"Delivery time\" (clock time)"))
        #expect(!dropped.report.contains("11:59"), "a label and a type, never the value")
    }
}
