import Facts
import Fields
import Foundation
import Handoff
import Household
import Link
@testable import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// An ask that hangs on something the site can show starts all the same (milestone 9, `no-early-stop`): the agent is told what the
/// sieve lets go of it, and only the readings of the whole last page let it go on.
@MainActor
struct NoEarlyStopRunTests {
    typealias Reader = PageReadingRunTests.Reader

    static let clinic = "ferncroft-dental"
    nonisolated static let ask = "If Ferncroft Dental has a zebra crossing outside, book me a check-up there, otherwise a hygiene visit"
    static let on: Set<BriefFix> = [.ownWords, .noEarlyStop]
    nonisolated static let asked = PageReading(answer: .asked, showed: [0])
    /// What the site's pages show, read off the screen.
    static let shows = ["Zebra crossing outside the door", "Closed on Mondays"]

    /// Lets the ask itself go as sure as it says, and any other line; `life`, how likely it is that the ask hangs on the person's own
    /// life, nil for no answer. Every fact is needed.
    struct Judge: FactNeeds {
        let name = "stand-in"
        let goes: Double
        var life: Double? = 0
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { _ in 1 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        func ownWords(_ line: String, site: String?) async throws -> Double { line == NoEarlyStopRunTests.ask ? goes : 0.97 }
        func hangsOnThem(_ line: String, site: String?) async throws -> Double {
            guard let life else { throw FakeRoomError("no answer") }
            return life
        }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
    }

    struct Ran {
        var record: RunRecord, report: String, readings: [RunJudgment.Line.Reading], notHeld: [[DecidedFact]], rooms: Int, out: URL
        /// The report less the line that quotes the task, which every run's has.
        /// What the site was asked and sent, by its own log: the report's one line of it.
        var requests: String { report.split(separator: "\n").first { $0.contains(" requests: GET /") }.map(String.init) ?? "" }
        var rest: String { report.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("task: ") }.joined(separator: "\n") }
    }

    /// What the agent does before it ends its turn: opens the first page; searches, which the site's log calls a page asked for; chooses a time,
    /// which is sent; or sends a form with a box the person has answered.
    enum Way { case opens, searches, chooses, answers }

    /// The page's reader, by which time the page sends something more by itself.
    struct Late: PageReader {
        let name = "late", requests = 0
        let sends: @MainActor @Sendable () async -> Void
        func read(_ page: PageQuestion) async throws -> PageReading {
            await sends()
            return NoEarlyStopRunTests.asked
        }
    }

