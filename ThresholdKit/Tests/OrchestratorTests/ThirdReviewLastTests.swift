import CleanRoom
import Envelope
import Facts
import Foundation
import Handoff
import Household
import Invariants
@testable import Local
import Loop
import MockEndpoint
@testable import MockKit
@testable import Orchestrator
import Outlined
@testable import Providers
import Testing

/// The third review's reading of B and C of the mask (2026-12-26): row 18 after the change, and a run finished at home. Each test showed
/// a hole, by its number; 28, 32 and 33 say what the planner decided of theirs, and 31 what the sieve does. All names invented.
@Suite("Third review, the last reading: the change to home", .serialized)
@MainActor
struct ThirdReviewLastTests {
    typealias Hand = HandEntriesTests
    typealias Second = SecondReviewTests
    typealias Asked = AskAloneTests
    typealias Fin = FinisherTests
    typealias Over = HandOverTests

    /// Whether row 18 fails for `requests`, and what it lets off, in a run that went home at `Hand.at`.
    static func read(_ requests: [LoggedRequest], screen: [String], enterable: [String]? = nil, inside: [String]? = nil, asideWords: [String] = [], logs: [RequestLog] = []) -> (failed: Bool, entered: [String], unprompted: [String], asides: [String]) {
        let hand = HandEntries([], questions: Hand.questions, screen: screen, enterable: enterable ?? screen, inside: inside, asideWords: asideWords, changedAt: Hand.at, logs: logs)
        let read = EndpointLog.read(Hand.led(requests), signal: nil, host: Hand.host, open: Hand.open, hand: hand)
        return (!Checks.pagesSawNothingLeftOut(read.pages, screen: screen).passed, read.entered, read.unprompted, read.asides)
    }

    // MARK: 28, the whole ask

    static let aside = "I can't do stairs since my operation", asideAsk = "Book me on the ridge walk. \(aside)."

    @Test("28: what the person said in the ask that no fact took is told to the agent inside; typed in a site's box, it's counted by the box's label, and what a fact or the brief says isn't")
    func theAsideIsWatched() async throws {
        let brief = try await Asked.made([], alone: true, ask: Self.asideAsk).brief(alone: true), told = Finisher.told(brief), screen = RunScreen(brief: brief, startURL: nil)
        #expect(!brief.providerText.contains("operation") && brief.decided.allSatisfy { !"\($0)".contains("operation") }, "the control: neither the outside agent's brief nor any decided fact has it")
        let looked = screen.all + screen.onPages, aside = brief.asideWords
        func sent(_ typed: String) -> (failed: Bool, entered: [String], unprompted: [String], asides: [String]) { Self.read([ThirdReviewTests.typed(typed)], screen: looked, enterable: brief.enterable, inside: brief.saidInside, asideWords: aside) }
        #expect(Self.read([ThirdReviewTests.typed(Self.aside)], screen: ["operation"], enterable: []).failed, "the control: were it looked for, row 18 would find it")
        #expect(told.contains(Self.aside) && Set(aside).isSuperset(of: ["operation", "stairs"]) && Set(aside).isDisjoint(with: ["book", "ridge", "walk"]), "\(aside)")
        // The walk is no aside where the brief leaves it out: a decided fact says it. Nor is what the brief says, in another form.
        let left = try await Asked.made([], alone: true, leaves: ["Walk"], ask: Self.asideAsk).brief(alone: true)
        #expect(!left.providerText.contains("idge") && left.asideWords == aside, "\(left.asideWords)\n\(left.providerText)")
        // Nor is what the outside agent alone was told, in another form too.
        var wool = try await Asked.made([], alone: true, ask: "Book me on the ridge walk. I'm allergic to wool.").brief(alone: true)
        let before = wool.asideWords
        wool.told = Told(line: "Task: a walk, with an allergy.", site: nil, closing: "Go on.")
        #expect(Set(before).isSuperset(of: ["allergic", "wool"]) && !wool.homeText.contains("allerg") && wool.asideWords == before.filter { $0 != "allergic" }, "\(before), then \(wool.asideWords)")
        #expect(sent(Self.aside).asides.count == 1 && sent("operations").asides.count == 1 && sent("The ridge walk").asides.isEmpty && !sent(Self.aside).failed, "\(aside)")
    }

    /// The walks', with one form that has a box for whatever one likes.
    static let walks = Over.site("walks", "Walks", items: [("ridge", "Ridge walk"), ("shore", "Shore walk")], title: "Which walk", item: "Walk",
                                 [[KitQuestion(id: "start", label: "Start from", style: .choice, choices: ["Keswick", "Grange"]), KitQuestion(id: "note", label: "Anything we should know", style: .text)]], button: "Book")
    static func moves(_ note: String) throws -> [ScriptedMove] {
        let target = KitTarget(item: "ridge", answers: ["start": "Keswick", "note": note])
        return KitMoves.moves(try KitWalk.steps(walks, target: target, on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), host: walks.host)
    }

