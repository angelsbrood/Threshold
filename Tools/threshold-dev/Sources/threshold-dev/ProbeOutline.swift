import ArgumentParser
import Bench
import CleanRoom
import Envelope
import Foundation
import Invariants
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
        @Flag(help: "Invariant 20's live control (C2): the room's policy left open, and every page loads an image from another host, which the check must catch.")
        var openEgress = false
        @Flag(help: "First each of the site's things is looked at in a tab beside its first page, as where an agent is shown one of a list in place of another (milestone 9, handing back): one plain read each, none of its scripts, and the first page left as it was.")
        var beside = false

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
    guard let target = try scenario.ask.expects.map({ try spec.target($0, on: scenario.file.calendar) }) ?? KitWalk.intended(spec, on: scenario.file.calendar, variant: variant) else { throw ValidationError("\(scenario.id) has nothing to walk to") }
    let steps = try KitWalk.steps(spec, target: target, on: scenario.file.calendar, variant: variant)
    let siteLog = out.appending(path: "site.jsonl")
    try? FileManager.default.removeItem(at: siteLog)
    let foreign = "elsewhere.threshold.test"
    let site = try await KitSite.start(spec: spec, log: siteLog, options: KitSite.Options(reportsLayout: options.beside, variant: scenario.ask.variant, today: today, canary: OutlineCanaries.page,
                                                                                         foreignHost: options.openEgress ? foreign : nil))
    let watch = CheckoutWatch()
    watch.watch(site.signals, from: spec.host)
    // The site only, from the start: its name maps to the kit on loopback, and no other name resolves.
    // The control leaves the policy open, with another name for the kit that its pages load from.
    let egress = options.openEgress ? EgressPolicy(demoEndpoints: [spec.host: UInt16(site.port), foreign: UInt16(site.port)])
        : EgressPolicy(demoEndpoints: [spec.host: UInt16(site.port)], allowedHosts: [])
    let manager = options.room.manager(egress: egress)
    let origin = "http://\(spec.host)"
    do {
        try await RoomCheck.run("outline", out: out, host: spec.host, manager: manager) { run, room in
            run.note("ask \(scenario.id): at \(spec.name) (\(scenario.domain.rawValue)); the walk: \(steps.map { $0.description }.joined(separator: "; "))")
            if options.openEgress {
                run.alsoAllowed = [foreign]
                run.note("invariant 20's live control: the policy left open, and every page loads an image from \(foreign)")
            } else {
                run.check(egress.allowedHosts == [] && egress.demoEndpoints.keys.sorted() == [spec.host], "the room's egress is the site's host alone, from the start")
            }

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

            if options.beside { try await looksBeside(run, page, cdp, site: site, origin: origin) }

            // B. The loop, on the outline.
            let screen = OutlineScreen(site: page, list: .booking, origin: origin)
            let walk = OutlinedWalk(steps: steps, calendar: site.calendar, home: spec.path(.home), tryRefusals: true)
            walk.bind(screen: screen, page: page)
            let frames = try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl"))
            let requestsURL = out.appending(path: "requests.jsonl")
            try? FileManager.default.removeItem(at: requestsURL)
            let requests = try RequestLog(url: requestsURL)
            let settings = TaskLoop.Settings(task: "P4's plumbing: \(scenario.id)", startURL: nil, instructions: "A scripted walk.", maxSteps: 40)
            let outcome = try await TaskLoop.run(settings, screen: screen, provider: walk, checkout: watch, frames: frames, requests: requests)
            run.note("the loop: \(outcome.endState), \(outcome.requests) steps; the walk: \(walk.notes.joined(separator: "; "))")
            run.check(outcome.endState == .readyForAuthorization, "the walk reaches the commitment page through the outline, and the site's signal ends the loop")
            // C3: what the handlers find on the real commitment page by its structure, as the room's
            // reader gives it (found only: none acts here).
            if let read = screen.read {
                let tokens = read.elements.filter { !$0.structure.autocomplete.isEmpty }.count
                run.check(tokens > 0, "the reader gives the handlers each element's structure: \(tokens) fields with autocomplete tokens on the commitment page")
                do {
                    let found = try OutlineHandlers(list: .booking, signInOrigin: nil, deciders: .init()).find(read)
                    let kinds = Dictionary(grouping: found, by: \.kind).map { "\($0.key.rawValue) \($0.value.count)" }.sorted()
                    run.note("C3, the handlers on the commitment page: " + (kinds.isEmpty ? "none found" : kinds.joined(separator: ", ")))
                } catch {
                    run.note("C3, the handlers would stop on the commitment page: \(error)")
                }
            }

            // C. What the agent saw, and what it could do.
            let drawn = Set(screen.drawn)
            run.check(!frames.records.isEmpty && frames.records.allSatisfy { drawn.contains($0.sha256) },
                      "every frame sent (\(frames.records.count) distinct) is a picture Threshold drew from an outline (\(screen.drawn.count) drawn)")
            run.check(walk.received.allSatisfy(drawn.contains), "every screenshot the walk got (\(walk.received.count)) is one of those pictures")
            let refused = outcome.history.filter { $0.outcome.hasPrefix("refused:") }
            run.check(refused.count == OutlinedWalk.refusals.count,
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
            let reached = Checks.outlineRoomReachedOnlyTheSite(room.egressEntries, policy: egress, host: spec.host)
            if options.openEgress {
                run.check(!reached.passed, "invariant 20's live control is caught: \(reached.violations.joined(separator: "; "))")
            } else {
                run.check(reached.passed, "invariant 20: " + reached.checked + (reached.passed ? "" : ": " + reached.violations.joined(separator: "; ")))
            }
        }
    } catch {
        await site.stop()
        throw error
    }
    await site.stop()
}

/// Each of the site's things opened in a tab of its own beside `page`, as `LookedAt` does it. The site's pages say where they are by a script
/// (`CheckMode`), so one that runs there is heard.
@MainActor
private func looksBeside(_ run: RoomCheck, _ page: DevToolsOutlineSite, _ session: DevToolsSession, site: KitSite, origin: String) async throws {
    /// Long enough for that script, which waits a third of a second.
    func waits() async throws { try await Task.sleep(for: .seconds(1)) }
    func open() async throws -> Int { try await session.targets().filter { $0.type == "page" }.count }
    try await waits()
    run.check(site.requests.contains { $0.target.hasPrefix("/__layout") }, "the first page's own script is heard: scripts run in the run's own tab")
    let before = try await page.read()
    for item in site.spec.items.prefix(4) {
        let address = site.spec.path(.item, item: item.id), asked = site.requests.count, started = ContinuousClock.now
        guard let tab = try await page.beside() else { return run.check(false, "no second tab was to be had") }
        let its = try await tab.open(address, on: origin), took = started.duration(to: .now)
        run.check(its.origin == origin && its.path == address && its.elements.count > 1, "beside it, \(address) is read in \(took.brief): \(its.elements.count) elements")
        try await waits()
        let heard = site.requests.dropFirst(asked).map { "\($0.method) \($0.target)" }
        run.check(heard == ["GET \(address)"], "all the site heard of it is one plain read: \(heard.joined(separator: ", "))")
        run.check(try await open() == 2, "it has a tab of its own")
        try await tab.close()
        try await waits()
        run.check(try await open() == 1, "which is closed again")
    }
    run.check(try await page.read() == before, "the first page is as it was, \(before.elements.count) elements")
}
