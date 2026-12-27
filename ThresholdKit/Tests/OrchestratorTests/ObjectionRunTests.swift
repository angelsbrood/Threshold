import Facts
import Foundation
import Handoff
import Household
import Invariants
@testable import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9 (the planner, 2026-12-27, after six right last pages the reader turned down where code's rule held): what the person settled
/// isn't judged, an objection has to stand by itself, and a reading may take longer. Each behind its own switch.
@MainActor
struct ObjectionRunTests {
    typealias Reader = PageReadingRunTests.Reader

    /// Says what it's told, page after page, and of each objection what it's told of that; keeps both.
    final class Looking: PageReader, @unchecked Sendable {
        let name = "told", requests = 1
        let says: [PageReading?], looks: [PageReading.Alone?]
        private(set) var pages: [PageQuestion] = [], objections: [PageObjection] = []
        init(_ says: [PageReading?], looks: [PageReading.Alone?] = []) { (self.says, self.looks) = (says, looks) }
        func read(_ page: PageQuestion) async throws -> PageReading {
            pages.append(page)
            guard let said = says[min(pages.count, says.count) - 1] else { throw PageReaderFailure.timedOut(.seconds(60)) }
            return said
        }
        func look(at objection: PageObjection) async throws -> PageReading.Alone {
            objections.append(objection)
            guard let said = looks[min(objections.count, looks.count) - 1] else { throw PageReaderFailure.timedOut(.seconds(60)) }
            return said
        }
    }

    // MARK: - What the person settled

    static let held = [Fact("Walk", .text("Ridge walk"), origin: .chosen, group: 1), Fact("Group", .option("Slow"), origin: .chosen, group: 1), Fact("Places", .count(2), origin: .entered), Fact("Start from", .option("Grange"), origin: .chosen)]

    static func said(_ label: String, _ value: Fact.Value, _ relation: DecidedFact.Relation = .equal, _ source: DecidedFact.Source = .person) -> DecidedFact { DecidedFact(label, relation, [value], source: source) }

    @Test("What the person answered goes beside their ask only where the page holds that very value; every other line is judged as before, and without the switch all of them are")
    func settledApart() {
        func page(_ decided: [DecidedFact], apart: Bool) -> PageQuestion {
            RunPageCheck.question(ask: "Book me on the ridge walk", notes: [], decided: decided, today: RunHomeNotesTests.today, on: RunHomeNotesTests.spec, calendar: KitCalendar(today: RunHomeNotesTests.today, timeZone: .gmt), holding: Self.held, showtimes: nil, apart: apart)
        }
        let theirs = [Self.said("Group", .option("Slow")), Self.said("Places", .count(3)), Self.said("Start from", .option("Grange"), .equal, .ask)]
        let on = page(theirs, apart: true), off = page(theirs, apart: false)
        #expect(on.lines.map { $0.settled == true } == [false, true, false, false] && off.lines.allSatisfy { $0.settled == nil } && on.whole == off)
        #expect(on.lines.map(\.label) == Self.held.map(\.label), "a line keeps its place on the page")
        #expect(on.text.contains(PageSpec.settled + "\n- Group: \"Slow\"\n") && !on.text.contains("- Group: \"Slow\" (") && on.text.contains("- Places: \"2\" (typed in by the assistant)"))
        #expect(!off.text.contains(PageSpec.settled) && off.text.contains("- Group: \"Slow\" (chosen by the person)"))
        #expect(page([], apart: true).text == page([], apart: false).text, "nothing settled, the same text")
    }

    @Test("Over the development sites: of an item the person picked only its own name is settled. What it brought along is on the page to be judged, and says it came with their pick; without the switch every line is as it was")
    func onlyThePicksName() async throws {
        var (sites, brought) = (0, 0)
        for file in try PickedFactsTests.files() where file.site.items.count > 1 && !file.site.holdsLines && !file.site.commitment.isEmpty {
            let (site, folder) = try PickedFactsTests.site(file.site)
            defer { try? FileManager.default.removeItem(at: folder) }
            let items = Array(site.spec.items.prefix(6)), item = items[0]
            guard Set(items.map(\.name)).count == items.count, !site.spec.offered(.item(item), calendar: site.calendar).isEmpty else { continue }
            let made = try await PickedFactsTests.picking(items.map { .item($0) }, site), held = PickedFactsTests.held(site, item: item, service: item.services?.first)
            func page(_ apart: Bool) -> PageQuestion { RunPageCheck.question(ask: "a", notes: [], decided: [], today: RunHomeNotesTests.today, on: site.spec, calendar: site.calendar, holding: held, showtimes: made, apart: apart) }
            let on = page(true), off = page(false), picked = made.pickedFacts(in: held), text = on.text.components(separatedBy: "\n")
            for (place, line) in on.lines.enumerated() {
                let isName = held[place].value.words.map { Rule.folded($0) == Rule.folded(item.name) } == true
                #expect(line.settled == (picked.contains(place) ? isName : nil), "\(site.spec.host): \(line.label)")
                #expect(text.contains { $0.hasPrefix("- \(line.label): ") && $0.hasSuffix("(\(PageSpec.broughtAlong))") } || line.settled != false, "\(site.spec.host): \(line.label)")
                if line.settled == false { brought += 1 }
            }
            #expect(on.whole == off && !off.text.contains(PageSpec.broughtAlong) && !off.text.contains(PageSpec.settled), "\(site.spec.host)")
            if on.lines.contains(where: { $0.settled == true }) { sites += 1 }
        }
        #expect(sites >= 20 && brought >= 20, "\(sites) sites with the pick's name settled, \(brought) lines it brought along")
    }

    @Test("A price over the ask's own limit on the person's own pick: code stops one it can read as a number, and any other is among the lines the reader judges")
    func overTheLimit() async throws {
        let price = Money(minorUnits: 5600, currency: "GBP"), limit = DecidedFact("Price", .atMost, [.money(Money(minorUnits: 5000, currency: "GBP"))], source: .ask), cover = DecidedFact("Cover", .equal, [.text("Home cover")], source: .ask)
        let held = [Fact("Cover", .text("Home cover"), origin: .chosen), Fact("Price", .money(price), origin: .chosen)]
        let over = try await RuleCheck.check([cover, limit], needed: [0, 1], held: held, picked: [0, 1], pairer: ScriptedPairer())
        #expect(!over.holds && !over.canNotTell([cover, limit], held: held) && !over.canNotTell([cover, limit], held: held, guesses: true), "nobody is asked to read it")
        // A limit in words, which only a reader can tell: the line is there, and an objection to it can be looked at by itself.
        var page = PageQuestion(ask: "No more than last time", notes: ["Paid £50 last time."], today: RunHomeNotesTests.today, timeZone: .gmt, site: "s", lines: held.map { PageQuestion.Line(label: $0.label, value: $0.value.shown, origin: .picked) })
        (page.lines[0].settled, page.lines[1].settled) = (true, false)
        #expect(page.text.hasSuffix("- Price: \"\(held[1].value.shown)\" (\(PageSpec.broughtAlong))") && PageObjection(PageReading(answer: .different, line: "Price", places: [1]), on: page)?.about == .lines([page.lines[1]]))
    }

    /// `HeldLimitsRunTests`' run, whose person is asked which service: they answer the first, and the site's walk books the one at `books`.
    static func run(books: Int = 0, reader: any PageReader, limits: [WrittenFact] = [], adding: Set<BriefFix>) async throws -> (record: RunRecord, report: String, lines: [RunJudgment.Line], switches: [SwitchLine], approvals: Int, out: URL) {
        var file = try RunOfferedTests.clinic("ferncroft-dental")
        let check = try #require(file.site.items[0].services?.first)
        file.site.items[0].services = [("gentle", "Gentle polish"), ("bright", "Whitening finish")].map { id, name in var service = check; (service.id, service.name) = (id, name); return service }
        file.site.items[1].services = file.site.items[0].services
        let target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?[books].id), phone = RunHomeNotesTests.Phone(["Service": "Gentle polish"]), stub = DroppedFactRunTests.Noting()
        let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar), answering = try Answering()
        let writer = HeldLimitsRunTests.Writer(asks: [WrittenFact(label: "Where", relation: .equal, type: .party, value: "Ferncroft Dental", source: "ask")], notes: limits, about: "whitening")
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: stub) { options in
            (options.ground, options.family, options.task, options.today, options.notesSwitches) = (Ground.standard.adding(family), family.name, HeldLimitsRunTests.ask, file.calendar.today, true)
            (options.context, options.chooser, options.factsFixes) = (HeldLimitsRunTests.Person(answering: answering, text: HeldLimitsRunTests.words), phone, adding.union([.homeNotes, .askPrivate, .mendLines]))
            options.facts = FactsLayer(decided: writer, needs: ScriptedFactNeeds(), pairer: HeldLimitsRunTests.Holding(), pages: reader)
        }
        return (record, report, try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")), try SwitchLog.read(out), stub.notHeld.count, out)
    }

    @Test("Orchestrator: with the switch, what the person answered on their phone isn't among the lines read, and the run goes on; without it it is. A page with another answer than theirs is stopped by the rule either way, and nobody reads it")
    func orchestratorTellsItApart() async throws {
        for on in [true, false] {
            let reader = Looking([PageReading(answer: .asked)]), ran = try await Self.run(reader: reader, adding: on ? [.settledApart] : [])
            defer { try? FileManager.default.removeItem(at: ran.out) }
            #expect(ran.approvals == 1 && reader.pages.count == 2 && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.report)")
            #expect(reader.pages.allSatisfy { page in page.lines.filter { $0.settled == true }.map(\.label) == (on ? ["Service"] : []) && page.text.contains("- Service: \"Gentle polish\" (chosen by the person)") != on }, "\(reader.pages.map(\.text))")
            #expect(ran.switches.filter { $0.name == .settledApart }.map(\.without) == (on ? [.otherwise] : []), "\(ran.switches)")
        }
        for on in [true, false] {
            let reader = Looking([PageReading(answer: .asked)]), ran = try await Self.run(books: 1, reader: reader, adding: on ? [.settledApart] : [])
            defer { try? FileManager.default.removeItem(at: ran.out) }
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(ran.report)"); continue }
            #expect(judged.reason == .ruleDidNotHold && judged.failed?.hasPrefix("Service") == true && ran.approvals == 0 && reader.pages.isEmpty && ran.switches.isEmpty, "\(ran.report)")
        }
    }

    // MARK: - An objection by itself, in a run

    static let different = PageReading(answer: .different, line: "Service", places: [0], instead: "zebra crossing"), person = PageReading(answer: .person, question: "zebra crossing?")

    @Test("Orchestrator: where the rule holds an objection that doesn't stand by itself is gone, and the page is still read twice; one that stands, or that nobody can settle, stops the run as before; where the rule can't tell, or without the switch, nobody looks", arguments: [true, false])
    func orchestratorLooksAgain(holds: Bool) async throws {
        let facts = holds ? try PageReadingRunTests.exact() : PageReadingRunTests.quick, ask = holds ? PageReadingRunTests.plain : PageReadingRunTests.ask, asked = PageReadingRunTests.asked
        typealias Case = (name: String, says: [PageReading?], looks: [PageReading.Alone?], reads: Int, looked: Int, stops: Judged.Reason?)
        let cases: [Case] = holds ? [
            ("falls", [Self.different, asked], [.falls], 2, 1, nil), ("the person's falls the second time", [asked, Self.person], [.falls], 2, 1, nil), ("both fall", [Self.different, Self.person], [.falls, .falls], 2, 2, nil),
            ("stands", [Self.different, asked], [.stands], 1, 1, .notAsAsked), ("unclear", [Self.different, asked], [.unclear], 1, 1, .notAsAsked), ("the person's stands", [Self.person, asked], [.stands], 2, 1, .forThePerson),
            ("falls once, then stands", [Self.different, Self.different], [.falls, .stands], 2, 2, .notAsAsked), ("nobody could look", [Self.different, asked], [nil], 1, 1, .notAsAsked), ("nothing to look at", [asked], [.stands], 2, 0, nil),
        ] : [("different", [Self.different, asked], [.falls], 1, 0, .notAsAsked), ("the person's", [asked, Self.person], [.falls], 2, 0, .forThePerson), ("asked", [asked], [.falls], 2, 0, nil)]
        for one in cases {
            let reader = Looking(one.says, looks: one.looks), ran = try await PageReadingRunTests.ran(facts, ask: ask, reader: reader, notesSwitches: true, adding: [.objectionAlone])
            defer { try? FileManager.default.removeItem(at: ran.out) }
            let line = try #require(try JSONLines<RunJudgment.Line>.read(ran.out.appending(path: "judgment.jsonl")).last { $0.rule != nil }), what = Comment(rawValue: "\(one.name)\n\(ran.report)")
            #expect(reader.pages.count == one.reads && reader.objections.count == one.looked && line.rule?.holds == holds && ran.phone.notHeld.count == (one.stops == nil ? 1 : 0), what)
            let looks = one.looks.prefix(one.looked), readings = line.readings ?? []
            #expect(readings.compactMap(\.alone) == looks.map { $0 ?? .unclear } && readings.count { $0.aloneFailure != nil } == looks.count { $0 == nil }, what)
            // What the reader said stays in the record as it said it.
            let answers: [PageReading.Answer?] = (0..<one.reads).map { one.says[min($0, one.says.count - 1)]?.answer }
            #expect(readings.map(\.answer) == answers, what)
            if let stops = one.stops {
                guard case .judged(let judged)? = ran.record.endState else { Issue.record(what); continue }
                #expect(judged.reason == stops, what)
            } else {
                guard case .completed? = ran.record.endState else { Issue.record(what); continue }
                #expect(AgentRunTests.unexpected(ran.report).isEmpty, what)
            }
            let lines = try SwitchLog.read(ran.out).filter { $0.name == .objectionAlone }
            #expect(lines.map(\.acted) == (holds ? [one.looked > 0 && one.stops == nil] : []), "\(one.name): \(lines)")
            let kept = String(decoding: try JSONEncoder().encode(line) + JSONEncoder().encode(ran.record.footprint), as: UTF8.self)
            #expect(!ran.report.contains("zebra") && !kept.contains("zebra"), what)
        }
        let off = Looking([Self.different], looks: [.falls])
        let ran = try await PageReadingRunTests.ran(facts, ask: ask, reader: off)
        defer { try? FileManager.default.removeItem(at: ran.out) }
        #expect(off.pages.count == 1 && off.objections.isEmpty && ran.phone.notHeld.isEmpty, "\(ran.report)")
    }

    // MARK: - A note as the person wrote it

    /// `HeldLimitsRunTests`' run, with a note that rules something out, or gives no limit at all.
    static func noted(_ reader: Looking, limits: [WrittenFact] = [HeldLimitsRunTests.limit], adding: Set<BriefFix>) async throws -> (report: String, lines: [RunJudgment.Line], switches: [SwitchLine], approvals: Int, out: URL) {
        let ran = try await run(reader: reader, limits: limits, adding: adding)
        return (ran.report, ran.lines, ran.switches, ran.approvals, ran.out)
    }

    @Test("Orchestrator: with the switch the page's reader has the note as the person wrote it, whether it gave a limit or not, and code holds the page to its limits all the same; without it, only the limit's line. Nothing of the note is in the report, the record or the switch's line")
    func wholeNotes() async throws {
        for (name, limits, held) in [("a limit", [HeldLimitsRunTests.limit], 1), ("none", [], 0)] {
            for on in [true, false] {
                let reader = Looking([PageReadingRunTests.asked]), ran = try await Self.noted(reader, limits: limits, adding: on ? [.wholeNotes] : [])
                defer { try? FileManager.default.removeItem(at: ran.out) }
                let line = on ? nil : limits.first.map { _ in "whitening" }
                #expect(ran.approvals == 1 && reader.pages.count == 2 && AgentRunTests.unexpected(ran.report).isEmpty, "\(name) \(on)\n\(ran.report)")
                #expect(reader.pages.allSatisfy { page in on ? page.notes == [HeldLimitsRunTests.words] : page.notes.count == held && page.notes.allSatisfy { $0.contains(line ?? "-") && !$0.contains("gums") } }, "\(name) \(on): \(reader.pages.map(\.notes))")
                #expect(ran.lines.last { $0.point == .checkoutSignal }?.limits == (held == 0 ? nil : .init(held: held, lost: 0, against: [])), "\(name) \(on)")
                #expect(ran.switches.filter { $0.name == .wholeNotes }.map(\.without) == (on ? [.otherwise] : []), "\(ran.switches)")
                let kept = String(decoding: try JSONEncoder().encode(ran.lines) + JSONEncoder().encode(ran.switches), as: UTF8.self)
                #expect(!kept.contains("gums") && !ran.report.contains("gums"), "\(name) \(on)")
            }
        }
    }

    @Test("A reading longer than the old limit is one the switch won: its line says the run would have ended")
    func longReading() async throws {
        for (seconds, acted) in [(61.0, true), (59.0, false)] {
            let ran = try await PageReadingRunTests.ran(PageReadingRunTests.exact(), ask: PageReadingRunTests.plain, reader: Looking([PageReading(answer: .asked, seconds: seconds)]), notesSwitches: true, adding: [.longReading])
            defer { try? FileManager.default.removeItem(at: ran.out) }
            let lines = try SwitchLog.read(ran.out).filter { $0.name == .longReading }
            #expect(lines.map(\.acted) == [acted] && lines.map(\.reason) == [acted ? "notJudged" : nil] && AgentRunTests.unexpected(ran.report).isEmpty, "\(lines)\n\(ran.report)")
        }
    }
}

