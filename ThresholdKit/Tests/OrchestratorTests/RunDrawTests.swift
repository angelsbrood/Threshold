import CommitmentSamples
import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Invariants
import Link
import Local
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// An authorizer that takes any profile, and keeps what it was told.
@MainActor
final class Choosing: Authorizer {
    var chosen: [ReleaseChoice] = []
    func choose(_ choice: ReleaseChoice) throws { chosen.append(choice) }
    var answerable: Set<AutofillField> { [] }
    func authorize(_ request: AuthorizationRequest) async throws -> Release { throw AuthorizationError.emptyRequest }
}

/// The synthetic household with scripted answers, keeping the questions and lines.
final class Answering: ContextSource {
    let scripted: ScriptedContext
    let asked = Mutex<[DrawQuestion]>([])
    let shown = Mutex<[DrawLine]>([])

    init(_ answers: String...) throws {
        scripted = try ScriptedContext(household: .synthetic, answers: answers.compactMap(ScriptedContext.Answer.init))
    }

    var isInvented: Bool { scripted.isInvented }
    func compartment() async throws -> Compartment { try await scripted.compartment() }

    func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        asked.withLock { $0.append(question) }
        return try await scripted.ask(question)
    }

    func show(_ line: DrawLine) async { shown.withLock { $0.append(line) } }
}

/// A brief writer that keeps the notes it was given, and gives `text` back.
final class Recording: BriefWriter {
    let text: String
    let given = Mutex<[[String]]>([])
    init(_ text: String) { self.text = text }
    var name: String { "recording" }
    func brief(for task: String, notes: [String]) async throws -> Brief {
        given.withLock { $0.append(notes) }
        return Brief(text: text, kept: [], dropped: [], count: 1)
    }
}

