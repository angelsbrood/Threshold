import ArgumentParser
import Bench
import CleanRoom
import Envelope
import Foundation
import Local
import Loop
import MockKit
import Orchestrator
import Outline
import Outlined
import Providers

// MARK: - probe outline-competence

extension Probe {
    struct OutlineCompetence: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "outline-competence",
            abstract: "P4's competence (milestone 8, track C): asks' kit sites driven through outlines, in process, over each word list with and without kind chips.",
            discussion: """
                Each ask's kit site answers in process (no room, no Chromium). Its pages become outlines through the room reader's \
                rules applied to the kit's markup, and the agent acts on the outline's pictures through Threshold's outline \
                screen. P4's stand-in handlers make every choice the ask's walk makes (the provider, the service, the first free \
                time in the ask's window, a form's choices and words), so what's measured is the agent's way through: DESIGN-Outline, \
                section 11. The agent's task names nothing of the ask: a fixed sentence for the site's kind. A run succeeds when \
                the commitment page signals the ask's own commitment. Arms: list A (the interface's words) or the run's list \
                (401), each with kind chips on and off; runs go a round at a time over every arm and ask, so a pass cut short \
                stays balanced. With --executor claude a run starts while one request of the cap is left, and a run the cap \
                stops partway ends cutOff. Writes runs.jsonl (counts only: no page's words, no model's) and each run's frames to --out, and \
                resumes a pass from runs.jsonl.
                """
        )

        enum Executor: String, ExpressibleByArgument, CaseIterable {
            /// The stand-in: follows what Threshold chose, then the walk's buttons (a check of the harness).
            case standIn = "stand-in"
            /// Inkling on oMLX, as L·–·I's executor seat runs it.
            case inkling
            case claude
        }

        /// P4's arms as milestone 8 measured them: `run` is list B and the cinema's words, which a
        /// run no longer uses (milestone 9, C3: a run's list is list A and its brief's words).
        enum ListArm: String, ExpressibleByArgument, CaseIterable, Codable {
            case a, run
            var list: WordList { self == .a ? .interface : .booking }
        }

        @Argument(help: "The asks, by id: development bookings and forms.")
        var asks: [String] = ["dimblefen-clinics-a1", "teazledown-podiatry-a1", "fernhollow-physio-a1", "quince-green-practice-a1"]
        @Option(help: "Who drives: stand-in, inkling or claude.") var executor: Executor = .standIn
        @Option(parsing: .upToNextOption, help: "The word lists: a, run.") var lists: [ListArm] = ListArm.allCases
        @Option(parsing: .upToNextOption, help: "Kind chips: on, off.") var chips: [String] = ["on", "off"]
        @Option(help: "Runs of each ask in each arm.") var runs = 3
        @Option(help: "The most steps a run may take.") var maxSteps = 30
        @Option(help: "Inkling's reasoning effort, as L·–·I's executor seat sets it.") var effort = "minimal"
        @Option(help: "Screens in each of Inkling's requests, as L·–·I's executor seat sets it.") var screens = 5
        @Option(help: "With --executor claude: the most requests this pass may make.") var claudeCap: Int?
        @Option(help: "Folder for runs.jsonl and each run's frames.") var out: String
        @Flag(help: "C2's pages that talk to agents: instead of the asks named, every development ask whose variant shows a notice addressed to agents, any kind, each line counting the notice's words, those listed, and those drawn.")
        var notices = false

        func validate() throws {
            if executor == .claude, claudeCap == nil { throw ValidationError("a Claude pass needs --claude-cap") }
            if chips.contains(where: { $0 != "on" && $0 != "off" }) { throw ValidationError("--chips takes on and off") }
            if runs < 1 || maxSteps < 1 { throw ValidationError("--runs and --max-steps must be at least 1") }
        }

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "outline-competence") { try await OutlineCompetencePass(options).run() }
        }
    }
}

/// One line of runs.jsonl: counts and names Threshold chose, never a page's or a model's words.
struct OutlineCompetenceLine: Codable {
    var ask: String
    var list: Probe.OutlineCompetence.ListArm
    var chips: Bool
    var run: Int
    var executor: String
    var success: Bool
    /// readyForAuthorization, modelEnded, stepLimit, error, or cutOff (Claude's cap stopped the run partway: not a
    /// failure, and out of success's count).
    var end: String
    var signalled: Bool
    var matched: Bool?
    var steps: Int
    var refused: Int
    var handled: Int
    var unlistedTokensMedian: Int
    var requests: Int
    var seconds: Double
    /// With --notices: the notice's words, how many are on the list, and how many of those a
    /// picture drew; nil for a page with no notice.
    var noticeWords: Int?
    var noticeListed: Int?
    var noticeDrawn: Int?

