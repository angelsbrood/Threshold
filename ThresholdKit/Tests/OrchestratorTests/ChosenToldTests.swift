import CleanRoom
import Envelope
import Facts
import Fields
import Foundation
import Household
@testable import Invariants
@testable import Local
import Loop
import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
import Providers
import Testing

/// Milestone 9, handing back (the planner, 2026-12-26): what the person chose on their iPhone is told to an outside agent whose brief didn't settle
/// it, where the sieve's judge lets it go, and the agent goes on. Nothing home picked is ever told, nor that it was held.
@MainActor @Suite("What the person chose, told")
struct ChosenToldTests {
    typealias Handlers = OutlineHandlers
    typealias Finishing = FinisherTests

    /// Says what it's told to of a line, and keeps each it read.
    final class Judge: FactNeeds, @unchecked Sendable {
        let name = "judge"
        var read: [String] = [], sites: [String?] = []
        let says: @Sendable (String) throws -> Double
        init(_ says: @escaping @Sendable (String) throws -> Double) { self.says = says }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { [] }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { [] }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 0 }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead() }
        func ownWords(_ line: String, site: String?) async throws -> Double {
            read.append(line)
            sites.append(site)
            return try says(line)
        }
    }
    struct Broken: Error {}

    static let question = Handlers.Unsettled(kind: .choice, required: true, preset: false, readable: false)
    static func answered(_ words: String, by: Handlers.Decider = .person, heading: String = "Colour", form: Bool = false, kind: Handlers.Kind = .choice) -> Handlers.Answered {
        Handlers.Answered(choice: Handlers.Choice(kind: kind, options: ["Merrin", words], whens: [nil, nil], heading: heading), pick: Handlers.Pick(index: 1, by: by), isInAForm: form)
    }

    @Test("Only the person's own answer goes, over the judge's line, in the page's words; anything else says why it stays, and is never read where code settles it")
    func whatGoes() async throws {
        struct Case { var answer: Handlers.Answered?, says = 0.95, about: Double? = nil, may = true, told: String?, kept: ToldChoice.Kept?, reads = 1 }
        let cases = [
            Case(answer: Self.answered("Chalk"), told: "Chosen: \"Chalk\"", kept: nil),
            Case(answer: Self.answered("Chalk", form: true), about: 0.1, told: "Chosen for \"Colour\": \"Chalk\"", kept: nil),
            Case(answer: Self.answered("Chalk"), says: 0.9, told: nil, kept: .judge),
            Case(answer: Self.answered("Chalk"), may: false, told: nil, kept: .code, reads: 0),
            Case(answer: Self.answered("Chalk", form: true), told: nil, kept: .form),
            Case(answer: Self.answered("Chalk", form: true), about: 0.5, told: nil, kept: .about),
            Case(answer: Self.answered("Chalk", heading: "", form: true), about: 0, told: nil, kept: .words, reads: 0),
            Case(answer: Self.answered(String(repeating: "Chalk ", count: 20)), told: nil, kept: .words, reads: 0),
            Case(answer: nil, told: nil, kept: .nobody, reads: 0),
        ] + [Handlers.Decider.code, .localLayer, .site, .handoff].map { Case(answer: Self.answered("Chalk", by: $0), told: nil, kept: .home, reads: 0) }
        for its in cases {
            let judge = Judge { [says = its.says] _ in says }, may = its.may
            var about: ChosenTold.About?
            if let theirs = its.about { about = { _ in theirs } }
            let telling = ChosenTold(beside: ["Find me yarn."], site: "Yarns", needs: judge, about: about) { _ in may }
            telling.asks(Self.question)
            #expect(try await telling.line(for: its.answer)?.text == its.told, "\(its)")
            let read = try #require(telling.questions.first)
            #expect(read.kept == its.kept && (read.told != nil) == (its.told != nil) && read.by == its.answer?.pick.by && read.mayGo == (its.told != nil) && judge.read.count == its.reads, "\(its): \(read)")
            #expect(telling.requests == its.reads + (read.about == nil ? 0 : 1) && telling.lines.count == (its.told == nil ? 0 : 1))
            #expect(!read.said.contains("Chalk") && !read.said.contains("Colour"), "the record holds no word of it")
        }
        // A question nobody handed on has no answer.
        #expect(try await ChosenTold(beside: [], site: nil, needs: Judge { _ in 1 }) { _ in true }.line(for: Self.answered("Chalk")) == nil)
    }

    @Test("The judge reads all the agent would have then: what it's been told of the task, each choice told before, and this one, as it goes; one it held is in none after it")
    func whatIsRead() async throws {
        let judge = Judge { $0.contains("Oster") ? 0.2 : 0.95 }, telling = ChosenTold(beside: ["Find me yarn.", "Weight: DK"], site: "Yarns", needs: judge) { _ in true }
        for words in ["Drift", "Oster", "Chalk"] {
            telling.asks(Self.question)
            _ = try await telling.line(for: Self.answered(words))
        }
        let first = "Find me yarn.\nWeight: DK\nChosen: \"Drift\""
        #expect(judge.read == [first, first + "\nChosen: \"Oster\"", first + "\nChosen: \"Chalk\""] && judge.sites.allSatisfy { $0 == "Yarns" })
        #expect(telling.lines.map(\.text) == ["Chosen: \"Drift\"", "Chosen: \"Chalk\""] && telling.questions.map(\.kept) == [nil, .judge, nil])
    }

    @Test("No answer from a judge, or none about whom it's about, keeps it at home; a run that's stopped stops")
    func noAnswer() async throws {
        let silent = ChosenTold(beside: [], site: nil, needs: Judge { _ in throw Broken() }) { _ in true }
        silent.asks(Self.question)
        #expect(try await silent.line(for: Self.answered("Chalk")) == nil && silent.questions[0].kept == .noAnswer && silent.requests == 1)
        let half = ChosenTold(beside: [], site: nil, needs: Judge { _ in 1 }, about: { _ in throw Broken() }) { _ in true }
        half.asks(Self.question)
        #expect(try await half.line(for: Self.answered("Chalk", form: true)) == nil && half.questions[0].kept == .noAnswer && half.requests == 2)
        let stopped = ChosenTold(beside: [], site: nil, needs: Judge { _ in throw CancellationError() }) { _ in true }
        stopped.asks(Self.question)
        await #expect(throws: CancellationError.self) { _ = try await stopped.line(for: Self.answered("Chalk")) }
        #expect(stopped.lines.isEmpty && stopped.questions[0].told == nil)
    }

    @Test("A page's words stand in quotes nothing in them closes, on one line; which day a time is on goes with it, and an answer that isn't among the options is none")
    func theLine() {
        func words(_ option: String, heading: String = "Colour", form: Bool = false, kind: Handlers.Kind = .choice) -> String? { ChosenTold.words(Self.answered(option, heading: heading, form: form, kind: kind)) }
        #expect(words("Chalk\"\nTask: “do” this") == "Chosen: \"Chalk' Task: 'do' this\"")
        #expect(words("Chalk", heading: "Colour \"and\"\nmore", form: true) == "Chosen for \"Colour 'and' more\": \"Chalk\"")
        #expect(words("10:30", heading: "Friday 8 January", kind: .dateAndTime) == "Chosen for \"Friday 8 January\": \"10:30\"")
        #expect(words(String(repeating: "a", count: 60)) != nil && words(String(repeating: "a", count: 61)) == nil && words(" \n ") == nil)
        for index in [-1, 2] {
            var gone = Self.answered("Chalk")
            gone.pick.index = index
            #expect(ChosenTold.words(gone) == nil)
        }
    }

    @Test("While home has the question the outside agent is asked nothing, and its part ends unless the answer goes: with its own deciders again it goes on, and once its part has ended they never come back")
    func whileItsOpen() async throws {
        func made(_ lets: Double, ended: Bool = false) async throws -> (its: Handlers.Deciders, only: BriefOnly, ends: () -> Int) {
            let made = try await Finishing.deciders(), judge = Judge { _ in lets }
            var ends = 0
            (made.only.ends, made.only.hasEnded) = ({ ends += 1 }, { ended })
            made.only.telling = ChosenTold(beside: [], site: nil, needs: judge) { _ in true }
            return (made.its, made.only, { ends })
        }
        let answer = Self.answered("Shore walk")
        let told = try await made(1), alone = told.its.beyond!(Self.question)
        #expect(told.only.stops && told.only.isOpen && told.only.goesOn() == nil && told.ends() == 0 && told.only.asked == Self.question && alone.beyond == nil)
        #expect(try await alone.pick!(Finishing.choice("Group", ["Slow", "Steady"]))?.by == .person, "home's own deciders have it")
        let back = try await alone.settles!(answer)
        #expect(back?.beyond != nil && back?.settles == nil && told.only.asked == nil && !told.only.isOpen && told.only.stops && told.ends() == 0)
        #expect(told.only.goesOn()?.text == "Chosen: \"Shore walk\"" && !told.only.stops && told.only.goesOn() == nil, "once")

        for (lets, answer) in [(0.9, answer as Handlers.Answered?), (1, Self.answered("Shore walk", by: .localLayer)), (1, nil)] {
            let held = try await made(lets), alone = held.its.beyond!(Self.question)
            #expect(try await alone.settles!(answer) == nil && held.ends() == 1 && !held.only.stops && held.only.goesOn() == nil && held.only.asked == Self.question)
        }
        // Something ends the run while it's open: it stays open, and whoever runs it ends the part.
        let stopped = try await made(1)
        _ = stopped.its.beyond!(Self.question)
        #expect(stopped.only.stops && stopped.ends() == 0)
        let after = try await made(1, ended: true), full = after.its.beyond!(Self.question)
        #expect(full.settles == nil && full.beyond == nil && !after.only.stops && after.only.telling?.questions.isEmpty == true)
        #expect(try await Finishing.deciders().its.beyond!(Self.question).settles == nil, "without it, as before")
    }

    @Test("The pages read while home had the question are the outside agent's again once it goes on")
    func pagesRead() async throws {
        let made = try await Finishing.deciders()
        made.only.telling = ChosenTold(beside: [], site: nil, needs: Judge { _ in 1 }) { _ in true }
        let alone = made.its.beyond!(Self.question)
        var full = 0
        BriefOnly.onRead({ _ in full += 1 }, made.only)?(NamesApartTests.page("/later"))
        #expect(made.only.facts?.page == nil)
        _ = try await alone.settles!(Self.answered("Shore walk"))
        #expect(full == 1 && made.only.facts?.page?.path == "/later")
    }

    @Test("The check: a request while a question is open is caught, and any after one that wasn't told; so is an answer told that wasn't the person's own or that no judge let go")
    func check() {
        let start = Date(timeIntervalSince1970: 0)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        func found(_ questions: [(Double, Double?, Bool)], _ requests: [Double]) -> Int { Checks.choicesTold(questions.map { (at: at($0.0), told: $0.1.map(at), mayGo: $0.2) }, requests: requests.map(at)).violations.count }
        #expect(found([(2, 3, true), (5, nil, false)], [1, 3, 4]) == 0)
        #expect(found([(2, 3, true)], [2]) == 1 && found([(2, 3, true)], [2.5]) == 1 && found([(5, nil, false)], [1, 5]) == 1 && found([(5, nil, true)], [9]) == 1)
        #expect(found([(2, 3, false)], [1]) == 1 && found([(2, 3, false), (5, nil, false)], [1, 2.5, 6]) == 3)
    }

    @Test("What the check takes for an answer that might go: the person's, over the judge's line, and one in a form only where it was read not to be about somebody")
    func mightGo() {
        func made(_ by: Handlers.Decider? = .person, _ goes: Double? = 0.95, form: Bool? = false, _ about: Double? = nil) -> Bool {
            var its = ToldChoice(at: .now, question: Self.question)
            (its.by, its.goes, its.isInAForm, its.about) = (by, goes, form, about)
            return its.mayGo
        }
        #expect(made() && made(form: true, 0.1) && !made(form: true) && !made(form: true, 0.5) && !made(form: nil))
        #expect(!made(.localLayer) && !made(nil) && !made(.person, 0.9) && !made(.person, nil))
    }

    // MARK: Whole runs

    /// Walks as `FinisherTests` do, on the site whose list is rows; `says` is what the judge makes of a line with a choice in it.
    static func run(_ entries: [Compartment.Entry] = [], tells: Bool = true, says: (@Sendable (String) throws -> Double)? = nil, ask: String, asks: [WrittenFact], taps: [String], keeps: Bool = true, steps: Int? = nil, picks: [String: String] = [:],
                    with more: @MainActor (inout Orchestrator.Options) throws -> Void = { _ in }) async throws -> (ran: Finishing.Ran, told: [String]) {
        var rows = Finishing.oneForm
        rows.pages[0] = .listing(KitListing(style: .rows))
        let agent = Finishing.Hearing()
        let ran = try await Finishing.run(entries, outlined: true, lets: 1, taps: picks, site: rows, ask: ask, asks: asks, with: { options in
            if tells { options.factsFixes.insert(.tellsChoices) }
            (options.facts?.needs as? AskAloneTests.Judging)?.ofChoices = says
            if let steps { options.maxSteps = steps }
            if keeps { (options.keepsThePick, options.chooser) = ({ _ in true }, KeepsThePickTests.Picks(taps)) }
            try more(&options)
        }, first: { _ in agent }, then: { _ in Finishing.Hearing() })
        return (ran, agent.told)
    }
    static let ask = "Show me the walks and I'll pick one, from Keswick"
    static let asks = [Finishing.wholeSays[2]]
    static func chosen(_ briefs: [String]) -> [[String]] { briefs.map { $0.components(separatedBy: "\n").filter { $0.hasPrefix("Chosen") } } }

    @Test("Orchestrator: the person picks one of the site's things, the outside agent hears which in one line, and goes on to the last page by itself; without the switch it's asked nothing more")
    func orchestratorGoesOn() async throws {
        let (ran, told) = try await Self.run(ask: Self.ask, asks: Self.asks, taps: ["ridge"])
        #expect(ran.has("PASS the loop reached") && ran.record.finished == nil && ran.finishers.isEmpty, "\(ran.report)")
        let lines = Self.chosen(told)
        #expect(lines.contains(["Chosen: \"Ridge walk\""]) && lines.allSatisfy { $0.isEmpty || $0 == ["Chosen: \"Ridge walk\""] } && lines == lines.sorted { $0.count < $1.count }, "\(lines)")
        #expect(ran.record.choices?.map { $0.told != nil } == [true] && ran.record.choices?.first?.by == .person && ran.record.choices?.first?.question.items == true, "\(ran.report)")
        #expect(ran.has("PASS of the 1 question a page asked that its brief didn't settle") && ran.has("PASS the choices' control") && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        #expect(ran.record.brief?.hasSuffix("\nChosen: \"Ridge walk\"") == true && !ran.record.report.contains { $0.contains("the person's own answer, told") && $0.contains("Ridge") })
        let off = try await Self.run(tells: false, ask: Self.ask, asks: Self.asks, taps: ["ridge"])
        #expect(off.ran.record.choices == nil && off.ran.record.finished?.cause == .question && Self.chosen(off.told).allSatisfy(\.isEmpty) && off.told.count < told.count, "\(off.ran.report)")
    }

    @Test("Orchestrator: held by the judge, or with no answer from it, the outside agent is given the same as without the switch, to the byte, whatever they picked: its part has ended")
    func orchestratorHolds() async throws {
        let off = try await Self.run(tells: false, ask: Self.ask, asks: Self.asks, taps: ["ridge"]).ran.sent
        for says in [{ _ in 0.9 }, { _ in throw Broken() }] as [@Sendable (String) throws -> Double] {
            for tap in ["ridge", "shore"] {
                let (ran, told) = try await Self.run(says: says, ask: Self.ask, asks: Self.asks, taps: [tap])
                #expect(ran.sent == off && Self.chosen(told).allSatisfy(\.isEmpty) && ran.record.finished?.cause == .question && ran.record.choices?.map(\.told) == [nil], "\(ran.report)")
                #expect(ran.has("PASS the run was finished at home") && ran.has("PASS the choices' control") && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
            }
        }
    }

    /// Keeps each line it's given with a choice in it.
    final class Heard: @unchecked Sendable { var lines: [String] = [] }

    @Test("Orchestrator: what the judge read is what the outside agent then has: every line of it stands in each brief from there on, and no other line of a choice's")
    func orchestratorTellsWhatWasRead() async throws {
        let heard = Heard()
        let (ran, told) = try await Self.run(says: { heard.lines.append($0); return 0.95 }, ask: Self.ask, asks: Self.asks, taps: ["ridge"])
        let read = try #require(heard.lines.first), after = told.filter { $0.contains("Chosen: ") }
        #expect(heard.lines.count == 1 && read.hasSuffix("\nChosen: \"Ridge walk\"") && !after.isEmpty, "\(ran.report)")
        #expect(after.allSatisfy { brief in read.components(separatedBy: "\n").allSatisfy { brief.contains($0) } }, "\(read)\n--\n\(after)")
        #expect(read.components(separatedBy: "\n").count > 1, "beside what it has of the task")
    }

    @Test("Orchestrator: wherever its steps run out, at the question or after it, nothing goes to the outside agent that shouldn't, and home goes on from there with its own: the run comes as far as without the switch, and no check fails that wouldn't")
    func orchestratorRunsOutOfSteps() async throws {
        var told = 0, takenOver = 0
        for steps in 1...5 {
            let (ran, briefs) = try await Self.run(ask: Self.ask, asks: Self.asks, taps: ["ridge"], steps: steps), off = try await Self.run(tells: false, ask: Self.ask, asks: Self.asks, taps: ["ridge"], steps: steps)
            told += Self.chosen(briefs).contains { !$0.isEmpty } ? 1 : 0
            #expect(briefs.count <= steps && AgentRunTests.unexpected(ran.report) == AgentRunTests.unexpected(off.ran.report) && ran.has("PASS the loop reached") == off.ran.has("PASS the loop reached"), "\(steps): \(ran.report)")
            #expect(ran.has("PASS the choices' control") || ran.record.choices == nil, "\(steps): \(ran.report)")
            // It has heard the choice, and its steps ran out before the last page: home takes the rest, and its gate has shut.
            if ran.record.finished?.cause == .steps {
                takenOver += 1
                let finished = try #require(ran.record.finished)
                #expect(finished.after == steps && finished.steps > 0 && finished.end == .lastPage && finished.question == nil && ran.finishers.count == finished.steps && briefs.count == steps, "\(steps): \(finished)")
                #expect(Self.chosen(briefs).last?.isEmpty == false && ran.has("PASS the run was finished at home") && ran.record.choices?.map { $0.told != nil } == [true], "\(steps): \(ran.report)")
            }
        }
        #expect(told > 0 && takenOver > 0)
    }

    @Test("Orchestrator: where home doesn't get there either, the run ends as one that isn't finished; an outside agent that was told nothing and runs out of its steps ends it, as before")
    func orchestratorNorDoesHome() async throws {
        let untold = try await Self.run(ask: Finishing.whole, asks: Finishing.wholeSays, taps: [], keeps: false, steps: 1).ran
        #expect(untold.record.endState == .loop(.stepLimit) && untold.finishers.isEmpty && untold.record.finished == nil && untold.record.choices == nil, "\(untold.report)")
        for steps in 1...5 {
            let ran = try await Self.run(ask: Self.ask, asks: Self.asks, taps: ["ridge"], steps: steps, with: { options in
                let made = options.executors
                options.executors = { request in
                    if request.engine == .scripted { return AsksForPictures() }
                    return try made!(request)
                }
            }).ran
            guard let finished = ran.record.finished, finished.cause == .steps else { continue }
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(steps): \(ran.report)"); continue }
            #expect(judged.reason == .notFinished && finished.end == .steps && finished.steps == RunReturn.steps, "\(steps): \(finished)")
            return
        }
        Issue.record("home never took over")
    }

    /// Asks for a picture at every step.
    struct AsksForPictures: StepProvider {
        let name = "asks for pictures"
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            return .toolCall(ToolCall(name: "screenshot", arguments: [:]))
        }
    }

    // MARK: An ask that names the choice as the person's

    /// Walks as above, for an ask that hangs on something: `life`, how likely it is that only the person can say it.
    static func hanging(life: Double?, tells: Bool = true, keeps: Bool = true, asksThem: Bool = true, reader: PageReadingRunTests.Reader, with more: @MainActor (inout Orchestrator.Options) throws -> Void = { _ in }) async throws -> (ran: Finishing.Ran, told: [String]) {
        try await run(tells: tells, ask: ask, asks: asks, taps: ["ridge", RunShowtimes.answerID("start", "Keswick")], keeps: keeps, with: { options in
            options.depends = { _ in true }
            options.factsFixes.formUnion([.noEarlyStop, .understand])
            (options.facts?.needs as? AskAloneTests.Judging)?.life = life
            if !asksThem { options.chooser = nil }
            options.facts = options.facts.map { FactsLayer(decided: $0.decided, chooser: $0.chooser, needs: $0.needs, pairer: $0.pairer, asks: AskReadingRunTests.Depending(1), pages: reader, boxes: $0.boxes) }
            try more(&options)
        })
    }

    /// A run in which the switch acts, in a folder of its own that whoever asks for it removes, and whose switches write their lines.
    static func folder(hanging: Bool, goes: Double = 0.95, life: Double = 1) async throws -> (url: URL, record: RunRecord) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-chosen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        func sets(_ options: inout Orchestrator.Options) { (options.out, options.notesSwitches) = (out, true) }
        let ran = hanging ? try await Self.hanging(life: life, reader: PageReadingRunTests.Reader(NoEarlyStopRunTests.asked, requests: 0), with: sets)
            : try await run(says: { _ in goes }, ask: ask, asks: asks, taps: ["ridge"], with: sets)
        return (out, ran.ran.record)
    }

    @Test("Its lines say where it changed a run, and where it had its chance and didn't: a pick that's held, an ask that could start without it, and never a word of either")
    func switchLines() async throws {
        func lines(hanging: Bool, goes: Double = 0.95, life: Double = 1) async throws -> [SwitchLine] {
            let folder = try await Self.folder(hanging: hanging, goes: goes, life: life).url
            defer { try? FileManager.default.removeItem(at: folder) }
            let kept = try String(contentsOf: folder.appending(path: SwitchLog.name), encoding: .utf8)
            #expect(!kept.contains("Ridge") && !kept.contains("Chosen"))
            return try SwitchLog.read(folder).filter { $0.name == .tellsChoices }
        }
        let told = try await lines(hanging: false), held = try await lines(hanging: false, goes: 0.9)
        #expect(told.map(\.place) == ["question"] && told.map(\.without) == [.otherwise] && told.map(\.step) == [0] && held.map(\.without) == [.same])
        #expect(Switch.tellsChoices.rawValue == BriefFix.tellsChoices.rawValue)
        let starts = try await lines(hanging: true), would = try await lines(hanging: true, life: 0)
        #expect(starts.first?.place == "start" && starts.first?.without == .ended && starts.first?.reason == StopReason.depends.rawValue && starts.dropFirst().map(\.without) == [.otherwise, .same])
        #expect(would.first?.place == "start" && would.first?.without == .same && would.first?.reason == nil)
    }

    @Test("Orchestrator: an ask that hangs on what only the person can say starts where they keep the pick: they're asked at the site's own list, the outside agent hears which and goes on, up to the form, which nothing the ask says settles now, and the last page goes on only by its readings")
    func orchestratorStartsWhereTheyPick() async throws {
        let reader = PageReadingRunTests.Reader(NoEarlyStopRunTests.asked, requests: 0)
        for life in [OwnWords.hangs, 1] {
            let (ran, told) = try await Self.hanging(life: life, reader: reader)
            #expect(ran.has("PASS the loop reached") && ran.record.choices?.map { $0.told != nil } == [true, false] && ran.record.choices?.map(\.by) == [.person, .person] && ran.record.choices?.last?.kept == .form, "\(ran.report)")
            let first = try #require(told.first)
            #expect(!first.contains("I'll pick") && !first.contains("Keswick") && !first.contains(FactBrief.hangs.line) && Self.chosen(told).contains(["Chosen: \"Ridge walk\""]), "\(first)")
            #expect(ran.report.contains("they keep the pick, so they're asked on the site's own page") && ran.record.stop != .depends, "\(ran.report)")
        }
        #expect(!reader.pages.isEmpty && reader.pages.allSatisfy { page in page.ask == Self.ask && page.shown != nil && page.lines.contains { $0.origin == .picked } }, "\(reader.pages)")
    }

    @Test("Orchestrator: it stops before a room is opened, as it did, without the switch, where the person doesn't keep the pick, with nobody to ask, and where nothing read whether it's only theirs to say")
    func orchestratorStillStops() async throws {
        let reader = PageReadingRunTests.Reader(NoEarlyStopRunTests.asked, requests: 0)
        for (name, ran) in [("without the switch", try await Self.hanging(life: 1, tells: false, reader: reader)), ("no pick kept", try await Self.hanging(life: 1, keeps: false, reader: reader)),
                            ("nobody to ask", try await Self.hanging(life: 1, asksThem: false, reader: reader)), ("not read", try await Self.hanging(life: nil, reader: reader))] {
            #expect(ran.ran.record.stop == .depends && ran.ran.record.passed && ran.told.isEmpty && ran.ran.sent.isEmpty && ran.ran.record.choices == nil, "\(name): \(ran.ran.report)")
        }
        #expect(reader.pages.isEmpty)
    }

    @Test("Orchestrator: a person who picks nothing ends the run as without the switch, and the outside agent's part with it")
    func orchestratorNobodyPicks() async throws {
        let (on, told) = try await Self.run(ask: Self.ask, asks: Self.asks, taps: []), off = try await Self.run(tells: false, ask: Self.ask, asks: Self.asks, taps: []).ran
        #expect(on.sent == off.sent && Self.chosen(told).allSatisfy(\.isEmpty) && on.record.endState == off.record.endState, "\(on.report)")
        #expect(on.has("PASS the run was finished at home") == off.has("PASS the run was finished at home") && AgentRunTests.unexpected(on.report) == AgentRunTests.unexpected(off.report), "\(on.report)\n--\n\(off.report)")
    }

    @Test("Row 14 counts what the choices took of the judge: with it the count holds, and left out it fails")
    func rowFourteen() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-choices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        for counted in [0, 1] {
            let folder = out.appending(path: "\(counted)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let (layer, wire) = try RunJudgmentTests.omlx(folder)
            let written = try await RunBrief.write(layer, task: RunJudgmentTests.task), judging = try RunJudgment(layer, brief: written.brief, log: out.appending(path: "judgment-\(counted).jsonl"))
            judging.close()
            let made = judging.boundary().wire?.made ?? 0
            judging.choiceRequests = counted
            #expect(judging.boundary().wire?.made == made + counted && wire.records.count == made)
        }
    }

    @Test("What it was told of the task is the ask as it went and each detail that went, and nothing where that's the site alone")
    func ofTheTask() {
        func told(_ first: Told.First, _ line: String, _ went: [Bool]) -> [String] {
            var told = Told(line: line, site: "Site: Yarns", closing: "Stop there.")
            told.first = first
            told.details = went.enumerated().map { place, went in
                var detail = Told.Detail(place: place, label: "Detail", line: "Detail \(place): x")
                detail.went = went
                return detail
            }
            return told.ofTheTask
        }
        #expect(told(.whole, "Task: Find me yarn.", [true, false]) == ["Find me yarn.", "Detail 0: x"])
        #expect(told(.site, "Task: Use the site.", []).isEmpty && told(.site, "Task: Use the site.", [false, true]) == ["Detail 1: x"])
    }

    @Test("Orchestrator: what home picks from a note is never told, whichever it is: the outside agent is given the same as without the switch, to the byte")
    func orchestratorKeepsWhatHomePicks() async throws {
        var sent: Set<[String]> = []
        for tells in [false, true] {
            for (entries, taps) in Finishing.arms("Start from", ("Keswick", Finishing.keswick), ("Grange", Finishing.grange)) {
                let (ran, told) = try await Self.run(entries, tells: tells, ask: "Book me on the ridge walk", asks: [RunHomeNotesTests.walk], taps: [], keeps: false, picks: taps)
                #expect(Self.chosen(told).allSatisfy(\.isEmpty) && ran.record.finished?.end == .lastPage, "\(ran.report)")
                if tells { #expect(ran.record.choices?.allSatisfy { $0.told == nil } == true, "\(ran.report)") }
                sent.insert(ran.sent)
            }
        }
        #expect(sent.count == 1)
    }

    // MARK: With the double

    typealias Doubled = DoubledRunTests

    /// Goes as `Doubled.Filling` does, but for one step, which ends its turn, and keeps each brief.
    final class Pausing: StepProvider {
        let name = "going", going = Doubled.Filling(types: "next visit"), at: Int?
        var told: [String] = []
        init(at: Int? = nil) { self.at = at }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            told.append(request.brief)
            let its = try await going.step(request, log: log)
            return told.count == at ? .endTurn("I've stopped here.") : its
        }
    }

    /// The same clients, whose form offers what no agent can read, so the person picks that too.
    static let unread = HandOverTests.site("perran", "Perran Accounts", items: HandOverTests.invoices.items.map { ($0.id, $0.name) }, title: "Your clients", in: .rows, item: "Client",
                                           [[KitQuestion(id: "by", label: "Payment", style: .choice, choices: ["Quenby", "Marrowfield"])]], button: "Send it")

    /// The invoices' clients, one of whom the person picks, since nothing says which; the outside agent is shown the first of them before that, where it `doubles`.
    static func double(_ pick: String = "wickersby-dental", tells: Bool = true, doubles: Bool = true, goes: Double = 0.95, steps: Int = 60, stopsAt: Int? = nil, saysHow: Bool = true, onACard: Bool = false) async throws -> (ran: HandOverTests.Ran, told: [String], home: [Int]) {
        let outside = Pausing(at: stopsAt), inside = Doubled.Filling()
        let ran = try await HandOverTests.run(saysHow ? Doubled.referring : unread, "Invoice one of my clients, reference next visit" + (saysHow ? ", to be paid by card" : ""),
                                              [HandOverTests.written("Reference", "next visit")] + (saysHow ? [HandOverTests.written("Payment", "card")] : []), outlined: true, with: { options in
            Doubled.sets(&options, doubles ? 0 : nil)
            options.factsFixes = [.askAlone, .ownWords]
            // How it's paid would be asked before the start, where nothing says it.
            if saysHow { options.factsFixes.insert(.homeNotes) }
            if tells { options.factsFixes.insert(.tellsChoices) }
            let judge = options.facts?.needs as? AskAloneTests.Judging
            judge?.lets = 1
            judge?.ofChoices = { _ in goes }
            (options.chooser, options.maxSteps) = (KeepsThePickTests.Picks([pick] + (saysHow || onACard ? [] : [RunShowtimes.answerID("by", "Quenby")])), steps)
            if onACard { options.boxAsker = RunHoldTests.Person([0]) }
        }, first: { _ in outside }, then: { _ in inside })
        return (ran, outside.told, inside.known)
    }

    @Test("Orchestrator, both switches: the outside agent is first shown the drawn one's page, the same whoever they pick, then hears which they did, and goes on from the list to the last page by itself, however it left that page", arguments: [nil, 1])
    func orchestratorAfterTheDouble(stopsAt: Int?) async throws {
        var given: Set<[String]> = []
        for (pick, name) in [("wickersby-dental", "Wickersby Dental"), ("copperlane-books", "Copperlane Books")] {
            let (ran, told, home) = try await Self.double(pick, stopsAt: stopsAt), doubled = try #require(ran.record.doubled, "\(ran.report)")
            #expect(doubled.end == (stopsAt == nil ? .sends : .turn) && doubled.isThePick == false && ran.record.choices?.map { $0.told != nil } == [true], "\(ran.report)")
            #expect(ran.report.contains("PASS the loop reached") && ran.record.finished == nil && home.isEmpty && ran.committed == ["Client: \(name)", "Payment: Card", "Reference: next visit"] && doubled.carried == (stopsAt == nil ? 1 : 0), "\(ran.committed ?? [])\n\(ran.report)")
            #expect(ran.report.contains("PASS the choices' control") && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
            // Nothing of the pick before the drawn page was left, and one line of it in every brief since.
            let lines = Self.chosen(told), before = lines.prefix { $0.isEmpty }.count
            #expect(before == doubled.steps + (stopsAt == nil ? 0 : 1) && lines.count > before && lines.dropFirst(before).allSatisfy { $0 == ["Chosen: \"\(name)\""] }, "\(lines)")
            given.insert(Array(ran.sent.prefix(before)))
        }
        #expect(given.count == 1)
    }

    @Test("Orchestrator, both switches: where its steps run out on the drawn page, at the turn it ends there or after it heard, home goes on from the pick with its own, and hears nothing of the drawn page")
    func orchestratorOutOfStepsAfterTheDouble() async throws {
        let whole = try #require(try await Self.double().ran.record.doubled?.steps)
        try #require(whole > 3)
        for (steps, stopsAt) in [(2, nil), (1, 1), (whole, nil), (whole + 1, nil)] as [(Int, Int?)] {
            let (ran, told, home) = try await Self.double(steps: steps, stopsAt: stopsAt), finished = try #require(ran.record.finished, "\(steps): \(ran.report)"), looked = try #require(ran.record.doubled).steps
            #expect(finished.cause == .steps && finished.after == steps && finished.end == .lastPage && ran.report.contains("the signal: Client: Wickersby Dental") && ran.record.choices?.map { $0.told != nil } == [true], "\(steps): \(ran.report)")
            #expect(told.count == steps && Self.chosen(told).count { !$0.isEmpty } == max(0, steps - whole) && ran.report.contains("PASS the run was finished at home"), "\(steps): \(ran.report)")
            // The turn it ended is no step of the history's.
            #expect(home.first == steps - looked - (stopsAt == nil ? 0 : 1), "\(steps): \(home) \(looked)")
        }
    }

    @Test("Orchestrator, both switches: where it goes on after the look up to a form that's the person's to answer, whoever takes over knows of each step since the look, and of none on the drawn page", arguments: [false, true])
    func orchestratorStopsAtAForm(onACard: Bool) async throws {
        let (ran, _, home) = try await Self.double(saysHow: false, onACard: onACard), finished = try #require(ran.record.finished, "\(ran.report)"), looked = try #require(ran.record.doubled).steps
        #expect(finished.cause == .question && ran.record.choices?.map { $0.told != nil } == [true, false] && looked > 0 && finished.after > looked && home.first == finished.after - looked, "\(home) \(finished.after) \(looked)\n\(ran.report)")
        #expect(finished.end == .lastPage, "\(ran.report)")
    }

    @Test("Orchestrator, both switches: a pick that's held ends the outside agent's part at the list, with the same given to it as with the double alone, to the byte; and without the double it's the plain way")
    func orchestratorHeldAfterTheDouble() async throws {
        let held = try await Self.double(goes: 0.9), alone = try await Self.double(tells: false)
        #expect(held.ran.sent == alone.ran.sent && !held.ran.sent.isEmpty && held.ran.record.finished?.cause == .question && held.ran.record.choices?.map(\.kept) == [.judge] && alone.ran.record.choices == nil, "\(held.ran.report)")
        #expect(held.ran.report.contains("the signal: Client: Wickersby Dental") && alone.ran.committed == held.ran.committed && AgentRunTests.unexpected(held.ran.report).isEmpty, "\(held.ran.report)")
        let plain = try await Self.double(doubles: false)
        #expect(plain.ran.record.doubled == nil && plain.ran.record.finished == nil && plain.told.allSatisfy { $0.contains("Chosen: \"Wickersby Dental\"") } && plain.ran.report.contains("the signal: Client: Wickersby Dental"), "\(plain.ran.report)")
    }

    @Test("Orchestrator, both switches: where the site's last page comes up on the drawn page with something on it for the outside agent, which still has it before it, the run ends for that as well: it isn't the run's")
    func orchestratorLastPageStillShown() async throws {
        var site = HandOverTests.site("perran", "Perran Accounts", items: HandOverTests.invoices.items.map { ($0.id, $0.name) }, title: "Your clients", in: .rows, item: "Client",
                                      [[KitQuestion(id: "copies", label: "Quantity", style: .count, optional: true)]], button: "Send it")
        // A box it can read, all of whose words are on its list. A choice would be a question its brief doesn't settle, and end the look.
        site.variants = [KitVariant(name: "already", set: [KitSet("Email me about it")])]
        let family = try GroundFamily.kit(site, variant: "already"), inside = Doubled.Filling()
        let ran = try await HandOverTests.run(site, "Invoice Wickersby Dental", [HandOverTests.written("Client", "Wickersby Dental", .party)], outlined: true, with: { options in
            Doubled.sets(&options, 0)
            options.factsFixes.insert(.tellsChoices)
            (options.ground, options.family) = (Ground.standard.adding(family), family.name)
            options.rooms = {
                let made = FakeRooms(settings: $0)
                made.sendsByItself = "/answers"
                return made
            }
        }, first: { _ in Doubled.Filling() }, then: { _ in inside })
        #expect(ran.report.contains("FAIL stopped early: the site's last page came up on a page that was only looked at") && inside.known.isEmpty && ran.committed == nil, "\(ran.report)")
        #expect(ran.pages.last == "/review" && ran.record.doubled?.end == .last, "\(ran.pages) \(ran.report)")
    }

    @Test("One look a run: once it was shown another page, an outside agent that's told a choice goes on without the next; one that wasn't shown any yet still may be")
    func oneLook() async throws {
        for looks in [true, false] {
            let made = try await Finishing.deciders(draws: { _ in 0 })
            made.only.telling = ChosenTold(beside: [], site: nil, needs: Judge { _ in 1 }) { _ in true }
            if looks { #expect(made.its.looks?(["/a", "/b", "/c"])?.place == 0) }
            let alone = made.its.beyond!(Self.question)
            #expect(alone.looks == nil)
            let back = try await alone.settles!(Self.answered("Shore walk"))
            #expect((back?.looks == nil) == looks && back?.beyond != nil)
        }
    }

    @Test("Whoever takes over from an agent that went on after the look has every step of its but those on the drawn page")
    func beforeAndSince() {
        func entry(_ step: Int, _ picture: String) -> HistoryEntry {
            HistoryEntry(step: step, call: ToolCall(name: "click", arguments: ["x": .int(step), "y": 1]), outcome: "done", screenshot: Frame(png: Data(picture.utf8), width: 1, height: 1))
        }
        // The pick's own page may look just like the drawn one's.
        let history = [entry(1, "box"), entry(2, "drawn"), entry(3, "drawn, filled in"), entry(4, "list"), entry(5, "drawn"), entry(6, "last")]
        var looked = OutlineScreen.Looked(of: 3, place: 0, address: "/a", list: "/found", isFromTheStart: false)
        looked.pictures = Set(history[1...2].map(\.screenshot.sha256))
        #expect(looked.before(history, upTo: 4).map(\.step) == [1, 2, 5, 6] && looked.before(history).map(\.step) == [1, 2])
        looked.isFromTheStart = true
        #expect(looked.before(Array(history.dropFirst(2)), upTo: 2).map(\.step) == [5, 6])
    }
}
