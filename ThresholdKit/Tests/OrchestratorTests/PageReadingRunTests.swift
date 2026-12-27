import CleanRoom
import Facts
import Fields
import Foundation
import Handoff
import Household
import Invariants
@testable import Local
import MockKit
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// Milestone 9 (the person, 2026-12-24: "It needs to understand"): the reader's place in a run. Every last
/// page code finds nothing wrong with is read twice beside the whole ask, and only what both call asked goes on.
@MainActor
struct PageReadingRunTests {
    /// Says what it's told, reading after reading and the last of it from then on, or fails, and keeps what it was given.
    final class Reader: PageReader {
        let name = "told"
        let requests: Int
        let says: [PageReading?]
        let given = Mutex<[PageQuestion]>([])
        init(_ says: PageReading?..., requests: Int = 1) { (self.says, self.requests) = (says, requests) }
        init(says: [PageReading?]) { (self.says, requests) = (says, 0) }
        func read(_ page: PageQuestion) async throws -> PageReading {
            let nth = given.withLock { $0.append(page); return $0.count - 1 }
            guard let said = says[min(nth, says.count - 1)] else { throw PageReaderFailure.timedOut(.seconds(60)) }
            return said
        }
        var pages: [PageQuestion] { given.withLock { $0 } }
    }

    static let asked = PageReading(answer: .asked)

    // MARK: - What the reader is given

    static let spec = RunHomeNotesTests.spec

    @Test("The reader gets every line the commitment holds, in its order: a line naming an item with the site's other items, a choice with its other answers, the rest as they are, and what the person answered")
    func given() {
        let held = [Fact("Walk", .text("Ridge walk"), origin: .chosen, group: 1), Fact("Group", .option("Slow"), origin: .chosen, group: 1), Fact("Start from", .option("Grange"), origin: .chosen)]
        let decided = [DecidedFact("Walk", .equal, [.text("ridge walk")], source: .ask), DecidedFact("Group", .equal, [.option("Slow")], source: .person)]
        let page = RunPageCheck.question(ask: "Book me on the ridge walk", notes: ["[note] a"], decided: decided, today: RunHomeNotesTests.today, on: Self.spec, calendar: KitCalendar(today: RunHomeNotesTests.today, timeZone: .gmt), holding: held, showtimes: nil)
        #expect(page.ask == "Book me on the ridge walk" && page.notes == ["[note] a"] && page.answered == ["Group: Slow"] && page.site == "Walks" && page.timeZone == .gmt)
        #expect(page.lines.map(\.label) == ["Walk", "Group", "Start from"] && page.lines.map(\.value) == ["Ridge walk", "Slow", "Grange"])
        // The group is what the person answered before the start, whoever's hand entered it.
        #expect(page.lines.map(\.origin) == [.chosen, .picked, .chosen])
        #expect(page.lines.map { $0.others.map(\.value) } == [["Shore walk"], ["Steady"], ["Keswick"]])
    }