/// The draw in a run (milestone 5, item 3), with no room: the stand-ins drawing on the
/// synthetic household, the question and its answer, what stops the run before the room, the
/// brief's notes and names, the report in counts, and row 15's record.
@MainActor
@Suite("The run's draw")
struct RunDrawTests {
    static let compartment = HouseholdFile.synthetic.compartment
    static let today = Date(timeIntervalSince1970: 1_796_644_800) // 2026-12-07, noon UTC
    static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))! }
    static let shirt = "Buy a plain white t-shirt, size M"

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunDrawTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The draw for a site that fills a delivery, as an order's checkout does: the fields its
    /// question names are the site's (A5 part 3).
    func draw(_ ask: String, layer: LocalLayer = .scripted(), source: any ContextSource, authorizer: any Authorizer) async throws -> RunDraw {
        try await RunDraw.run(try await RunContext.read(source), ask: ask, layer: layer, source: source, authorizer: authorizer,
                              fields: AutofillField.fulfilment.sorted(), today: Self.today)
    }

    /// Everything to the brief, Home and Studio even, the ask disagreeing and something missing.
    static func undecided(_ ask: String) -> LocalLayer {
        let entries = Dictionary(uniqueKeysWithValues: compartment.entries.map { ($0.id, [Destination.brief: 0.9, .lastMile: 0.05, .stays: 0.05]) })
        let scores = DrawScores(entries: entries, profiles: [SyntheticHousehold.home: 0.45, SyntheticHousehold.studio: 0.45, SyntheticHousehold.grans: 0.05],
                                ask: 0.05, conflict: 0.9, missing: 0.9)
        return .scripted(drawer: ScriptedDrawer(.words, fixtures: [ask: scores]))
    }

    @Test("By words: the size entry and the note go to the writer, Home is drawn, nothing is asked, and the card gets the line")
    func byWords() async throws {
        let source = try Answering()
        let choosing = Choosing()
        let draw = try await draw(Self.shirt, source: source, authorizer: choosing)
        #expect(draw.drawer == "scripted (words)" && draw.draw.source == .drawn && draw.asked.isEmpty && draw.answering == nil)
        #expect(draw.notes == ["[size] My shirt and jumper size is M in most brands.", "[note] I like gifts wrapped in plain brown paper."])
        #expect(draw.names == ["Gran", "Tobin", "Wren"])
        #expect(choosing.chosen == [Self.compartment.choice(SyntheticHousehold.home)!])
        #expect(source.asked.withLock { $0 }.isEmpty)
        #expect(source.shown.withLock { $0 } == [DrawLine(drawn: [Self.id(1), Self.id(13)], profile: SyntheticHousehold.home, stayed: 11)])
        // The card's footprint (milestone 6, item 5): ids by where they went, and how the profile came.
        #expect(draw.footprint == Footprint.Draw(brief: [Self.id(1), Self.id(13)], profileSource: "drawn"))
    }

    @Test("Gran's: its delivery entry goes to the last mile and its profile is drawn, which the stub can't release from")
    func grans() async throws {
        let ask = "Send a navy jumper to Gran's"
        let choosing = Choosing()
        let draw = try await draw(ask, source: try Answering(), authorizer: choosing)
        #expect(draw.draw.profile == SyntheticHousehold.grans && choosing.chosen.map(\.profile) == [SyntheticHousehold.grans])
        #expect(draw.draw.destination(Self.id(12)) == .lastMile && draw.notes.count == 2 && draw.names == ["Tobin", "Wren"])

        let source = try Answering()
        await #expect(throws: AuthorizationError.profileRefused) { try await self.draw(ask, source: source, authorizer: StubAuthorizer()) }
        #expect(source.shown.withLock { $0 }.isEmpty)
    }

    @Test("Undecided: the person picks the profile, says no to the ask-first entries and goes on; the occasion goes as its window")
    func asked() async throws {
        let ask = "Get a gift for a family birthday"
        let source = try Answering("profile:Studio", "sensitive:no", "missing:go")
        let choosing = Choosing()
        let draw = try await draw(ask, layer: Self.undecided(ask), source: source, authorizer: choosing)
        let question = DrawQuestion(profiles: [SyntheticHousehold.home, SyntheticHousehold.studio, SyntheticHousehold.grans],
                                    sensitive: [Self.id(10), Self.id(11)], missing: true, fields: Array(AutofillField.fulfilment))
        // The question names the fields the site will ask for, the shop's register's here
        // (milestone 8, B3; fields since milestone 9, A1).
        #expect(source.asked.withLock { $0 } == [question] && draw.asked == question)
        #expect(draw.draw.profile == SyntheticHousehold.studio && draw.draw.source == .answered && choosing.chosen.map(\.profile) == [SyntheticHousehold.studio])
        #expect(draw.draw.destination(Self.id(10)) == .stays && draw.draw.destination(Self.id(11)) == .stays)
        #expect(draw.notes.count == 8 && draw.notes.contains("[occasion] Needed within 38 days."))
        #expect(!draw.notes.contains { $0.contains("Tobin's birthday") || $0.contains("Wren") || $0.contains("Gran") || $0.contains("studio") })
        let line = try #require(source.shown.withLock { $0 }.first)
        #expect(line.followedTheAsk && line.profile == SyntheticHousehold.studio && line.stayed == 3)
        // The footprint keeps the two ask-first entries the person said no to, and the answer.
        let footprint = draw.footprint
        #expect(footprint.keptBack == [Self.id(10), Self.id(11)] && footprint.allowed.isEmpty && footprint.profileSource == "answered")
        #expect(footprint.brief.count == 8 && footprint.lastMile.count == 2 && Set(footprint.brief).isDisjoint(with: footprint.lastMile))

        let run = RoomCheck(out: try folder(), tag: "test", host: DemoShop.host)
        draw.report(run)
        let report = run.report.joined(separator: "\n")
        #expect(report.contains("draw by scripted (words) in "))
        #expect(report.contains("to the brief 8 (1 avoid, 1 note, 1 occasion, 2 preference, 3 size), 1 occasion as a window; to the last mile 2 (1 delivery, 1 place); stayed 3 (1 circumstance, 1 health, 1 person); 0 held back by the vault"))
        #expect(report.contains("the profile: the person's answer"))
        #expect(report.contains("asked the person: which profile, of 3; 2 ask-first entries (0 allowed); whether to go on without what the vault doesn't hold (went on), answered in "))
        #expect(report.contains("the ask disagreed with a note, and the ask was followed: the card says so"))
        #expect(report.contains("the writer gets 8 notes; the screen holds 2 names from what it never sees"))
        for words in Self.compartment.entries.map(\.text) + ["Home", "Studio", "Gran", "Tobin", "Wren"] { #expect(!report.contains(words), "\(words)") }
    }

    @Test("What stops the draw before its line: the person's cancel, an answer the question didn't offer, an unscripted question")
    func whatStopsTheDraw() async throws {
        let ask = "Get a gift for a family birthday"
        let cancelling = try Answering("profile:Home", "sensitive:no", "missing:cancel")
        let choosing = Choosing()
        await #expect(throws: ContextError.cancelled) { try await self.draw(ask, layer: Self.undecided(ask), source: cancelling, authorizer: choosing) }
        #expect(cancelling.shown.withLock { $0 }.isEmpty && choosing.chosen.isEmpty)

        let offside = StandIn(answer: DrawAnswer(profile: UUID(), allowed: []))
        await #expect(throws: ContextError.answerOutOfRange) { try await self.draw(ask, layer: Self.undecided(ask), source: offside, authorizer: choosing) }
        #expect(offside.shown.withLock { $0 }.isEmpty && choosing.chosen.isEmpty)

        let unscripted = StandIn()
        await #expect(throws: ContextError.unscripted) { try await self.draw(ask, layer: .scripted(drawer: ScriptedDrawer(.everything)), source: unscripted, authorizer: choosing) }
        #expect(unscripted.asked.withLock { $0 } == [DrawQuestion(sensitive: [Self.id(10), Self.id(11)], fields: Array(AutofillField.fulfilment))])
        #expect(RunDraw.Breach(reason: "an ask-first entry was drawn without the person's yes").description == "the draw failed its check: an ask-first entry was drawn without the person's yes")
    }

    @Test("The writer gets the draw's notes; a brief holding one of the draw's names is refused before the room, naming none")
    func theBriefsNotesAndNames() async throws {
        let draw = try await draw(Self.shirt, source: try Answering(), authorizer: Choosing())
        let clean = Recording("Find a plain white t-shirt in size M, add it to the cart, and go to checkout.")
        let layer = LocalLayer(mode: .scripted, briefs: clean, judge: ScriptedJudge(), wire: nil)
        let brief = try await RunBrief.write(layer, task: Self.shirt, notes: draw.notes, names: draw.names)
        #expect(clean.given.withLock { $0 } == [draw.notes] && brief.notes == 2 && brief.names == draw.names)
        let out = try folder()
        let requests = try RequestLog(url: out.appending(path: "requests.jsonl"), screen: brief.screen + draw.names)
        #expect(brief.screening(requests, screen: RunScreen(brief: brief, draw: draw, startURL: RunBriefTests.startURL)).drawn == 3 && requests.screenSize == 3)
        let run = RoomCheck(out: out, tag: "test", host: DemoShop.host)
        brief.report(run)
        let report = run.report.joined(separator: "\n")
        #expect(report.contains("from the task and the draw's 2 notes") && report.contains("PASS the brief holds none of the details it left out, none of the draw's names"))

        let leaky = LocalLayer(mode: .scripted, briefs: Recording("Find a plain white t-shirt in size M for Tobin's party."), judge: ScriptedJudge(), wire: nil)
        await #expect { try await RunBrief.write(leaky, task: Self.shirt, notes: draw.notes, names: draw.names) } throws: { error in
            "\(error)" == "the local layer's brief holds 1 of the names in the entries it never got"
        }
    }

    @Test("Row 15 reads the draw: it passes as drawn, and fails on an approval from another profile or a screen that doesn't hold the names")
    func rowFifteen() async throws {
        let ask = "Get a gift for a family birthday"
        let draw = try await draw(ask, layer: Self.undecided(ask), source: try Answering("profile:Studio", "sensitive:no", "missing:go"), authorizer: Choosing())
        let out = try folder()
        let armed = try RequestLog(url: out.appending(path: "armed.jsonl"), screen: draw.names)
        let record = draw.record(armed, names: draw.names)
        #expect(record.entries.count == 13 && record.names == 2 && record.namesHeld == 2 && record.profile == SyntheticHousehold.studio)
        #expect(record.entries.filter(\.inNotes).count == 7, "the occasion goes as its window, not its text")
        let later = Date().addingTimeInterval(1)
        let passed = Checks.drawFromTheAskAndContext(record, firstFrame: later, firstRequest: later, approvals: [SyntheticHousehold.studio], asked: [],
                                                     screenTrips: 0)
        #expect(passed.passed, "\(passed.violations)")
        #expect(passed.invariant == .drawFromTheAskAndContext && passed.checked.hasSuffix("the control: a draw of everything with no yes fails it"))

        let home = Checks.drawFromTheAskAndContext(record, firstFrame: later, firstRequest: later, approvals: [SyntheticHousehold.home], asked: [], screenTrips: 0)
        #expect(home.violations == ["1 approval or ask named a profile the draw didn't choose"])
        let unarmed = draw.record(try RequestLog(url: out.appending(path: "unarmed.jsonl")), names: draw.names)
        #expect(Checks.drawFromTheAskAndContext(unarmed, firstFrame: later, firstRequest: later, approvals: [], asked: [], screenTrips: 0).violations
            == ["the request log's screen held 0 of the draw's 2 names"])

        // A sign-in's ask (milestone 8, C3) names its sign-in entry, not a profile: row 8 checks
        // it, and row 15 reads the release's ask alone. The control: read as a profile, it fails
        // row 15, as it did in the clinic's phone task in C7's rehearsal.
        let origin = "http://ferrowyn.threshold.test"
        let signIn = Authorization.Asked(request: UUID(), nonce: Data(count: 32), endpoint: origin, fields: [.currentPassword, .username], profile: UUID(),
                                         fromDefault: [], commitment: .signIn(at: "Ferrowyn Clinic"))
        let release = Authorization.Asked(request: UUID(), nonce: Data(count: 32), endpoint: origin, fields: [.name], profile: SyntheticHousehold.studio,
                                          fromDefault: [], commitment: Commitment(facts: [Fact("Where", .party("Ferrowyn Clinic"), origin: .site)]))
        #expect(RunInvariants.profilesAsked([signIn, release]) == [SyntheticHousehold.studio])
        #expect(Checks.drawFromTheAskAndContext(record, firstFrame: later, firstRequest: later, approvals: [SyntheticHousehold.studio],
                                                asked: RunInvariants.profilesAsked([signIn, release]), screenTrips: 0).passed)
        #expect(Checks.drawFromTheAskAndContext(record, firstFrame: later, firstRequest: later, approvals: [SyntheticHousehold.studio],
                                                asked: [signIn, release].map(\.profile), screenTrips: 0).violations
            == ["1 approval or ask named a profile the draw didn't choose"])
        let elsewhere = Authorization.Asked(request: UUID(), nonce: Data(count: 32), endpoint: origin, fields: [.name], profile: SyntheticHousehold.home,
                                            fromDefault: [], commitment: release.commitment)
        #expect(!Checks.drawFromTheAskAndContext(record, firstFrame: later, firstRequest: later, approvals: [SyntheticHousehold.studio],
                                                 asked: RunInvariants.profilesAsked([signIn, elsewhere]), screenTrips: 0).passed,
                "a release's ask from another profile still fails")
    }

    @Test("Orchestrator: a run's draw asks as its site fills and its options say: the question names the site's own fields, and entries that disagree are asked about only with the option on (milestone 9, A5 part 3)")
    func orchestratorAsksAsTheSiteFills() async throws {
        #expect(GroundFamily.shop.fills != GroundFamily.hold.fills, "two sites' fields: neither stands for the other")
        for (family, contradictions) in [(GroundFamily.shop, false), (GroundFamily.hold, false), (GroundFamily.shop, true)] {
            var options = Orchestrator.Options(task: RunBriefTests.task, provider: .scripted, out: try folder(),
                                               room: RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms")))
            options.ground = Ground.standard.adding(.hold)
            options.family = family.name
            options.local = .scripted
            options.draw = .everything
            options.contradictions = contradictions
            // The household whose two entries disagree about the time of day; nothing answers, so the run stops at the question.
            let source = StandIn(RunContradictionsTests.household.compartment)
            options.context = source
            _ = try await Orchestrator.run(options, authorizer: StubAuthorizer())
            let asked = try #require(source.asked.withLock { $0 }.first, "\(family.name)")
            #expect(asked.fields == family.fills.sorted(), "\(family.name)")
            #expect(asked.contradictions.isEmpty == !contradictions, "\(family.name)")
        }
    }

    @Test("Orchestrator: the draw runs before the brief and any room, and a question it can't answer stops the run there")
    func orchestratorDrawsFirst() async throws {
        let out = try folder()
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        var options = Orchestrator.Options(task: RunBriefTests.task, provider: .scripted, out: out, room: room)
        options.local = .scripted
        options.draw = .everything
        let source = StandIn()
        options.context = source
        let record = try await Orchestrator.run(options, authorizer: StubAuthorizer())

        #expect(!record.passed && record.endState == nil && record.steps == 0)
        #expect(record.report.contains("FAIL the person's context was read and drawn on, and a delivery profile chosen: no scripted answer for the question"))
        #expect(source.asked.withLock { $0 }.count == 1 && source.shown.withLock { $0 }.isEmpty)
        for file in ["requests.jsonl", "shop.jsonl", "frames.jsonl"] {
            #expect(!FileManager.default.fileExists(atPath: out.appending(path: file).path), "\(file)")
        }
    }

    @Test("Orchestrator: a run the person cancels at the draw's question ends there and fails no check; one that went on all the same, and a question nobody answered, still fail")
    func orchestratorCancelledAtTheQuestion() async throws {
        let room = RoomManager.Settings(golden: URL(filePath: "/nowhere/golden.raw"), rooms: URL(filePath: "/nowhere/rooms"))
        func run(_ refusal: ContextError) async throws -> (RunRecord, URL) {
            let out = try folder()
            var options = Orchestrator.Options(task: RunBriefTests.task, provider: .scripted, out: out, room: room)
            options.local = .scripted
            options.draw = .everything
            options.context = StandIn(refusal: refusal)
            return (try await Orchestrator.run(options, authorizer: StubAuthorizer()), out)
        }
        let (cancelled, kept) = try await run(.cancelled)
        #expect(cancelled.passed && cancelled.stop == nil && cancelled.endState == nil && cancelled.steps == 0)
        #expect(cancelled.report.contains("PASS the person cancelled the task at its question, and the run went no further: "
            + "no profile was chosen, no room started, and nothing was sent to the provider"))
        #expect(!cancelled.report.contains { $0.hasPrefix("FAIL ") })
        let ending = try #require(RunEnding.read(kept))
        #expect(ending.state == .cancelled && ending.stop == nil && ending.failures == 0)

        // What a run that went on would have left in its folder.
        try Data("{}".utf8).write(to: kept.appending(path: "requests.jsonl"))
        #expect(RunContext.cancelledAtTheQuestion(out: kept, opening: []).contains("FAIL the person cancelled the task at its question, and the run went no further: "
            + "its folder holds requests.jsonl"))

        let (unanswered, other) = try await run(.expired)
        #expect(!unanswered.passed && unanswered.stop == .noAnswer)
        #expect(unanswered.report.contains { $0.hasPrefix("FAIL the person's context was read and drawn on, and a delivery profile chosen: ") })
        #expect(RunEnding.read(other)?.failures == 1)
    }
}
