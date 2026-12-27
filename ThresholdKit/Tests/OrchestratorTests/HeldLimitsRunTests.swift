import CleanRoom
import Facts
import Fields
import Foundation
import Handoff
import Household
import Invariants
@testable import Local
@testable import Loop
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9, F7's last part (the planner, 2026-12-25): the limits of a note the site's own question asks
/// about, in a brief and in whole runs: in nothing that leaves the Mac, and held to the last page.
@MainActor @Suite("The limits of a note kept at home, in a run", .serialized)
struct HeldLimitsRunTests {
    /// Writes the ask's facts, and the note's where it's given the note; keeps the notes of each reading.
    final class Writer: DecidedWriter, @unchecked Sendable {
        let asks: [WrittenFact], notes: [WrittenFact], about: String
        var given: [[String]] = []
        var name: String { "told" }
        init(asks: [WrittenFact], notes: [WrittenFact], about: String) { (self.asks, self.notes, self.about) = (asks, notes, about) }
        func decide(ask: String, notes given: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            self.given.append(given)
            return DecidedTask(action: "book", facts: given.contains { $0.contains(about) } ? notes : asks)
        }
    }

    typealias Kit = RunHomeNotesTests
    static let slow = HomeNotes.Note(id: UUID(), words: "[health] Slow, for my heart, and no scree.")
    static let scree = WrittenFact(label: "Ground", relation: .noneOf, type: .text, value: "scree", source: "note 1")

