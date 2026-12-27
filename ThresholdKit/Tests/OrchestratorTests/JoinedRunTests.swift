import AppKit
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
import Outline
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
        /// What the one inside was sent.
        var home: [String]
        /// Each form the site was sent before the last page's own, in order.
        var forms: [LoggedRequest]
        var committed: [String]?
        var held: [RunHold.Line], presses: [RunPress.Line], yes: [ScenarioPerson.Yes], cards: [ScenarioPerson.Card]
        var report: String { record.report.joined(separator: "\n") }
        /// Which form the outside agent's part ended at.
        var ended: RunHold.Line? { held.first { $0.ended != nil } }
        var approved: Int
        /// How often the last page's own form went, and what the approval sheet said beside the site's commitment.
        var submitted: Int, beside: [SheetLines?]
        /// The commitment as it was approved, the lines the site had set among it.
        var signed: [Fact]
        /// What the last page's form sent of what the site had set in it, by its labels.
        var alsoSent: [String]
    }

    /// The invoice site with two numbers to type, as a site's own page has them.
    static let site = invoices([])
    /// The same with a line for whatever one likes on its second page.
    static let remarks = invoices([KitQuestion(id: "note", label: "Note", style: .text, optional: true)])
    /// One with nothing but lists, which an outline's stand-in can go by, and that line.
    static let listed: KitSpec = {
        var its = Hand.invoices
        its.pages = its.pages.map { if case .questions(let asked) = $0, asked.contains(where: { $0.id == "due" }) { .questions(asked + [KitQuestion(id: "note", label: "Note", style: .text, optional: true)]) } else { $0 } }
        return its
    }()
    static let grace = "Grace to settle"
    /// One with a number to type on its second page, by a label the outline doesn't write whole, so its box is Threshold's.
    static let numbered: KitSpec = {
        var its = Hand.invoices
        its.pages = its.pages.map { if case .questions(let asked) = $0, asked.contains(where: { $0.id == "due" }) { .questions([KitQuestion(id: "due", label: grace, style: .quantity, unit: "days")]) } else { $0 } }
        return its
    }()
    /// The site with that line, and one more page after it.
    static let longer = invoices([KitQuestion(id: "note", label: "Note", style: .text, optional: true)], then: [KitQuestion(id: "copy", label: "Copy sent by", style: .choice, choices: ["Email", "Post"])])
    /// The same site with a last page that leaves that line out, or another.
    static func quiet(_ site: KitSpec, on left: String = "note") -> KitSpec {
        var its = site
        its.commitment = its.commitment.flatMap { fact in
            fact.from != "answers" ? [fact] : its.questions.filter { $0.id != left }.map { KitFactSpec($0.label, from: "answer:\($0.id)", origin: .entered) }
        }
        return its
    }
    static func invoices(_ more: [KitQuestion], then last: [KitQuestion] = []) -> KitSpec {
        Hand.site("pennyquill", "Pennyquill", items: [("bramble-finch", "Bramble & Finch"), ("copperlane-books", "Copperlane Books"), ("wickersby-dental", "Wickersby Dental"), ("wickersby-dental-supplies", "Wickersby Dental Supplies")],
                                title: "Your clients", in: .rows, item: "Client",
                                [[KitQuestion(id: "work", label: "What is it for", style: .choice, choices: ["Illustration", "Cover design", "Layout"]), KitQuestion(id: "by", label: "Charged by the", style: .choice, choices: ["Hour", "Day", "Job"])],
                                 [KitQuestion(id: "many", label: "Time it took", style: .quantity, unit: "days"), KitQuestion(id: "due", label: "Time to pay", style: .quantity, unit: "days")] + more] + (last.isEmpty ? [] : [last]), button: "Send invoice")
    }
    static let ask = "Invoice Wickersby Dental for 3 days of layout, by the day. Give them 14 days to pay."
    static let asks = [Hand.written("Client", "Wickersby Dental", .party), Hand.written("What is it for", "layout"), Hand.written("Charged by the", "day"), Hand.written("Time it took", "3 days", .quantity), Hand.written("Time to pay", "14 days", .quantity)]

    /// Its two forms on the site's own pages: what the outside agent chooses and types on the first, and on the second.
    static func moves(work: String = "Layout", by: String, many: String = "3", due: String = "14", note: String? = nil) throws -> [ScriptedMove] {
        let site = note == nil ? site : remarks, target = KitTarget(item: "wickersby-dental", answers: ["work": work, "by": by, "many": many, "due": due].merging(note.map { ["note": $0] } ?? [:]) { $1 })
        return KitMoves.moves(try KitWalk.steps(site, target: target, on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), host: site.host)
    }

    /// How many of them are on the second: a click, all of it marked and the typing for each of two boxes, and the button.
    static let onTheSecond = 7

    static let picks = ["What is it for": BoxPick(words: "layout", answer: 2), "Charged by the": BoxPick(words: "by the day", answer: 1), "Time it took": BoxPick(words: "3 days"), "Time to pay": BoxPick(words: "14 days")]

    /// A run on the invoice's own pages, wired as a scenario's pass is. `keeps`: the labels the outside agent isn't told. `record`: what the
    /// scenario's record answers.
    /// `inside`: on an outline, which the outside agent goes by as it can, and then this one.
    static func run(_ ask: String = ask, _ facts: [WrittenFact] = asks, keeps: Set<String>, picks: [String: BoxPick] = picks, record answers: [String: String], on site: KitSpec = site, set: [KitSet] = [], presses: Bool = false, inside: (any StepProvider)? = nil, outside: (any StepProvider)? = nil, notes: [String: WrittenFact] = [:], execution: Engine = .claude, declines: Bool = false,
                    pages: (any PageReader)? = nil, sets: (any SetReader)? = nil, first: [ScriptedMove] = [], then: [ScriptedMove] = []) async throws -> Ran {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-joined-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let made = try Hand.Asked.made(notes.keys.sorted().map { Hand.Asked.entry(.note, $0) }, says: Fin.says.merging(notes) { $1 }, alone: inside != nil, outlined: inside != nil, leaves: keeps, ask: ask, asks: facts, site: site), phone = DroppedFactRunTests.Noting()
        var options = made.options, told: [String] = [], heard: [String] = []
        options.out = out
        if !set.isEmpty {
            var its = site
            its.variants += [KitVariant(name: "already", set: set)]
            let family = try GroundFamily.kit(its, variant: "already")
            (options.ground, options.family) = (Ground.standard.adding(family), family.name)
        }
        options.execution = execution
        options.claudeBudget = try ClaudeBudget(ledger: ClaudeLedger(url: out.appending(path: "use.jsonl")), pass: "p", cap: 60, milestoneCap: 100)
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        let layer = try #require(made.layer.facts)
        options.facts = FactsLayer(decided: layer.decided, chooser: layer.chooser, needs: layer.needs, pairer: layer.pairer, pages: pages, boxes: ScriptedBoxPicker(picks), sets: sets)
        options.factsFixes = [.homeNotes, .askAlone]
        options.draw = .everything
        options.maxSteps = 60
        options.judgedEnded = .askingForMore
        // Nothing here sieves a brief on a site's own pages: `keeps` is all the outside agent isn't told.
        (options.finisher, options.ownPagesTellNothing) = (.scripted, inside == nil)
        ScenarioPerson(KitTarget(item: "wickersby-dental", answers: answers), on: site, folder: out).answers(for: &options, presses: presses)
        options.takesOut = sets != nil
        options.executors = { try $0.engine == .scripted ? Keeping(inside ?? Fin.Walking($0.standIn, then)) { heard.append($0) } : Keeping(outside ?? (inside == nil ? Fin.Walking($0.standIn, first) : MaskedRunTests.Going())) { told.append($0) } }
        options.rooms = { FakeRooms(settings: $0) }
        let record = try await Orchestrator.run(options, authorizer: declines ? LastStepTests.Unanswered(.declined("no")) : phone)
        func read<Line: Codable & Sendable>(_ name: String, _: Line.Type) throws -> [Line] {
            let url = out.appending(path: name)
            return FileManager.default.fileExists(atPath: url.path) ? try JSONLines<Line>.read(url) : []
        }
        let logged = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.pathExtension == "jsonl" }.compactMap { try? JSONLines<KitRecord>.read($0) }.joined()
        return Ran(record: record, outside: told, inside: ((try? RequestLog.read(out.appending(path: RunAgent.requestLogName(.finisher)))) ?? []).count, home: heard,
                   forms: logged.compactMap(\.loggedRequest).filter { $0.method == "POST" && !$0.path.hasPrefix("/__") && $0.path != "/submit" }.sorted { $0.seq < $1.seq },
                   committed: logged.compactMap(\.confirmation).first?.facts.map { "\($0.label): \($0.value.shown)" },
                   held: try read("held-forms.jsonl", RunHold.Line.self), presses: try read("held-presses.jsonl", RunPress.Line.self), yes: try read(ScenarioPerson.yesLog, ScenarioPerson.Yes.self), cards: try read(ScenarioPerson.cardLog, ScenarioPerson.Card.self),
                   approved: phone.stub.approvals.count, submitted: logged.compactMap(\.loggedRequest).filter { $0.path == "/submit" }.count, beside: phone.beside,
                   signed: phone.stub.approvals.last?.commitment?.facts ?? [], alsoSent: logged.compactMap(\.confirmation).first?.set?.map(\.label) ?? [])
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
        let all = try Self.moves(by: guess), second = try Self.moves(by: "Day").suffix(Self.onTheSecond)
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
        let aside = "I can't do stairs since my operation", label = "Note"
        let first = try Self.moves(by: "Hour"), then = try Self.moves(by: "Day", note: aside).suffix(Self.onTheSecond + 3), picks = Self.picks.merging(isGiven ? [label: BoxPick(words: aside)] : [:]) { $1 }
        let ran = try await Self.run(Self.ask + " " + aside + ".", keeps: ["Charged by the"], picks: picks, record: [:], on: Self.remarks, first: first, then: Array(then))
        let sent = ran.forms.compactMap(\.body).joined(separator: "\n")
        #expect(ran.inside > 0 && ran.forms.count == 2 && sent.contains("operation") == isGiven, "\(ran.forms.count)\n\(ran.report)")
        #expect(ran.held.last?.boxes.map(\.act) == ["right", "right", isGiven ? "right" : "taken out"], "\(ran.held)")
        #expect(!ran.outside.contains { $0.contains("operation") } && ran.record.finished?.end == .lastPage, "\(ran.report)")
        if !isGiven { #expect(ran.committed == Self.all && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.committed ?? [])\n\(ran.report)") }
    }

    @Test("Orchestrator: that the outside agent was told something lets the one inside write it nowhere: in a box home's reader has nothing for it comes out")
    func whatTheOtherWasTold() async throws {
        let words = "Wickersby Dental", first = try Self.moves(by: "Hour"), then = try Self.moves(by: "Day", note: words).suffix(Self.onTheSecond + 3)
        let ran = try await Self.run(keeps: ["Charged by the"], record: [:], on: Self.remarks, first: first, then: Array(then))
        #expect(ran.outside.contains { $0.contains(words) }, "the control: it was told")
        #expect(ran.inside > 0 && ran.held.last?.boxes.map(\.act) == ["right", "right", "taken out"], "\(ran.held)")
        #expect(ran.committed == Self.all && ran.record.finished?.end == .lastPage && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.committed ?? [])\n\(ran.report)")
    }

    /// Goes on by an outline's pictures, and types `words` in every box one shows, once a page.
    final class Typing: StepProvider {
        let name = "going", words: String
        private var tried: Set<Int> = [], isFocused = false
        init(_ words: String) { self.words = words }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            func says(_ call: ToolCall) throws -> StepReply {
                try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
                return .toolCall(call)
            }
            if isFocused {
                isFocused = false
                return try says(ToolCall(name: "type", arguments: ["text": .string(words)]))
            }
            let image = try #require(NSBitmapImageRep(data: request.screenshot.png))
            if let row = Self.boxes(image).first(where: { !tried.contains($0) }) {
                tried.insert(row)
                isFocused = true
                return try says(ToolCall(name: "click", arguments: ["x": .int(OutlineLayout.fieldBoxX + 40), "y": .int(row)]))
            }
            tried = []
            return try await MaskedRunTests.Going().step(request, log: log)
        }

        /// The middle of each row with a box to type in, by its frame's left edge.
        static func boxes(_ image: NSBitmapImageRep) -> [Int] {
            (0..<OutlineLayout.rowsInView).map { OutlineLayout.header + $0 * OutlineLayout.rowHeight + OutlineLayout.rowHeight / 2 }.filter { middle in
                (OutlineLayout.fieldBoxX - 1...OutlineLayout.fieldBoxX + 1).contains { x in (middle - 8...middle + 8).allSatisfy { (image.colorAt(x: x, y: $0)?.brightnessComponent ?? 1) < 0.7 } }
            }
        }
    }

    @Test("Orchestrator: on an outline too, what the agent inside types from the ask goes in a box only where home's reader gives that box the same", arguments: [false, true])
    func anAsideOnAnOutline(_ isGiven: Bool) async throws {
        let aside = "I can't do stairs since my operation", label = "Note", picks = Self.picks.merging(isGiven ? [label: BoxPick(words: aside)] : [:]) { $1 }
        let ran = try await Self.run(Hand.invoice + " " + aside + ".", Hand.invoiced, keeps: Set(Hand.invoiced.dropFirst().map(\.label)), picks: picks, record: [:], on: Self.listed, inside: Typing(aside))
        let sent = ran.forms.compactMap(\.body).joined(separator: "\n")
        #expect(ran.forms.count == 2 && sent.contains("operation") == isGiven, "\(ran.forms.count)\n\(ran.report)")
        #expect(ran.report.contains("typed at home on the outline: 1 time, \(isGiven ? 1 : 0) as home's reader has it, 0 gave way to that, \(isGiven ? 0 : 1) kept out"), "\(ran.report)")
        #expect(!ran.outside.contains { $0.contains("operation") } && ran.record.finished?.end == .lastPage, "\(ran.report)")
        if !isGiven { #expect(ran.committed == ["Client: Wickersby Dental", "What is it for: Layout", "Charged by the: Day", "Time to pay: 14 days"] && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.committed ?? [])\n\(ran.report)") }
    }

    @Test("Orchestrator: what home let in a box is on the approval sheet in the words the site has: on the site's own last page where that says it, else on a line of its own, as the agent inside typed it or as home put it in place of that; on a site's own pages and on an outline", arguments: [true, false], [true, false])
    func onTheSheet(_ outlined: Bool, _ isRight: Bool) async throws {
        let aside = "I can't do stairs since my operation", typed = isRight ? aside : "Ring the bell", picks = Self.picks.merging(["Note": BoxPick(words: aside)]) { $1 }
        for isSaid in [true, false] {
            let site = outlined ? Self.listed : Self.remarks, ran = if outlined {
                try await Self.run(Hand.invoice + " " + aside + ".", Hand.invoiced, keeps: Set(Hand.invoiced.dropFirst().map(\.label)), picks: picks, record: [:], on: isSaid ? site : Self.quiet(site), inside: Typing(typed))
            } else {
                try await Self.run(Self.ask + " " + aside + ".", keeps: ["Charged by the"], picks: picks, record: [:], on: isSaid ? site : Self.quiet(site),
                                   first: try Self.moves(by: "Hour"), then: Array(try Self.moves(by: "Day", note: typed).suffix(Self.onTheSecond + 3)))
            }
            let sent = ran.forms.compactMap(\.body).joined(separator: "\n")
            #expect(sent.contains("operation") && !sent.contains("bell") && ran.approved == 1 && ran.committed?.contains("Note: \(aside)") == isSaid, "\(ran.committed ?? [])\n\(ran.report)")
            #expect(ran.beside.last?.map(\.entered) == (isSaid ? nil : [SheetLines.Entered("Note", aside, .said)]), "\(ran.beside)")
        }
    }

    @Test("Orchestrator: an extra the site ticked on the way and nobody touched is on the approval sheet as the site's own, with its price; where the last page has it set as well, that says it; on a site's own pages and on an outline", arguments: [false, true])
    func setOnTheWay(_ outlined: Bool) async throws {
        let extra = "Reminder letter, $6", first = try Self.moves(by: "Hour"), then = Array(try Self.moves(by: "Day").suffix(Self.onTheSecond))
        // On the first form alone, which has two boxes of its own; and on the last page too.
        for set in [[], [KitSet("Reminder letter")]] {
            let asked = PageReading(answer: .asked), reader = PageReadingRunTests.Reader(asked, asked, asked, asked, requests: 0)
            let ran = try await FakeFormHold.$more.withValue({ form in
                form.boxes.contains { $0.asks?.question == "What is it for" } ? [HeldBox(place: form.boxes.count, asks: FormBox("Reminder letter", .tick), onSheet: FormBox(extra, .tick), holds: .tick, field: "letter", sends: "on")] : []
            }) { try await FakeFillerPage.$beside.withValue(["Reminder letter": "$6"]) {
                outlined ? try await Self.run(Hand.invoice, Hand.invoiced, keeps: [], record: [:], on: Self.listed, set: set, inside: MaskedRunTests.Going(), pages: reader) : try await Self.run(keeps: ["Charged by the"], record: [:], on: Self.site, set: set, pages: reader, first: first, then: then)
            } }
            #expect(ran.forms.count == 2 && ran.approved == 1 && ran.beside.last?.map(\.entered) == (set.isEmpty ? [SheetLines.Entered(extra, "Yes", .site)] : nil), "\(ran.beside)\n\(ran.report)")
            #expect(ran.signed.map(\.label).filter { $0.hasPrefix("Reminder") } == (set.isEmpty ? [] : [extra]), "the last page's own line has its price too")
            #expect(reader.pages.map { $0.lines.map(\.label).filter { $0.hasPrefix("Reminder") } } == (set.isEmpty ? [[], []] : [[], [], ["Reminder letter"], ["Reminder letter"]]), "what the page reader gets has none of the words beside a box: \(ran.report)")
            #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
            if set.isEmpty { #expect(!ran.report.contains("Reminder letter") && !ran.outside.contains { $0.contains("$6") || $0.contains("Reminder") } && !ran.home.contains { $0.contains("Reminder") }, "no report has the site's words, and no agent hears them") }
            #expect(ran.report.contains("forms heard going on the outline: ") == outlined)
        }
    }

    @Test("Orchestrator: on an outline, what went in a form where the site had set nothing is on the approval sheet where the last page leaves it out: an option home picked, and words the outside agent typed. Where it says it, nothing is beside it; home's agent hears of neither", arguments: ["due", "note"])
    func putOnTheWay(_ left: String) async throws {
        let bell = "Ring the bell", mine = left == "due" ? SheetLines.Entered("Time to pay", "14 days", .said) : SheetLines.Entered("Note", bell, .chosen)
        for isSaid in [true, false] {
            let ran = try await Self.run(Hand.invoice, Hand.invoiced, keeps: [], record: [:], on: isSaid ? Self.listed : Self.quiet(Self.listed, on: left), inside: MaskedRunTests.Going(), outside: left == "note" ? Typing(bell) : nil)
            #expect(ran.approved == 1 && ran.beside.last?.map(\.entered) == (isSaid ? nil : [mine]), "\(ran.beside)\n\(ran.report)")
            #expect(ran.forms.compactMap(\.body).joined().contains("bell") == (left == "note") && !ran.home.contains { $0.contains("bell") }, "\(ran.report)")
        }
    }

    @Test("Orchestrator: an option home picked from a note, which the outside agent was never told, is on the approval sheet as the note's where the last page leaves it out")
    func pickedFromANote() async throws {
        let ran = try await Self.run("Invoice Wickersby Dental for layout, by the day.", Array(Hand.invoiced.dropLast()), keeps: [], record: [:], on: Self.quiet(Self.listed, on: "due"), inside: MaskedRunTests.Going(), notes: ["I always give them 14 days to pay.": WrittenFact(label: "Time to pay", relation: .equal, type: .option, value: "14 days", source: "")])
        #expect(ran.approved == 1 && ran.beside.last?.map(\.entered) == [SheetLines.Entered("Time to pay", "14 days", .note)], "\(ran.beside)\n\(ran.report)")
        #expect(!ran.outside.contains { $0.contains("14 days") } && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.report)")
    }

    @Test("Orchestrator: a run on an outline that sent a form whose boxes couldn't be read ends before anybody's asked to approve it")
    func unreadForm() async throws {
        let ran = try await FakeFormHold.$isUnreadable.withValue(true) { try await Self.run(Hand.invoice, Hand.invoiced, keeps: [], record: [:], on: Self.listed, inside: MaskedRunTests.Going()) }
        #expect(ran.report.contains("FAIL stopped early: 2 forms went whose boxes couldn't be read") && ran.approved == 0 && ran.beside.isEmpty && ran.submitted == 0 && ran.committed == nil, "\(ran.beside)\n\(ran.report)")
    }

    @Test("Orchestrator: on an outline no agent's press commits the run to anything: the site signals its last page as it's served, no agent is asked for a step after that, and the button there is pressed only on the person's yes", arguments: [true, false])
    func noPressCommits(_ declines: Bool) async throws {
        // Both stand-ins press the last button of every page they're shown.
        let ran = try await Self.run(Hand.invoice, Hand.invoiced, keeps: Set(Hand.invoiced.dropFirst().map(\.label)), record: [:], on: Hand.invoices, inside: MaskedRunTests.Going(), declines: declines)
        #expect(ran.forms.count == 2 && ran.inside > 0 && ran.record.finished?.end == .lastPage && ran.report.contains("all after the outside agent's gate had shut and none after the signal"), "\(ran.report)")
        #expect(ran.submitted == (declines ? 0 : 1) && (ran.committed == nil) == declines && ran.approved == (declines ? 0 : 1), "\(ran.report)")
        #expect(ran.record.forms.map { $0.unapproved.isEmpty && $0.made.count == (declines ? 0 : 1) } == true, "\(String(describing: ran.record.forms))")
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
        let all = try Self.moves(by: "Hour"), second = try Self.moves(by: "Day").suffix(Self.onTheSecond)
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

    @Test("Orchestrator: the agent inside is told what came out of a form it sent, by the site's question, so it doesn't write that again; the outside one never is, and no report has the question")
    func whatCameOut() async throws {
        let aside = "I can't do stairs since my operation", answers = ["work": "Layout", "by": "Day", "many": "3", "due": "14", "note": aside, "copy": "Post"], site = Self.longer
        let all = KitMoves.moves(try KitWalk.steps(site, target: KitTarget(item: "wickersby-dental", answers: answers), on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), host: site.host)
        // The second form's, with that line, and the last one's: an answer and the button.
        let then = Array(all.suffix(Self.onTheSecond + 3 + 2)), picks = Self.picks.merging(["Copy sent by": BoxPick(words: "by post", answer: 1)]) { $1 }
        let ran = try await Self.run(Self.ask + " " + aside + ". Send my copy by post.", keeps: ["Charged by the"], picks: picks, record: [:], on: site, first: all, then: then), says = RunHold.cameOut + "\u{201C}Note\u{201D}"
        #expect(ran.forms.count == 3 && ran.held.map { $0.boxes.map(\.act) }.dropFirst().first == ["right", "right", "taken out"], "\(ran.held)\n\(ran.report)")
        #expect(ran.home.last?.contains(RunHold.afterEach + " " + says) == true && !ran.outside.contains { $0.contains(RunHold.cameOut) })
        #expect(ran.report.contains(RunHold.cameOut + "…") && !ran.report.contains("\u{201C}Note\u{201D}"), "\(ran.report)")
        #expect(ran.committed == Self.all + ["Copy sent by: Post"] && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.committed ?? [])\n\(AgentRunTests.unexpected(ran.report))")
    }

    // MARK: What nobody said on an outline

    static let few = "Invoice Wickersby Dental for layout, by the day.", fewer = Array(Hand.invoiced.dropLast())

    @Test("Orchestrator: on an outline too, what a form needs and nobody said is asked on the card, once the outside agent's part has ended, and the run goes on with the answer to the end")
    func aCardOnAnOutline() async throws {
        let ran = try await Self.run(Self.few, Self.fewer, keeps: Set(Self.fewer.dropFirst().map(\.label)), picks: Self.known, record: ["due": "14"], on: Self.numbered, inside: MaskedRunTests.Going())
        #expect(ran.committed == ["Client: Wickersby Dental", "What is it for: Layout", "Charged by the: Day", "\(Self.grace): 14 days"] && ran.approved == 1, "\(ran.committed ?? [])\n\(ran.report)")
        #expect(ran.cards.map(\.questions) == [1] && ran.cards.map(\.known) == [1] && ran.report.contains("1 form on the outline needed what nobody had said: 1 answered"), "\(ran.cards)\n\(ran.report)")
        #expect(!ran.outside.contains { $0.contains("14") } && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        // The site's last page says it, so the sheet needn't.
        #expect(ran.beside.last?.map(\.entered) == nil)
    }

    @Test("Orchestrator: without their answer the run on an outline ends for what it needs, as before: nothing goes and nothing's approved; and with nobody to ask, too")
    func noCardOnAnOutline() async throws {
        let ran = try await Self.run(Self.few, Self.fewer, keeps: Set(Self.fewer.dropFirst().map(\.label)), picks: Self.known, record: [:], on: Self.numbered, inside: MaskedRunTests.Going())
        #expect(ran.committed == nil && ran.approved == 0 && ran.cards.map(\.known) == [0] && ran.forms.count == 1 && ran.record.stop == .numberMissing, "\(ran.cards) \(ran.forms.count) \(String(describing: ran.record.stop))\n\(ran.report)")
        #expect(ran.report.contains("1 form on the outline needed what nobody had said: 1 not answered"), "\(ran.report)")
    }

    @Test("Orchestrator: an outside agent told all that was said goes on to the box nobody spoke of; its part ends there, and only then is somebody asked")
    func notYet() async throws {
        let ran = try await Self.run(Self.few, Self.fewer, keeps: [], picks: Self.known, record: ["due": "14"], on: Self.numbered, inside: MaskedRunTests.Going())
        #expect(ran.committed?.last == "\(Self.grace): 14 days" && ran.cards.map(\.known) == [1] && ran.record.finished != nil, "\(ran.committed ?? []) \(ran.cards)\n\(ran.report)")
        #expect(!ran.outside.isEmpty && !ran.outside.contains { $0.contains("14") } && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    @Test("The report says how often one inside typed on an outline only where one went on")
    func whoTyped() {
        for goesOn in [false, true] {
            let run = RoomCheck(out: FileManager.default.temporaryDirectory, tag: "test", host: "loom.threshold.test"), typing = TypedAtHome(RunHoldTests.home()) { true }
            typing.goesOn = goesOn
            typing.report(run)
            #expect(run.report.contains { $0.contains("typed at home on the outline: 0 times") } == goesOn && run.report.count == (goesOn ? 1 : 0), "\(run.report)")
        }
    }

    @Test("While the outside agent's part goes on nothing home knows goes in on an outline, and nobody's asked")
    func notWhileItLooks() async throws {
        typealias Hold = RunHoldTests
        let page = PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [PageElement(kind: .field(.number), text: Hold.people.question, structure: PageStructure(control: "number", required: true, form: 0))])
        let open = OutlineHandlers.OpenBoxes([.init(Hold.people.question)], of: 0, on: page)
        for (picks, by) in [([:], OutlineHandlers.Decider.person), ([Hold.people.question: BoxPick(words: "6 people")], .localLayer)] {
            var isOver = false
            let person = Hold.Person([4]), typing = TypedAtHome(Hold.asking(person, picks)) { isOver }
            #expect(try await typing.answers(to: open, on: page) == nil)
            #expect(person.asked.isEmpty && typing.cards.isEmpty && typing.beside(nil) == nil)
            isOver = true
            #expect(try await typing.answers(to: open, on: page)?.map(\.by) == [by])
        }
    }

    @Test("Orchestrator: what the ask says already isn't asked: home's reader gives the box its answer, as on a held form, and nobody sees a card")
    func whatTheAskSays() async throws {
        let ran = try await Self.run(Hand.invoice, Hand.invoiced, keeps: Set(Hand.invoiced.dropFirst().map(\.label)), picks: Self.known.merging([Self.grace: BoxPick(words: "14 days")]) { $1 }, record: ["due": "30"], on: Self.numbered, inside: MaskedRunTests.Going())
        #expect(ran.committed == ["Client: Wickersby Dental", "What is it for: Layout", "Charged by the: Day", "\(Self.grace): 14 days"] && ran.cards.isEmpty, "\(ran.committed ?? []) \(ran.cards)\n\(ran.report)")
        #expect(!ran.report.contains("on the outline needed") && !ran.outside.contains { $0.contains("14") } && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    static func asking(_ person: RunHoldTests.Person?, _ picks: [String: BoxPick] = [:]) -> TypedAtHome {
        var home = RunHoldTests.home(picks)
        home.person = person
        return TypedAtHome(home) { true }
    }

    @Test("The card on an outline is the held form's: a list's answers and short numbers, three at most, each by a question that reads like no other on the form, and never beside a code or a card. Its answers are on the approval sheet as the person's")
    func whatACardAsks() async throws {
        typealias Hold = RunHoldTests
        typealias Boxes = OutlineHandlers.OpenBoxes
        func page(_ labels: [String], token: String = "") -> PageRead {
            PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [PageElement(kind: .heading(level: 1), text: "Ask us")] + labels.map {
                PageElement(kind: .field(.number), text: $0, structure: PageStructure(autocomplete: [token], control: "number", required: true, form: 0))
            })
        }
        func asked(_ boxes: [Boxes.Box], _ labels: [String], token: String = "", _ person: Hold.Person?) async throws -> (answers: [Boxes.Answer]?, card: BoxCard?, lines: SheetLines?) {
            let typing = Self.asking(person), page = page(labels, token: token), answers = try await typing.answers(to: Boxes(boxes, of: 0, on: page), on: page)
            #expect(answers?.allSatisfy { $0.by == .person } != false)
            return (answers?.map(\.answer), typing.cards.last, typing.beside(nil))
        }
        let person = Hold.Person([4]), one = try await asked([.init("How many")], ["How many", "Loom"], person)
        #expect(one.answers == [.words("4")] && one.card == .answered && person.asked == [[.init("How many", .number)]] && person.sites == ["loom.threshold.test"])
        #expect(one.lines?.entered == [SheetLines.Entered("How many", "4", .said)])
        for (boxes, labels, token, card) in [([.init("How many")], ["How many", "How  many"], "", .unclear), ([.init("Loom")], ["How many"], "", .unclear), ([.init("How many")], ["How many"], "one-time-code", .code), ([.init("How many")], ["How many"], "cc-csc", .code),
                                             ((0..<4).map { .init("\($0)") }, (0..<4).map { "\($0)" }, "", .tooMany)] as [([Boxes.Box], [String], String, BoxCard)] {
            let person = Hold.Person([1, 1, 1, 1]), its = try await asked(boxes, labels, token: token, person)
            #expect(its.answers == nil && its.card == card && person.asked.isEmpty && its.lines == nil, "\(labels) \(String(describing: its.card))")
        }
        for (person, card) in [(Hold.Person(), .unanswered), (Hold.Person([1000]), .unanswered), (Hold.Person([1, 2]), .unanswered), (nil, .nobody)] as [(Hold.Person?, BoxCard)] {
            let its = try await asked([.init("How many")], ["How many"], person)
            #expect(its.answers == nil && its.card == card && its.lines == nil, "\(String(describing: its.card))")
        }
        // A list's answer is on the sheet in the site's words.
        let typing = Self.asking(Hold.Person([1])), option = PageElement(kind: .option, text: "South room", structure: PageStructure(form: 0, group: 1, legend: "Which room")), room = PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [option])
        #expect(try await typing.answers(to: Boxes([.init("Which room", options: ["South room", "North room"])], of: 0, on: room), on: room)?.map(\.answer) == [.option(1)] && typing.beside(nil)?.entered == [SheetLines.Entered("Which room", "North room", .said)])
    }

    @Test("Home's reader answers first: what the ask or a note of this errand says goes in unasked, and the card has the rest alone. A note that waits for the person, and what the reader can't read, is on the card")
    func homeFirst() async throws {
        typealias Hold = RunHoldTests
        typealias Boxes = OutlineHandlers.OpenBoxes
        let rooms = ["South room", "North room"], labels = ["How many people", "Loom number", "Which room"]
        let elements = labels.prefix(2).map { PageElement(kind: .field(.number), text: $0, structure: PageStructure(control: "number", required: true, form: 0)) }
            + rooms.map { PageElement(kind: .option, text: $0, structure: PageStructure(required: true, form: 0, group: 1, legend: labels[2])) }
        let page = PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [PageElement(kind: .heading(level: 1), text: "Ask us")] + elements), open = Boxes([.init(labels[0]), .init(labels[1]), .init(labels[2], options: rooms)], of: 0, on: page)
        let picks = [labels[0]: BoxPick(words: "6 people"), labels[2]: BoxPick(words: "in the north room", answer: 1)]
        let person = Hold.Person([12]), typing = Self.asking(person, picks), given = try await typing.answers(to: open, on: page)
        #expect(given?.map(\.answer) == [.words("6"), .words("12"), .option(1)] && given?.map(\.by) == [.localLayer, .person, .localLayer], "\(String(describing: given))")
        #expect(person.asked.map { $0.map(\.question) } == [[labels[1]]] && typing.cards == [.answered])
        #expect(typing.beside(nil)?.entered == [SheetLines.Entered(labels[0], "6", .said), SheetLines.Entered(labels[1], "12", .said), SheetLines.Entered(labels[2], rooms[1], .said)], "\(String(describing: typing.beside(nil)))")
        // Without the person's part nothing goes, nor is on the sheet.
        let silent = Self.asking(Hold.Person(), picks)
        #expect(try await silent.answers(to: open, on: page) == nil && silent.beside(nil) == nil && silent.cards == [.unanswered])
        // All of it answered: no card.
        let one = Boxes([.init(labels[0])], of: 0, on: page), nobody = Hold.Person([1]), known = Self.asking(nobody, picks)
        #expect(try await known.answers(to: one, on: page)?.map(\.answer) == [.words("6")] && nobody.asked.isEmpty && known.cards.isEmpty)
        // A note: this errand's goes in, as the site needs the box; any other waits, and so the person's asked.
        for (errands, asks) in [([0], false), ([], true)] as [(Set<Int>, Bool)] {
            var home = Hold.home([labels[0]: BoxPick(words: "for 8 people", note: 1)])
            home.asked.notes.append("My group is for 8 people.")
            let person = Hold.Person([5])
            (home.errands, home.person) = (errands.isEmpty ? [] : [1], person)
            let given = try await TypedAtHome(home) { true }.answers(to: one, on: page)
            #expect(given?.map(\.answer) == [.words(asks ? "5" : "8")] && person.asked.isEmpty != asks, "\(String(describing: given))")
        }
        // The reader fails: the person has all of it.
        var home = Hold.home()
        let picker = Hold.Asked(picks), each = Hold.Person([1, 2, 0])
        picker.fails = true
        (home.picker, home.person) = (picker, each)
        #expect(try await TypedAtHome(home) { true }.answers(to: open, on: page)?.map(\.answer) == [.words("1"), .words("2"), .option(0)] && each.asked.first?.count == 3)
        #expect(picker.asks.first?.page == "Ask us" && picker.asks.first?.shown.contains(labels[2]) == false && picker.asks.first?.shown.contains(rooms[0]) == true)
    }

    @Test("What an agent inside types stays out of a number box the site needs, or that has the site's own preset: the person gives theirs, once, and it goes in again where the agent tries again. A box the site can do without is left")
    func theirNumber() async throws {
        typealias Hold = RunHoldTests
        func box(_ holds: String, required: Bool = true, _ kind: OutlineFieldKind = .number, control: String = "number") -> PageElement {
            PageElement(kind: .field(kind), text: "How many", value: .text(holds), structure: PageStructure(control: control, required: required, form: 0))
        }
        func page(_ box: PageElement) -> PageRead { PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [box]) }
        for its in [box(""), box("1"), box("1", required: false)] {
            let person = Hold.Person([4]), typing = Self.asking(person)
            for typed in ["46", "47"] {
                let given = try await typing.reads(typed, its, on: page(its))
                #expect(given?.words == "4" && given?.by == .person && person.asked.count == 1, "\(String(describing: given))")
            }
            #expect(typing.beside(nil)?.entered == [SheetLines.Entered("How many", "4", .said)] && typing.keptOut == 2)
            await #expect(throws: OutlineHandlers.Stop.self) { _ = try await Self.asking(Hold.Person()).reads("46", its, on: page(its)) }
        }
        for its in [box("", required: false), box("", .text, control: "text"), box("", control: "search"), box("", control: "tel")] {
            let person = Hold.Person([4])
            #expect(try await Self.asking(person).reads("46", its, on: page(its)) == nil && person.asked.isEmpty, "\(its.structure)")
        }
        // Nobody to ask: a page with nothing in the box says so itself.
        #expect(try await Self.asking(nil).reads("46", box(""), on: page(box(""))) == nil)
    }

    // MARK: A box on an outline

    @Test("What an agent inside types on an outline goes in where home's reader gives that box the same, gives way to what it gives, or stays out: a detail, a note in a box the site can do without, and where the reader fails")
    func typedOnAnOutline() async throws {
        typealias Hold = RunHoldTests
        let aside = "I don't mind when", note = BoxPick(words: "the Harrisville one", note: 0)
        func typed(_ words: String, _ pick: BoxPick?, _ kind: OutlineFieldKind = .text, control: String = "text", required: Bool = false, apart: Bool = false, autocomplete: [String] = [], fails: Bool = false, waits: Bool = false) async throws -> String? {
            let picker = Hold.Asked(pick.map { ["Note": $0] } ?? [:])
            picker.fails = fails
            var home = Hold.home()
            home.picker = picker
            if waits { home.errands = [] }
            let box = PageElement(kind: .field(kind), text: "Note", structure: PageStructure(autocomplete: autocomplete, control: control, required: required, apart: apart))
            let typing = TypedAtHome(home) { true }, page = PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [PageElement(kind: .heading(level: 1), text: "Ask us"), box])
            let given = try await typing.reads(words, box, on: page), its = given?.words, isSearch = apart || control == "search"
            #expect(given == nil || given?.by == .localLayer)
            let lines = typing.beside(nil)?.entered
            #expect(lines == (its == nil || isSearch ? nil : [SheetLines.Entered("Note", its ?? "", pick?.stretches.contains { $0.note != nil } == true ? .note : .said)]))
            #expect((typing.right, typing.gaveWay, typing.keptOut) == (its == words ? 1 : 0, its != nil && its != words ? 1 : 0, its == nil ? 1 : 0))
            #expect(picker.asks.allSatisfy { $0.page == "Ask us" && $0.shown == "Ask us\nNote" })
            return its
        }
        #expect(try await typed(aside, nil) == nil)
        #expect(try await typed(aside, BoxPick(words: aside)) == aside)
        #expect(try await typed("whenever", BoxPick(words: aside)) == aside)
        #expect(try await typed(aside, BoxPick(words: aside), fails: true) == nil)
        #expect(try await typed("6", BoxPick(words: "6 people"), .number, control: "number") == "6")
        #expect(try await typed("6", BoxPick(words: "6 people")) == "6", "a box of words that takes a number")
        #expect(try await typed("5", BoxPick(words: "6 people"), .number, control: "number") == "6")
        // What the outside agent was told says nothing for this one, but in a search.
        #expect(try await typed("in the north room", nil) == nil)
        for (control, apart) in [("search", false), ("text", true)] {
            #expect(try await typed("in the north room", nil, control: control, apart: apart) == "in the north room")
            #expect(try await typed(aside, nil, control: control, apart: apart) == nil)
            #expect(try await typed(aside, BoxPick(words: aside), control: control, apart: apart) == aside)
            #expect(try await typed("whenever", BoxPick(words: aside), control: control, apart: apart) == nil, "nothing is filled in there")
        }
        #expect(try await typed("the Harrisville one", note) == nil)
        #expect(try await typed("the Harrisville one", note, required: true) == "the Harrisville one")
        #expect(try await typed("the Harrisville one", note, required: true, waits: true) == nil, "a note that waits for the person's yes")
        #expect(try await typed(aside, BoxPick(words: aside), control: "email") == nil)
        #expect(try await typed(aside, BoxPick(words: aside), autocomplete: ["name"]) == nil)
        // A box filled twice has one line, and two boxes have two.
        var home = Hold.home()
        home.picker = Hold.Asked(["Note": BoxPick(words: aside), "Note to us": BoxPick(words: "6 people")])
        let boxes = ["Note", "Note to us"].map { PageElement(kind: .field(.text), text: $0, structure: PageStructure(control: "text")) }, page = PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: boxes)
        let typing = TypedAtHome(home) { true }
        for (words, box) in [("whenever", 0), (aside, 0), ("6 people", 1)] { _ = try await typing.reads(words, boxes[box], on: page) }
        #expect(typing.beside(nil)?.entered == [SheetLines.Entered("Note", aside, .said), SheetLines.Entered("Note to us", "6 people", .said)])
    }

    @Test("Where what an agent inside types on an outline stays out and the site's own preset stands in the box, the run ends: its form would send that for an answer. Not in a search or a detail's box, nor over what home let in or the outside agent was told")
    func presetOnAnOutline() async throws {
        typealias Hold = RunHoldTests
        func box(_ holds: String?, _ kind: OutlineFieldKind = .number, control: String = "number", required: Bool = true, apart: Bool = false) -> PageElement {
            PageElement(kind: .field(kind), text: "Note", value: holds.map(PageElement.Value.text) ?? PageElement.Value.none, structure: PageStructure(control: control, required: required, apart: apart))
        }
        func reads(_ typed: String, _ box: PageElement, by typing: TypedAtHome? = nil) async throws -> String? {
            let page = PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [box])
            return try await (typing ?? TypedAtHome(Hold.home()) { true }).reads(typed, box, on: page)?.words
        }
        for (its, missing) in [(box("1"), .count), (box("1", required: false), .count), (box("As before", .text, control: "text"), nil)] as [(PageElement, OutlineHandlers.Kind?)] {
            await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer nobody gave", missing: missing), "\(its.structure)") { _ = try await reads("46", its) }
        }
        for its in [box(nil), box(" "), box("1", control: "search"), box("1", apart: true), box("1", .text, control: "tel"), box("in the north room", .text, control: "text")] {
            #expect(try await reads("46", its) == nil, "\(its)")
        }
        // What home let in stands there now, as the page writes it, and then the agent tries another.
        let picker = Hold.Asked(["Note": BoxPick(words: "6 people")])
        var home = Hold.home()
        home.picker = picker
        let going = TypedAtHome(home) { true }
        #expect(try await reads("6", box("1"), by: going) == "6")
        picker.fails = true
        #expect(try await reads("46", box("6.00"), by: going) == nil)
        await #expect(throws: OutlineHandlers.Stop.self) { _ = try await reads("46", box("1"), by: going) }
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
        // An amount's record may have a point: a whole one is given as the person would type it, and one they can't type isn't given.
        for (record, typed) in [("25.00", 25), ("280.0", 280), ("0", 0), ("25.50", nil), ("25.", nil), (".00", nil), ("1,250", nil), ("1250.00", nil), ("-5", nil), ("25.00 a day", nil), ("", nil)] as [(String, Int?)] {
            let its = ScenarioPerson(KitTarget(item: "wickersby-dental", answers: ["by": "Day", "due": record]), on: Self.site, folder: folder)
            #expect(try await its.answers(to: [due], of: Self.site.host).answers == typed.map { [$0] }, "\(record)")
            // The card says how many numbers the person gave, which only one that went back whole did.
            #expect(try await its.answers(to: [by, due], of: Self.site.host).answers == typed.map { [1, $0] } && its.cards.map(\.numbers) == (typed == nil ? [0, 0] : [1, 1]), "\(record)")
        }
        #expect(try await said(by) == [1] && person.cards.last?.numbers == 0, "a list's answer is no number")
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
