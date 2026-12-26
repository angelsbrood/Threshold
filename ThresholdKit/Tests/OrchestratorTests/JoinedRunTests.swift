import CleanRoom
import Fields
import Foundation
import Handoff
import Link
import Local
import Loop
import MockEndpoint
@testable import MockKit
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// The hold of forms and presses, the agent inside and a scenario's stand-in person in one run (milestone 9, the 50; the planner,
/// 2026-12-26). No model is asked: every one is a stand-in.
@Suite("Held, finished at home and answered for", .serialized)
@MainActor
struct JoinedRunTests {
    typealias Hand = HandOverTests
    typealias Fin = FinisherTests

    // MARK: Whole runs

    struct Ran {
        var record: RunRecord
        /// What the outside agent was sent in each of its requests, and how many the one inside got.
        var outside: [String], inside: Int
        /// Each form the site was sent before the last page's own, in order.
        var forms: [LoggedRequest]
        var committed: [String]?
        var held: [RunHold.Line], presses: [RunPress.Line], yes: [ScenarioPerson.Yes], cards: [ScenarioPerson.Card]
        var report: String { record.report.joined(separator: "\n") }
        /// Which form the outside agent's part ended at.
        var ended: RunHold.Line? { held.first { $0.ended != nil } }
        var approved: Int
    }

    /// The invoice site with two numbers to type, as a site's own page has them.
    static let site = invoices([])
    /// The same with a line for whatever one likes on its second page.
    static let remarks = invoices([KitQuestion(id: "note", label: "Anything they should know", style: .text, optional: true)])
    static func invoices(_ more: [KitQuestion]) -> KitSpec {
        Hand.site("pennyquill", "Pennyquill", items: [("bramble-finch", "Bramble & Finch"), ("copperlane-books", "Copperlane Books"), ("wickersby-dental", "Wickersby Dental"), ("wickersby-dental-supplies", "Wickersby Dental Supplies")],
                                title: "Your clients", in: .rows, item: "Client",
                                [[KitQuestion(id: "work", label: "What is it for", style: .choice, choices: ["Illustration", "Cover design", "Layout"]), KitQuestion(id: "by", label: "Charged by the", style: .choice, choices: ["Hour", "Day", "Job"])],
                                 [KitQuestion(id: "many", label: "Time it took", style: .quantity, unit: "days"), KitQuestion(id: "due", label: "Time to pay", style: .quantity, unit: "days")] + more], button: "Send invoice")
    }
    static let ask = "Invoice Wickersby Dental for 3 days of layout, by the day. Give them 14 days to pay."
    static let asks = [Hand.written("Client", "Wickersby Dental", .party), Hand.written("What is it for", "layout"), Hand.written("Charged by the", "day"), Hand.written("Time it took", "3 days", .quantity), Hand.written("Time to pay", "14 days", .quantity)]

    /// Its two forms on the site's own pages: what the outside agent chooses and types on the first, and on the second.
    static func moves(work: String = "Layout", by: String, many: String = "3", due: String = "14", note: String? = nil) throws -> [ScriptedMove] {
        let site = note == nil ? site : remarks, target = KitTarget(item: "wickersby-dental", answers: ["work": work, "by": by, "many": many, "due": due].merging(note.map { ["note": $0] } ?? [:]) { $1 })
        return KitMoves.moves(try KitWalk.steps(site, target: target, on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), host: site.host)
    }

    static let picks = ["What is it for": BoxPick(words: "layout", answer: 2), "Charged by the": BoxPick(words: "by the day", answer: 1), "Time it took": BoxPick(words: "3 days"), "Time to pay": BoxPick(words: "14 days")]

