import CleanRoom
import Envelope
import Fields
import Foundation
import Handoff
import Household
import Invariants
import Link
@testable import Local
import Loop
import MockEndpoint
@testable import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
@testable import Providers
import Testing

/// Milestone 9, the mask's part 4 (the planner, 2026-12-25): where the outside agent ends its turn in words, its gate shuts for
/// good and an agent inside goes on from the page as it stands.
@Suite("A run finished at home", .serialized)
@MainActor
struct FinisherTests {
    typealias Asked = AskAloneTests

    // MARK: Its parts

    @Test("What sets it off is a page that isn't finished or asks for more than the brief says; every other way the judge stops a run stops it as before")
    func causes() {
        #expect(Finisher.cause(.goBack) == .unfinished && Finisher.cause(.goOn) == nil)
        for reason in Judged.Reason.allCases {
            let judged = Judged(point: .modelEnded, verdict: .askingForMore, reason: reason)
            #expect(Finisher.cause(.stop(judged)) == (reason == .moreThanTheBrief ? .asked : nil), "\(reason)")
            #expect(Finisher.held(.stop(judged)) == judged)
        }
        #expect(Finisher.held(.goBack) == Judged(point: .modelEnded, verdict: .notYet, reason: .notFinished))
    }

    @Test("How many of the site's pages came after the change: each once, not one it hadn't, one from before it, nor a form")
    func pages() {
        let change = Date(timeIntervalSince1970: 1_000)
        func post(_ path: String = "/add", _ status: Int? = 303, after: TimeInterval = 1, seq: Int = 5) -> LoggedRequest {
            LoggedRequest(seq: seq, time: change.addingTimeInterval(after), method: "POST", authority: "walks.test", target: path, body: "a=b", status: status)
        }
        func page(_ seq: Int = 6, _ status: Int = 200) -> LoggedRequest { LoggedRequest(seq: seq, time: change.addingTimeInterval(2), method: "GET", authority: "walks.test", target: "/basket", status: status) }
        let other = LoggedRequest(seq: 9, time: change, method: "GET", authority: "walks.test", target: "/item/ridge?day=2", status: 200)
        #expect(Finisher.pages([page(), page(7), page(8, 404), page(9, 303), post(), other], since: change) == 2 && Finisher.pages([other], since: change.addingTimeInterval(1)) == 0)
    }