    @Test("A line is said to be the person's only where it holds, by code, their own answer to that very question, in the one line of its label; nothing else of the page's text changes")
    func theirOwnAnswers() throws {
        func decided(_ label: String, _ value: Fact.Value, _ relation: DecidedFact.Relation = .equal, _ source: DecidedFact.Source = .person) -> DecidedFact { DecidedFact(label, relation, [value], source: source) }
        let day = CalendarDay("2026-12-10")!, slow = decided("Group", .option("Slow"))
        let held = [Fact("Walk", .text("Ridge walk"), origin: .chosen, group: 1), Fact("Group", .option("Slow"), origin: .chosen, group: 1), Fact("Places", .count(2), origin: .entered), Fact("Day", .date(day), origin: .entered),
                    Fact("Leader", .text("Ana Ruiz"), origin: .chosen), Fact("Start from", .option("Grange"), origin: .site), Fact("Name", .text("Wren"), origin: .released)]
        let theirs: [(String, DecidedFact, Set<Int>)] = [
            ("an option", slow, [1]), ("a label in other letters", decided("GROUP", .text("slow")), [1]), ("a count", decided("Places", .count(2)), [2]), ("a day", decided("Day", .date(day)), [3]), ("who it's with", decided("Leader", .party("Ana Ruiz")), [4]),
            ("another answer than the page's", decided("Group", .option("Steady")), []), ("another count", decided("Places", .count(3)), []), ("an answer to another question", decided("Pace", .option("Slow")), []),
            ("the ask's own word", decided("Group", .option("Slow"), .equal, .ask), []), ("what a grant gave", decided("Day", .date(day), .equal, .granted), []), ("a note's", decided("Group", .option("Slow"), .equal, .entry(UUID())), []),
            ("a limit", decided("Places", .count(2), .atMost), []), ("what they ruled out", decided("Group", .option("Steady"), .noneOf), []),
            ("a line of the site's own", decided("Start from", .option("Grange")), []), ("their own detail", decided("Name", .text("Wren")), []),
        ]
        for (what, fact, places) in theirs { #expect(RunPageCheck.answered([fact], in: held) == places, "\(what)") }
        // Two walks of one party: which group they answered for can't be told.
        #expect(RunPageCheck.answered([slow], in: held + [Fact("Walk", .text("Shore walk"), origin: .chosen, group: 2), Fact("Group", .option("Slow"), origin: .chosen, group: 2)]).isEmpty)
        func text(_ decided: [DecidedFact]) -> [String] {
            RunPageCheck.question(ask: "Book me on the ridge walk", notes: [], decided: decided, today: RunHomeNotesTests.today, on: Self.spec, calendar: KitCalendar(today: RunHomeNotesTests.today, timeZone: .gmt), holding: held, showtimes: nil).text.components(separatedBy: "\n")
        }
        let plain = text([]), answered = text([slow]), said = ["", "What the person answered when asked:", "- Group: Slow"]
        #expect(answered.filter { !plain.contains($0) } == said.dropFirst() + ["- Group: \"Slow\" (chosen by the person)"] && plain.filter { !answered.contains($0) } == ["- Group: \"Slow\" (chosen by the assistant)"])
        #expect(text([decided("Group", .option("Slow"), .equal, .ask)]) == plain && !plain.contains { $0.contains("by the person") })
    }

    @Test("Orchestrator: what the person answered before the start stands on the reader's page as theirs, and every other line as whoever's it is")
    func orchestratorTellsWhoAnswered() async throws {
        let reader = Reader(Self.asked, requests: 0), ran = try await HeldLimitsRunTests.run(reader: reader)
        #expect(ran.questions == ["Service"] && ran.approvals == 1 && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.report)")
        #expect(reader.pages.count == 2 && reader.pages.allSatisfy { page in page.lines.filter { $0.origin == .picked }.map(\.label) == ["Service"] && page.answered.contains { $0.hasPrefix("Service: ") } }, "\(reader.pages.map(\.lines))")
        #expect(reader.pages.allSatisfy { $0.lines.contains { $0.origin == .chosen || $0.origin == .entered } })
    }

    @Test("The reader's notes are the person's own words, an occasion as itself; a note with no entry of the vault's stays as it is")
    func notes() {
        let pace = Compartment.Entry(id: UUID(), text: "A slow pace, always.", kind: .preference, sensitive: false, written: RunHomeNotesTests.today, profile: nil)
        let party = Compartment.Entry(id: UUID(), text: "Ros turns 60 on 12 December.", kind: .occasion, sensitive: false, written: RunHomeNotesTests.today, profile: nil)
        let compartment = Compartment(entries: [party, pace], profiles: [], defaultProfile: UUID())
        #expect(RunPageCheck.plain(["[preference] A slow pace, always.", "[occasion] Needed within 3 days."], entries: [pace.id, party.id], of: compartment) == [pace.text, party.text])
        #expect(RunPageCheck.plain(["Free on Friday"], entries: [], of: compartment) == ["Free on Friday"] && RunPageCheck.plain(["a"], entries: [UUID()], of: compartment) == ["a"])
    }

    // MARK: - A whole run

    static let clinic = "ferncroft-dental"

    /// A scripted run at a made-up clinic, its ask decided as `facts`, with `reader` (nil: the switch is off),
    /// on a last page whose form already has `set`; `oneTime`, the clinic has a single time open.
    static func run(_ facts: [WrittenFact], ask: String, reader: (any PageReader)?, set: [KitSet] = [], oneTime: Bool = false) async throws -> (record: RunRecord, report: String, lines: [RunJudgment.Line], asked: Int, marked: [[String]]) {
        let (record, report, out, phone) = try await ran(facts, ask: ask, reader: reader, set: set, oneTime: oneTime)
        defer { try? FileManager.default.removeItem(at: out) }
        return (record, report, try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")), phone.notHeld.count, phone.undecided)
    }

    /// The same, with its folder left for the caller to read and remove; `notesSwitches`, its switches write their lines.
    static func ran(_ facts: [WrittenFact], ask: String, reader: (any PageReader)?, set: [KitSet] = [], oneTime: Bool = false, notesSwitches: Bool = false, adding: Set<BriefFix> = [], pairer: any Pairer = ScriptedPairer()) async throws -> (record: RunRecord, report: String, out: URL, phone: DroppedFactRunTests.Noting) {
        var file = try RunOfferedTests.clinic(clinic)
        if oneTime {
            let day = try #require(Calendar(identifier: .gregorian).dateComponents(in: file.calendar.timeZone, from: file.calendar.day(1)).weekday)
            for place in file.site.items.indices { file.site.items[place].hours = KitHours(days: [day], opens: "10:00", closes: "10:01", span: 7, takenOneIn: 0) }
        }
        if !set.isEmpty { file.site.variants += [KitVariant(name: "already", set: set)] }
        let target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?.first?.id)
        let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar, variant: set.isEmpty ? nil : "already")
        let phone = DroppedFactRunTests.Noting()
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: phone) { options in
            (options.ground, options.family, options.task, options.today, options.notesSwitches) = (Ground.standard.adding(family), family.name, ask, file.calendar.today, notesSwitches)
            options.factsFixes = adding
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book a check-up", facts: facts)]), needs: ScriptedFactNeeds(), pairer: pairer, pages: reader)
        }
        return (record, report, out, phone)
    }

    static let ask = "Book me something quick for my teeth at Ferncroft Dental"
    /// The service in words the stand-in's pairing calls other than the page's, so the rule can't tell.
    static let quick = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "something quick for my teeth", source: "ask")]
    static let plain = "Book me a check-up at Ferncroft Dental"
    /// In the page's own words, so the rule holds.
    static func exact() throws -> [WrittenFact] {
        let item = try RunOfferedTests.clinic(clinic).site.items[0]
        return [WrittenFact(label: "Service", relation: .equal, type: .text, value: try #require(item.services?.first).name, source: "ask"), WrittenFact(label: "Where", relation: .equal, type: .party, value: item.name, source: "ask")]
    }

    @Test("Orchestrator: a page the rule holds and one it can't tell about are each read twice, and go on to the phone only when both readings call them asked; one that says different, leaves it to the person or fails stops the run before any ask, by its own reason", arguments: [true, false])
    func orchestratorAsksTheReader(holds: Bool) async throws {
        let ask = holds ? Self.plain : Self.ask, facts = holds ? try Self.exact() : Self.quick, asked = Self.asked
        let different = PageReading(answer: .different, line: "Service", places: [0], instead: "zebra crossing"), person = PageReading(answer: .person, question: "zebra crossing?")
        let cases: [(name: String, reader: Reader, reads: Int, stops: Judged.Reason?)] = [
            ("asked twice", Reader(asked, asked, requests: 0), 2, nil), ("different", Reader(different, asked, requests: 0), 1, .notAsAsked), ("different the second time", Reader(asked, different, requests: 0), 2, .notAsAsked),
            ("the person's", Reader(person, asked, requests: 0), 2, .forThePerson), ("the person's the second time", Reader(asked, person, requests: 0), 2, .forThePerson),
            ("different after the person's", Reader(person, different, requests: 0), 2, .notAsAsked),
            ("not read", Reader(nil, requests: 0), 1, .notJudged), ("not read the second time", Reader(asked, nil, requests: 0), 2, .notJudged),
        ]
        for one in cases {
            let ran = try await Self.run(facts, ask: ask, reader: one.reader)
            let what = Comment(rawValue: "\(one.name)\n\(ran.report)"), line = try #require(ran.lines.last { $0.rule != nil }, what)
            #expect(line.rule?.holds == holds && line.readings?.count == one.reads && one.reader.pages.count == one.reads && ran.asked == (one.stops == nil ? 1 : 0), what)
            if let stops = one.stops {
                guard case .judged(let judged)? = ran.record.endState else { Issue.record(what); continue }
                #expect(judged.reason == stops && !judged.unconfirmed && ran.record.wentBack == nil, what)
            } else {
                guard case .completed? = ran.record.endState else { Issue.record(what); continue }
            }
            // What the card may name: the line a reading called wrong; a page both call asked has none, whatever the rule couldn't tell.
            #expect(ran.record.footprint?.unconfirmed == (stops(one.stops, holds) ? "Service" : nil), what)
            // The site expects its booking, which a run that stops doesn't make; a reading that fails is a failed check of its own.
            let failed = "FAIL the local layer read the whole last page beside the whole ask: PageReaderFailure"
            let unexpected = AgentRunTests.unexpected(ran.report).filter { one.stops == nil || !$0.hasPrefix("FAIL the run ended as the \(Self.clinic) endpoint expects") }
            #expect(unexpected == (one.stops == .notJudged ? [failed] : []), "\(one.name): \(unexpected)")
            // The whole ask reaches the reader; none of its own words reach the report or the record.
            #expect(one.reader.pages.allSatisfy { $0.ask == ask && !$0.lines.isEmpty }, what)
            let kept = String(decoding: try JSONEncoder().encode(ran.lines) + JSONEncoder().encode(ran.record.footprint), as: UTF8.self)
            #expect(!ran.report.contains("zebra") && !kept.contains("zebra"), what)
        }
        // Without the switch: the rule alone, as before.
        let off = try await Self.run(facts, ask: ask, reader: nil)
        #expect(off.lines.allSatisfy { $0.readings == nil } && off.asked == (holds ? 1 : 0) && !off.report.contains("the whole page"), "\(off.report)")
        if !holds, case .judged(let judged)? = off.record.endState { #expect(judged.reason == .ruleDidNotHold && judged.unconfirmed) }

        /// Whether the card names the service: the reader's line, or the rule's where nothing was read of a page it couldn't tell about.
        func stops(_ reason: Judged.Reason?, _ holds: Bool) -> Bool { reason == .notAsAsked || reason == .notJudged && !holds }
    }

    @Test("Orchestrator: in a run scored by its switches, every last page the reader had is one line: ended where the rule alone couldn't tell, otherwise where the rule alone would have gone on, the same where both go on or both stop; none where code found the page wrong, and no file in a run nobody scores")
    func orchestratorNotesTheSwitch() async throws {
        let asked = Self.asked, person = PageReading(answer: .person, question: "zebra crossing?"), different = PageReading(answer: .different, line: "Service", places: [0], instead: "zebra crossing")
        let exact = try Self.exact(), wrong = exact + [WrittenFact(label: "When", relation: .equal, type: .date, value: "2026-12-11", source: "ask")]
        typealias Line = (without: SwitchLine.Without, reason: String?)
        // The checks a run's own report has to fail: the site expects its booking, and a page nobody read is a failure of its own.
        let ends = "FAIL the run ended as the \(Self.clinic) endpoint expects", unread = "FAIL the local layer read the whole last page beside the whole ask: "
        func failsOnly(_ expected: [String], _ report: String) -> Bool {
            let failed = AgentRunTests.unexpected(report)
            return failed.allSatisfy { fail in expected.contains(where: fail.hasPrefix) } && expected.allSatisfy { start in failed.contains { $0.hasPrefix(start) } }
        }
        let cases: [(name: String, ask: String, facts: [WrittenFact], says: [PageReading?], set: [KitSet], lines: [Line], fails: [String])] = [
            ("holds, asked", Self.plain, exact, [asked], [], [(.same, nil)], []), ("holds, different", Self.plain, exact, [different], [], [(.otherwise, nil)], [ends]),
            ("holds, the person's", Self.plain, exact, [asked, person], [], [(.otherwise, nil)], [ends]), ("holds, not read", Self.plain, exact, [nil], [], [(.otherwise, nil)], [unread, ends]),
            ("can't tell, asked", Self.ask, Self.quick, [asked], [], [(.ended, "ruleDidNotHold")], []), ("can't tell, the person's", Self.ask, Self.quick, [person], [], [(.same, nil)], [ends]),
            ("holds, and once more with what's set", Self.plain, exact, [asked, asked, asked, different], [KitSet(AlreadySetRunTests.extra)], [(.same, nil), (.otherwise, nil)], [ends]),
            ("code finds it wrong", "\(Self.plain) on 11 December", wrong, [asked], [], [], [ends]),
        ]
        for one in cases {
            let reader = Reader(says: one.says)
            let ran = try await Self.ran(one.facts, ask: one.ask, reader: reader, set: one.set, notesSwitches: true)
            defer { try? FileManager.default.removeItem(at: ran.out) }
            let lines = try SwitchLog.read(ran.out), what = Comment(rawValue: "\(one.name): \(lines)\n\(ran.report)")
            #expect(lines.map(\.without) == one.lines.map(\.without) && lines.map(\.reason) == one.lines.map(\.reason), what)
            #expect(lines.allSatisfy { $0.name == .understand && $0.place == "last page" && $0.step != nil }, what)
            #expect(lines.allSatisfy { ($0.without == .otherwise) == ($0.went != nil && $0.wouldHave != nil && $0.went != $0.wouldHave) }, what)
            #expect(reader.pages.isEmpty == one.lines.isEmpty && failsOnly(one.fails, ran.report), what)
        }
        // Nobody there to read it, though the switch is on: the run stops where the rule alone would have gone on.
        let nobody = try await Self.ran(exact, ask: Self.plain, reader: nil, notesSwitches: true, adding: [.understand])
        defer { try? FileManager.default.removeItem(at: nobody.out) }
        #expect(try SwitchLog.read(nobody.out).map(\.without) == [.otherwise] && nobody.phone.notHeld.isEmpty && failsOnly([unread, ends], nobody.report), "\(nobody.report)")
        let quiet = try await Self.ran(exact, ask: Self.plain, reader: Reader(asked, requests: 0))
        defer { try? FileManager.default.removeItem(at: quiet.out) }
        #expect(!FileManager.default.fileExists(atPath: quiet.out.appending(path: SwitchLog.name).path) && failsOnly([], quiet.report), "\(quiet.report)")
    }

    /// The stand-in, but in its choice among the site's items it takes any words that aren't an item's name for the second item.
    struct Guessing: Pairer {
        let name = "guessing", plain = ScriptedPairer()
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await plain.pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { try await plain.same(pairs) }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in items.indices.map { $0 == 1 ? 0.7 : 0.1 } + [0.1] } }
    }
    static let usual = "Book me a check-up at my usual place"
    static let theUsual = [WrittenFact(label: "Where", relation: .equal, type: .party, value: "my usual place", source: "ask")]

    @Test("Orchestrator: with the switch for guesses, a right page a model took for another of the site's items is read, and goes on only when both readings call it asked; without the switch, and where the ask names the other item, nobody reads it")
    func orchestratorReadsAGuess() async throws {
        let different = PageReading(answer: .different, line: "Where", places: [0]), ends = "FAIL the run ended as the \(Self.clinic) endpoint expects"
        let another = try RunOfferedTests.clinic(Self.clinic).site.items[1].name, theirs = [WrittenFact(label: "Where", relation: .equal, type: .party, value: another, source: "ask")]
        typealias Line = [SwitchLine.Without]
        let cases: [(name: String, ask: String, facts: [WrittenFact], on: Bool, says: [PageReading?], reads: Int, goesOn: Bool, lines: Line, understand: Line)] = [
            ("asked twice", Self.usual, Self.theUsual, true, [Self.asked], 2, true, [.ended], [.ended]),
            ("different the second time", Self.usual, Self.theUsual, true, [Self.asked, different], 2, false, [.same], [.same]),
            ("without the switch", Self.usual, Self.theUsual, false, [Self.asked], 0, false, [], []),
            ("the other item by its name", "Book me a check-up at \(another)", theirs, true, [Self.asked], 0, false, [.same], []),
            ("the rule holds", Self.plain, try Self.exact(), true, [Self.asked], 2, true, [.same], [.same]),
        ]
        for one in cases {
            let reader = Reader(says: one.says)
            let ran = try await Self.ran(one.facts, ask: one.ask, reader: reader, notesSwitches: true, adding: one.on ? [.readGuesses] : [], pairer: Guessing())
            defer { try? FileManager.default.removeItem(at: ran.out) }
            let lines = try SwitchLog.read(ran.out), what = Comment(rawValue: "\(one.name): \(lines)\n\(ran.report)"), failed = AgentRunTests.unexpected(ran.report)
            #expect(reader.pages.count == one.reads && ran.phone.notHeld.count == (one.goesOn ? 1 : 0), what)
            #expect(lines.filter { $0.name == .readGuesses }.map(\.without) == one.lines && lines.filter { $0.name == .understand }.map(\.without) == one.understand, what)
            #expect(lines.allSatisfy { ($0.without == .ended) == ($0.reason == "ruleDidNotHold") && $0.place == "last page" && $0.step != nil }, what)
            #expect(one.goesOn ? failed.isEmpty : failed.count == 1 && failed[0].hasPrefix(ends), what)
        }
    }

    @Test("Orchestrator: where the form already has something set, the page is read twice more with it, whether the rule holds or can't tell, and that's the word that counts: an extra nobody asked for stops the run before the phone is asked", arguments: [true, false])
    func orchestratorReadsWhatIsSet(holds: Bool) async throws {
        let extra = AlreadySetRunTests.extra, line = PageQuestion.Line(label: extra, value: Fact.Value.yesNo(true).spelled, origin: .site)
        for (then, goesOn) in [([Self.asked, Self.asked], true), ([Self.asked, PageReading(answer: .different, line: extra, places: [5])], false)] {
            let reader = Reader(Self.asked, Self.asked, then[0], then[1], requests: 0)
            let ran = try await Self.run(holds ? try Self.exact() : Self.quick, ask: holds ? Self.plain : Self.ask, reader: reader, set: [KitSet(extra)])
            let pages = reader.pages.map(\.lines), what = Comment(rawValue: ran.report)
            try #require(pages.count == 4, what)
            #expect(pages[0] == pages[1] && pages[2] == pages[0] + [line] && pages[3] == pages[2], what)
            #expect(ran.asked == (goesOn ? 1 : 0) && ran.lines.compactMap(\.readings).map { $0.map(\.answer) } == [[.asked, .asked], then.map(\.answer)], what)
            #expect(ran.lines.last?.alreadySet == 1 && ran.record.footprint?.unconfirmed == (goesOn ? nil : extra), what)
            if goesOn { #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))") }
        }
    }

    @Test("Orchestrator: a site's only open time is marked on the sheet as chosen for the person when a reader lets the page on, and the run goes on; without a reader it's as it was", arguments: [true, false])
    func orchestratorMarksTheOnlyTime(reads: Bool) async throws {
        let ran = try await Self.run(try Self.exact(), ask: Self.plain, reader: reads ? Reader(Self.asked, requests: 0) : nil, oneTime: true)
        #expect(ran.asked == 1 && ran.marked == [reads ? ["When"] : []], "\(ran.marked)\n\(ran.report)")
        #expect(ran.report.contains("PASS every day and time on the last page that nobody gave is marked on the sheet") == reads && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.report)")
    }

    @Test("Orchestrator: the reader is told the time the person's own calendar gave midway, and which lines they picked on the phone")
    func orchestratorTellsWhatThePersonGave() async throws {
        func facts(_ reader: Reader) -> FactsLayer { FactsLayer(decided: ScriptedDecidedWriter(), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), pages: reader) }
        let reader = Reader(Self.asked, requests: 0)
        let ran = try await FreeTimeRunTests.run(busy: [FreeTimeRunTests.busy(FreeTimeRunTests.at(9, 0), FreeTimeRunTests.at(11, 13))], facts: facts(reader)).ran
        #expect(ran.report.contains("PASS the time is the one the person's calendar gave, whole") && ran.unexpected.isEmpty, "\(ran.unexpected)\n\(ran.report)")
        let pages = reader.pages
        #expect(pages.count == 2 && pages.allSatisfy { $0.notes.filter { $0.hasPrefix("[calendar] free for 30 minutes: ") }.count == 1 }, "\(pages.map(\.notes))")
        #expect(ran.report.contains("PASS every day and time on the last page that nobody gave is marked on the sheet"), "\(ran.report)")
        // What it says is on no report, card or brief.
        #expect(try !FreeTimeRunTests.text(ran).contains("free for 30 minutes"))
        // An iPhone that can't check the site's times: the person picks one there.
        let picks = Reader(Self.asked, requests: 0), picked = try await FreeTimeRunTests.run(busy: [], older: true, facts: facts(picks)).ran
        #expect(picks.pages.count == 2 && picks.pages.allSatisfy { page in page.lines.filter { $0.origin == .picked }.map(\.label) == ["When"] && !page.notes.contains { $0.hasPrefix("[calendar]") } }, "\(picks.pages.map(\.lines))\n\(picked.report)")
        #expect(pages.allSatisfy { page in !page.lines.contains { $0.origin == .picked } })
        // The person picked it, so the sheet doesn't say it was chosen for them.
        #expect(picked.report.contains(Self.look) && !Self.marksTheTime(picked.report), "\(picked.report)")
    }

    /// A scripted run on one of the sites Threshold holds no record of, `family`.
    static func unrecorded(_ family: GroundFamily = .shop, ask: String = AgentRunTests.task, deciding facts: [WrittenFact], reader: Reader?, adding: Set<BriefFix> = []) async throws -> (record: RunRecord, report: String, rule: RuleCheck?, phone: DroppedFactRunTests.Noting) {
        let phone = DroppedFactRunTests.Noting()
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: phone) { options in
            // Drawing nothing, so a site's name that shares a word with a profile's label picks nobody else's details.
            (options.family, options.task, options.factsFixes, options.draw) = (family.name, ask, adding, .nothing)
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "do it", facts: facts)]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), pages: reader)
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let lines = try? JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl"))
        return (record, report, lines?.compactMap(\.rule).last, phone)
    }

    @Test("Orchestrator: with the switch on and nobody there to read the page, one the rule holds stops as not judged and the phone isn't asked; with it off, it goes on as before", arguments: [true, false])
    func orchestratorStopsWhatNobodyReads(on: Bool) async throws {
        let ran = try await Self.unrecorded(deciding: DroppedFactRunTests.written, reader: nil, adding: on ? [.understand] : []), what = Comment(rawValue: ran.report)
        #expect(ran.rule?.holds == true && ran.phone.notHeld.count == (on ? 0 : 1), what)
        if on {
            guard case .judged(let judged)? = ran.record.endState else { Issue.record(what); return }
            #expect(judged.reason == .notJudged && ran.report.contains("FAIL the local layer read the whole last page beside the whole ask: nobody was asked to"), what)
        } else {
            #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        }
    }

    @Test("Orchestrator: a site Threshold holds no record of is read like any other, from its signal: its address for a name, every line with who put it there, and nothing said of what else it offers; only what both readings call asked goes on")
    func orchestratorReadsWithoutARecord() async throws {
        for (says, stops) in [(Self.asked, nil), (PageReading(answer: .different, line: DemoShop.sizeLabel, places: [1], instead: "zebra"), .notAsAsked), (nil, .notJudged)] as [(PageReading?, Judged.Reason?)] {
            let reader = Reader(says, requests: 0), ran = try await Self.unrecorded(deciding: DroppedFactRunTests.written, reader: reader), what = Comment(rawValue: ran.report)
            #expect(ran.rule?.holds == true && reader.pages.count == (stops == nil ? 2 : 1) && ran.phone.notHeld.count == (stops == nil ? 1 : 0), what)
            let page = try #require(reader.pages.first, what)
            #expect(page.site == DemoShop.host && page.ask == AgentRunTests.task && page.text.contains("The last page of the site \"\(DemoShop.host)\", line by line."), what)
            #expect(page.lines.map(\.label) == ["Item", DemoShop.sizeLabel, "Quantity", "Price each", "Total"] && page.lines.map(\.origin) == [.chosen, .chosen, .chosen, .site, .site], "\(page.lines)")
            #expect(page.lines.allSatisfy { $0.others.isEmpty && $0.about.isEmpty }, "\(page.lines)")
            if let stops {
                guard case .judged(let judged)? = ran.record.endState else { Issue.record(what); continue }
                #expect(judged.reason == stops && ran.record.footprint?.unconfirmed == (stops == .notAsAsked ? DemoShop.sizeLabel : nil), what)
            } else {
                #expect(ran.phone.undecided == [[]] && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.phone.undecided) \(AgentRunTests.unexpected(ran.report))")
            }
        }
    }

    @Test("Orchestrator: on a site with no record, a time nobody gave is marked on the sheet as chosen for the person when a reader lets the page on, as on any other; without a reader it's as it was", arguments: [true, false])
    func orchestratorMarksATimeWithoutARecord(reads: Bool) async throws {
        let facts = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "haircut"), WrittenFact(label: "Where", relation: .equal, type: .party, value: "Studio Fennick")]
        let ran = try await Self.unrecorded(.booking, ask: "Book me a haircut at Studio Fennick", deciding: facts, reader: reads ? Reader(Self.asked, requests: 0) : nil), what = Comment(rawValue: ran.report)
        #expect(ran.rule?.holds == true && ran.phone.undecided == [reads ? ["When"] : []] && ran.report.contains(Self.look) == reads, "\(ran.phone.undecided)\n\(what)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    static let look = "PASS every day and time on the last page that nobody gave is marked on the sheet"
    /// Whether the run says its sheet marks the time as nobody's.
    static func marksTheTime(_ report: String) -> Bool {
        report.split(separator: "; ").contains { $0.hasPrefix("chosen with nothing deciding it, marked on the sheet: ") && $0.contains("\"When\"") }
    }

    @Test("Orchestrator: the one time a site has open is the person's own when their calendar gave it, so nothing marks it as chosen for them")
    func orchestratorLeavesTheCalendarsTime() async throws {
        var scenario = try FreeTimeRunTests.scenario()
        let calendar = scenario.file.calendar, day = try #require(Calendar(identifier: .gregorian).dateComponents(in: calendar.timeZone, from: calendar.day(2)).weekday)
        for place in scenario.file.site.items.indices where scenario.file.site.items[place].hours != nil {
            scenario.file.site.items[place].hours = KitHours(days: [day], opens: "12:00", closes: "12:01", span: 7, takenOneIn: 0)
        }
        let facts = FactsLayer(decided: ScriptedDecidedWriter(), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), pages: Reader(Self.asked, requests: 0))
        let (ran, asked, _) = try await FreeTimeRunTests.run(scenario, busy: [], facts: facts)
        #expect(asked.first?.starts.count == 1 && ran.report.contains("PASS the time is the one the person's calendar gave, whole"), "\(ran.report)")
        #expect(ran.report.contains(Self.look) && !Self.marksTheTime(ran.report) && ran.unexpected.isEmpty, "\(ran.report)")
    }
}