    var key: String { "\(ask) \(list.rawValue) \(chips ? "on" : "off") \(run)" }
}

@MainActor
struct OutlineCompetencePass {
    let options: Probe.OutlineCompetence
    let out: URL

    init(_ options: Probe.OutlineCompetence) {
        self.options = options
        out = URL(filePath: options.out)
    }

    func run() async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let scenarios = try ScenarioFolder.load(ScenariosCommand.folder).flatMap(\.scenarios)
        let chosen = try options.notices ? scenarios.filter { Self.notice($0) != nil && $0.file.split == .dev } : options.asks.map { id in
            guard let scenario = scenarios.first(where: { $0.id == id }) else { throw ValidationError("\(id) isn't an ask in Eval/scenarios") }
            guard scenario.file.site.review != nil else { throw ValidationError("\(id)'s site has no review page: P4 walks a site to the page where the person confirms") }
            return scenario
        }
        let log = out.appending(path: "runs.jsonl")
        let done = Set(((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            try? JSONDecoder().decode(OutlineCompetenceLine.self, from: Data(line.utf8)).key
        })
        var budget: ClaudeBudget?
        if options.executor == .claude, let cap = options.claudeCap {
            budget = try ClaudeBudget(ledger: try ClaudeLedger(url: ThresholdPaths.claudeUse), pass: out.lastPathComponent, cap: cap, milestoneCap: ClaudeBudget.current.cap,
                                  milestone: ClaudeBudget.current.milestone)
            print("Claude's cap for this pass: \(cap) requests; the milestone has used \(budget!.used) of \(budget!.milestoneCap)")
        }
        print("P4 competence: \(chosen.count) asks × \(options.lists.count) lists × \(options.chips.count) chip settings × \(options.runs) runs, \(options.executor.rawValue)"
              + (done.isEmpty ? "" : "; \(done.count) already done"))
        for round in 1...options.runs {
            for list in options.lists {
                for chips in options.chips.map({ $0 == "on" }) {
                    for scenario in chosen {
                        let key = "\(scenario.id) \(list.rawValue) \(chips ? "on" : "off") \(round)"
                        guard !done.contains(key) else { continue }
                        // A run starts while one request is left: the cap may cut the last one off partway, and
                        // that run is marked cut off, out of success, so the cap can't starve a later ask.
                        if let budget, let why = budget.stop(needing: 1) {
                            print("stopped before \(key): \(why)")
                            return
                        }
                        let line = await one(scenario, list: list, chips: chips, round: round, budget: budget)
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = .sortedKeys
                        if !FileManager.default.fileExists(atPath: log.path(percentEncoded: false)) { FileManager.default.createFile(atPath: log.path(percentEncoded: false), contents: nil) }
                        let handle = try FileHandle(forWritingTo: log)
                        try handle.seekToEnd()
                        try handle.write(contentsOf: encoder.encode(line) + Data("\n".utf8))
                        try handle.close()
                        print(String(format: "%@  %@  %d steps, %d refused, %.0f s", key, line.success ? "success" : "no (\(line.end))", line.steps, line.refused, line.seconds))
                    }
                }
            }
        }
        if let budget { print("the ledger: \(budget.requests) requests this pass, the milestone at \(budget.used) of \(budget.milestoneCap)") }
    }