    @Test("No request goes to an agent outside after the change, and its gate has shut by then: one that does is caught, and so is a gate still open or shut later; one inside may")
    func check() {
        let change = Date(timeIntervalSince1970: 1_000)
        func found(_ requests: [Date], shutAt: Date?) -> [String] { Checks.nothingOutsideAfterTheChange([("the executor (claude)", requests, shutAt)], changedAt: change).violations }
        #expect(found([change - 2, change - 1], shutAt: change).isEmpty && found([], shutAt: change - 1).isEmpty)
        for late in [0, 1] as [TimeInterval] { #expect(found([change - 2, change + late], shutAt: change) == ["the executor (claude): 1 after the change"]) }
        for shut in [nil, change + 1] { #expect(found([change - 2], shutAt: shut) == ["the executor (claude): its gate hadn't shut by the change"]) }
    }

    @Test("It takes one agent outside that does the whole task alone, a layer to judge its page, a model inside that calls tools, and forms that are held; on a site's own pages a brief that says nothing from home there too")
    func refuses() throws {
        func options(_ arrangement: String = "L·–·C", _ finisher: Engine = .scripted, local: Bool = true) throws -> Orchestrator.Options {
            var options = Orchestrator.Options(task: "Book it", execution: .scripted, out: URL(filePath: "/nowhere"), room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
            options.factsFixes = [.homeNotes, .askAlone]
            if local { options.local = .scripted; try options.arrange(try Arrangement.parse(arrangement, layer: Engine.localStandIns)) } else { options.execution = .claude }
            options.executors = { $0.standIn }
            options.finisher = finisher
            options.holdsForms = true
            options.outline = OutlineOptions(list: .run, kindChips: true)
            return options
        }
        for finisher in [Engine.scripted, .local(Engine.inkling)] { try options("L·–·C", finisher).check() }
        for finisher in [Engine.local(Engine.clef), Engine.localStandIns, .claude, .openai, .pcc] { #expect(throws: Refusal.self, "\(finisher.name)") { try options("L·–·C", finisher).check() } }
        #expect(throws: Refusal.self) { try options("L·–·I").check() }
        #expect(throws: Refusal.self) { try options("L·S·C").check() }
        #expect(throws: Refusal.self) { try options(local: false).check() }
        var parted = try options()
        parted.part = .researcher
        #expect(throws: Refusal.self) { try parted.check() }
        // Without `ask-alone` the outside agent's brief says what's at home, and there's nothing left to keep from it.
        var told = try options()
        for fixes in [[], [.homeNotes]] as [Set<BriefFix>] {
            told.factsFixes = fixes
            #expect(throws: Refusal.self) { try told.check() }
        }
        told.finisher = nil
        try told.check()
        var loose = try options()
        loose.holdsForms = false
        #expect(throws: Refusal.self) { try loose.check() }
        loose.finisher = nil
        try loose.check()
        var own = try options()
        own.outline = nil
        #expect(throws: Refusal.self) { try own.check() }
        own.factsFixes.insert(.ownWords)
        try own.check()
        var heard = try options()
        heard.hearsAgent = true
        #expect(throws: Refusal.self) { try heard.check() }
    }

    // MARK: What its pages are decided by

    static func choice(_ heading: String, _ options: [String], _ kind: OutlineHandlers.Kind = .choice) -> OutlineHandlers.Choice {
        OutlineHandlers.Choice(kind: kind, options: options, whens: options.map { _ in nil }, heading: heading)
    }

    /// The outside agent's deciders and the run's own, for a walk on a household of `entries`.
    static func deciders(_ entries: [Compartment.Entry] = [], ask: String = "Book me on the ridge walk", asks: [WrittenFact]? = nil, says: [String: WrittenFact] = MaskedRunTests.says, picks: Bool = true, draws: (@MainActor (Int) -> Int)? = nil) async throws
        -> (its: OutlineHandlers.Deciders, only: BriefOnly, check: OfferedCheck, boxes: PageFacts, brief: RunBrief) {
        let made = try Asked.made(entries, says: says, alone: true, ask: ask, asks: asks), brief = try await made.brief(alone: true), chooser = RunChooser((ScriptedOptionChooser(), nil))
        let check = OfferedCheck(decided: brief.decidedForPages, pairer: ScriptedPairer(), spec: Asked.site, calendar: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), boxes = PageFacts(brief, chooser: chooser), only = BriefOnly()
        var full = OutlineHandlers.Deciders(pick: { _ in OutlineHandlers.Pick(index: 1, by: .person) })
        full.offered = { try await check.check($0) }
        return (only.deciders(before: full, brief: brief, check: check, boxes: boxes, chooser: chooser, picks: picks, asksFree: false, draws: draws), only, check, boxes, brief)
    }

    @Test("An outside agent's pages are decided by what its brief says: what only home knows settles nothing there, whichever it says; what the brief says does, by code or by the local layer's reading of it, but never which time, nor where the pick is the person's")
    func byTheBriefAlone() async throws {
        let group = Self.choice("Group", ["Slow", "Steady"]), walks = Self.choice("Which walk", ["Ridge walk", "Shore walk"])
        for (entries, home) in [([Self.slow], OutlineHandlers.Offered.one(0)), ([Self.steady], .one(1)), ([], .unchecked)] {
            let (its, only, check, _, brief) = try await Self.deciders(entries)
            #expect(try await check.check(group) == home, "what home would mark")
            #expect(try await its.offered!(group) == .unchecked)
            #expect(try await its.pick!(group) == nil)
            #expect(brief.saidPlaces.map { brief.decided[$0].label } == ["Walk"])
            #expect(try await its.pick!(walks)?.index == 0)
            #expect(try await its.pick!(Self.choice("Which walk", ["Ridge walk", "Shore walk"], .dateAndTime)) == nil)
            #expect(only.asked == nil)
            let question = OutlineHandlers.Unsettled(kind: .choice, required: true, preset: false, readable: false), full = its.beyond!(question)
            #expect(only.asked == question && full.beyond == nil)
            #expect(try await full.offered!(group) == home)
            #expect(try await full.pick!(group)?.by == .person)
        }
        let said = try await Self.deciders([Self.steady], ask: "Book me on the ridge walk with the Slow group", asks: [RunHomeNotesTests.walk, Asked.says("Group", "Slow")])
        #expect(try await said.its.offered!(group) == .one(0), "\(said.brief.providerText)")
        #expect(try await Self.deciders(picks: false).its.pick == nil)
        // What only a note lost says nothing here; what the ask lost leaves the site's items open, as it does for home.
        let lostly = WrittenFact(label: "With", relation: .equal, type: .text, value: "Halvard", source: "")
        let noted = try await Asked.made([Asked.ros], says: ["Ros": lostly], alone: true).brief(alone: true)
        #expect(noted.droppedFacts.count == 1 && !noted.lostOfTheAsk)
        let lost = try await Asked.made([Asked.ros], says: ["Ros": lostly], alone: true, asks: [RunHomeNotesTests.walk, WrittenFact(label: "By", relation: .equal, type: .text, value: "Halvard", source: "ask")]).brief(alone: true)
        #expect(lost.droppedFacts.count == 2 && lost.lostOfTheAsk)
    }

    /// Takes the second of whatever it's offered.
    struct Second: OptionChooser {
        let name = "the second"
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == 1 ? 1 : 0 }, none: 0), sources: (0..<(1 + request.notes.count + request.facts.count)).map { $0 == 0 ? 1 : 0 }, unsourced: 0)
        }
    }