    /// A run on the invoice's own pages, wired as a scenario's pass is. `keeps`: the labels the outside agent isn't told. `record`: what the
    /// scenario's record answers.
    static func run(_ ask: String = ask, _ facts: [WrittenFact] = asks, keeps: Set<String>, picks: [String: BoxPick] = picks, record answers: [String: String], on site: KitSpec = site, presses: Bool = false,
                    first: [ScriptedMove], then: [ScriptedMove]) async throws -> Ran {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-joined-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let made = try Hand.Asked.made([], says: Fin.says, alone: false, outlined: false, leaves: keeps, ask: ask, asks: facts, site: site), phone = DroppedFactRunTests.Noting()
        var options = made.options, told: [String] = []
        options.out = out
        options.execution = .claude
        options.claudeBudget = try ClaudeBudget(ledger: ClaudeLedger(url: out.appending(path: "use.jsonl")), pass: "p", cap: 60, milestoneCap: 100)
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        let layer = try #require(made.layer.facts)
        options.facts = FactsLayer(decided: layer.decided, chooser: layer.chooser, needs: layer.needs, pairer: layer.pairer, boxes: ScriptedBoxPicker(picks))
        options.factsFixes = [.homeNotes, .askAlone]
        options.draw = .everything
        options.maxSteps = 60
        options.judgedEnded = .askingForMore
        options.finisher = .scripted
        ScenarioPerson(KitTarget(item: "wickersby-dental", answers: answers), on: site, folder: out).answers(for: &options, presses: presses)
        options.executors = { try $0.engine == .scripted ? Fin.Walking($0.standIn, then) as any StepProvider : Keeping(Fin.Walking($0.standIn, first)) { told.append($0) } }
        options.rooms = { FakeRooms(settings: $0) }
        let record = try await Orchestrator.run(options, authorizer: phone)
        func read<Line: Codable & Sendable>(_ name: String, _: Line.Type) throws -> [Line] {
            let url = out.appending(path: name)
            return FileManager.default.fileExists(atPath: url.path) ? try JSONLines<Line>.read(url) : []
        }
        let logged = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.pathExtension == "jsonl" }.compactMap { try? JSONLines<KitRecord>.read($0) }.joined()
        return Ran(record: record, outside: told, inside: ((try? RequestLog.read(out.appending(path: RunAgent.requestLogName(.finisher)))) ?? []).count,
                   forms: logged.compactMap(\.loggedRequest).filter { $0.method == "POST" && !$0.path.hasPrefix("/__") && $0.path != "/submit" }.sorted { $0.seq < $1.seq },
                   committed: logged.compactMap(\.confirmation).first?.facts.map { "\($0.label): \($0.value.shown)" },
                   held: try read("held-forms.jsonl", RunHold.Line.self), presses: try read("held-presses.jsonl", RunPress.Line.self), yes: try read(ScenarioPerson.yesLog, ScenarioPerson.Yes.self), cards: try read(ScenarioPerson.cardLog, ScenarioPerson.Card.self),
                   approved: phone.stub.approvals.count)
    }

    /// Notes all an agent is sent.
    final class Keeping: StepProvider {
        let its: any StepProvider, note: @MainActor (String) -> Void
        var name: String { its.name }
        init(_ its: any StepProvider, _ note: @escaping @MainActor (String) -> Void) { (self.its, self.note) = (its, note) }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            note([request.instructions, request.brief, request.historyText].joined(separator: "\n"))
            return try await its.step(request, log: log)
        }
    }

    static let all = ["Client: Wickersby Dental", "What is it for: Layout", "Charged by the: Day", "Time it took: 3 days", "Time to pay: 14 days"]

    @Test("Orchestrator: what the outside agent guessed in a held form comes out, its part ends there before the form goes, and the one inside goes on from the next page to the end", arguments: [("Hour", "put right"), ("Day", "right")])
    func aHeldGuess(_ guess: String, _ what: String) async throws {
        let all = try Self.moves(by: guess), second = try Self.moves(by: "Day").suffix(3)
        let ran = try await Self.run(keeps: ["Charged by the"], record: [:], first: all, then: Array(second))
        #expect(ran.committed == Self.all && ran.record.finished?.cause == .question && ran.record.finished?.end == .lastPage, "\(ran.committed ?? [])\n\(ran.report)")
        #expect(ran.ended?.form == 1 && ran.ended?.ended == .open && ran.ended?.boxes.map(\.open) == [nil, true], "\(ran.held)")
        // It heard nothing after the press that sent the form, whether its guess was right or not.
        #expect(ran.outside.count == all.count - second.count && ran.inside > 0 && ran.forms.count == 2, "\(ran.outside.count) \(ran.inside) \(ran.forms.count)")
        #expect(!ran.outside.contains { $0.contains("by the day") } && ran.cards.isEmpty)
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    @Test("Orchestrator: what the agent inside types from the ask, which nobody decided the site is to have, never reaches it, unless home's reader gives that box the same (the third review's 28)", arguments: [false, true])
    func anAside(_ isGiven: Bool) async throws {
        let aside = "I can't do stairs since my operation", label = "Anything they should know"
        let first = try Self.moves(by: "Hour"), then = try Self.moves(by: "Day", note: aside).suffix(4), picks = Self.picks.merging(isGiven ? [label: BoxPick(words: aside)] : [:]) { $1 }
        let ran = try await Self.run(Self.ask + " " + aside + ".", keeps: ["Charged by the"], picks: picks, record: [:], on: Self.remarks, first: first, then: Array(then))
        let sent = ran.forms.compactMap(\.body).joined(separator: "\n")
        #expect(ran.inside > 0 && ran.forms.count == 2 && sent.contains("operation") == isGiven, "\(ran.forms.count)\n\(ran.report)")
        #expect(ran.held.last?.boxes.map(\.act) == ["right", "right", isGiven ? "right" : "taken out"], "\(ran.held)")
        #expect(!ran.outside.contains { $0.contains("operation") } && ran.record.finished?.end == .lastPage, "\(ran.report)")
        if !isGiven { #expect(ran.committed == Self.all && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.committed ?? [])\n\(ran.report)") }
    }

    @Test("Orchestrator: a form that asks no more than the outside agent was told leaves it at work, up to the first that does")
    func upToTheFirstQuestion() async throws {
        let all = try Self.moves(by: "Day", due: "30"), ran = try await Self.run(keeps: ["Time to pay"], record: [:], first: all, then: [])
        #expect(ran.held.map(\.ended) == [nil, .open] && ran.outside.count == all.count && ran.committed == Self.all, "\(ran.held) \(ran.committed ?? [])\n\(ran.report)")
        // The last page came straight after the form that ended its part: nobody is asked for a step more.
        #expect(ran.record.finished?.end == .lastPage && ran.record.finished?.steps == 0 && ran.inside == 0, "\(String(describing: ran.record.finished))")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    @Test("Orchestrator: every held press goes by a yes that's noted first, with its time and the page it was shown; what the site says of it stands beside, and decides nothing")
    func aHeldPress() async throws {
        let all = try Self.moves(by: "Hour"), second = try Self.moves(by: "Day").suffix(3)
        let ran = try await Self.run(keeps: ["Charged by the"], record: [:], presses: true, first: all, then: Array(second))
        #expect(ran.committed == Self.all && ran.approved == 1, "\(ran.committed ?? [])\n\(ran.report)")
        let byThem = ran.presses.filter { $0.by == RunPress.byThePerson }
        #expect(ran.yes.count == 2 && byThem.count == ran.yes.count && ran.forms.count == ran.yes.count, "\(ran.presses) \(ran.yes.count)")
        for (yes, (line, form)) in zip(ran.yes, zip(byThem, ran.forms)) {
            #expect(line.time <= yes.time && yes.time <= form.time && line.site == true && !yes.isAgain, "\(line) \(yes.time) \(form.time)")
            #expect(yes.shown.site == Self.site.host && !yes.shown.lines.isEmpty, "\(yes.shown)")
        }
        #expect(!ran.presses.contains { $0.by == "nobody" } && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.presses) \(AgentRunTests.unexpected(ran.report))")
    }

    /// The invoice's ask without the days to pay, which the site needs.
    static let short = "Invoice Wickersby Dental for 3 days of layout, by the day.", shorter = Array(asks.dropLast()), known = picks.filter { $0.key != "Time to pay" }

    @Test("Orchestrator: what a form needs and nobody said is asked on a card, and answered from the scenario's own record")
    func aCardAnswered() async throws {
        let ran = try await Self.run(Self.short, Self.shorter, keeps: [], picks: Self.known, record: ["due": "14"], first: try Self.moves(by: "Day", due: "30"), then: [])
        #expect(ran.committed == Self.all && ran.cards.map(\.questions) == [1] && ran.cards.map(\.known) == [1], "\(ran.committed ?? []) \(ran.cards)\n\(ran.report)")
        #expect(ran.held.last?.card == .answered && ran.held.last?.ended == .open && ran.held.last?.boxes.last?.by == "the person's answer", "\(ran.held)")
        #expect(ran.approved == 1 && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    @Test("Orchestrator: where the scenario's record has no answer the person doesn't know, and the run ends as it does on the phone: nothing is sent or approved, and it was asked")
    func aCardUnanswered() async throws {
        let ran = try await Self.run(Self.short, Self.shorter, keeps: [], picks: Self.known, record: [:], first: try Self.moves(by: "Day", due: "30"), then: [])
        #expect(ran.committed == nil && ran.approved == 0 && ran.cards.map(\.known) == [0] && ran.forms.count == 1, "\(ran.cards) \(ran.forms.count)\n\(ran.report)")
        #expect(ran.held.last?.card == .unanswered && ran.held.last?.went == false && ran.record.stop == .numberMissing, "\(ran.held) \(String(describing: ran.record.stop))")
    }

    // MARK: The stand-in alone

    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-person-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("The stand-in answers a list by its place and a number by its digits, as the page words them, and one card whole or not at all")
    func answers() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let person = ScenarioPerson(KitTarget(item: "wickersby-dental", answers: ["work": "Layout", "by": "Day", "due": "14"]), on: Self.site, folder: folder)
        let by = LinkWire.BoxAsk.Box("Charged by the", .list, answers: ["Hour", "Day", "Job"]), due = LinkWire.BoxAsk.Box("Time to pay", .number), many = LinkWire.BoxAsk.Box("Time it took", .number)
        func said(_ boxes: LinkWire.BoxAsk.Box...) async throws -> [Int]? { try await person.answers(to: boxes, of: Self.site.host).answers }
        #expect(try await said(by, due) == [1, 14])
        #expect(try await said(by, many) == nil, "it doesn't know one of them")
        #expect(try await said(.init("Charged by the", .list, answers: ["Hour", "Job"])) == nil, "an answer the page doesn't have is no answer")
        #expect(try await said(.init("Charged by", .list, answers: ["Hour", "Day", "Job"])) == nil, "nor is another question's")
        #expect(person.cards.map(\.questions) == [2, 2, 1, 1] && person.cards.map(\.known) == [2, 1, 0, 0])
        #expect(try JSONLines<ScenarioPerson.Card>.read(folder.appending(path: ScenarioPerson.cardLog)).count == 4)
        // With no record of answers it knows none.
        #expect(try await ScenarioPerson(nil, on: Self.site, folder: folder).answers(to: [due], of: "").answers == nil)
    }

    @Test("A yes is noted before it's given, and one that can't be noted isn't given")
    func yes() async throws {
        let folder = try Self.folder(), press = FormPress(RunPressTests.page("Send")), started = Date()
        defer { try? FileManager.default.removeItem(at: folder) }
        let person = ScenarioPerson(nil, on: Self.site, folder: folder)
        #expect(try person.approves(press, isAgain: false) && person.approves(press, isAgain: true))
        let noted = try JSONLines<ScenarioPerson.Yes>.read(folder.appending(path: ScenarioPerson.yesLog))
        #expect(noted.map(\.isAgain) == [false, true] && noted.allSatisfy { $0.shown == press && $0.time.timeIntervalSince(started) > -1 })
        #expect(throws: (any Error).self) { try ScenarioPerson(nil, on: Self.site, folder: folder.appending(path: "nowhere")).approves(press, isAgain: false) }
    }
}