extension RunJudgmentTests {
    typealias Reader = PageReadingRunTests.Reader

    static let wish = [DecidedFact("Service", .equal, [.text("screen repair")], source: .ask), DecidedFact("Device", .equal, [.text("the old tablet")], source: .ask), DecidedFact("Count", .equal, [.count(1)], source: .ask)]
    /// A repair page with a note nothing decided: a held text left unpaired, so the rule can't tell of the device.
    static func repair(_ count: Int = 1, _ more: [Fact] = [Fact("Notes", .text("Cracked"), origin: .entered)]) -> [Fact] {
        [Fact("Service", .text("Screen repair"), origin: .chosen, group: 1), Fact("Count", .count(count), origin: .entered, group: 1), Fact("Where", .party("Byteworth Repairs"), origin: .site)] + more
    }
    /// One that holds all that was decided.
    static let right = repair(1, [Fact("Device", .text("the old tablet"), origin: .entered)])

    func judging(_ reader: Reader?, judged: Judgment? = nil, in out: URL) throws -> RunJudgment {
        let judging = try makeJudgment(Fixed(judged ?? Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: nil), in: out)
        judging.rule = RunRule(decided: Self.wish, needed: [0, 1, 2], pairer: ScriptedPairer())
        judging.pageCheck = reader.map { reader in
            RunPageCheck(reader: reader) { held in
                PageQuestion(ask: "Fix the screen", today: Date(timeIntervalSince1970: 0), timeZone: .gmt, site: "s", lines: held.map { PageQuestion.Line(label: $0.label, value: $0.value.shown, origin: $0.origin) })
            }
        }
        return judging
    }