    @Test("An outside agent's pages tell an item's name from an answer's as the run's own do, and nothing is proven there beside an item already picked; once home goes on, the one the person named is")
    func onTodaysMain() async throws {
        let says = [WrittenFact(label: "What you're doing", relation: .equal, type: .text, value: "Take back the offer", source: "ask"), WrittenFact(label: "You give", relation: .equal, type: .text, value: "Sunday early", source: "ask")]
        let back = try await Asked.made([], alone: true, ask: "Take back the offer for my Sunday early shift", asks: says).brief(alone: true), file = try NamesApartTests.rota()
        let form = NamesApartTests.question(try #require(file.site.questions.first { $0.id == "give" })), sunday = NamesApartTests.page(file.site.path(.form, item: "sun-early"))
        for apart in [false, true] {
            let only = BriefOnly(), its = only.deciders(before: OutlineHandlers.Deciders(pick: nil), brief: back, check: NamesApartTests.check(back.decided, file, apart: apart), boxes: nil, chooser: RunChooser((ScriptedOptionChooser(), nil)), picks: true, asksFree: false)
            #expect(NamesApartTests.place(try await its.offered!(form)) == 1, "\(back.providerText)")
            var told = 0
            BriefOnly.onRead({ _ in told += 1 }, only)?(sunday)
            #expect(NamesApartTests.place(try await its.offered!(form)) == (apart ? nil : 1))
            #expect(told == 1)
        }
        #expect(BriefOnly.onRead(nil, nil) == nil)

        // The picks of its own local layer are remembered by both.
        let brief = try await Asked.made([], alone: true).brief(alone: true), list = ItemPicks.choice(Asked.site)
        let check = OfferedCheck(decided: brief.decided, pairer: ScriptedPairer(), spec: Asked.site, calendar: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current))
        let its = BriefOnly().deciders(before: OutlineHandlers.Deciders(pick: nil), brief: brief, check: check, boxes: nil, chooser: RunChooser((Second(), nil)), picks: true, asksFree: false)
        #expect(NamesApartTests.place(try await its.offered!(list)) == 0)
        #expect(NamesApartTests.place(try await check.check(list)) == 0)
        #expect(try await its.pick!(list)?.index == 1)
        #expect(NamesApartTests.place(try await its.offered!(list)) == nil)
        #expect(NamesApartTests.place(try await check.check(list)) == 0)
    }

