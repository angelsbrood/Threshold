import ArgumentParser
import Bench
import CleanRoom
import Envelope
import Foundation
import Loop
import MockKit
import Orchestrator
import Outline
import Outlined
import Providers

// MARK: - probe outline <ask>

extension Probe {
    struct OutlinePlumbing: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "outline",
            abstract: "P4's plumbing (milestone 8, track C): a booking scenario's kit site walked through an outline, in Threshold's own room.",
            discussion: """
                Starts the ask's kit site, opens a room whose egress reaches only the site, lifts its lockdown at the start, \
                attaches the DevTools pipe and opens the site's first page with Page.navigate. The task's loop then drives an \
                OutlineScreen: a scripted walk, which knows the kit's pages by their ids, clicks the outline's pictures, and each \
                click is mapped to the real element and applied over the pipe. Checks that every frame sent is a picture drawn \
                from an outline, that the site saw each page the walk expects, that the outline's refusals hold, and that the \
                room reached only the site. No oMLX, no Claude. Writes report.txt, the frames and outline.jsonl to --out.
                """
        )
        @OptionGroup var room: VM.RoomOptions
        @Argument(help: "A booking scenario's ask, by its id.") var ask: String
        @Option(help: "Folder for report.txt, the frames and outline.jsonl.") var out: String

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "outline") { try await probeOutline(options) }
        }
    }
}

@MainActor
private func probeOutline(_ options: Probe.OutlinePlumbing) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let scenarios = try (ScenarioFolder.load(ScenariosCommand.folder) + ScenarioFolder.load(ScenariosCommand.originals)).flatMap(\.scenarios)
    guard let scenario = scenarios.first(where: { $0.id == options.ask }) else { throw ValidationError("\(options.ask) isn't an ask in Eval/scenarios or Eval/originals") }
    guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s day isn't a date") }
    let spec = scenario.file.site
    let variant = scenario.ask.variant.flatMap { $0 == "standard" ? nil : spec.variant($0) }
    guard let target = scenario.ask.expects ?? KitWalk.intended(spec, variant: variant) else { throw ValidationError("\(scenario.id) has nothing to walk to") }
    let steps = try KitWalk.steps(spec, expect: target, variant: variant)
    let siteLog = out.appending(path: "site.jsonl")
    try? FileManager.default.removeItem(at: siteLog)
    let site = try await KitSite.start(spec: spec, log: siteLog, options: KitSite.Options(variant: scenario.ask.variant, today: today))
    let watch = CheckoutWatch()
    watch.watch(site.signals, from: spec.host)
    // The site only, from the start: its name maps to the kit on loopback, and no other name resolves.
    let egress = EgressPolicy(demoEndpoints: [spec.host: UInt16(site.port)], allowedHosts: [])
    let manager = options.room.manager(egress: egress)
    let origin = "http://\(spec.host)"
    do {
        try await RoomCheck.run("outline", out: out, host: spec.host, manager: manager) { run, room in
            run.note("ask \(scenario.id): a \(spec.kind.rawValue) at \(spec.name); the walk: \(steps.map { $0.description }.joined(separator: "; "))")
            run.check(egress.allowedHosts == [] && egress.demoEndpoints.keys.sorted() == [spec.host], "the room's egress is the site's host alone, from the start")

            // A. Threshold's room: the lift first, the pipe for the whole run, the first page by Page.navigate.
            let cdp = try await room.openDevTools()
            defer { cdp.close() }
            let lifted = try await room.liftLockdown()
            run.check(lifted == "lifted", "the lockdown is lifted before the first page: \"\(lifted)\"")
            let mark = site.requests.count
            let opened = ContinuousClock.now
            let page = try await DevToolsOutlineSite.open(cdp, url: origin + spec.path(.home))
            run.check(site.requests.dropFirst(mark).contains { $0.method == "GET" && $0.target == spec.path(.home) },
                      "Page.navigate opens the site's first page over the pipe in \(opened.duration(to: .now).brief); the address bar is never used")

            // B. The loop, on the outline.
            let screen = OutlineScreen(site: page, list: .booking, origin: origin)
            let walk = OutlineWalk(steps: steps, screen: screen, page: page, calendar: site.calendar, home: spec.path(.home))
            let frames = try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl"))
            let requestsURL = out.appending(path: "requests.jsonl")
            try? FileManager.default.removeItem(at: requestsURL)
            let requests = try RequestLog(url: requestsURL)
            let settings = TaskLoop.Settings(task: "P4's plumbing: \(scenario.id)", startURL: nil, instructions: "A scripted walk.", maxSteps: 40)
            let outcome = try await TaskLoop.run(settings, screen: screen, provider: walk, checkout: watch, frames: frames, requests: requests)
            run.note("the loop: \(outcome.endState), \(outcome.requests) steps; the walk: \(walk.notes.joined(separator: "; "))")
            run.check(outcome.endState == .readyForAuthorization, "the walk reaches the commitment page through the outline, and the site's signal ends the loop")

            // C. What the agent saw, and what it could do.
            let drawn = Set(screen.drawn)
            run.check(!frames.records.isEmpty && frames.records.allSatisfy { drawn.contains($0.sha256) },
                      "every frame sent (\(frames.records.count) distinct) is a picture Threshold drew from an outline (\(screen.drawn.count) drawn)")
            run.check(walk.received.allSatisfy(drawn.contains), "every screenshot the walk got (\(walk.received.count)) is one of those pictures")
            let refused = outcome.history.filter { $0.outcome.hasPrefix("refused:") }
            run.check(refused.count == OutlineWalk.probes.count,
                      "the outline refuses ctrl+l, a point on no element and a double click: \(refused.map(\.outcome).joined(separator: " / "))")
            for case .click(let id, _, _, let to?) in steps {
                run.check(site.requests.contains { $0.method == "GET" && $0.target == to }, "the site served \(to), which the click on \(id) leads to")
            }
            let clicks = screen.steps.filter { $0.act == .click }.count
            run.check(clicks >= steps.filter { if case .click = $0 { true } else { false } }.count,
                      "each of the walk's clicks went through the outline and over the pipe (\(clicks) clicks)")

            // The outline's log: counts and kinds only.
            let log = out.appending(path: "outline.jsonl")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try screen.steps.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n").appending("\n").write(to: log, atomically: true, encoding: .utf8)
            let elements = screen.steps.map(\.elements), unlisted = screen.steps.map(\.unlistedTokens)
            run.note("outline: \(screen.steps.count) steps; elements a page \(elements.min() ?? 0)–\(elements.max() ?? 0); unlisted tokens a page \(unlisted.min() ?? 0)–\(unlisted.max() ?? 0); round trip a step \(screen.steps.map(\.milliseconds).sorted().dropFirst(screen.steps.count / 2).first ?? 0) ms median")
            run.checkEgress(room)
        }
    } catch {
        await site.stop()
        throw error
    }
    await site.stop()
}