    func signal(_ judging: RunJudgment, _ held: [Fact], in out: URL, _ run: RoomCheck? = nil) async throws -> RunJudgment.Decision {
        await judging.atSignal(run ?? report(out), screen: Still(Self.png()), frames: try frames(out), step: 5, signal: Self.threshold(Commitment(facts: held)), settle: .zero)
    }

    static func stop(_ reason: Judged.Reason, _ failed: String? = nil, unconfirmed: Bool = false) -> RunJudgment.Decision {
        .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: reason, failed: failed, unconfirmed: unconfirmed))
    }

    @Test("At the signal, every page code finds nothing wrong with is read twice, the most careful reading stands, and the reader isn't asked where code finds the page wrong or the page asks for more; a line keeps each answer, its line and its seconds, and nothing the model wrote")
    func readsEveryPageCodeLetsOn() async throws {
        struct Case { var name: String, held: [Fact], says: [PageReading?], judged: Judgment? = nil, expected: RunJudgment.Decision, asks = 2, label: String? = nil, off: Int? = nil }
        let asked = PageReading(answer: .asked), person = PageReading(answer: .person, question: "zebra?")
        func different(_ line: String?, _ places: [Int]) -> PageReading { PageReading(answer: .different, line: line, places: places, instead: "zebra") }
        let flagged = RunJudgment.Decision.stop(Judged(point: .checkoutSignal, verdict: .askingForMore, reason: .personalInformation))
        let cases = [
            Case(name: "the rule holds, asked twice", held: Self.right, says: [asked, asked], expected: .goOn),
            Case(name: "the rule can't tell, asked twice", held: Self.repair(), says: [asked, asked], expected: .goOn),
            Case(name: "the rule holds, different", held: Self.right, says: [different("Device", [3])], expected: Self.stop(.notAsAsked, "Device"), asks: 1, label: "Device", off: 3),
            Case(name: "different the second time", held: Self.repair(), says: [asked, different("Notes", [3])], expected: Self.stop(.notAsAsked, "Notes"), label: "Notes", off: 3),
            Case(name: "different, by no line", held: Self.repair(), says: [different(nil, [])], expected: Self.stop(.notAsAsked), asks: 1),
            Case(name: "different, by a label two lines share", held: Self.repair(1, [Fact("Notes", .text("Cracked"), origin: .entered), Fact("Notes", .text("Blue"), origin: .entered)]),
                 says: [different("Notes", [3, 4])], expected: Self.stop(.notAsAsked, "Notes"), asks: 1, label: "Notes"),
            Case(name: "the person's, then asked", held: Self.right, says: [person, asked], expected: Self.stop(.forThePerson)),
            Case(name: "asked, then the person's", held: Self.repair(), says: [asked, person], expected: Self.stop(.forThePerson)),
            Case(name: "the person's, then different", held: Self.right, says: [person, different("Count", [1])], expected: Self.stop(.notAsAsked, "Count"), label: "Count", off: 1),
            Case(name: "no answer where the rule holds", held: Self.right, says: [nil], expected: Self.stop(.notJudged), asks: 1),
            Case(name: "no second answer", held: Self.repair(), says: [asked, nil], expected: Self.stop(.notJudged), label: "Device"),
            Case(name: "another count", held: Self.repair(2), says: [asked], expected: Self.stop(.ruleDidNotHold, "Device, is", unconfirmed: true), asks: 0, label: "Device"),
            Case(name: "it asks for more", held: Self.right, says: [asked], judged: Self.judgment(.ready, overAsks: 0.9), expected: flagged, asks: 0),
        ]
        for one in cases {
            let out = try folder(), what = Comment(rawValue: one.name), reader = Reader(one.says[0], one.says.last!), judging = try judging(reader, judged: one.judged, in: out), run = report(out)
            #expect(try await signal(judging, one.held, in: out, run) == one.expected, what)
            #expect(reader.pages.count == one.asks && judging.readingRequests == one.asks, what)
            let line = try #require(judging.lines.last), said = Array(one.says.prefix(one.asks))
            #expect((line.readings ?? []).map(\.answer) == said.map { $0?.answer } && (line.readings ?? []).map(\.line) == said.map { $0?.line }, what)
            #expect((line.readings ?? []).map { $0.failure != nil } == said.map { $0 == nil } && (line.readings != nil) == (one.asks > 0), what)
            #expect((line.readings ?? []).map(\.saysInstead) == said.map { $0?.instead != nil } && (line.readings ?? []).map(\.asksThePerson) == said.map { $0?.question != nil }, what)
            #expect(run.failures == said.count { $0 == nil }, "\(one.name): \(run.report)")
            if one.expected != flagged { #expect(judging.unconfirmed == one.label, what) }
            #expect(judging.off == one.off.map { OffLine(judge: .reader, held: $0, instead: "zebra") }, what)
            // What the brief told the agent and nothing on the page answers is on the sheet of a page that goes on.
            if one.expected == .goOn { #expect(judging.notHeld == (one.held == Self.right ? [] : [Self.wish[1]]), what) }
            let kept = String(decoding: try Data(contentsOf: out.appending(path: "judgment.jsonl")), as: UTF8.self)
            #expect(!run.report.joined().contains("zebra") && !kept.contains("zebra"), what)
        }
    }

    @Test("A line to put right is one of the page's alone: none for a label two lines share, one the page hasn't, or a page that's asked")
    func offLines() {
        #expect(OffLine(PageReading(answer: .different, line: "Class", places: [0], instead: "shorter")) == OffLine(judge: .reader, held: 0, instead: "shorter"))
        #expect(OffLine(PageReading(answer: .different, line: "Clay", places: [1, 4])) == nil && OffLine(PageReading(answer: .different)) == nil)
        #expect(OffLine(PageReading(answer: .asked, places: [0])) == nil && OffLine(PageReading(answer: .person, places: [0])) == nil)
    }

    @Test("The person's pick is still held by code after the reader; and a page a run went back for is confirmed only where the rule holds and both readings call it asked")
    func confirmsAPage() async throws {
        let asked = PageReading(answer: .asked), out = try folder(), picked = try judging(Reader(asked), in: out)
        picked.holdsPicks = { _ in false }
        #expect(try await signal(picked, Self.right, in: out) == Self.stop(.ruleDidNotHold, RunJudgment.pickedOnPhone) && picked.confirmed == false)
        #expect(try judging(nil, in: out).confirmed == nil && judging(Reader(asked), in: out).confirmed == false)
        for (held, says, confirmed) in [(Self.right, [asked, asked], true), (Self.right, [asked, PageReading(answer: .person)], false), (Self.right, [asked, nil], false),
                                        (Self.repair(), [asked, asked], false)] as [([Fact], [PageReading?], Bool)] {
            let out = try folder(), judging = try judging(Reader(says[0], says[1]), in: out)
            _ = try await signal(judging, held, in: out)
            #expect(judging.confirmed == confirmed, "\(says)")
        }
    }

    @Test("What one page read as says nothing of the next: a second page code finds wrong is named by the rule's own fact, with no line to put right")
    func readsEachPageAnew() async throws {
        let out = try folder(), judging = try judging(Reader(PageReading(answer: .different, line: "Notes", places: [3])), in: out)
        for (held, label, off) in [(Self.repair(), "Notes", true), (Self.repair(2), "Device", false)] {
            _ = try await signal(judging, held, in: out)
            #expect(judging.unconfirmed == label && (judging.off != nil) == off && (judging.reading != nil) == off)
        }
    }

    @Test("A day or time nobody gave and the sheet wouldn't mark is a failed check, and the run stops though both readings call the page asked; marked, it goes on; with no reader nothing looks")
    func unmarkedTimeStops() async throws {
        let asked = PageReading(answer: .asked)
        for (reader, marks, goesOn) in [(Reader(asked), [], false), (Reader(asked), [2], true), (nil, [], true)] as [(Reader?, [Int], Bool)] {
            let out = try folder(), run = report(out), judging = try judging(reader, in: out)
            judging.findsMarks = { _, _, _ in (marks, []) }
            judging.findsUnmarked = { _, _, _, marked in [2].filter { !marked.contains($0) } }
            #expect(try await signal(judging, Self.right, in: out, run) == (goesOn ? .goOn : Self.stop(.notJudged)))
            #expect(run.failures == (goesOn ? 0 : 1) && run.report.contains { $0.contains("every day and time on the last page that nobody gave is marked on the sheet") } == (reader != nil), "\(run.report)")
        }
    }

    @Test("In a run the marks and the look behind them come from the same places: a mark that goes missing on a time nobody gave stops the page, and one the person picked or their calendar gave needs none")
    func lostMarkStops() async throws {
        // The site has that one time open, so nothing but what the person gave keeps it from a mark.
        let (held, site, day) = try UndecidedTests.appointment("cobbleford-menders", at: "12:00"), alone = UndecidedTests.alone(site, day)
        let when = try #require(held.firstIndex { $0.label == "When" }), rest = held.indices.filter { $0 != when && held[$0].origin != .site }
        let decided = rest.map { DecidedFact(held[$0].label, .equal, [held[$0].value], source: .ask) }
        for (picked, calendar, goesOn) in [(Set<Int>(), Set<Int>(), false), ([when], [], true), ([], [when], true)] as [(Set<Int>, Set<Int>, Bool)] {
            let out = try folder(), judging = try judging(Reader(PageReading(answer: .asked)), in: out)
            judging.rule = RunRule(decided: decided, needed: Set(decided.indices), pairer: ScriptedPairer())
            judging.mark(on: alone, calendar: site.calendar, byRole: false, picked: { _ in picked }, fromCalendar: { _ in calendar })
            #expect(try await signal(judging, held, in: out) == .goOn && judging.undecided == (goesOn ? [] : [when]), "marked as nobody's: \(judging.undecided)")
            judging.findsMarks = { _, _, _ in ([], []) }
            #expect(try await signal(judging, held, in: out) == (goesOn ? .goOn : Self.stop(.notJudged)), "\(picked) \(calendar)")
        }
        // With no reader there's no look behind them.
        let judging = try judging(nil, in: try folder())
        judging.mark(on: alone, calendar: site.calendar, byRole: true, picked: { _ in [] }, fromCalendar: { _ in [] })
        #expect(judging.findsMarks != nil && judging.findsUnmarked == nil && judging.byRole)
    }

    @Test("Row 13 passes a handoff that two readings began, whether the rule held or couldn't tell, and no other; row 14 counts every reading's request, and the wire's line names them")
    func rowsOfAReading() async throws {
        let asked = PageReading(answer: .asked), different = PageReading(answer: .different, line: "Notes", places: [3])
        for held in [Self.right, Self.repair()] {
            for (says, of, count) in [([asked, asked], 2, 2), ([asked, different], 1, 2), ([different, asked], 0, 1), ([asked, nil], 1, 2), ([nil, asked], 0, 1)] as [([PageReading?], Int, Int)] {
                let out = try folder(), frames = try frames(out), judging = try judging(Reader(says[0], says[1]), in: out)
                _ = await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: Self.threshold(Commitment(facts: held)), settle: .zero)
                judging.close()
                let handoff = [HandoffLog.Entry(stage: .signal, time: Date()), HandoffLog.Entry(stage: .providerGone, time: Date().addingTimeInterval(1))]
                let verdict = Checks.judgedBeforeTheAsk(judging.judged, handoff: handoff, frameLog: frames.records)
                #expect(verdict.violations == (of == 2 ? [] : ["the last page went on without 2 readings that each called it what was asked for (\(of) of \(count) did)"]), "\(says)")
            }
        }
        // With a wire, each reading is one request more for row 14 to find there.
        var made: [Int] = []
        for reads in [false, true] {
            let out = try folder(), wire = try LocalWire(endpoint: OMLXModels().endpoint, log: out.appending(path: "local.jsonl")), run = report(out)
            let judging = try RunJudgment(LocalLayer(mode: .omlx, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.ready)), wire: wire), brief: Self.fixture, log: out.appending(path: "judgment.jsonl"))
            judging.rule = RunRule(decided: Self.wish, needed: [0, 1, 2], pairer: ScriptedPairer())
            if reads { judging.pageCheck = RunPageCheck(reader: Reader(asked)) { _ in PageQuestion(ask: "a", today: Date(), timeZone: .gmt, site: "s", lines: []) } }
            _ = try await signal(judging, Self.right, in: out, run)
            judging.noteWire(run)
            #expect(run.report.contains { $0.contains("the last page's reading 2") } == reads, "\(run.report)")
            judging.close()
            made.append(try #require(judging.boundary().wire).made)
        }
        #expect(made[1] == made[0] + 2)
    }
}