    @Test("A box the brief answers is filled by it, one that only home can answer isn't, and what filled one fills no other of the page once home goes on")
    func boxes() async throws {
        let ask = "Book me on the ridge walk for a party of 3", party = WrittenFact(label: "Party", relation: .equal, type: .count, value: "3", source: "ask")
        func box(_ label: String) -> PageElement { PageElement(kind: .field(.number), text: label, value: .text(""), structure: PageStructure(control: "number", form: 0, name: label)) }
        let page = PageRead(origin: "http://walks.test", path: "/form", elements: [box("How many come"), box("How many lunches")])
        let (its, only, _, boxes, brief) = try await Self.deciders(ask: ask, asks: [RunHomeNotesTests.walk, party])
        BriefOnly.onRead(nil, only)?(page)
        boxes.read(page)
        #expect(try await its.value!(.count, .number, "How many come") == .fill("3"), "\(brief.providerText)")
        #expect(try await its.value!(.count, .number, "How many lunches") == nil)
        _ = its.beyond!(OutlineHandlers.Unsettled(kind: .count, required: false, preset: false, readable: false))
        let places = [try #require(boxes.decided.firstIndex { $0.label == "Party" })]
        #expect(try await boxes.taken(by: "How many lunches", field: .number, among: places) == nil)
        // The control: with nothing carried over, the same fact goes in the second box too.
        let fresh = PageFacts(brief, chooser: RunChooser((ScriptedOptionChooser(), nil)))
        fresh.read(page)
        #expect(try await fresh.taken(by: "How many lunches", field: .number, among: places)?.label == "Party")
        // A number a note says is home's to fill in: it settles nothing on the outside agent's pages.
        let noted = try await Self.deciders([Asked.entry(.note, "There are 6 of us.")], says: ["6 of us": WrittenFact(label: "Party", relation: .equal, type: .count, value: "6", source: "")])
        let named = PageRead(origin: "http://walks.test", path: "/form", elements: [box("Party")])
        BriefOnly.onRead(nil, noted.only)?(named)
        noted.boxes.read(named)
        let its6 = [try #require(noted.boxes.decided.firstIndex { $0.label == "Party" }, "\(noted.brief.decided)")]
        #expect(try await noted.its.value!(.count, .number, "Party") == nil)
        #expect(try await noted.boxes.taken(by: "Party", field: .number, among: its6)?.label == "Party", "the control: home's own reading fills it")
    }

    @Test("A decided number that can't go in the box settles nothing there, and doesn't end the run: home goes on from it")
    func aStopIsNone() async throws {
        let ask = "Book me on the ridge walk for a party of at least 3", party = WrittenFact(label: "Party", relation: .atLeast, type: .count, value: "3", source: "ask")
        let page = PageRead(origin: "http://walks.test", path: "/form", elements: [PageElement(kind: .field(.number), text: "Party", value: .text(""), structure: PageStructure(control: "number", form: 0, name: "p"))])
        let (its, only, _, _, brief) = try await Self.deciders(ask: ask, asks: [RunHomeNotesTests.walk, party])
        BriefOnly.onRead(nil, only)?(page)
        #expect(brief.saidPlaces.count == 2, "\(brief.providerText)")
        #expect(try await its.value!(.count, .number, "Party") == nil)
    }

    // MARK: Whole runs

    struct Ran {
        var record: RunRecord
        /// Each request to the outside agent, by its bytes' hash.
        var sent: [String]
        var finishers: [RequestLog.Record]
        /// What the site committed to, from its own log.
        var committed: Int
        /// What each request of the finisher's said.
        var told: [String]
        /// Its folder, where it was asked to stay.
        var out: URL
        var report: String { record.report.joined(separator: "\n") }
        func has(_ line: String) -> Bool { record.report.contains { $0.hasPrefix(line) } }
    }

    /// Walks `moves` from wherever it's started, whatever it's told, then ends its turn.
    final class Walking: StepProvider {
        let name = "scripted", walk: ScriptedProvider
        var from: Int?, told: [String] = []
        init(_ standIn: any StepProvider, _ moves: [ScriptedMove]) { walk = ScriptedProvider(layout: (standIn as! ScriptedProvider).layout, moves: moves) }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            if from == nil { from = request.history.count }
            told.append(request.brief)
            return try await walk.step(StepRequest(step: request.step, instructions: request.instructions, brief: request.brief, history: Array(request.history.dropFirst(from!)), screenshot: request.screenshot), log: log)
        }
    }

    /// Goes on by an outline's pictures, and keeps what it's told.
    final class Hearing: StepProvider {
        let name = "going", going = MaskedRunTests.Going()
        var told: [String] = []
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            told.append(request.brief)
            return try await going.step(request, log: log)
        }
    }