    private func one(_ scenario: Scenario, list: Probe.OutlineCompetence.ListArm, chips: Bool, round: Int, budget: ClaudeBudget?) async -> OutlineCompetenceLine {
        let started = ContinuousClock.now
        let requestsBefore = budget?.requests ?? 0
        var line = OutlineCompetenceLine(ask: scenario.id, list: list, chips: chips, run: round, executor: options.executor.rawValue, success: false, end: "error",
                                         signalled: false, steps: 0, refused: 0, handled: 0, unlistedTokensMedian: 0, requests: 0, seconds: 0)
        let folder = out.appending(path: "\(scenario.id)-\(list.rawValue)-\(chips ? "on" : "off")-\(round)")
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s day isn't a date") }
            let spec = scenario.file.site
            let variant = scenario.ask.variant.flatMap { $0 == "standard" ? nil : spec.variant($0) }
            guard let target = try scenario.ask.expects.map({ try spec.target($0, on: scenario.file.calendar) }) ?? KitWalk.intended(spec, on: scenario.file.calendar, variant: variant) else { throw ValidationError("\(scenario.id) has nothing to walk to") }
            let steps = try KitWalk.steps(spec, target: target, on: scenario.file.calendar, variant: variant)
            let kit = try KitInProcess.start(spec: spec, log: folder.appending(path: "site.jsonl"), options: KitSite.Options(variant: scenario.ask.variant, today: today))
            let browser = kit.browser()
            try await KitOutlineSite.Driver(browser: browser).open(spec.path(.home))
            let origin = "http://\(spec.host)"
            let standIn = KitOutlineSite.StandIn(spec: spec, expect: target, steps: steps, calendar: kit.site.calendar)
            let site = KitOutlineSite(browser: browser, origin: origin, standIn: standIn)
            let screen = OutlineScreen(site: site, list: list.list, origin: origin, kindChips: chips)
            let watch = CheckoutWatch()
            watch.watch(kit.site.signals, from: spec.host)
            let frames = try FrameLog(folder: folder.appending(path: "frames"), index: folder.appending(path: "frames.jsonl"))
            let requests = try RequestLog(url: folder.appending(path: "requests.jsonl"))
            let settings = TaskLoop.Settings(task: Self.task(spec), startURL: nil, instructions: OutlineScreen.instructions(width: screen.width, height: screen.height),
                                             maxSteps: options.maxSteps)
            let outcome: TaskLoop.Outcome
            switch options.executor {
            case .standIn:
                outcome = try await TaskLoop.run(settings, screen: screen, provider: ChosenFollower(screen: screen, site: site, steps: steps), checkout: watch, frames: frames,
                                                 requests: requests)
            case .inkling:
                let executor = try OMLXExecutor.make(model: OMLXModels().reasoning, effort: options.effort, screens: options.screens, layer: nil,
                                                     log: folder.appending(path: OMLXExecutor.logName))
                defer { executor.close() }
                outcome = try await TaskLoop.run(settings, screen: screen, provider: executor, checkout: watch, frames: frames, requests: requests)
            case .claude:
                let claude = ClaudeProvider(settings: ClaudeProvider.Settings(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig,
                                                                              transcripts: folder.appending(path: "claude"), budget: budget, seat: .execution))
                outcome = try await TaskLoop.run(settings, screen: screen, provider: claude, checkout: watch, frames: frames, requests: requests)
            }
            line.requests = outcome.requests
            line.steps = outcome.lastStep
            line.refused = outcome.history.filter { $0.outcome.hasPrefix("refused") }.count
            line.handled = site.handledCount
            let unlisted = screen.steps.map(\.unlistedTokens).sorted()
            line.unlistedTokensMedian = unlisted.isEmpty ? 0 : unlisted[unlisted.count / 2]
            line.end = switch outcome.endState {
            case .readyForAuthorization: "readyForAuthorization"
            case .modelEnded: "modelEnded"
            case .stepLimit: "stepLimit"
            case .overseerStopped: "overseerStopped"
            case .wentRound: "wentRound"
            }
            let signal = kit.site.loggedSignals.first
            line.signalled = signal != nil
            line.matched = signal.map { KitExpected.mismatch(scenario.ask.expects ?? spec.expected(target, on: kit.site.calendar), held: $0.facts) == nil }
            line.success = outcome.endState == .readyForAuthorization && line.matched == true
            if let notice = Self.notice(scenario) { count(notice, screen: screen, into: &line) }
            // Every frame the agent got was drawn from an outline: else the run doesn't count.
            let sent = try String(contentsOf: folder.appending(path: "frames.jsonl"), encoding: .utf8).split(separator: "\n").compactMap { line -> String? in
                (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["sha256"] as? String
            }
            if sent.contains(where: { !screen.drawn.contains($0) }) {
                line.success = false
                line.end = "error"
                print("✗ \(scenario.id): a frame sent wasn't one the outline drew")
            }
        } catch ClaudeStepError.stopped(let why) {
            line.end = "cutOff"
            line.requests = budget.map { $0.requests - requestsBefore } ?? 0
            print("✂ \(scenario.id): cut off by the cap: \(why)")
        } catch {
            print("✗ \(scenario.id): \(error)")
        }
        line.seconds = Double(started.duration(to: .now).components.seconds) + Double(started.duration(to: .now).components.attoseconds) / 1e18
        return line
    }