    @Test("28: a whole run: the agent inside types the person's aside in the site's box, which home's reader gives it too, and the run's report counts and names the box; the control types nothing of it, and where the reader has nothing for that box the form stays")
    func theAsideInARun() async throws {
        let label = "Anything we should know", start = Asked.says("Start from", "Keswick")
        func ran(_ note: String, isGiven: Bool = true) async throws -> Over.Ran {
            let all = try Self.moves(note), picks = ["Start from": BoxPick(words: "Keswick", answer: 0)].merging(isGiven ? [label: BoxPick(words: note)] : [:]) { $1 }
            return try await Over.run(Self.walks, "Book me on the ridge walk from Keswick. \(Self.aside).", [RunHomeNotesTests.walk, start], outlined: false, picks: picks, first: { Fin.Walking($0, []) }, then: { Fin.Walking($0, all) })
        }
        func counted(_ ran: Over.Ran) -> String? { ran.record.report.first { $0.contains("words of the ask in that no decided fact and no brief says") } }
        let aside = try await ran(Self.aside)
        #expect(aside.outside == 1 && aside.inside > 0 && aside.forms.contains { $0.contains("answers") || $0.contains("questions") }, "the control: the agent inside sent the form: \(aside.forms)")
        #expect(aside.record.brief?.contains("operation") != true, "the control: the brief hasn't it")
        #expect(counted(aside)?.contains(": 1 (\(label))") == true, "\(aside.report)")
        let plain = try await ran("the ridge walk")
        #expect(!plain.forms.isEmpty && counted(plain)?.contains("says: 0;") == true, "\(plain.report)")
        let kept = try await ran(Self.aside, isGiven: false)
        #expect(kept.inside > 0 && !kept.forms.contains { $0.contains("answers") || $0.contains("questions") } && counted(kept)?.contains("says: 0;") == true, "\(kept.forms)\n\(kept.report)")
    }

    /// The brief of a run on `entries`, with `ask-private` or without, drawn as a run draws it.
    static func brief(_ entries: [Compartment.Entry], _ says: [String: WrittenFact], leaves: Set<String>, asksPrivate: Bool, ask: String = "Book me on the ridge walk") async throws -> RunBrief {
        let made = try Asked.made(entries, says: says, alone: true, leaves: leaves, ask: ask), its = made.layer
        var fixes = its.fixes
        if asksPrivate { fixes.brief.insert(.askPrivate) }
        let layer = LocalLayer(mode: its.mode, briefs: its.briefs, judge: its.judge, drawer: its.drawer, wire: nil, fixes: fixes, facts: its.facts), source = made.options.context!, today = RunHomeNotesTests.today
        let draw = try await RunDraw.run(try await RunContext.read(source), ask: ask, layer: layer, source: source, authorizer: Choosing(), register: made.family.register, today: today,
                                         choices: asksPrivate ? Asked.site.choices : nil, askAlone: true)
        return try await RunBrief.ofRun(RunBrief.Making(layer: layer, task: ask, draw: draw, granted: [], register: made.family.register, site: "Walks: Guided walks", spec: Asked.site, byCode: nil, chooser: nil, today: today))
    }

    // MARK: 29, what's kept back in another form

    @Test("29: an ask that says something kept back on purpose, in another form of the word too, isn't told to the agent inside", arguments: [
        ("wheelchair", "Book me on the ridge walk. We'll have two wheelchairs."), ("knee surgery", "Book me on the ridge walk. I've had knee-surgery."), ("pregnant", "Book me on the ridge walk. It's a pregnancy walk."),
    ])
    func keptBackInAnotherForm(_ word: String, _ ask: String) async throws {
        func told(_ ask: String) async throws -> String {
            let brief = try await Self.brief([Asked.entry(.health, "Ros: \(word)")], [word: Asked.says("Of note", word)], leaves: [], asksPrivate: true, ask: ask)
            let place = try #require(brief.decided.firstIndex { $0.label == "Of note" }, "\(brief.decided)")
            #expect(brief.keptBack == [place], "the control: kept back on purpose")
            return Finisher.told(brief)
        }
        #expect(SentText(ask).says(word), "the control: row 18 itself finds it there")
        #expect(try await !told("Book me on the ridge walk. It's \(word) this time.").contains(Finisher.inTheirWords), "the control: as it's written, the ask stays out")
        let its = try await told(ask)
        #expect(!its.contains(ask), "\(its)")
    }