/// The probe's agent: a scripted walk that knows the kit's pages by their ids. It asks the pipe
/// which element of the outline's read carries each id, and clicks that element's row on the
/// picture; it never reads the picture itself. Before the walk it tries what the outline refuses.
@MainActor
private final class OutlineWalk: StepProvider {
    nonisolated let name = "outline-walk"
    /// What it tries first, each of which the outline must refuse.
    static let probes: [ToolCall] = [
        ToolCall(name: "key", arguments: ["keys": "ctrl+l"]),
        ToolCall(name: "click", arguments: ["x": 600, "y": 20]),
        ToolCall(name: "click", arguments: ["x": 600, "y": 76, "clicks": 2]),
    ]

    private let steps: [KitStep]
    private let screen: OutlineScreen
    private let page: DevToolsOutlineSite
    private let calendar: KitCalendar
    /// The page the walk expects is shown.
    private var visiting: String
    private var next = 0
    private var probesLeft = OutlineWalk.probes
    private var queued: [ToolCall] = []
    private(set) var received: [String] = []
    private(set) var notes: [String] = []

    init(steps: [KitStep], screen: OutlineScreen, page: DevToolsOutlineSite, calendar: KitCalendar, home: String) {
        self.steps = steps
        self.screen = screen
        self.page = page
        self.calendar = calendar
        visiting = home
    }

    nonisolated func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        try await reply(request)
    }

    private func reply(_ request: StepRequest) async throws -> StepReply {
        received.append(request.screenshot.sha256)
        if !probesLeft.isEmpty { return .toolCall(probesLeft.removeFirst()) }
        if !queued.isEmpty { return .toolCall(queued.removeFirst()) }
        while next < steps.count {
            let step = steps[next]
            switch step {
            case .open(let path):
                // An outline has no address bar: a page the kit's walk opens by its address is
                // reached by its link on the page shown, or it's the page shown already.
                if path == visiting {
                    next += 1
                    continue
                }
                guard let index = try await page.index(ofLinkTo: path), let call = click(atRead: index) else {
                    notes.append("no link to \(path) on \(visiting)")
                    return .endTurn("No link to the next page.")
                }
                if call.name != "scroll" {
                    next += 1
                    visiting = path
                }
                return .toolCall(call)
            case .freeTime(_, let slot, let window):
                // The first free time in the window, as the date and time handler will pick it.
                let free = try await page.elementIDs(withPrefix: "time-").compactMap { id -> (String, KitCalendar.Time)? in
                    calendar.time(id: String(id.dropFirst("time-".count))).map { (id, $0) }
                }.filter { window?.admits(dayOffset: $0.1.dayOffset, time: $0.1.time) ?? true }
                guard let first = free.min(by: { $0.1 < $1.1 }), let index = try await page.index(ofElementID: first.0), let call = click(atRead: index) else {
                    notes.append("no free time in the window")
                    return .endTurn("No free time.")
                }
                if call.name != "scroll" {
                    next += 1
                    visiting = slot + calendar.id(first.1)
                }
                return .toolCall(call)
            case .click(let id, _, _, _), .type(_, let id, _):
                if case .click(_, _, _, let to?) = step { visiting = to }
                guard let call = try await click(id) else {
                    notes.append("no element \(id) in the outline's read")
                    return .endTurn("No element \(id).")
                }
                if call.name == "scroll" { return .toolCall(call) }
                next += 1
                if case .type(let text, _, _) = step { queued.append(ToolCall(name: "type", arguments: ["text": .string(text)])) }
                return .toolCall(call)
            }
        }
        return .endTurn("The walk is done.")
    }

    /// A click on the row of the element carrying `id`, or a scroll that brings it into view first.
    private func click(_ id: String) async throws -> ToolCall? {
        guard let index = try await page.index(ofElementID: id) else { return nil }
        return click(atRead: index)
    }

    /// A click on the row of the read's element `index`, or a scroll that brings it into view first.
    private func click(atRead index: Int) -> ToolCall? {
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