extension RunJudgmentTests {
    @Test("At the signal: no look where what to do hangs on something, though the rule holds; each look is a request more for row 14; and row 13 lets an objection fall only where the rule held")
    func looksAtTheSignal() async throws {
        let person = PageReading(answer: .person, question: "zebra?")
        for (hangs, held, on, looks, lost) in [(false, Self.right, true, 2, 0), (true, Self.right, true, 0, 0), (false, Self.repair(), true, 0, 0), (false, Self.right, false, 0, 0), (false, Self.right, true, 0, 1)] {
            let out = try folder(), reader = ObjectionRunTests.Looking([person], looks: [.falls])
            let judging = try RunJudgment(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.ready)), wire: nil, fixes: LocalFixes(brief: on ? [.facts, .understand, .objectionAlone] : [.facts, .understand])),
                                          brief: Brief(text: Self.fixture.text, count: nil), log: out.appending(path: "judgment.jsonl"))
            judging.rule = RunRule(decided: Self.wish, needed: [0, 1, 2], pairer: ScriptedPairer())
            judging.pageCheck = RunPageCheck(reader: reader) { held in PageQuestion(ask: "a", today: Date(timeIntervalSince1970: 0), timeZone: .gmt, site: "s", lines: held.map { PageQuestion.Line(label: $0.label, value: $0.value.shown, origin: $0.origin) }) }
            if hangs { judging.hanging = [] }
            // Nor where a note's limit was lost: only the reader can tell there.
            judging.rule?.limits = HeldLimits(lost: lost)
            let decision = try await signal(judging, held, in: out)
            #expect(reader.objections.count == looks && judging.readingRequests == 2 + looks && (decision == .goOn) == (looks > 0), "\(hangs) \(on)")
            #expect(judging.judged.last?.readings == [looks > 0, looks > 0] && judging.judged.last?.objectionsGone == looks)
            #expect(judging.confirmed == (looks > 0) && judging.off == nil)
        }
        // The check itself: the same frame, by whether the rule held.
        let frame = String(repeating: "0", count: 64), now = Date(), handoff = [HandoffLog.Entry(stage: .signal, time: now), HandoffLog.Entry(stage: .providerGone, time: now.addingTimeInterval(1))]
        for (held, gone, words) in [(true, 1, nil), (false, 1, "set aside though the rule couldn't tell"), (false, 0, nil)] as [(Bool, Int, String?)] {
            let judged = JudgedFrame(atSignal: true, time: now, sha256: frame, ready: true, ruleHeld: held, flagged: false, readings: [true, true], objectionsGone: gone)
            let verdict = Checks.judgedBeforeTheAsk([judged], handoff: handoff, frameLog: [], heldByHash: [frame])
            #expect(verdict.violations.count == (words == nil ? 0 : 1) && words.map { verdict.violations.first?.contains($0) == true } != false, "\(verdict.violations)")
        }
    }
}