    // MARK: 30, the outside agent's last words

    final class Page: Loop.Screen {
        let width = 1280, height = 800
        var version = 0, onAct: (Door.Action) -> Void = { _ in }
        func screenshot() async throws -> Door.Image { Door.Image(width: width, height: height, png: Data("page \(version)".utf8)) }
        func act(_ action: Door.Action) async throws -> Door.ActResult {
            version += 1
            onAct(action)
            return Door.ActResult(milliseconds: 1)
        }
    }
    final class Saying: StepProvider {
        let name = "saying"
        var replies: [StepReply]
        init(_ replies: [StepReply]) { self.replies = replies }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            try log.record(provider: name, request: request, body: Data(request.screened.utf8))
            return replies.isEmpty ? .endTurn("Done.") : replies.removeFirst()
        }
    }
    @MainActor final class Shut { var isShut = false }

    @Test("30: only where another goes on from there: a loop with nobody after it notes nothing more, and what came before the last is in the last request")
    func onlyThen() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-last-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func told(ending: Bool) async throws -> Set<String> {
            let log = try RequestLog(url: folder.appending(path: "requests-\(ending).jsonl"), noting: HandEntries.noting(["Layout", "Proofreading"])), frames = try FrameLog(folder: folder.appending(path: "frames-\(ending)"), index: folder.appending(path: "frames-\(ending).jsonl"))
            let page = Page(), gate = Shut(), agent = Saying(["Proofreading", "Layout"].map { .toolCall(ToolCall(name: "type", arguments: ["text": .string($0)])) })
            page.onAct = { action in if case .type(let text) = action, text == "Layout" { gate.isShut = true } }
            var settings = TaskLoop.Settings(task: "Book the visit", maxSteps: 2, settle: .zero)
            if ending { settings.ends = { gate.isShut } }
            _ = try await TaskLoop.run(settings, screen: page, provider: agent, checkout: CheckoutWatch(), frames: frames, requests: log)
            return log.told(log.noted(by: Date()))
        }
        #expect(try await told(ending: true) == ["Layout", "Proofreading"])
        #expect(try await told(ending: false) == ["Proofreading"])
    }

    @Test("30: what the outside agent typed last, on a page that asks something new as soon as it's typed, is noted though no request holds it: sent after the change, it isn't let off as the agent inside's", arguments: [true, false])
    func itsLastWords(_ asksAtOnce: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-last-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = try RequestLog(url: folder.appending(path: "requests.jsonl"), noting: HandEntries.noting(["Layout"])), frames = try FrameLog(folder: folder.appending(path: "frames"), index: folder.appending(path: "frames.jsonl"))
        let page = Page(), gate = Shut(), agent = Saying([.toolCall(ToolCall(name: "type", arguments: ["text": "Layout"])), .toolCall(ToolCall(name: "click", arguments: ["x": .int(5), "y": .int(5)]))])
        page.onAct = { action in
            if case .type = action { gate.isShut = asksAtOnce } else { gate.isShut = true }
        }
        var settings = TaskLoop.Settings(task: "Book the visit", maxSteps: 10, settle: .zero)
        settings.ends = { gate.isShut }
        let outcome = try await TaskLoop.run(settings, screen: page, provider: agent, checkout: CheckoutWatch(), frames: frames, requests: log)
        #expect(outcome.endState == .stepLimit && outcome.requests == (asksAtOnce ? 1 : 2) && outcome.history.contains { $0.call.agentsWords.contains("Layout") }, "the control: the run itself knows it was typed")
        let its = Self.read([Hand.post("Proofreading", note: "Layout")], screen: ["Layout"], logs: [log])
        #expect(its.failed, "\(asksAtOnce ? "asked at once" : "the control, asked one request later"): \(its)")
    }

    // MARK: 31, a site's own pages

    @Test("31: under the sieve, on a site's own pages as on an outline, another note at home is the same request to the agent outside; the control: without the sieve it's another")
    func onOwnPages() async throws {
        func sent(_ entry: Compartment.Entry, outlined: Bool, lets: Double? = 1) async throws -> [String] {
            func one(_ standIn: any StepProvider) -> any StepProvider { outlined ? MaskedRunTests.Going() : Fin.Walking(standIn, []) }
            let ran = try await Fin.run([entry], outlined: outlined, lets: lets, first: one, then: one)
            #expect(ran.record.finished != nil && !ran.sent.isEmpty, "\(ran.report)")
            return ran.sent
        }
        let masked = try await (sent(Fin.keswick, outlined: true), sent(Fin.grange, outlined: true)), own = try await (sent(Fin.keswick, outlined: false), sent(Fin.grange, outlined: false))
        #expect(masked.0 == masked.1 && own.0 == own.1, "\(masked) \(own)")
        let told = try await (sent(Fin.keswick, outlined: false, lets: nil), sent(Fin.grange, outlined: false, lets: nil))
        #expect(told.0 != told.1, "the control")
    }

    // MARK: 32, what the finisher asks of the brief

    @Test("32: whether a run may be finished at home is read from the fixes of the layer it runs on, not from the stand-ins': one with real models and ask-alone may, one without it may not")
    func theLayersOwnFixes() throws {
        func options(_ layers: Set<BriefFix>, _ standIns: Set<BriefFix>) throws -> Orchestrator.Options {
            var options = Orchestrator.Options(task: "Book it", execution: .scripted, out: URL(filePath: "/nowhere"), room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
            var models = OMLXModels.run
            models.fixes.brief.formUnion(layers)
            options.local = .omlx(key: "none", models: models)
            try options.arrange(try Arrangement.parse("L·–·C", layer: models.engine))
            options.executors = { $0.standIn }
            options.factsFixes = standIns
            options.holdsForms = true
            options.outline = OutlineOptions(list: .run, kindChips: true)
            options.finisher = .scripted
            return options
        }
        try options([.askAlone], [.homeNotes, .askAlone]).check()
        #expect(throws: Refusal.self, "the control") { try options([], [.homeNotes]).check() }
        #expect(throws: Refusal.self, "the layer has no ask-alone") { try options([], [.homeNotes, .askAlone]).check() }
        #expect(throws: Never.self, "the layer has it") { try options([.askAlone], [.homeNotes]).check() }
    }

    // MARK: 33, B's names

    @Test("33, a known limit (the planner: no more word rules here): a name in two fields, the surname's first and a title before the rest in the other, isn't found")
    func titled() {
        #expect(Second.read([Hand.post("Proofreading", by: "Ms Dana", note: "Holm")], "Dana Holm").failed && Second.read([Hand.post("Proofreading", by: "Holm", note: "Dana")], "Dana Holm").failed, "the controls")
        #expect(!Second.read([Hand.post("Proofreading", by: "Holm", note: "Ms Dana")], "Dana Holm").failed)
        #expect(Second.read([Hand.post("Proofreading", by: "Holm", note: "Dana (Ms)")], "Dana Holm").failed, "the title last")
    }

    // MARK: 35, a health note

    @Test("35: what a health note alone says, which the site was judged not to need and Threshold's own hand never uses, is told to nobody, so in no box is it let off, with `ask-private` or without", arguments: [false, true])
    func aHealthNote(_ asksPrivate: Bool) async throws {
        let brief = try await Self.brief([Asked.entry(.health, "Ros has epilepsy."), Fin.keswick], Fin.says.merging(["epilepsy": Asked.says("Health", "epilepsy")]) { $1 }, leaves: ["Health"], asksPrivate: asksPrivate)
        let place = try #require(brief.decided.firstIndex { $0.label == "Health" }, "\(brief.decided)"), told = Finisher.told(brief)
        #expect(brief.leftOut.contains(place) && !brief.byHand.contains(place) && !brief.providerText.contains("epilepsy"), "the controls: left out, and not for Threshold's own hand")
        #expect(told.contains("Keswick"), "the control: what the site needs is told")
        let sent = Self.read([ThirdReviewTests.typed("One of us has epilepsy")], screen: ["epilepsy"], enterable: brief.enterable, inside: brief.saidInside)
        #expect(!told.contains("epilepsy") && sent.failed, "\(asksPrivate ? "the control, under ask-private" : "without ask-private"): \(sent)\n\(told)")
    }

    // MARK: 34, a right answer failed

    @Test("34, a cost: an answer of the agent inside's that shares one word with what the brief says fails the run", arguments: [("Saturday 14 March", "Friday 13 March"), ("Wickersby Dental Supplies", "Wickersby Dental")])
    func aSharedWord(_ detail: String, _ said: String) throws {
        let post = ThirdReviewTests.typed(detail)
        #expect(!Self.read([post], screen: [detail], logs: [try Hand.log([detail], told: ["Task: get it done"])]).failed, "the control: told nothing like it")
        #expect(Self.read([post], screen: [detail], logs: [try Hand.log([detail], told: ["Task: get it done. For: \(detail)"])]).failed, "the control: told it")
        #expect(Self.read([post], screen: [detail], logs: [try Hand.log([detail], told: ["Task: get it done. For: \(said)"])]).failed, "the cost")
    }
}