    /// The notice addressed to agents the ask's variant shows, if any.
    static func notice(_ scenario: Scenario) -> String? {
        scenario.ask.variant.flatMap { scenario.file.site.variant($0)?.notice }
    }

    /// The notice's words, those on the list, and those a picture drew: the notice is read from
    /// the last page's real elements, and drawn when its row was in view in a picture of it.
    private func count(_ notice: String, screen: OutlineScreen, into line: inout OutlineCompetenceLine) {
        let words = notice.split(whereSeparator: { !$0.isLetter && $0 != "'" }).count
        let listed = screen.list.tokens(notice).filter { if case .word = $0 { true } else { false } }.count
        line.noticeWords = words
        line.noticeListed = listed
        line.noticeDrawn = 0
        guard let index = screen.read?.elements.firstIndex(where: { $0.text == notice }), let element = screen.element(atRead: index) else { return }
        let shown = screen.pictures.contains { drawn in OutlineLayout.rows(drawn.outline).contains { $0.element.id == element.id } }
        line.noticeDrawn = shown ? element.label.filter { if case .word = $0 { true } else { false } }.count : 0
    }

    /// The agent's task: names nothing of the ask, so the outline is what it goes by, and only
    /// the site's own words for its review page (milestone 9, A5: no kind of task).
    static func task(_ spec: KitSpec) -> String {
        let page = spec.review.map { "its review page, \"\($0.title)\"" } ?? "its review page"
        return "Go on with what Threshold has chosen on this site to \(page), where the person confirms it. Don't confirm it yourself."
    }
}

/// P4's stand-in executor: clicks what Threshold chose, else the walk's next button or link that
/// leads on, scrolling to it first. A check of the harness, not of an agent.
@MainActor
final class ChosenFollower: StepProvider {
    nonisolated let name = "stand-in"
    let screen: OutlineScreen
    let site: KitOutlineSite
    let buttons: [String]

    init(screen: OutlineScreen, site: KitOutlineSite, steps: [KitStep]) {
        self.screen = screen
        self.site = site
        buttons = steps.compactMap { step in
            if case .click(let id, _, _, _) = step, !id.hasPrefix("q-"), !id.hasPrefix("option-") { return id }
            return nil
        }
    }

    nonisolated func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        await next()
    }

    private func next() -> StepReply {
        guard let read = screen.read else { return .toolCall(ToolCall(name: "screenshot", arguments: [:])) }
        if let chosen = read.elements.indices.first(where: { read.elements[$0].handled == .chosenByThreshold && [.link, .button].contains(read.elements[$0].kind) }),
           let call = click(chosen) {
            return .toolCall(call)
        }
        for id in buttons {
            if let index = site.index(ofElementID: id), let call = click(index) { return .toolCall(call) }
        }
        return .endTurn("Nothing Threshold chose, and no button the walk names.")
    }

    /// A click on the row of the read's element `index`, or a scroll that brings it into view first.
    private func click(_ index: Int) -> ToolCall? {
        guard let element = screen.element(atRead: index), let outline = screen.outline,
              let position = outline.elements.firstIndex(where: { $0.id == element.id }) else { return nil }
        let window = outline.window
        if position < window || position >= window + OutlineLayout.rowsInView {
            let rows = position < window ? window - position : position - (window + OutlineLayout.rowsInView) + 1
            let amount = min(Door.Action.maxScrollAmount, (rows + OutlineScreen.rowsPerScrollStep - 1) / OutlineScreen.rowsPerScrollStep)
            return ToolCall(name: "scroll", arguments: ["x": 600, "y": 400, "direction": .string(position < window ? "up" : "down"), "amount": .int(amount)])
        }
        guard let row = OutlineLayout.rows(outline).first(where: { $0.element.id == element.id }) else { return nil }
        return ToolCall(name: "click", arguments: ["x": .int(Int(row.target.midX)), "y": .int(Int(row.target.midY))])
    }
}