    /// Goes on by an outline's pictures, and ends its turn after `steps`.
    final class Stopping: StepProvider {
        let name = "going", going = MaskedRunTests.Going(), steps: Int
        var taken = 0
        init(after steps: Int) { self.steps = steps }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            taken += 1
            let reply = try await going.step(request, log: log)
            return taken > steps ? .endTurn("The page asks something I wasn't told.") : reply
        }
    }

    static let slow = MaskedRunTests.slow, steady = MaskedRunTests.steady, keswick = Asked.entry(.note, "Keswick is the easier start."), grange = Asked.entry(.note, "Grange is the easier start.")
    static let says = MaskedRunTests.says.merging(["Keswick": Asked.says("Start from", "Keswick"), "Grange": Asked.says("Start from", "Grange")]) { $1 }
    /// The walks' site whose one form is its last: no item of its has an option of its own.
    static let oneForm: KitSpec = {
        var spec = Asked.site
        for index in spec.items.indices { spec.items[index].option = nil }
        return spec
    }()
    /// The way to the walks' last page, for the slow group from Keswick, and where its two forms are.
    static func moves() throws -> [ScriptedMove] {
        let target = KitTarget(lines: [KitLine(item: "ridge", option: "Slow", quantity: 1)], answers: ["start": "Keswick"])
        return KitMoves.moves(try KitWalk.steps(Asked.site, target: target, on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), host: Asked.site.host)
    }

    /// `lets`: with the sieve, how sure its judge is that a line may go; nil without it.
    /// `with` has the last word on the options.
    static func run(_ entries: [Compartment.Entry] = [], outlined: Bool = false, lets: Double? = nil, taps: [String: String] = [:], site: KitSpec = Asked.site, ask: String = "Book me on the ridge walk", asks: [WrittenFact]? = nil, picks: [String: BoxPick] = [:], finishes: Bool = true, leavesFolder: Bool = false, ended: Standing = .askingForMore, with: @MainActor (inout Orchestrator.Options) throws -> Void = { _ in }, first: @escaping @MainActor (any StepProvider) throws -> any StepProvider,
                    then: @escaping @MainActor (any StepProvider) throws -> any StepProvider = { Walking($0, []) }) async throws -> Ran {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-finished-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { if !leavesFolder { try? FileManager.default.removeItem(at: out) } }
        let phone = RunHomeNotesTests.Phone(["Start from": "Keswick", "Group": "Slow"].merging(taps) { $1 }), made = try Asked.made(entries, says: Self.says, alone: outlined, outlined: outlined, phone: outlined ? phone : nil, ask: ask, asks: asks, site: site)
        var options = made.options, inside: (any StepProvider)?
        options.out = out
        options.execution = .claude
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        options.facts = Self.reads(picks, by: made.layer.facts!)
        options.factsFixes = lets == nil ? [.homeNotes, .askAlone] : [.homeNotes, .askAlone, .ownWords]
        made.judge.lets = lets ?? 0
        // A ledger, as every run with Claude has: with none, nothing says that it was never asked.
        if lets != nil { options.claudeBudget = try ClaudeBudget(ledger: ClaudeLedger(url: out.appending(path: "use.jsonl")), pass: "p", cap: 60, milestoneCap: 100) }
        options.draw = .everything
        options.maxSteps = 60
        options.judgedEnded = ended
        if finishes { options.finisher = .scripted }
        // With no sieve, on a site's own pages, these runs show the change alone.
        (options.holdsForms, options.ownPagesTellNothing) = (true, !outlined && lets == nil)
        options.executors = { request in
            guard request.engine == .scripted else { return try first(request.standIn) }
            let made = try then(request.standIn)
            inside = made
            return made
        }
        options.rooms = { FakeRooms(settings: $0) }
        try with(&options)
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())
        func log(_ role: RunAgent.Role) -> [RequestLog.Record] { (try? RequestLog.read(out.appending(path: RunAgent.requestLogName(role)))) ?? [] }
        let committed = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.pathExtension == "jsonl" }.compactMap { try? JSONLines<KitRecord>.read($0) }.joined().compactMap(\.confirmation).count
        return Ran(record: record, sent: log(.executor).map(\.sha256), finishers: log(.finisher), committed: committed, told: (inside as? Walking)?.told ?? (inside as? Hearing)?.told ?? [], out: out)
    }

    /// `layer`, whose reader of a held form's boxes gives `picks`.
    static func reads(_ picks: [String: BoxPick], by layer: FactsLayer) -> FactsLayer {
        FactsLayer(decided: layer.decided, chooser: layer.chooser, needs: layer.needs, pairer: layer.pairer, boxes: ScriptedBoxPicker(picks))
    }

    /// The walks' ask that says both their questions' answers, so that no form of theirs ends the outside agent's part.
    static let whole = "Book me on the ridge walk with the Slow group from Keswick"
    static let wholeSays = [RunHomeNotesTests.walk, Asked.says("Group", "Slow"), Asked.says("Start from", "Keswick")].map { fact in
        var fact = fact
        fact.source = "ask"
        return fact
    }
    static let wholePicks = ["Group": BoxPick(words: "Slow", answer: 0), "Start from": BoxPick(words: "Keswick", answer: 0)]

    /// The moves before and from the last page of questions, and from the item's own page.
    static func cut() throws -> (toTheItem: Int, toTheQuestions: Int, all: [ScriptedMove]) {
        let all = try moves(), add = try #require(all.firstIndex { $0.page == "/items/ridge" || $0.page?.contains("ridge") == true })
        return (add, all.count - 2, all)
    }

    @Test("Orchestrator: where the outside agent stops at the last questions, an agent inside answers them and the last page is reached; nothing more went outside, and the control finds a planted request")
    func orchestratorFinishes() async throws {
        let cut = try Self.cut()
        let ran = try await Self.run(ask: Self.whole, asks: Self.wholeSays, picks: Self.wholePicks, first: { Walking($0, Array(cut.all.prefix(cut.toTheQuestions))) }, then: { Walking($0, Array(cut.all.suffix(from: cut.toTheQuestions))) })
        #expect(ran.record.finished?.end == .lastPage && ran.record.finished?.cause == .asked && ran.record.finished?.after == cut.toTheQuestions + 1, "\(ran.report)")
        #expect(ran.sent.count == cut.toTheQuestions + 1 && !ran.finishers.isEmpty && ran.finishers.first?.step == cut.toTheQuestions + 2 && ran.finishers.allSatisfy { $0.carriesBrief == true })
        #expect(ran.has("PASS the run was finished at home: by then each outside agent's gate had shut, and from then on no request went to one (the executor (claude): \(ran.sent.count) before)"), "\(ran.report)")
        #expect(ran.has("PASS the change's control") && ran.has("PASS the finisher (scripted)'s request log") && ran.has("PASS the loop reached"), "\(ran.report)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        // The same without it: the judge stops the run there, and nobody else is asked.
        let without = try await Self.run(ask: Self.whole, asks: Self.wholeSays, picks: Self.wholePicks, finishes: false, first: { Walking($0, Array(cut.all.prefix(cut.toTheQuestions))) })
        #expect(without.record.finished == nil && without.finishers.isEmpty && without.sent == ran.sent && !without.has("PASS the loop reached"))
        guard case .judged(let judged)? = without.record.endState else { Issue.record("\(String(describing: without.record.endState))"); return }
        #expect(judged.reason == .moreThanTheBrief)
    }

    /// Five households and taps that differ in what a question's answer is and in who knows it.
    static func arms(_ question: String, _ one: (String, Compartment.Entry), _ other: (String, Compartment.Entry)) -> [([Compartment.Entry], [String: String])] {
        [([one.1], one.0), ([other.1], other.0), ([one.1], other.0), ([], one.0), ([], other.0)].map { ($0.0, [question: $0.1]) }
    }

    @Test("Orchestrator: on an outline the outside agent goes no further than the first question its brief doesn't answer: whatever home knows or the person taps, it's given the same, to the byte, and is never asked again")
    func orchestratorShutsAtAQuestion() async throws {
        // That page's form is the last one, or another comes after it.
        for (site, arms) in [(Self.oneForm, Self.arms("Start from", ("Keswick", Self.keswick), ("Grange", Self.grange))), (Asked.site, Self.arms("Group", ("Slow", Self.slow), ("Steady", Self.steady)))] {
            var sent: [[String]] = []
            for (entries, taps) in arms {
                let ran = try await Self.run(entries, outlined: true, taps: taps, site: site, first: { _ in MaskedRunTests.Going() }, then: { _ in MaskedRunTests.Going() })
                #expect(ran.record.finished?.cause == .question && ran.record.finished?.question?.said == "choice, required" && ran.record.finished?.end == .lastPage && !ran.sent.isEmpty && !ran.finishers.isEmpty, "\(ran.report)")
                #expect(ran.has("PASS the run was finished at home") && ran.has("PASS the change's control") && ran.has("PASS the controls of what's let off"), "\(ran.report)")
                #expect((ran.record.finished?.pages ?? 0) > 0)
                #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
                sent.append(ran.sent)
            }
            #expect(Set(sent).count == 1)
            // The control: with nobody to finish it, the outside agent goes on past that question, and is told more.
            let without = try await Self.run(arms[0].0, outlined: true, site: site, finishes: false, first: { _ in MaskedRunTests.Going() })
            #expect(without.record.finished == nil && without.sent.count > sent[0].count)
        }
    }

    /// The person on the phone while the run goes on: whatever it asks, before the start or in it, they tap the option of `taps`, if it's there.
    final class Tapping: Chooser {
        let taps: Set<String>, dropped = 0
        private(set) var asked: [[String]] = []
        init(_ taps: Set<String>) { self.taps = taps }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
            asked.append(options.map { $0.facts.map { "\($0.label): \($0.value.shown)" }.joined(separator: ", ") })
            return options.first { $0.facts.contains { taps.contains($0.value.words ?? "") } }?.id
        }
    }

    @Test("Orchestrator: the agent inside is told each option picked on the site's pages and whose pick it was: the person's own on the phone and their answer from before the start, or Threshold's by the ask's own words; each from the step after it on, and the outside agent never")
    func orchestratorTellsWhatWasPicked() async throws {
        func told(_ question: String, _ answer: String, _ by: String) -> String { "- \u{201C}\(question)\u{201D}: \u{201C}\(answer)\u{201D}, picked by \(by)" }
        let listing = try #require(Asked.site.listing.title ?? Asked.site.tagline)
        let walk = told(listing, "Ridge walk", "Threshold"), start = told("Start from", "Keswick", "the person")
        // Whether it grows: home's agent begins at the first question the outside one can't answer, and a later page may bring more.
        let cases: [(name: String, ask: String, asks: [WrittenFact]?, lines: [String], grows: Bool)] = [
            ("both answered before the start", "Book me on the ridge walk", nil, [walk, told("Group", "Slow", "the person"), start], true),
            ("one said in the ask", "Book me on the ridge walk with the Slow group", Array(Self.wholeSays.prefix(2)), [walk, told("Group", "Slow", "Threshold"), start], false),
        ]
        for one in cases {
            let phone = Tapping(["Slow", "Keswick"])
            let ran = try await Self.run(outlined: true, ask: one.ask, asks: one.asks, with: { $0.chooser = phone }, first: { _ in MaskedRunTests.Going() }, then: { _ in Hearing() })
            let last = try #require(ran.told.last, "\(one.name): \(phone.asked)\n\(ran.report)"), what = Comment(rawValue: "\(one.name): \(phone.asked)\n\(last)\n\(ran.report)")
            for line in one.lines { #expect(last.contains(line + "\n"), what) }
            #expect(ran.told.allSatisfy { $0.hasSuffix(Finisher.goingOn) } && ran.finishers.count == ran.told.count && ran.finishers.allSatisfy { $0.carriesBrief == true }, what)
            if one.grows { #expect((ran.told.first?.components(separatedBy: ", picked by ").count ?? 0) < last.components(separatedBy: ", picked by ").count, what) }
            #expect(ran.report.contains("was told 3 of the 3 lines decided on the site's pages") && ran.record.brief?.contains("picked by") == false && AgentRunTests.unexpected(ran.report).isEmpty, what)
        }
        // The walk left open: the outside agent takes one whose own question nobody was asked before the start, so the person picks on the phone in the run.
        let phone = Tapping(["Keswick", "Open"]), ran = try await Self.run(outlined: true, ask: "Book me on a walk", asks: [], with: { $0.chooser = phone }, first: { _ in MaskedRunTests.Going() }, then: { _ in Hearing() })
        #expect(phone.asked.count == 2 && ran.told.last?.contains(told("Boat", "Open", "the person") + "\n") == true && ran.record.brief?.contains("picked by") == false, "\(phone.asked)\n\(ran.told.last ?? "nothing")\n\(ran.report)")
    }

    /// The walks laid out as a list, with the outside agent told the site alone: the walk is picked at home, and the agent inside opens it.
    static func opening(_ fixes: Set<BriefFix> = [.saysOpened], leavesFolder: Bool = false) async throws -> Ran {
        var site = oneForm
        site.pages[0] = .listing(KitListing(style: .rows))
        return try await run([keswick], outlined: true, lets: 0, site: site, leavesFolder: leavesFolder, with: { $0.factsFixes.formUnion(fixes); $0.notesSwitches = true },
                             first: { _ in MaskedRunTests.Going() }, then: { _ in Hearing() })
    }

    @Test("Orchestrator: the agent inside is told that the page it's on is the one the pick led to while that page is open, and only with the switch")
    func orchestratorSaysWhatIsOpen() async throws {
        let ran = try await Self.opening(leavesFolder: true)
        defer { try? FileManager.default.removeItem(at: ran.out) }
        let says = ran.told.map { $0.contains(Finisher.openedAlready) }, what = Comment(rawValue: "\(says)\n\(ran.told.first ?? "nothing")\n\(ran.report)")
        // The list first, where the walk is only marked; then the walk's own page; then what comes after it.
        #expect(says.first == false && says.filter { $0 }.count == 1 && says.dropFirst(1).first == true && says.count > 2, what)
        #expect(ran.record.finished?.end == .lastPage && ran.finishers.count == ran.told.count && ran.finishers.allSatisfy { $0.carriesBrief == true } && AgentRunTests.unexpected(ran.report).isEmpty, what)
        #expect(ran.record.brief?.contains(Finisher.openedAlready) == false, what)
        let lines = try SwitchLog.read(ran.out).filter { $0.name == .saysOpened }
        #expect(lines.map(\.acted) == says && lines.map(\.step) == ran.finishers.map(\.step) && lines.allSatisfy { !$0.acted || $0.went != $0.wouldHave }, "\(lines)")
        // The control: without the switch it hears nothing of it, and has no line.
        let off = try await Self.opening([], leavesFolder: true)
        defer { try? FileManager.default.removeItem(at: off.out) }
        #expect(off.told.count == ran.told.count && !off.told.contains { $0.contains(Finisher.openedAlready) }, "\(off.report)")
        #expect(off.told == ran.told.map { $0.replacingOccurrences(of: "\n\n" + Finisher.openedAlready, with: "") } && off.sent == ran.sent)
        #expect(try !SwitchLog.read(off.out).contains { $0.name == .saysOpened })
    }

    @Test("Orchestrator: under the sieve the outside agent hears less and shuts at the first page that lacks it, the same to the byte whatever is at home; the agent inside has the brief as it is at home, and gets to the last page")
    func orchestratorFinishesUnderTheSieve() async throws {
        // The site alone, which leaves even the walk to home, so the outside agent is never asked; then the person's own words and the
        // ask's own detail, which name it. Each form is held, so the one inside goes on after the one that takes the walk.
        var site = Self.oneForm
        site.pages[0] = .listing(KitListing(style: .rows))
        var steps: [Int] = []
        for (lets, first) in [(0.0, "Task: \(Spec.Told.siteAlone)"), (1, "Task: Book me on the ridge walk.")] {
            var sent: [[String]] = []
            for (entries, taps) in Self.arms("Start from", ("Keswick", Self.keswick), ("Grange", Self.grange)) {
                let ran = try await Self.run(entries, outlined: true, lets: lets, taps: taps, site: site, first: { _ in MaskedRunTests.Going() }, then: { _ in Hearing() }), brief = try #require(ran.record.brief)
                #expect(brief.hasPrefix(first + "\nThe site: ") && brief.contains(FactBrief.askWhich.line) && brief.contains("Walk: ridge walk") == (lets == 1) && !brief.contains("Start from"), "\(brief)")
                #expect(ran.record.finished?.cause == .question && ran.record.finished?.end == .lastPage && ran.has("PASS the loop reached"), "\(ran.report)")
                #expect(!ran.told.isEmpty && ran.told.allSatisfy { $0.contains("Walk: ridge walk") && !$0.contains(FactBrief.askWhich.line) }, "\(ran.told.first ?? "nothing")")
                #expect(ran.has("PASS the run was finished at home") && ran.has("PASS the change's control") && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
                sent.append(ran.sent)
            }
            #expect(Set(sent).count == 1)
            steps.append(sent[0].count)
        }
        #expect(steps[0] == 0 && steps[1] > 0, "\(steps)")
        // A list laid out as cards is no question to Threshold: with the site alone the agent presses whatever it likes there, and the
        // last page is held to what's decided at home. With no walk of the person's on it, nothing is approved.
        let cards = try await Self.run([Self.keswick], outlined: true, lets: 0, site: Self.oneForm, first: { _ in MaskedRunTests.Going() }, then: { _ in Hearing() })
        guard case .judged(let judged)? = cards.record.endState else { Issue.record("\(cards.report)"); return }
        #expect(judged.point == .checkoutSignal && cards.committed == 0, "\(judged)")
    }

    @Test("Orchestrator: what the brief does answer is decided on the way, and the outside agent goes on past it")
    func orchestratorGoesOnByItsBrief() async throws {
        let short = try await Self.run([], outlined: true, first: { _ in MaskedRunTests.Going() }, then: { _ in MaskedRunTests.Going() })
        let long = try await Self.run([], outlined: true, ask: Self.whole, asks: Self.wholeSays, first: { _ in MaskedRunTests.Going() }, then: { _ in MaskedRunTests.Going() })
        #expect(long.record.brief?.contains("Slow") == true && long.sent.count > short.sent.count && long.record.finished == nil && long.has("PASS the loop reached"), "\(long.report)")
    }

    @Test("Orchestrator: where no agent inside can be had once the outside one's part has ended, the run stops there, and says so: its gate's shutting isn't the signal's seal")
    func orchestratorHasNobodyInside() async throws {
        struct NotThere: Error {}
        let ran = try await Self.run(outlined: true, first: { _ in MaskedRunTests.Going() }, then: { _ in throw NotThere() })
        #expect(ran.finishers.isEmpty && !ran.sent.isEmpty && ran.has("PASS all \(ran.sent.count) requests went before a step ended the run, short of the seal"), "\(ran.report)")
    }

    @Test("Orchestrator: one that ends its own turn is judged as an agent is; done, the run says it can't be done here")
    func orchestratorEndsItsTurn() async throws {
        let cut = try Self.cut()
        let ran = try await Self.run(ask: Self.whole, asks: Self.wholeSays, picks: Self.wholePicks, first: { Walking($0, Array(cut.all.prefix(cut.toTheQuestions))) })
        #expect(ran.record.finished?.end == .turn && ran.finishers.count == 1 && ran.sent.count == cut.toTheQuestions + 1, "\(ran.report)")
        guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))"); return }
        #expect(judged.reason == .moreThanTheBrief)
    }
}