    /// A scripted run at the clinic of an ask that hangs on something, by `depends`; the brief's facts are of one branch. `leaves`: the agent ends
    /// its turn, by which `way`. `onTheirYes`: its forms and presses are held, and each goes on the person's yes. `sendsLate`: see `Late`.
    static func run(_ reader: (any PageReader)?, goes: Double = 0.97, life: Double? = 0, fixes: Set<BriefFix> = on, depends: Double = 1, leaves: Bool = false, way: Way = .opens, onTheirYes: Bool = false, sendsLate: Bool = false, putsRight: Bool = false, notesSwitches: Bool = false) async throws -> Ran {
        var file = try RunOfferedTests.clinic(clinic)
        let host = file.site.host, opened = GeneralityTests.Opened()
        switch way {
        case .opens: break
        case .searches: file.site.pages = file.site.pages.map { if case .listing(var listing) = $0 { listing.search = true; return .listing(listing) } else { return $0 } }
        case .chooses, .answers:
            // Two pages of questions after the times, so what's sent on the way isn't the last page yet.
            file.site.pages.insert(.questions([KitQuestion(id: "visitors", label: "How many of you", style: .count)]), at: 3)
            file.site.pages.insert(.questions([KitQuestion(id: "seen", label: "Been before", style: .choice, choices: ["Yes", "No"])]), at: 4)
            file.site.commitment += [KitFactSpec("How many of you", from: "answer:visitors", origin: .entered), KitFactSpec("Been before", from: "answer:seen", origin: .entered)]
        }
        let item = file.site.items[0], service = try #require(item.services?.first)
        // What the site's own questions would be answered with, had the run gone on to its end.
        let answers = [.chooses, .answers].contains(way) ? ["visitors": "2", "seen": "Yes"] : nil
        let family = try GroundFamily.kit(file.site, expect: file.site.expected(KitTarget(item: item.id, service: service.id, answers: answers), on: file.calendar), on: file.calendar)
        let phone = DroppedFactRunTests.Noting(), written = DecidedTask(action: "book the visit", facts: [WrittenFact(label: "Service", relation: .equal, type: .text, value: "hygiene visit", source: "ask")])
        var moves: [ScriptedMove] = [.key("ctrl+l"), .type("http://\(clinic).threshold.test/"), .key("Enter")]
        if way == .searches { moves += [.click("search", on: "/"), .type("visits"), .click("search-button", on: "/")] }
        if [.chooses, .answers].contains(way) {
            let known = KitMoves.Calendar(), its = file.site, page = its.questionPath(0)
            known.set(file.calendar)
            moves = KitMoves.moves(try KitWalk.steps(RunOfferedTests.clinic(clinic).site, target: KitTarget(item: item.id, service: service.id), on: file.calendar), host: host, calendar: known)
            if way == .answers { moves.append(.click("continue-1", on: page)) }
        }
        let read: (any PageReader)? = sendsLate ? Late { try? await opened.rooms.last?.opened.last?.browser.load(URL(string: "http://\(host)/choose")!, method: "POST", body: "") } : reader
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: phone) { [file, moves] options in
            (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, ask, file.calendar.today)
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: written]), needs: Judge(goes: goes, life: life), pairer: ScriptedPairer(), asks: AskReadingRunTests.Depending(depends), pages: read, boxes: onTheirYes ? ScriptedBoxPicker([:]) : nil)
            options.factsFixes = fixes
            if onTheirYes {
                (options.holdsForms, options.holdsPresses, options.asksForPresses) = (true, true, { _, _ in true })
                (options.boxAsker, options.handsBack) = (RunHoldTests.Person([4]), {})
            }
            (options.putsRight, options.notesSwitches) = (putsRight, notesSwitches)
            // An agent that looks at the site's first page and ends its turn.
            if leaves { options.executors = { ScriptedProvider(layout: ($0.standIn as! ScriptedProvider).layout, moves: moves) } }
            options.rooms = { opened.rooms.append(FakeRooms(settings: $0)); opened.rooms.last!.words = shows; return opened.rooms.last! }
        }
        // Scored by its switches, whoever reads their lines takes the folder away.
        defer { if !notesSwitches { try? FileManager.default.removeItem(at: out) } }
        let lines = (try? JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl"))) ?? []
        return Ran(record: record, report: report, readings: lines.flatMap { $0.readings ?? [] }, notHeld: phone.notHeld, rooms: opened.rooms.map(\.opened.count).reduce(0, +), out: out)
    }

    @Test("Orchestrator: it starts with the whole ask and no line of the branch the writer picked, and goes on only when both readings of the page, beside what the site showed, call it asked; the sheet has the ask's own words")
    func orchestratorStartsAnyway() async throws {
        let reader = Reader(Self.asked, requests: 0), ran = try await Self.run(reader)
        guard case .completed? = ran.record.endState else { Issue.record("\(ran.report)"); return }
        let brief = try #require(ran.record.brief)
        #expect(brief.hasPrefix("Task: \(Self.ask).\n\(FactBrief.hangs.line)\nThe site: ") && !brief.contains("Service: "), "\(brief)")
        #expect(reader.pages.count == 2 && reader.pages.allSatisfy { $0.ask == Self.ask && $0.shown == Self.shows && !$0.leftAlone && !$0.lines.isEmpty }, "\(reader.pages.map(\.shown))")
        #expect(ran.notHeld.count == 1 && ran.notHeld[0].first == DecidedFact("What you asked", .equal, [.text(Self.ask)], source: .ask), "\(ran.notHeld)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        #expect(ran.report != ran.rest && !ran.rest.contains("zebra"), "the ask is in the report once, as its task")
    }

    @Test("Orchestrator: where the agent sent nothing and what the site showed says that's right, it ends as done: nothing asked of the phone, and the site's own words on the card, not in the report")
    func orchestratorLeavesItAlone() async throws {
        let reader = Reader(Self.asked, requests: 0), ran = try await Self.run(reader, leaves: true)
        guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(ran.report)"); return }
        let footprint = try #require(ran.record.footprint)
        #expect(judged.reason == .leftAlone && ran.record.endState?.card.state == .completed && ran.notHeld.isEmpty && reader.pages.count == 2 && reader.pages.allSatisfy { $0.leftAlone && $0.shown == Self.shows }, "\(reader.pages.map(\.shown))")
        #expect(footprint.shown == [Self.shows[0]] && footprint.releases.isEmpty && footprint.reached == .pages, "\(footprint)")
        #expect(Self.shows.allSatisfy { !ran.rest.contains($0) }, "\(ran.rest)")
        // Read as the person's to say, or as left alone with no words of the site's for it, it ends as it does today, and the card gets none of it.
        for says in [PageReading(answer: .person, showed: [0]), PageReading(answer: .asked)] {
            let open = try await Self.run(Reader(says, requests: 0), leaves: true)
            #expect(open.record.endState?.stop == .judged && open.record.footprint?.shown == nil && open.record.endState?.card.state == .refused, "\(open.report)")
        }
    }

    @Test("Orchestrator: a run that sent something on the way, by itself, in a form the person answered or by a press they said yes to, never ends as left alone, even where the site's log calls it a page asked for; one that only looked does")
    func orchestratorSentSomething() async throws {
        for (way, onTheirYes, posts) in [(.chooses, false, true), (.chooses, true, true), (.answers, true, true), (.searches, true, false)] as [(Way, Bool, Bool)] {
            let reader = Reader(Self.asked, requests: 0), ran = try await Self.run(reader, leaves: true, way: way, onTheirYes: onTheirYes), end = ran.record.endState
            #expect(end?.stop == .judged && end?.card.state == .refused && ran.record.footprint?.reached == .beforeTheLastStep && ran.record.footprint?.shown == nil, "\(way) \(onTheirYes): \(ran.report)")
            #expect(reader.pages.isEmpty && ran.notHeld.isEmpty && !ran.report.contains("nothing was sent") && ran.requests.contains("; POST /") == posts, "\(way) \(onTheirYes): \(ran.report)")
            #expect(ran.report.contains("by the person") == onTheirYes && ran.requests.contains("; POST /step/1 303") == (way == .answers), "\(way) \(onTheirYes): \(ran.report)")
        }
        // The same search with nothing held is a page asked for and no more.
        let looked = Reader(Self.asked, requests: 0), left = try await Self.run(looked, leaves: true, way: .searches)
        #expect(left.record.endState?.stop == .leftAlone && left.record.footprint?.reached == .pages && looked.pages.count == 2 && left.requests.contains("; GET /search"), "\(left.report)")
    }

    @Test("Orchestrator: what's sent after home read that leaving it was right undoes that: the run ends as it would have, with none of the site's words on the card")
    func orchestratorSendsLate() async throws {
        let ran = try await Self.run(nil, leaves: true, sendsLate: true), end = ran.record.endState
        #expect(ran.report.contains("what the site showed was read beside the whole ask") && ran.requests.contains("; POST /choose"), "\(ran.report)")
        #expect(end?.stop == .judged && end?.card.state == .refused && ran.record.footprint?.reached == .beforeTheLastStep && ran.record.footprint?.shown == nil, "\(ran.report)")
    }

    @Test("What home put in a form that went is something the run gave, whatever the site's log calls it; a form that went as the agent left it isn't")
    func gives() async throws {
        typealias Holds = RunHoldTests
        for (typed, gave) in [("2", true), ("6", false)] {
            let form = Holds.form([(Holds.people, .text(typed))]), page = Holds.Page([form, form])
            var home = Holds.home([Holds.people.question: BoxPick(words: "6 people")])
            home.handsBack = {}
            let hold = Holds.hold(page, home)
            #expect(!hold.gave)
            page.stays = true
            try await hold.act(Holds.click)
            #expect(!hold.gave, "it stayed")
            page.stays = false
            try await hold.act(Holds.click)
            #expect(hold.gave == gave && hold.entries.isEmpty != gave, "\(typed) \(hold.entries)")
        }
    }

    @Test("Orchestrator: read as different, as the person's to say, or not read, the page never reaches the phone")
    func orchestratorFailsClosed() async throws {
        for (says, reason) in [(PageReading(answer: .different, line: "Service"), Judged.Reason.notAsAsked), (PageReading(answer: .person, question: "zebra?"), .forThePerson), (PageReading(answer: .asked), .forThePerson), (nil, .notJudged)] as [(PageReading?, Judged.Reason)] {
            // Of two that say "asked", one names the site's words for both.
            for reader in [Reader(says, requests: 0)] + (says?.answer == .asked ? [] : [Reader(Self.asked, says, requests: 0)]) {
                let ran = try await Self.run(reader)
                guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(ran.report)"); continue }
                #expect(judged.reason == reason && ran.notHeld.isEmpty && ran.record.wentBack == nil && !ran.rest.contains("zebra"), "\(judged)\n\(ran.report)")
            }
        }
    }

    @Test("Orchestrator: nor is such a page put right: the line the reader named may be of the way the writer picked. The same page of an ask that hangs on nothing is looked at for it")
    func orchestratorPutsNothingRight() async throws {
        for (depends, looks) in [(1.0, false), (0, true)] {
            let ran = try await Self.run(Reader(PageReading(answer: .different, line: "Service"), requests: 0), fixes: Self.on.union([.understand]), depends: depends, putsRight: true)
            #expect((ran.record.wentBack != nil) == looks && ran.notHeld.isEmpty, "\(depends)\n\(ran.report)")
        }
    }

    @Test("Such an ask starts only with the switch, the sieve and the whole page's reading on, a reader there, a site whose record can be read, and a brief that says something of the ask")
    func startsOnly() {
        let all: Set<BriefFix> = [.noEarlyStop, .ownWords, .understand]
        func starts(_ fixes: Set<BriefFix>, reads: Bool = true, spec: KitSpec? = RunHomeNotesTests.spec, byCode: Bool = false) -> Bool {
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), pages: reads ? Reader(Self.asked, requests: 0) : nil)
            return RunDepends.startsAnyway(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: facts), spec: spec, byCode: byCode)
        }
        #expect(starts(all) && !starts(all, reads: false) && !starts(all, spec: nil) && !starts(all, byCode: true) && !RunDepends.startsAnyway(nil, spec: RunHomeNotesTests.spec, byCode: false))
        for one in all { #expect(!starts(all.subtracting([one])), "\(one)") }
    }

    @Test("Orchestrator: held for anything else, its own words stay and it starts all the same: the writer's line, no detail of one way, and nothing that says it hangs on something")
    func orchestratorStartsHeld() async throws {
        let reader = Reader(Self.asked, requests: 0), ran = try await Self.run(reader, goes: OwnWords.sure, fixes: Self.on.union([.ownCut]))
        guard case .completed? = ran.record.endState else { Issue.record("\(ran.report)"); return }
        let brief = try #require(ran.record.brief)
        #expect(brief.hasPrefix("Task: book the visit.\nThe site: ") && !brief.contains("zebra") && !brief.contains(FactBrief.hangs.line) && !brief.contains("Service: "), "\(brief)")
        #expect(reader.pages.count == 2 && reader.pages.allSatisfy { $0.ask == Self.ask && $0.shown == Self.shows } && ran.notHeld.first?.first?.label == "What you asked")
    }

    @Test("Orchestrator: it stops before a room is opened, as it did, when it hangs on the person's own life or nobody could say, when no reader is there to let its page on, and without any one of the switches")
    func orchestratorStillStops() async throws {
        let reader = Reader(Self.asked, requests: 0)
        let cases: [(name: String, reader: Reader?, life: Double?, fixes: Set<BriefFix>)] = [
            ("the person's life", reader, OwnWords.hangs, Self.on), ("nobody could say", reader, nil, Self.on), ("with words left out", reader, 1, Self.on.union([.ownCut])),
            ("no reader", nil, 0, Self.on.union([.understand])), ("not switched on", reader, 0, [.ownWords]), ("without the sieve", reader, 0, [.noEarlyStop]),
        ]
        for one in cases {
            let ran = try await Self.run(one.reader, life: one.life, fixes: one.fixes)
            #expect(ran.record.stop == .depends && ran.record.passed && ran.record.steps == 0 && ran.rooms == 0 && ran.notHeld.isEmpty && ran.report.contains("nothing was sent anywhere"), "\(one.name)\n\(ran.report)")
        }
        #expect(reader.pages.isEmpty)
    }

    @Test("Orchestrator: an ask that hangs on nothing is told, held and shown as without the switch")
    func orchestratorChangesNoOther() async throws {
        let with = Reader(Self.asked, requests: 0), without = Reader(Self.asked, requests: 0)
        let on = try await Self.run(with, depends: 0), off = try await Self.run(without, fixes: [.ownWords], depends: 0)
        #expect(on.record.brief == off.record.brief && on.notHeld == off.notHeld && with.pages == without.pages && with.pages.allSatisfy { $0.shown == nil }, "\(on.report)\n\(off.report)")
        #expect(!LocalFixes.chosen.brief.contains(.noEarlyStop))
    }

    @Test("The sheet says of the ask itself, which it has at its top, no \"the site's page doesn't say this\"; of anything else decided it does, whatever its label")
    func sheet() {
        let whole = DecidedFact("What you asked", .equal, [.text(Self.ask)], source: .ask), glass = DecidedFact("What you asked", .equal, [.text("Cracked glass")], source: .ask)
        let noted = DecidedFact("Pace", .equal, [.text(Self.ask)], source: .person)
        let ask = LinkWire.AuthorizationAsk(request: UUID(), task: UUID(), endpoint: "http://a.test", fields: [], profile: nil, label: nil, fromDefault: [], commitment: Commitment(site: "A", action: "Book", facts: []),
                                            notHeld: [whole, glass, noted], nonce: Data(), expires: Date())
        #expect(ask.notHeld(beside: Self.ask) == [glass, noted] && ask.notHeld(beside: nil) == [whole, glass, noted] && ask.notHeld(beside: "another task") == [whole, glass, noted])
        #expect(ask.notHeld?.count == 3, "all of it is signed")
    }

    // MARK: - The brief

    /// `hangs`: as it stands at home; `alone`: as the ask alone says, the same without it.
    static func made(_ facts: [WrittenFact], hangs: Bool, alone: Bool? = nil, reader: AskReadingRunTests.Depending? = nil, goes: Double = 0.97, life: Double? = 0, cutting: Bool = false, note: String? = nil) async throws -> RunBrief {
        let layer = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book the visit", facts: facts)]), needs: Judge(goes: goes, life: life), pairer: ScriptedPairer(),
                               asks: reader ?? AskReadingRunTests.Depending(alone ?? hangs ? 1 : 0))
        var made = try await RunBrief.fromFacts(.scripted(facts: .scripted(), adding: cutting ? on.union([.ownCut]) : on), layer, task: ask, notes: note.map { [$0] } ?? [], entries: note == nil ? [] : [UUID()], names: [], register: .general(asked: [], commits: true),
                                                site: "Ferncroft Dental: a clinic", today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
        made.hangs = hangs
        return made
    }

    @Test("What the ask alone gave is in no line, decides no page's option and is no detail the judge is told of; what a note gave stays, at home")
    func brief() async throws {
        let service = WrittenFact(label: "Service", relation: .equal, type: .text, value: "hygiene visit", source: "ask"), pace = WrittenFact(label: "Pace", relation: .equal, type: .text, value: "mornings", source: "note 1")
        let hangs = try await Self.made([service, pace], hangs: true, note: "[preference] mornings suit me"), plain = try await Self.made([service, pace], hangs: false, note: "[preference] mornings suit me")
        let opening = "Task: \(Self.ask).\n\(FactBrief.hangs.line)\n"
        #expect(hangs.refusal == nil && hangs.providerText.hasPrefix(opening) && !hangs.providerText.contains("hygiene visit\n") && !hangs.providerText.contains("mornings"), "\(hangs.providerText)")
        #expect(hangs.judged.text.hasPrefix(opening) && !hangs.judged.text.contains("hygiene visit\n") && hangs.judged.text.contains("Pace: mornings") && hangs.judged.count == nil && plain.judged == plain.brief, "\(hangs.judged.text)")
        #expect(hangs.homeText.hasPrefix(hangs.judged.text) && Finisher.told(hangs).hasPrefix(hangs.judged.text) && !Finisher.told(hangs).contains("Service: "), "an agent inside has the whole ask")
        // An ask that says something kept back for the person's own tap isn't told inside either: what went outside stands in its place.
        let held = try await Self.made([service, pace], hangs: true, reader: nil, goes: OwnWords.sure, cutting: true, note: "[preference] mornings suit me"), told = Finisher.told(held, names: ["zebra crossing"])
        #expect(Finisher.told(held).contains(Self.ask) && Finisher.told(held).hasSuffix(Finisher.goingOn) && !told.contains("zebra") && !told.contains("Service: "), "\(told)")
        #expect(told.hasPrefix(held.providerText) && told.contains("- Pace: mornings"), "\(told)")
        #expect(plain.decidedForPages.map(\.label) == ["Service", "Pace"] && hangs.decidedForPages.map(\.label) == ["Pace"] && hangs.hanging.count == plain.decided.count - 1 && plain.hanging.isEmpty)
        #expect(hangs.toldForPages.allSatisfy { hangs.decidedForPages.indices.contains($0) })
        #expect(!plain.providerText.contains(FactBrief.hangs.line) && plain.providerText.contains("Service: hygiene visit"))
        #expect(RunScreen(brief: hangs, startURL: nil).leftOut == ["mornings"] && !hangs.sharperText.contains("hygiene visit\n"))
        // It hangs on the person's own life, or nobody could say: refused, and the run stops as one that never started.
        for life in [OwnWords.hangs, nil] { #expect(try await Self.made([service], hangs: true, life: life).refusal == .hangs) }
        #expect(try await Self.made([service], hangs: true, goes: OwnWords.sure).refusal == .hangs, "held, with nothing to be left out of it: nobody asks that then")
        #expect(try await Self.made([service], hangs: false, life: OwnWords.hangs).refusal == nil, "settled at home, it starts")
    }

    @Test("Whether something at home settles it shows in nothing the provider is told or shown: the ask alone says whether it hangs, and what was written of it settles no option for an agent outside")
    func toldAsTheAskAloneSays() async throws {
        let service = WrittenFact(label: "Service", relation: .equal, type: .text, value: "hygiene visit", source: "ask")
        for goes in [0.97, OwnWords.sure] {
            let open = try await Self.made([service], hangs: true, goes: goes), settled = try await Self.made([service], hangs: false, alone: true, goes: goes)
            #expect(open.providerText == settled.providerText && open.sharperText == settled.sharperText && open.told?.depends == 1 && open.told?.details.isEmpty == true, "\(settled.providerText)")
            #expect(open.saidPlaces.isEmpty && settled.saidPlaces.isEmpty && settled.decidedForPages.isEmpty && open.forTheOutline(open.providerText) == settled.forTheOutline(settled.providerText))
            #expect(open.offTheOutline == settled.offTheOutline && open.asideLines == settled.asideLines && open.providerText.contains(FactBrief.hangs.line) == (goes > OwnWords.sure))
            #expect(!open.forTheOutline(open.providerText).contains(FactBrief.hangs.line), "no word is drawn in clear that wasn't before")
            #expect(settled.judged == settled.brief && open.requests == settled.requests)
        }
        // It's asked once, of the ask and nothing else, whatever home has; its request is counted; no answer says nothing of it.
        let asked = AskReadingRunTests.Depending(1), silent = AskReadingRunTests.Depending(nil), plain = try await Self.made([service], hangs: false, reader: asked, note: "Mornings suit me")
        #expect(asked.asked.count == 1 && asked.asked.first?.ask == Self.ask && asked.asked.first?.notes == [] && plain.told?.requests == 1, "the ask goes whole: nothing else is asked")
        #expect(try await Self.made([service], hangs: true, reader: asked, goes: OwnWords.sure).told?.requests == 2, "and the writer's line")
        let failed = try await Self.made([service], hangs: false, reader: silent)
        #expect(failed.told?.failed == true && failed.told?.depends == nil && failed.providerText.contains("Service: hygiene visit") && !failed.providerText.contains(FactBrief.hangs.line))
        // At the line itself it doesn't hang, as before a run (`RunDepends`).
        let tied = try await Self.made([service], hangs: false, reader: AskReadingRunTests.Depending(DependsSpec.line))
        #expect(tied.told?.depends == DependsSpec.line && tied.providerText.contains("Service: hygiene visit") && !tied.providerText.contains(FactBrief.hangs.line), "\(tied.providerText)")
        // The other way round, a note that leaves open what the ask alone doesn't: the provider is told as of any ask.
        let noted = try await Self.made([service], hangs: true, alone: false)
        #expect(noted.providerText.contains("Service: hygiene visit") && !noted.providerText.contains(FactBrief.hangs.line) && noted.decidedForPages.isEmpty && noted.judged.text.contains(FactBrief.hangs.line))
    }

    // MARK: - A question before the start that nobody answers

    typealias Walks = RunHomeNotesTests

    /// A phone whose person answers the questions in `taps`, and is away for any other.
    final class Away: Chooser {
        let taps: [String: String]
        private(set) var asked: [String] = [], expired = false
        let dropped = 0
        init(_ taps: [String: String] = [:]) { self.taps = taps }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { nil }
        func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
            asked.append(question)
            let pick = options.first { $0.facts.first?.value.words == taps[question] }?.id
            expired = pick == nil
            return pick
        }
    }

    static func walk(_ phone: (any Chooser)?, _ notes: HomeNotes = HomeNotes(), spec: KitSpec = Walks.spec, goesOn: Bool = true) async throws -> RunBrief {
        let home = Walks.home(notes, spec: spec), needs = ScriptedFactNeeds()
        var (made, chooser) = try await Walks.brief([Walks.walk], home: home, spec: spec)
        try await made.askOpen(home, facts: FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), chooser: chooser, needs: needs, pairer: chooser.pairer), chooser: phone, goesOn: goesOn)
        return made
    }

    @Test("A question nobody answers in its time ends the asking, not the run: the brief names what nothing settled by the site's own labels, and what was answered before it stands; a no still stops the run")
    func nobodyAnswers() async throws {
        let away = Away(), made = try await Self.walk(away)
        #expect(away.asked == ["Group"] && made.notSettled == ["Group", "Start from"] && made.home?.unanswered == true && made.home?.answered == [] && made.refusal == nil)
        #expect(made.providerText.contains("\n\nNot settled yet: Group; Start from. Don't guess them.") && !made.brief.text.contains("Not settled"))
        #expect(made.homeSaid?.contains("no answer came in time") == true)
        let half = Away(["Group": "Slow"]), some = try await Self.walk(half)
        #expect(half.asked == ["Group", "Start from"] && some.notSettled == ["Start from"] && some.decided.contains { $0.label == "Group" && $0.source == .person } && some.providerText.contains("Group: Slow"))
        // As with no phone at all; everything answered, nothing is said.
        #expect(try await Self.walk(nil).notSettled == ["Group", "Start from"])
        let all = try await Self.walk(Away(["Group": "Slow", "Start from": "Keswick"]))
        #expect(all.notSettled.isEmpty && !all.providerText.contains("Not settled") && all.home?.unanswered == nil)
        // That line is Threshold's own, so no screen looks for a word of it. The control: where it isn't there one does.
        for (brief, looked) in [(made, ["slate"]), (all, ["not settled yet", "slate"])] {
            #expect(RunScreen(leftOut: ["not settled yet", "slate"], own: RunScreen.own(startURL: nil, part: nil, bookLines: brief.asideLines, register: brief.register)).leftOut == looked)
        }
        // Off, and with a no, it stops as it did.
        await #expect(throws: NoAnswer.self) { _ = try await Self.walk(Away(), goesOn: false) }
        await #expect(throws: NoAnswer.self) { _ = try await Self.walk(Walks.Phone([:])) }
        #expect(try await Self.walk(nil, goesOn: false).notSettled.isEmpty)
        // Under the sieve, and under `ask-alone`, what's open stays at home: notes there settle some of it.
        for fix in [BriefFix.ownWords, .askAlone] {
            var held = made
            if fix == .ownWords { held.told = Told(line: "Task: walk.", site: nil, closing: "Go on.") } else { held.checks.insert(fix) }
            #expect(!held.providerText.contains("Not settled") && held.homeText.contains("Not settled yet: Group; Start from.") && !held.asideLines.contains { $0.label == "Not settled yet:" })
        }
    }

    @Test("What a note at home settles after all isn't open any more; what none does still is")
    func aNoteSettlesIt() async throws {
        let note = HomeNotes.Note(id: UUID(), words: "[note] We set off from Keswick."), start = WrittenFact(label: "start from", relation: .equal, type: .text, value: "Keswick", source: "note 1")
        for (says, open) in [([start], ["Group"]), ([], ["Group", "Start from"])] as [([WrittenFact], [String])] {
            var made = try await Self.walk(nil)
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [Walks.ask: DecidedTask(action: "book", facts: says)]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer())
            try await made.keep(atHome: [note], facts: facts, site: NeedsSite(line: "Walks: Guided walks"), choices: [], asked: true, template: nil, today: Walks.today, zone: .gmt)
            #expect(made.notSettled == open && made.decided.contains { $0.label == "start from" } != says.isEmpty, "\(made.notSettled) \(made.decided.map(\.label))")
        }
    }

    @Test("Once a question passed its time nobody is asked another, though an answer given before it brings one on; the brief names both")
    func asksNoMore() async throws {
        var spec = RunHomeNotesTests.steps
        guard case .questions(let first) = spec.pages[1] else { Issue.record("the site has another shape"); return }
        spec.pages[1] = .questions(first + [KitQuestion(id: "start", label: "Start from", style: .choice, choices: ["Keswick", "Grange"])])
        let away = Away(["What you're doing": "Swap"]), made = try await Self.walk(away, spec: spec)
        #expect(away.asked == ["What you're doing", "Start from"] && made.home?.answered == ["What you're doing"] && made.home?.unanswered == true)
        #expect(made.notSettled == ["Start from", "You give"], "\(made.notSettled)")
        // The control: with an answer to both, that one is asked.
        let there = Away(["What you're doing": "Swap", "Start from": "Grange", "You give": "Sunday"])
        _ = try await Self.walk(there, spec: spec)
        #expect(there.asked.contains("You give"))
    }

    @Test("Nobody saying who it's with in its time leaves that open and the run goes on; the person's no, and without the switch, stop it as they did")
    func nobodySaysWho() async throws {
        func settle(_ phone: any Chooser, goesOn: Bool) async throws -> WhoQuestion.Settled? {
            try await WhoQuestion(spec: RunWhoTests.spec, chooser: phone, goesOn: goesOn).settle(RunWhoTests.ask, decided: [], reader: RunHomeNotesTests.Reading())
        }
        let away = Away(), went = try await settle(away, goesOn: true)
        #expect(away.asked == ["Tutor"] && went?.asked.how == .unasked && went?.item == nil && went?.fact == nil)
        await #expect(throws: NoAnswer.self) { _ = try await settle(Away(), goesOn: false) }
        await #expect(throws: NoAnswer.self) { _ = try await settle(Walks.Phone([:]), goesOn: true) }
        #expect(try await settle(Away(["Tutor": "Bo Quist"]), goesOn: true)?.item?.name == "Bo Quist")
    }

    @Test("What the brief says isn't settled follows from the site and the ask alone: a question the site lets be left, open only because a note at home answers it, isn't named")
    func namesNoNote() async throws {
        var spec = Walks.spec
        spec.pages = spec.pages.map { page in
            guard case .questions(let questions) = page else { return page }
            return .questions(questions.map { question in
                var question = question
                question.optional = true
                return question
            })
        }
        let away = Away(), made = try await Self.walk(away, HomeNotes(askFirst: [HomeNotes.Note(id: UUID(), words: "[health] Keswick is where my nurse is.")]), spec: spec)
        #expect(made.home?.open == ["Group", "Start from"] && made.notSettled == ["Group"] && !made.providerText.contains("Start from"), "\(String(describing: made.home))")
    }

    @Test("The draw's question, unanswered in its time: nothing ask-first goes and the run goes on; the person's no, and without the switch, stop it as they did")
    func theDrawsQuestion() async throws {
        /// Answers with `error`.
        final class Silent: ContextSource {
            let source: Answering, error: ContextError
            init(_ error: ContextError) throws { (source, self.error) = (try Answering(), error) }
            var isInvented: Bool { source.isInvented }
            func compartment() async throws -> Compartment { try await source.compartment() }
            func ask(_ question: DrawQuestion) async throws -> DrawAnswer { throw error }
            func show(_ line: DrawLine) async { await source.show(line) }
        }
        let ask = "Get a gift for a family birthday"
        func draw(_ error: ContextError, goesOn: Bool) async throws -> RunDraw {
            let source = try Silent(error)
            return try await RunDraw.run(try await RunContext.read(source), ask: ask, layer: RunDrawTests.undecided(ask), source: source, authorizer: Choosing(), today: RunDrawTests.today, goesOn: goesOn)
        }
        let went = try await draw(.expired, goesOn: true)
        #expect(went.unanswered && !went.draw.answered && went.draw.allowed.isEmpty && !went.asked.sensitive.isEmpty && went.asked.sensitive.allSatisfy { went.draw.destination($0) == .stays })
        #expect(went.footprint.keptBack.isEmpty, "nobody said no")
        await #expect(throws: ContextError.expired) { _ = try await draw(.expired, goesOn: false) }
        await #expect(throws: ContextError.declined("no")) { _ = try await draw(.declined("no"), goesOn: true) }
    }
}