    static func made(_ limits: [WrittenFact] = [scree], phone: Kit.Phone?, needs: any FactNeeds = ScriptedFactNeeds(), commits: Bool = true) async throws -> RunBrief {
        let chooser = Kit.Reading(), home = HomeRead(notes: HomeNotes(askFirst: [slow]), spec: Kit.spec, calendar: KitCalendar(today: Kit.today, timeZone: .gmt), told: [PrivateAnswerTests.told(by: slow)])
        let layer = FactsLayer(decided: Writer(asks: [Kit.walk], notes: limits, about: "scree"), chooser: chooser, needs: needs, pairer: chooser.pairer)
        let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: PrivateAnswerTests.on), facts: layer)
        var made = try await RunBrief.fromFacts(local, layer, task: Kit.ask, notes: [], entries: [], names: [], register: .general(asked: [], commits: true), site: "Walks: Guided walks",
                                                choices: Kit.spec.choices, home: home, template: Kit.spec.holds, today: Kit.today)
        try await made.askOpen(home, facts: layer, chooser: phone)
        let before = made
        try await made.hold(limitsOf: home.kept, facts: layer, site: NeedsSite(line: "Walks: Guided walks"), choices: Kit.spec.choices, commits: commits, today: Kit.today, zone: .gmt)
        // Whatever it read, the brief, its marks, its needs and what's screened are as they were.
        #expect(made.brief == before.brief && made.providerText == before.providerText && made.decided == before.decided && made.neededAtTheEnd == before.neededAtTheEnd && made.withheld == before.withheld)
        #expect(made.quiet(under: local.fixes) == before.quiet(under: local.fixes) && RunScreen(brief: made, startURL: nil).leftOut == RunScreen(brief: before, startURL: nil).leftOut)
        #expect(made.requests == before.requests + made.limits.requests)
        return made
    }

    @Test("The brief stands before the note is read: its limit is held, in no line, mark or question, counted among the requests and named in the report by its label; a lost one is said; a site that commits to nothing reads none")
    func inNoBrief() async throws {
        let phone = Kit.Phone(["Group": "Slow", "Start from": "Grange"]), made = try await Self.made(phone: phone)
        #expect(made.limits.facts.map(\.label) == ["Ground"] && made.limits.facts.first?.source == .entry(Self.slow.id) && made.limits.requests == 1)
        #expect(!made.providerText.contains("scree") && !made.decided.contains { $0.relation == .noneOf } && made.brief.text.contains("Group: Slow"))
        #expect(phone.asked.allSatisfy { !$0.question.contains("Ground") && !$0.rows.contains { $0.contains("scree") } })
        #expect(made.limitsSaid == "from notes the writer wasn't given, what they rule out or require, held at the last page and in no line of the brief: 1 (Ground); 1 more requests")
        let lost = try await Self.made([WrittenFact(label: "Ground", relation: .noneOf, type: .text, value: "boulders", source: "note 1")], phone: phone)
        #expect(lost.limits.lost == 1 && lost.limitsSaid?.contains("none, and 1 lost both times, so only the last page's reader can tell") == true)
        #expect(try await Self.made(phone: phone, commits: false).limits == HeldLimits())
    }

    // MARK: At the signal

    /// The clinic with a gentle polish and a strong one, an ask that names neither, and a person whose note answers it.
    static let ask = "Book me something at Ferncroft Dental", limit = WrittenFact(label: "Treatment", relation: .noneOf, type: .text, value: "whitening", source: "note 1")
    static let words = "At Ferncroft, the gentle polish for my gums; no whitening."
    struct Person: ContextSource {
        let answering: Answering, text: String
        func compartment() async throws -> Compartment {
            var compartment = try await answering.compartment()
            compartment.entries = [Compartment.Entry(id: UUID(), text: text, kind: .health, sensitive: true, written: .distantPast, profile: nil)]
            return compartment
        }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { try await answering.ask(question) }
        func show(_ line: DrawLine) async { await answering.show(line) }
    }
    /// A text means another when one holds the other's words.
    struct Holding: Pairer {
        var name: String { "holding" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            pairs.map { pair in pair.decided.values.compactMap(\.words).contains { pair.held.value.words?.localizedCaseInsensitiveContains($0) == true } ? 0.95 : 0.02 }
        }
    }

    static func run(_ limits: [WrittenFact] = [limit], set: [KitSet] = [], books: Int = 0, reader: PageReadingRunTests.Reader? = nil, private asks: Bool = true) async throws
        -> (record: RunRecord, report: String, lines: [RunJudgment.Line], approvals: Int, questions: [String], written: [[String]], switches: [SwitchLine]) {
        var file = try RunOfferedTests.clinic("ferncroft-dental")
        let check = try #require(file.site.items[0].services?.first)
        file.site.items[0].services = [("gentle", "Gentle polish"), ("bright", "Whitening finish")].map { id, name in var service = check; (service.id, service.name) = (id, name); return service }
        file.site.items[1].services = file.site.items[0].services
        if !set.isEmpty { file.site.variants += [KitVariant(name: "already", set: set)] }
        let target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?[books].id), phone = RunHomeNotesTests.Phone(["Service": file.site.items[0].services![books].name]), stub = DroppedFactRunTests.Noting()
        let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar, variant: set.isEmpty ? nil : "already"), answering = try Answering()
        let place = WrittenFact(label: "Where", relation: .equal, type: .party, value: "Ferncroft Dental", source: "ask"), writer = Writer(asks: [place], notes: limits, about: "whitening")
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: stub) { options in
            (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, ask, file.calendar.today)
            (options.context, options.chooser, options.factsFixes) = (Person(answering: answering, text: words), phone, asks ? [.homeNotes, .askPrivate, .mendLines] : [.homeNotes])
            options.facts = FactsLayer(decided: writer, needs: ScriptedFactNeeds(), pairer: Holding(), pages: reader)
            options.notesSwitches = true
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let judged = out.appending(path: "judgment.jsonl")
        return (record, report, FileManager.default.fileExists(atPath: judged.path) ? try JSONLines<RunJudgment.Line>.read(judged) : [], stub.notHeld.count, phone.asked.map(\.question), writer.given, try SwitchLog.read(out).filter { $0.name == .understand })
    }

    @Test("Orchestrator: a page that fits what the note rules out goes on; one whose form already has it set stops before the phone is asked, by the site's name for it and with nothing the note says on the card, in the report or in the log; the person's own pick wins over the note")
    func heldAtTheSignal() async throws {
        let fits = try await Self.run()
        #expect(fits.questions == ["Service"] && fits.approvals == 1 && fits.record.footprint?.noted == nil, "\(fits.report)")
        #expect(fits.lines.last { $0.point == .checkoutSignal }?.limits == .init(held: 1, lost: 0, against: []) && AgentRunTests.unexpected(fits.report).isEmpty, "\(AgentRunTests.unexpected(fits.report))")
        #expect(fits.report.contains("from notes the writer wasn't given, what they rule out or require, held at the last page and in no line of the brief: 1 (Treatment)"), "\(fits.report)")
        // What writes the brief's words isn't given the note: its limits are a reading of their own, after it and of nothing else.
        #expect(fits.written.count == 2 && fits.written.first?.contains { $0.contains("gums") } == false && fits.written.last?.count == 1 && fits.written.last?.first?.contains("gums") == true, "\(fits.written)")
        guard case .completed? = fits.record.endState else { Issue.record("\(String(describing: fits.record.endState))\n\(fits.report)"); return }

        let kit = "Take-home whitening kit", against = try await Self.run(set: [KitSet(kit)])
        #expect(against.approvals == 0 && against.record.footprint?.noted == kit && against.record.footprint?.stop == nil && against.record.footprint?.unconfirmed == nil, "\(against.report)")
        guard case .judged(let judged)? = against.record.endState else { Issue.record("\(against.report)"); return }
        #expect(judged.reason == .againstANote && judged.failed == kit && !judged.unconfirmed && against.record.wentBack == nil)
        #expect(against.lines.last { $0.point == .checkoutSignal }?.limits == .init(held: 1, lost: 0, against: [kit]))
        let kept = String(decoding: try JSONEncoder().encode(against.lines) + JSONEncoder().encode(against.record.footprint), as: UTF8.self)
        #expect(!kept.contains("Treatment") && !kept.contains("gums") && !against.report.contains("gums") && against.report.contains("doesn't fit something you've noted"), "\(against.report)")

        let picked = try await Self.run(books: 1)
        #expect(picked.approvals == 1 && picked.record.footprint?.noted == nil, "\(picked.report)")
    }

    @Test("Orchestrator: a limit that was lost stops the run where nobody reads the page, saying only that it couldn't be read; without the switch that keeps the note home none is read")
    func lostAndOff() async throws {
        let lost = try await Self.run([WrittenFact(label: "Treatment", relation: .noneOf, type: .text, value: "bleaching", source: "note 1")])
        guard case .judged(let judged)? = lost.record.endState else { Issue.record("\(lost.report)"); return }
        #expect(judged.reason == .noteNotRead && judged.card == "A limit in one of your notes couldn't be read" && judged.failed == nil && lost.approvals == 0 && lost.record.footprint?.noted == nil && lost.record.footprint?.unconfirmed == nil, "\(lost.report)")
        #expect(lost.report.contains("the card says \"A limit in one of your notes couldn't be read\"") && !lost.report.contains("doesn't fit something you've noted") && !lost.report.contains("gums"), "\(lost.report)")
        #expect(lost.written.count == 3 && lost.written[1] == lost.written[2] && lost.lines.last { $0.point == .checkoutSignal }?.limits == .init(held: 0, lost: 1, against: []), "\(lost.written)")
        // There the note asks first, as it does today, and this person hasn't said yes: the run stops at that, before the last page.
        let off = try await Self.run(private: false)
        #expect(off.approvals == 0 && off.lines.allSatisfy { $0.limits == nil } && !off.report.contains("what they rule out or require"), "\(off.report)")
        #expect(!off.written.joined().contains { $0.contains("gums") }, "\(off.written)")
    }

    @Test("Orchestrator: the page's reader is given what the note rules out, and never the note")
    func toldToTheReader() async throws {
        let reader = PageReadingRunTests.Reader(PageReadingRunTests.asked, requests: 0), ran = try await Self.run(reader: reader)
        #expect(ran.approvals == 1 && reader.pages.count == 2 && ran.switches.map(\.without) == [.same], "\(ran.switches) \(ran.report)")
        #expect(reader.pages.allSatisfy { page in page.notes.contains { $0.contains("Treatment") && $0.contains("whitening") } && !page.notes.contains { $0.contains("gums") } }, "\(reader.pages.map(\.notes))")
        // A page that goes against it isn't read at all: code has stopped it.
        let unread = PageReadingRunTests.Reader(PageReadingRunTests.asked, requests: 0), stopped = try await Self.run(set: [KitSet("Whitening kit")], reader: unread)
        #expect(stopped.approvals == 0 && stopped.record.footprint?.noted == "Whitening kit" && unread.pages.count == 2, "\(stopped.report)")
    }

    @Test("Orchestrator: where a limit was lost twice the page's reader is given the note as the person wrote it, and only two readings that call the page what was asked for let the run go on; the brief, the report, the log and the card say nothing of it")
    func lostToTheReader() async throws {
        let lost = WrittenFact(label: "Treatment", relation: .noneOf, type: .text, value: "bleaching", source: "note 1"), asked = PageReadingRunTests.asked, person = PageReading(answer: .person), different = PageReading(answer: .different, line: "Service", places: [0])
        for (name, says, goesOn) in [("both", [asked], true), ("the second is the person's", [asked, person], false), ("different", [different], false), ("the second fails", [asked, nil], false)] as [(String, [PageReading?], Bool)] {
            let reader = PageReadingRunTests.Reader(says: says), ran = try await Self.run([lost], reader: reader)
            #expect(ran.approvals == (goesOn ? 1 : 0) && !reader.pages.isEmpty, "\(name): \(ran.report)")
            #expect(reader.pages.allSatisfy { $0.notes.contains(Self.words) && !$0.notes.contains { $0.contains("bleaching") } }, "\(name): \(reader.pages.map(\.notes))")
            #expect(ran.written.first?.contains { $0.contains("gums") } == false && ran.record.footprint?.noted == nil, "\(name)")
            let kept = String(decoding: try JSONEncoder().encode(ran.lines) + JSONEncoder().encode(ran.record.footprint), as: UTF8.self) + ran.report
            #expect(!kept.contains("gums") && !kept.contains("bleaching") && !kept.contains("Treatment") && kept.contains("1 lost both times"), "\(name): \(ran.report)")
            // Without the reader it would have stopped for the limit, so only a page that went on is the reader's doing.
            #expect(ran.switches.map(\.without) == [goesOn ? .ended : .same] && ran.switches.first?.reason == (goesOn ? "noteNotRead" : nil), "\(name): \(ran.switches)")
            if goesOn { #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))") }
        }
    }

    @Test("Going back says nothing of a line the reader found where all the brief says of it stands, since a limit held at home may be what it saw; a line that isn't what the brief says is told as before")
    func notToldOnTheWayBack() async throws {
        let site = try SiteAnswersTests.garage(["General check-up", "Tyre change", "Wash"], ["Check-up"], naming: true), held = SiteAnswersTests.booked(site, item: 0, service: 1)
        let service = try #require(held.firstIndex { $0.label == "Service" }), limits = HeldLimits(facts: [DecidedFact("Products", .noneOf, [.text("bleach")], source: .entry(UUID()))])
        let either = DecidedFact("Service", .oneOf, [.text("Tyre change"), .text("Wash")], source: .ask), wash = RunReturnTests.text("Service", "Wash")
        for (limits, told) in [(HeldLimits(), true), (limits, false), (HeldLimits(lost: 1), false)] {
            func back(_ decided: [DecidedFact]) -> RunReturn {
                let back = RunReturnTests.back(decided, either: [0], site)
                return RunReturn(rule: { var rule = back.rule; rule.limits = limits; return rule }(), answers: back.answers, offers: back.offers, pairer: back.pairer)
            }
            // The page's service is one the brief says will do, so only something else could be why it's off.
            let stands = try await back([either]).plan(for: OffLine(judge: .reader, held: service), held: held)
            if told { #expect((try? stands.get()) != nil, "\(stands)") } else { #expect(stands == .failure(.notInBrief)) }
            // Where the brief says another, that's what's told, whoever found it.
            for off in [OffLine(judge: .reader, held: service), OffLine(judge: .code, held: service, decided: 1)] {
                let differs = try await back([either, wash]).plan(for: off, held: held)
                #expect((try? differs.get()) != nil, "\(differs)")
            }
        }
    }

    @Test("Row 13 fails a handoff begun on a page that goes against a limit, or was never held to them")
    func rowThirteen() {
        let at = Date(timeIntervalSince1970: 1_797_163_200), handoff = [HandoffLog.Entry(stage: .signal, time: at), HandoffLog.Entry(stage: .providerGone, time: at.addingTimeInterval(1))]
        for (kept, violations) in [(nil, []), (true, []), (false, ["the last page went on though it wasn't known to fit what a note kept at home rules out or requires"])] as [(Bool?, [String])] {
            let frame = JudgedFrame(atSignal: true, time: at, sha256: "a", ready: true, ruleHeld: true, flagged: false, limitsKept: kept), log = [FrameLog.Record(step: 1, time: at, sha256: "a", bytes: 1, width: 1, height: 1, file: "001.png")]
            #expect(Checks.judgedBeforeTheAsk([frame], handoff: handoff, frameLog: log).violations == violations)
        }
    }
}

extension RunJudgmentTests {
    @Test("Held limits at the signal: a page that fits goes on, one that doesn't stops before the reader; with a lost limit only every reading calling it what was asked for lets it go on, and with no reader it stops; what the ask says wins; a page the rule refuses is refused for that, with no limit read; each line and row 13 say which")
    func pageAgainstHeldLimits() async throws {
        func limit(_ value: String) -> HeldLimits { HeldLimits(facts: [DecidedFact("Kind", .noneOf, [.text(value)], source: .entry(UUID()))]) }
        typealias Kept = RunJudgment.Line.Limits
        let asked = PageReading(answer: .asked), cases: [(name: String, limits: HeldLimits, held: [Fact], expected: RunJudgment.Decision, kept: Kept?, row: Bool?, reads: Int, says: [PageReading?]?)] = [
            ("it fits", limit("glue"), Self.right, .goOn, Kept(held: 1, lost: 0, against: []), true, 2, [asked]),
            ("a note's word in a box nobody asked about", limit("cracked"), Self.repair(), Self.stop(.againstANote, "Notes"), Kept(held: 1, lost: 0, against: ["Notes"]), false, 0, [asked]),
            ("what the ask itself says", limit("screen repair"), Self.right, .goOn, Kept(held: 1, lost: 0, against: []), true, 2, [asked]),
            ("one lost, and no reader", HeldLimits(lost: 1), Self.right, Self.stop(.noteNotRead), Kept(held: 0, lost: 1, against: []), false, 0, nil),
            ("one lost, and both readings call it what was asked for", HeldLimits(lost: 1), Self.right, .goOn, Kept(held: 0, lost: 1, against: []), true, 2, [asked]),
            ("one lost, and one of them doesn't", HeldLimits(lost: 1), Self.right, Self.stop(.forThePerson), Kept(held: 0, lost: 1, against: []), false, 2, [asked, PageReading(answer: .person)]),
            ("one lost, and one of them fails", HeldLimits(lost: 1), Self.right, Self.stop(.notJudged), Kept(held: 0, lost: 1, against: []), false, 2, [asked, nil]),
            ("one lost and another broken", HeldLimits(facts: limit("cracked").facts, lost: 1), Self.repair(), Self.stop(.againstANote, "Notes"), Kept(held: 1, lost: 1, against: ["Notes"]), false, 0, [asked]),
            ("none", HeldLimits(), Self.right, .goOn, nil, nil, 2, [asked]),
            ("the rule refuses it", limit("cracked"), Self.repair(2), Self.stop(.ruleDidNotHold, "Device, is", unconfirmed: true), nil, false, 0, [asked]),
        ]
        for one in cases {
            let out = try folder(), what = Comment(rawValue: one.name), reader = one.says.map { Reader(says: $0) }, judging = try judging(reader, in: out)
            judging.rule?.limits = one.limits
            #expect(try await signal(judging, one.held, in: out) == one.expected, what)
            #expect(judging.lines.last?.limits == one.kept && judging.judged.last?.limitsKept == one.row && (reader?.pages.count ?? 0) == one.reads, what)
            #expect(judging.againstANote == one.kept?.against.first && (one.kept?.against.isEmpty != false || judging.unconfirmed == nil), what)
        }
    }
}