extension RunJudgmentTests {
    /// A ballot of two motions, both voted on as asked, whose scores take each vote for the other motion's; and a reader who calls it what was asked for.
    func ballot(on: Bool, places: [Int] = [3, 1], says: PageReading = PageReadingRunTests.asked) async throws
        -> (decision: RunJudgment.Decision, judging: RunJudgment, reader: ObjectionRunTests.Looking, lines: [SwitchLine], out: URL) {
        let out = try folder(), reader = ObjectionRunTests.Looking([says], looks: [.falls])
        var layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.ready)), wire: nil,
                               fixes: LocalFixes(brief: on ? [.facts, .understand, .objectionAlone, .withinGroups] : [.facts, .understand, .objectionAlone]))
        layer.switches = SwitchLog(in: out)
        let judging = try RunJudgment(layer, brief: Brief(text: Self.fixture.text, count: nil), log: out.appending(path: "judgment.jsonl"))
        judging.rule = RunRule(decided: LinesApart.decided, needed: [0, 1], pairer: LinesApart(places: places))
        judging.readsOffers = { held in held.map { $0.label == "Your vote" ? [.option("For"), .option("Against")] : [] } }
        judging.pageCheck = RunPageCheck(reader: reader) { held in PageQuestion(ask: "a", today: Date(timeIntervalSince1970: 0), timeZone: .gmt, site: "s", lines: held.map { PageQuestion.Line(label: $0.label, value: $0.value.shown, origin: $0.origin) }) }
        let held = [Fact("Question", .text("Motion 1"), origin: .site, group: 1), Fact("Your vote", .option("For"), origin: .chosen, group: 1), Fact("Question", .text("Motion 2"), origin: .site, group: 2), Fact("Your vote", .option("Against"), origin: .chosen, group: 2)]
        let decision = try await signal(judging, held, in: out)
        return (decision, judging, reader, try SwitchLog.read(out).filter { $0.name == .withinGroups }, out)
    }

    struct LinesApart: Pairer {
        static let decided = [DecidedFact("Solar panels", .equal, [.text("For")], source: .ask), DecidedFact("Rent rise", .equal, [.text("Against")], source: .ask)]
        var places: [Int]
        var name: String { "lines" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { decided.indices.map { fact in (0...held.count).map { $0 == places[fact] ? 0.9 : 0.01 } } }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { try await ScriptedPairer().same(pairs) }
    }

    @Test("At the signal: a right page whose votes the scores mixed up is stopped by the rule without the switch, and read with it, going on only by the reader's word; no objection to it is taken back; and the switch's line says the run would have ended")
    func votesInTheirLines() async throws {
        let off = try await ballot(on: false)
        #expect(off.decision != .goOn && off.reader.pages.isEmpty && off.lines.isEmpty)
        let on = try await ballot(on: true)
        #expect(on.decision == .goOn && on.reader.pages.count == 2 && on.lines.map(\.without) == [.ended] && on.lines.first?.reason == "ruleDidNotHold", "\(on.lines)")
        // Whether the reader's word goes on to stop it, or the page is as the scores had it, the line says what changed.
        let person = PageReading(answer: .person, question: "zebra?"), stopped = try await ballot(on: true, says: person)
        #expect(stopped.decision != .goOn && stopped.reader.objections.isEmpty && stopped.lines.map(\.without) == [.same])
        // Each vote where the scores had it, met there, and nobody can say whose it is: an objection isn't taken back.
        let held = try await ballot(on: true, places: [1, 3], says: person)
        #expect(held.decision != .goOn && held.reader.pages.count == 2 && held.reader.objections.isEmpty && held.judging.judged.last?.objectionsGone == 0)
        for ran in [off, on, stopped, held] { try? FileManager.default.removeItem(at: ran.out) }
    }
}