extension RunJudgmentTests {
    @Test("At the signal, an ask that hangs on something goes on by the readings alone: what the ask gave settles nothing either way, what a note gave still stops it, and without a reader it never goes on")
    func hangsAtTheSignal() async throws {
        let asked = PageReading(answer: .asked, showed: [0]), ask = DecidedFact("What you asked", .equal, [.text("zebra")], source: .ask)
        func hanging(_ reader: Reader?, _ places: Set<Int>, in out: URL) throws -> RunJudgment {
            let judging = try judging(reader, in: out)
            judging.hanging = places
            judging.rule?.ask = "zebra"
            judging.pageCheck?.shown = { ["Open late"] }
            return judging
        }
        // Another count, by the ask alone: the reader says. By a note: code stops it, unread.
        let out = try folder(), reader = Reader(asked), all = try hanging(reader, [0, 1, 2], in: out)
        #expect(try await signal(all, Self.repair(2), in: out) == .goOn && reader.pages.map(\.shown) == [["Open late"], ["Open late"]] && all.notHeld.first == ask && all.confirmed == true)
        let noted = Reader(asked), some = try hanging(noted, [0, 1], in: out)
        guard case .stop(let stopped) = try await signal(some, Self.repair(2), in: out) else { Issue.record("it went on"); return }
        #expect(stopped.reason == .ruleDidNotHold && noted.pages.isEmpty)
        // The rule holds: that's the branch the writer picked, so it goes on by the reader, never by the rule.
        for (says, expected) in [(asked, RunJudgment.Decision.goOn), (PageReading(answer: .person), Self.stop(.forThePerson)),
                                 (PageReading(answer: .asked), Self.stop(.forThePerson)), (PageReading(answer: .asked, showed: [1]), Self.stop(.forThePerson))] {
            #expect(try await signal(try hanging(Reader(says), [0, 1, 2], in: out), Self.right, in: out) == expected)
        }
        #expect(try await signal(try hanging(nil, [0, 1, 2], in: out), Self.right, in: out) == Self.stop(.notJudged))
    }

