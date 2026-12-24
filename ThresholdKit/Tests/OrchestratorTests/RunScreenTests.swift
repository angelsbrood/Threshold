import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Link
import Local
import Loop
import MockShop
@testable import Orchestrator
import Providers
import Testing

/// The run's screen against Threshold's own words (milestone 7, after the sealed plumbing pass).
/// beb9761 took a left-out detail Threshold's own words hold off the screen; the names the draw
/// kept back and a buyer's other options went on the screen unfiltered, so one of those in the
/// address the browser starts at stopped step 1, and the run counted as a leak though nothing
/// was sent. `RunScreen` filters all three against one list of Threshold's own words.
@Suite("The run's screen and Threshold's own words")
@MainActor
struct RunScreenTests {
    static let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 8, height: 6)

    /// fernhollow-learning-a1, with one more place entry: the person's note names the site's
    /// centre by its one word, which the ask doesn't. The entry stays (a place never goes to the
    /// brief), so the draw keeps "Fernhollow" back, and the host the browser starts at
    /// (fernhollow-learning.threshold.test) holds it. It keeps "Italian" back too, which the
    /// site's catalog names (Italian for travellers) and Threshold's words don't: row 18 doesn't
    /// look for it, and the request logs do.
    static func siteNamedInAHeldBackEntry() -> Scenario {
        var scenario = ScenarioRoomTests.scenario("fernhollow-learning-a1")
        scenario.file.context.append(ScenarioEntry(id: "classes", kind: .place, text: "Agnes's classes are at the Fernhollow centre on Mill Lane, by the Italian deli."))
        return scenario
    }

    /// `scenario`'s draw with the stand-ins, as `Orchestrator.run` draws it, and its site.
    static func draw(_ scenario: Scenario) async throws -> (draw: RunDraw, family: GroundFamily, register: Register) {
        let read = try #require(try ScenarioHouseholds.load(EvalFolder(ScenarioRoomTests.eval), split: .dev, ids: [scenario.file.household])[scenario.file.household])
        let source = ScenarioContext(ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains), scenario: scenario)
        let family = try GroundFamily.kit(scenario.file.site, expect: scenario.ask.expects, on: scenario.file.calendar, variant: scenario.ask.variant)
        let register = family.register
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-screen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let layer = try LocalLayer.Setup.scripted.layer(log: out.appending(path: "local.jsonl"), register: register)
        defer { layer.close() }
        let draw = try await RunDraw.run(try await RunContext.read(source), ask: scenario.ask.ask, layer: layer, source: source,
                                         authorizer: StubAuthorizer(standingIn: Set(read.file.profiles.map(\.id))), register: register,
                                         today: ScenarioCheck.today(scenario) ?? Date())
        return (draw, family, register)
    }

    static func log(_ name: String, screen: [String], brief: String? = nil) throws -> RequestLog {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-screen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try RequestLog(url: folder.appending(path: name), tripwire: SyntheticProfile.canaries, screen: screen, brief: brief)
    }

    static func typed(_ text: String, step: Int = 1) -> HistoryEntry {
        HistoryEntry(step: step, call: ToolCall(name: "type", arguments: ["text": .string(text)]), outcome: TaskLoop.actionDone, screenshot: frame)
    }

    @Test("A name the draw kept back that the start URL holds doesn't stop step 1: the run completes, every check passes, and the report counts it")
    func heldBackNameInTheStartURL() async throws {
        let ran = try await ScenarioRoomTests.run(Self.siteNamedInAHeldBackEntry())
        #expect(ran.score.success && ran.unexpected.isEmpty, "\(ran.score.why ?? "") \(ran.ending) \(ran.unexpected)\n\(ran.report)")
        #expect(!ran.report.contains("the screen stopped"))
        #expect(ran.report.contains("     1 of the draw's names is in Threshold's own words in the requests (the site book's lines, where the browser starts, the part's words, the first step's line, its fixed sentences), so the screen doesn't look for it"),
                "\(ran.report)")
        // Rows 1 and 15 count the names the screens look for, and agree with the log; row 18
        // counts, by class, those the site's catalog names.
        #expect(ran.report.contains("PASS every request carried the local layer's brief") && ran.report.contains("the screen held its 7 names and stopped nothing"), "\(ran.report)")
        #expect(ran.report.contains("Row 18 doesn't look for 0 of the details the brief left out, 1 of the draw's names and 0 of the other options' names"), "\(ran.report)")
    }

    /// The same draw, armed by hand: the control, and what the screen still does.
    @Test("Armed as before, the screen stops step 1 on the start URL (the control); armed as a run arms it now, step 1 goes, a typed start URL goes, and every other name still stops a request")
    func heldBackNameArmedByHand() async throws {
        let (draw, family, register) = try await Self.draw(Self.siteNamedInAHeldBackEntry())
        #expect(draw.names.contains("Fernhollow") && draw.names.contains("Mill Lane") && draw.names.contains("Italian"), "\(draw.names)")
        let screen = RunScreen(brief: nil, draw: draw, startURL: family.startURL, register: register)
        #expect(screen.drawn == draw.names.filter { $0 != "Fernhollow" } && screen.setAside == RunScreen.SetAside(drawn: 1))
        let told = TaskLoop.Settings(task: Self.siteNamedInAHeldBackEntry().ask.ask, startURL: family.startURL).brief
        let first = StepRequest(step: 1, instructions: "Threshold's instructions", brief: told, history: [], screenshot: Self.frame)

        // The control: armed with every name the draw kept back, as before, step 1 is stopped.
        let before = try Self.log("before.jsonl", screen: draw.names, brief: told)
        #expect(throws: RequestLog.Tripped.self) { try before.record(provider: "scripted", request: first, body: Data("{}".utf8)) }

        let requests = try Self.log("requests.jsonl", screen: screen.all, brief: told)
        try requests.record(provider: "scripted", request: first, body: Data("{}".utf8))
        // An agent that types the start URL again (the stand-in's walk does, to open a page) goes too.
        // With Threshold's own lines set aside in the text instead, the typed address would still stop it.
        let address = family.startURL + "course/watercolour"
        let again = StepRequest(step: 2, instructions: "Threshold's instructions", brief: told, history: [Self.typed(address)], screenshot: Self.frame)
        try requests.record(provider: "scripted", request: again, body: Data("{}".utf8))
        let ownLinesSetAside = (told + "\n" + again.historyText).replacingOccurrences(of: "The browser is already open at \(family.startURL).", with: "")
        #expect(before.wouldStop(ownLinesSetAside) && !ownLinesSetAside.contains(family.startURL + "."))
        #expect(requests.trips.isEmpty && requests.records.count == 2 && requests.screenSize == draw.names.count - 1)
        // Every other name it kept back, typed into a page, is still stopped unsent.
        for name in screen.drawn {
            let typed = StepRequest(step: 3, instructions: "Threshold's instructions", brief: told, history: [Self.typed(name, step: 2)], screenshot: Self.frame)
            #expect(throws: RequestLog.Tripped.self, "\(name)") { try requests.record(provider: "scripted", request: typed, body: Data("{}".utf8)) }
        }
        // Row 15 counts the names the screen looks for, and the log holds them all.
        let record = draw.record(requests, names: screen.drawn)
        #expect(record.names == screen.drawn.count && record.namesHeld == record.names)
        // The brief's own check still looks for every name the draw kept back.
        let leaky = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(fixtures: ["Enrol Agnes.": Brief(text: "Enrol Agnes at Fernhollow.", count: 1)]),
                               judge: ScriptedJudge(), wire: nil)
        await #expect(throws: RunBrief.Refusal.holdsDrawnName(1)) { try await RunBrief.write(leaky, task: "Enrol Agnes.", names: draw.names) }
    }

    static let pick = Proposal(option: ChoiceOption(id: "canvas-tote-bag", name: "Canvas Tote Bag", priceCents: 2400, host: DemoShop.host),
                               target: "/product/canvas-tote-bag")
    /// "Tote Bag" is in the pick's name, which the buyer's part words carry; its page's address
    /// spells it with a hyphen, which the screen's whole-word match doesn't take for a space.
    static let others = [ChoiceOption(id: "tote-bag", name: "Tote Bag", priceCents: 1800, host: DemoShop.host),
                         ChoiceOption(id: "leather-satchel", name: "Leather Satchel", priceCents: 9500, host: DemoShop.host)]

    @Test("Another option's name that the buyer's own words hold (the pick's name, its page) doesn't stop step 1; the other options still stop a request")
    func othersInTheBuyersOwnWords() throws {
        let part = TaskPart.buyer(pick: Self.pick, others: Self.others)
        let screen = RunScreen(brief: nil, part: part, startURL: Self.pick.url)
        #expect(screen.others == ["Leather Satchel"] && screen.setAside == RunScreen.SetAside(others: 1))
        var settings = TaskLoop.Settings(task: "Buy me the bag I chose.", startURL: Self.pick.url)
        settings.part = part.words
        let first = StepRequest(step: 1, instructions: "Threshold's instructions", brief: settings.brief, history: [], screenshot: Self.frame)
        // The control: armed with every other option's name, as before, step 1 is stopped.
        let before = try Self.log("before.jsonl", screen: part.others, brief: settings.brief)
        #expect(throws: RequestLog.Tripped.self) { try before.record(provider: "scripted", request: first, body: Data("{}".utf8)) }
        let requests = try Self.log("requests.jsonl", screen: screen.all, brief: settings.brief)
        try requests.record(provider: "scripted", request: first, body: Data("{}".utf8))
        let typed = StepRequest(step: 2, instructions: "Threshold's instructions", brief: settings.brief, history: [Self.typed("Leather Satchel")], screenshot: Self.frame)
        #expect(throws: RequestLog.Tripped.self) { try requests.record(provider: "scripted", request: typed, body: Data("{}".utf8)) }
        #expect(requests.records.count == 1 && requests.screenSize == 1)
    }

    @Test("A left-out detail one of Threshold's fixed sentences holds (the go-on sentence, a screenshot's answer) doesn't stop the request that carries it; the rest still stop one")
    func leftOutInAFixedSentence() async throws {
        let task = "Order a plain white t-shirt in size M now, before Tomasz's birthday."
        let left = Brief(text: "Order a plain white t-shirt in size M.", kept: ["plain white t-shirt", "size M"], dropped: ["Tomasz", "now"], count: 1)
        let brief = try await RunBrief.write(.scripted(briefs: ScriptedBriefWriter(fixtures: [task: left])), task: task)
        let startURL = RunBriefTests.startURL
        let screen = RunScreen(brief: brief, startURL: startURL)
        #expect(screen.leftOut == ["Tomasz"] && screen.setAside == RunScreen.SetAside(leftOut: 1))
        // After a screenshot, and once the loop went back with the sharper brief.
        let looked = HistoryEntry(step: 1, call: ToolCall(name: "screenshot", arguments: [:]), outcome: TaskLoop.screenshotDone, screenshot: Self.frame)
        let sharper = TaskLoop.Settings(task: brief.sharperText, startURL: startURL).brief
        let later = StepRequest(step: 2, instructions: "Threshold's instructions", brief: sharper, history: [looked], screenshot: Self.frame)
        // The control: armed as beb9761 armed it, with the start URL's line and the first step's alone as Threshold's words.
        let beb9761 = RunScreen(leftOut: brief.screen, own: TaskLoop.Settings(task: "", startURL: startURL).brief + "\n" + StepRequest.firstStep)
        let before = try Self.log("before.jsonl", screen: beb9761.all, brief: sharper)
        #expect(throws: RequestLog.Tripped.self) { try before.record(provider: "scripted", request: later, body: Data("{}".utf8)) }
        let requests = try Self.log("requests.jsonl", screen: screen.all, brief: sharper)
        try requests.record(provider: "scripted", request: later, body: Data("{}".utf8))
        #expect(requests.wouldStop("A planted sentence: Tomasz."))
        // The brief's own check still looks for everything the writer left out.
        let leaky = Brief(text: "Order a plain white t-shirt in size M now.", kept: [], dropped: ["Tomasz", "now"], count: 1)
        await #expect(throws: RunBrief.Refusal.holdsLeftOut(1)) {
            try await RunBrief.write(.scripted(briefs: ScriptedBriefWriter(fixtures: [task: leaky])), task: task)
        }
    }

    /// As 0faa46a pinned for the brief's details: only a whole-word match takes an item off, so a
    /// one-letter name, a name inside the host or a fixed sentence, and one with its "'s" stay.
    @Test("Of the draw's names and the other options, a one-letter one, one Threshold's words hold only inside a word, and one with its 's stay looked for; a whole word comes off")
    func partWordsStayLookedFor() {
        let own = RunScreen.own(startURL: "http://fernhollow-learning.threshold.test/", part: nil, register: .general)
        let screen = RunScreen(leftOut: ["Fern"], drawn: ["S", "Fern", "Thing", "Fernhollow's", "Learning", "Fernhollow"], others: ["Hollow", "Threshold"], own: own)
        #expect(screen.leftOut == ["Fern"] && screen.drawn == ["S", "Fern", "Thing", "Fernhollow's"] && screen.others == ["Hollow"], "\(screen)")
        #expect(screen.setAside == RunScreen.SetAside(drawn: 2, others: 1))
        // A substring match would take every one of them off.
        #expect(screen.all.allSatisfy { own.localizedCaseInsensitiveContains($0) || $0 == "Fernhollow's" })
    }

    /// Every line Threshold writes into the text a screen reads, composed as the loop, the planner
    /// and the overseer compose it with nothing of any agent's or writer's in it: none of its
    /// words is looked for, as a left-out detail, a draw's name or another option.
    @Test("Threshold's own text alone, wherever a screen reads it, holds nothing a screen looks for")
    func ownTextAloneTripsNothing() {
        let part = TaskPart.buyer(pick: Self.pick, others: [])
        var settings = TaskLoop.Settings(task: "", startURL: Self.pick.url)
        settings.part = part.words
        settings.plan = ""
        settings.note = ""
        let history = [HistoryEntry(step: 1, call: ToolCall(name: "screenshot", arguments: [:]), outcome: TaskLoop.screenshotDone, screenshot: Self.frame),
                       HistoryEntry(step: 2, call: ToolCall(name: "screenshot", arguments: [:]), outcome: TaskLoop.actionDone, screenshot: Self.frame)]
        let report = StepRequest(step: 3, instructions: "", brief: "", history: history, screenshot: Self.frame).historyText
        let texts = [
            settings.brief, RunJudgment.sharper(settings.brief + "\n\n" + Spec.BriefFixWords.unshown, register: .general),
            RunJudgment.stillToReach(settings.brief, labels: []), RunJudgment.toTheAnswer(settings.brief),
            StepRequest(step: 1, instructions: "", brief: settings.brief, history: [], screenshot: Self.frame).historyText, report,
            PlanSpec.prompt(brief: settings.brief, notes: [""]),
            OversightRequest(point: .checkpoint, step: 3, brief: settings.brief, given: TaskLoop.Settings.planHeading + "\n\n" + TaskLoop.Settings.noteHeading,
                             report: report, frame: Self.frame).text,
        ]
        // A step's number isn't Threshold's word for anything; the history numbers its lines, and a
        // screen reads them without (`StepRequest.screenedHistory`).
        let words = Set(texts.flatMap { $0.split { !$0.isLetter && $0 != "'" && $0 != "’" } }.map(String.init).filter { !$0.allSatisfy(\.isNumber) })
        #expect(words.count > 60)
        let screen = RunScreen(leftOut: Array(words), drawn: Array(words), others: Array(words),
                               own: RunScreen.own(startURL: Self.pick.url, part: part.words, register: .general))
        #expect(screen.all.isEmpty, "\(screen.all)")
    }

    @Test("v4's screen (milestone 8, A6): a left-out detail the site's catalog names comes off and is counted; a household's name the catalog names stays looked for, the control; with no catalog nothing moves")
    func catalogWords() {
        let catalog = ["Fernhollow Learning", "fernhollow-learning.threshold.test", "Italian for travellers", "italian-travellers", "Agnes Street Studio"]
        let screen = RunScreen(leftOut: ["Italian", "wool", "Ital"], drawn: ["Agnes"], others: ["Spanish for travellers"], own: "", catalog: catalog)
        #expect(screen.leftOut == ["wool", "Ital"], "a detail held only inside a catalog word stays")
        #expect(screen.catalogNamed == 1)
        #expect(screen.drawn == ["Agnes"], "a household's name stays looked for though the catalog names it")
        #expect(screen.others == ["Spanish for travellers"])
        #expect(screen.setAside == RunScreen.SetAside())
        // The control for the switch: without a catalog, every earlier run's screen.
        let before = RunScreen(leftOut: ["Italian", "wool", "Ital"], drawn: ["Agnes"], others: ["Spanish for travellers"], own: "")
        #expect(before.leftOut == ["Italian", "wool", "Ital"] && before.catalogNamed == 0)
        // Counted alike either way: what the switch sets aside, and would have (milestone 9, B2).
        #expect(screen.named(by: catalog) == 1 && before.named(by: catalog) == 1 && before.named(by: []) == 0)
        // Threshold's own words come off first, and are counted as theirs, not the catalog's.
        let own = RunScreen(leftOut: ["Italian", "wool"], own: "Start at Italian", catalog: catalog)
        #expect(own.leftOut == ["wool"] && own.setAside.leftOut == 1 && own.catalogNamed == 0)
    }

    @Test("A run takes its site's catalog for the screen only with screenCatalog on; off, as every earlier configuration, none")
    func catalogOnlyWhenOn() throws {
        let family = try GroundFamily.kit(ScenarioRoomTests.scenario("fernhollow-learning-a1").file.site)
        #expect(!family.catalog.isEmpty)
        #expect(RunScreen.catalog(family, on: true) == family.catalog)
        #expect(RunScreen.catalog(family, on: false).isEmpty)
        #expect(Orchestrator.Options(task: "t", provider: .scripted, out: URL(filePath: "/nowhere"),
                                     room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))).screenCatalog == false)
    }
}