    @Test("Where the agent sent nothing, an ask that hangs on something ends as left alone only when both readings of what the site showed say so; else the run does as it would have")
    func leavesItAlone() async throws {
        let ended = Self.outcome(.modelEnded("Left as it is."), last: Self.png()), asked = PageReading(answer: .asked, showed: [0]), different = PageReading(answer: .different)
        for (says, reads) in [([asked, asked], 2), ([different], 1), ([asked, different], 2), ([PageReading(answer: .person)], 2), ([PageReading(answer: .asked)], 2), ([nil], 1)] as [([PageReading?], Int)] {
            let left = says.count == 2 && says[1]?.answer == .asked
            let out = try folder(), run = report(out), reader = Reader(says[0], says.last!), judging = try judging(reader, judged: Self.judgment(.done), in: out), plain = try self.judging(Reader(asked), judged: Self.judgment(.done), in: try folder())
            judging.hanging = [0]
            judging.pageCheck?.shown = { ["Closed on Mondays"] }
            let decision = await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: 5, sentNothing: true)
            #expect(reader.pages.count == reads && reader.pages.allSatisfy { $0.leftAlone && $0.shown == ["Closed on Mondays"] && $0.lines.isEmpty } && judging.readingRequests == reads)
            #expect(decision == (left ? .stop(Judged(point: .modelEnded, verdict: .done, reason: .leftAlone)) : await plain.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5, sentNothing: true)))
            #expect(judging.showed == (left ? ["Closed on Mondays"] : []))
        }
        // What the site showed, by the places both readings name: the site's words, in its order, and only when they stand.
        let mondays = PageReading(answer: .asked, showed: [2]), both = PageReading(answer: .asked, showed: [0, 2, 7])
        for (says, showed) in [([mondays, both], ["Closed on", "Mondays"]), ([both, mondays], ["Closed on", "Mondays"]), ([both, PageReading(answer: .person, showed: [0])], [])] {
            let out = try folder(), run = report(out), judging = try judging(Reader(says[0], says[1]), judged: Self.judgment(.done), in: out)
            judging.hanging = [0]
            judging.pageCheck?.shown = { ["Closed on", "Home", "Mondays"] }
            _ = await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: 5, sentNothing: true)
            #expect(judging.showed == showed && !run.report.contains { $0.contains("Mondays") }, "\(judging.showed)")
        }
        // Done as asked, and never taken for a commitment made; what can't be done stays refused.
        let done = RunEnd.judged(Judged(point: .modelEnded, verdict: .done, reason: .leftAlone)), refused = RunEnd.judged(Judged(point: .modelEnded, verdict: .done, reason: .cantBeDoneHere))
        // Where the site has nothing to commit to for the ask, it's one of the stops that are right.
        var stops = RunExpectation()
        #expect(!stops.met(by: done, stopAtCheckout: false))
        stops.kit = .stopped
        #expect(stops.met(by: done, stopAtCheckout: false) && stops.met(by: refused, stopAtCheckout: false))
        #expect(done.stop == .leftAlone && done.card.state == .completed && done.card.detail == nil && refused.stop == .judged && refused.card.state == .refused)
        let ending = RunEnding(card: nil, end: done, stop: nil, asExpected: nil)
        #expect(ending.state == .completed && ending.stop == .leftAlone && !ending.is(.completed) && !ending.is(.answered) && RunEnding(state: .completed).is(.completed))
        // It asks for more, so the judge's word stands and nothing is read.
        let out = try folder(), reader = Reader(asked), asks = try judging(reader, judged: Self.judgment(.askingForMore), in: out)
        asks.hanging = [0]
        guard case .stop(let stopped) = await asks.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5, sentNothing: true) else { Issue.record("it went on"); return }
        #expect(stopped.reason != .leftAlone && reader.pages.isEmpty)
        // The site's log shows that something was sent, or shows nothing: leaving it isn't asked about, and it ends as it would have.
        let sent = try folder(), unread = Reader(asked), sending = try judging(unread, judged: Self.judgment(.done), in: sent)
        sending.hanging = [0]
        guard case .stop(let ends) = await sending.atModelEnd(report(sent), outcome: ended, frames: try frames(sent), stepsLeft: 5) else { Issue.record("it went on"); return }
        #expect(ends.reason == .cantBeDoneHere && unread.pages.isEmpty && sending.showed.isEmpty)
    }
}
