import ArgumentParser
import CleanRoom
import Foundation
import Loop
import MockShop
import Providers

// MARK: - run

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run one task in a fresh clean room up to checkout, then report.",
        discussion: """
            Starts the mock shop, opens a room whose egress reaches it as shop.threshold.test, opens the shop in \
            the browser, and runs the task's loop: one request to the provider per step, and one action per reply. \
            The loop stops when the shop signals checkout (the end state readyForAuthorization), when the model \
            ends its turn, or at the step limit. The run's folder holds the request log, the frame log, the shop's \
            log and report.txt. Exits non-zero unless checkout was reached and every check passed.

            Providers: scripted is a stand-in that answers from the shop's own layout reports, for checking the \
            loop without a model. openai is stubbed until there's a ChatGPT Plus or Pro account. claude runs each step as one fresh \
            Claude Code process on the Claude plan that `signin claude` signed in, stopped at its first tool call; \
            its streams go in the run's claude folder.
            """
    )

    @Option(help: "The provider whose model drives the clean room.")
    var provider: ProviderName

    @Option(help: "The task, as the person would state it.")
    var task: String

    @Option(help: "The most steps (provider requests) the loop may take.")
    var maxSteps: Int = TaskLoop.Settings.defaultMaxSteps

    @Option(help: "The run's folder. Default: a new folder in Application Support/Threshold/runs.")
    var out: String?

    @OptionGroup var room: VM.RoomOptions

    func validate() throws {
        guard maxSteps >= 1 else { throw ValidationError("--max-steps must be at least 1") }
    }

    func run() async throws {
        let options = self
        try await Interrupt.cancelling(tag: "run") { try await runTask(options) }
    }
}

@MainActor
private func runTask(_ options: Run) async throws {
    switch options.provider {
    case .openai:
        throw Refusal(description: "the OpenAI adapter is stubbed: Sign in with ChatGPT's plan usage needs a ChatGPT Plus or Pro account, and there isn't one yet (PLAN.md, work item 6)")
    case .claude:
        let status = try await ClaudeCodeStep.authStatus(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig)
        guard status.onClaudePlan else {
            throw Refusal(description: "Claude Code isn't signed in to a Claude plan in Threshold's configuration (\(ThresholdPaths.claudeConfig.path)): run `threshold-dev signin claude`")
        }
    case .scripted:
        break
    }

    let out = options.out.map { URL(filePath: $0) }
        ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-\(options.provider.rawValue)")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let shopLog = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: shopLog)
    // Check mode only for the stand-in, which reads the layout reports. A model never gets them.
    let shop = try await Shop.start(log: shopLog, options: Shop.Options(reportsLayout: options.provider == .scripted))
    let checkout = CheckoutWatch(shop.checkoutSignals)
    let frames = try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl"))
    let requests = try RequestLog(url: out.appending(path: "requests.jsonl"))
    let settings = TaskLoop.Settings(task: options.task, startURL: "http://\(RunningShop.host)/", maxSteps: options.maxSteps)
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [RunningShop.host: UInt16(shop.storefrontPort)]))
    let claude = options.provider == .claude
        ? ClaudeProvider(settings: .init(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig, transcripts: out.appending(path: "claude")))
        : nil
    let provider: any StepProvider = claude ?? ScriptedProvider(shop: shop)

    do {
        try await RoomCheck.run("run", out: out, host: RunningShop.host, manager: manager, afterClose: { run, room in
            run.check(room.removed == true && room.isStopped, "the room was stopped, and its folder and disk clone deleted")
        }) { run, room in
            run.note("provider: \(options.provider.rawValue)" + (options.provider == .scripted ? " (a stand-in that answers from the shop's layout reports, not a model)" : ""))
            run.note("task: \(options.task)")
            run.note("shop: storefront 127.0.0.1:\(shop.storefrontPort) as \(RunningShop.host)")
            let outcome: TaskLoop.Outcome
            do {
                outcome = try await TaskLoop.run(settings, screen: room, provider: provider, checkout: checkout, frames: frames, requests: requests)
            } catch {
                // A refused step ends the run; what each process did is still reported.
                claude.map { ClaudeReport(run: run, provider: $0, requests: requests.records.count).write() }
                throw error
            }
            RunReport(run: run, outcome: outcome, shop: shop, frames: frames, requests: requests, provider: provider.name).write()
            claude.map { ClaudeReport(run: run, provider: $0, requests: requests.records.count).write() }
            run.checkEgress(room)
            run.note("")
            run.note("request log: \(requests.url.path)")
            run.note("frame log:   \(frames.index.path) (PNGs in \(frames.folder.path))")
            run.note("shop log:    \(shop.logURL.path)")
            if let claude, let transcripts = claude.settings.transcripts {
                run.note("Claude Code: each step's stream in \(transcripts.path), its command line in command.txt")
            }
        }
    } catch {
        await shop.stop()
        throw error
    }
    await shop.stop()
}

/// What the run did, and the checks read from its logs.
@MainActor
private struct RunReport {
    let run: RoomCheck
    let outcome: TaskLoop.Outcome
    let shop: Shop
    let frames: FrameLog
    let requests: RequestLog
    let provider: String

    func write() {
        for (entry, timing) in zip(outcome.history, outcome.timings) {
            let action = timing.action.map { ", action \($0.brief)" } ?? ""
            run.note("     step \(entry.step): \(entry.call) → \(entry.outcome); provider \(timing.provider.brief)\(action), screenshot \(timing.screenshot?.brief ?? "none")")
        }
        if outcome.timings.count > outcome.history.count, let last = outcome.timings.last {
            run.note("     step \(last.step): provider \(last.provider.brief); the reply wasn't acted on")
        }
        run.note("end state: \(outcome.endState) after \(outcome.requests) request\(outcome.requests == 1 ? "" : "s")" + (outcome.droppedReply ? "; a reply that came after the signal was dropped" : ""))
        run.check(outcome.endState == .readyForAuthorization, "the loop reached readyForAuthorization on the shop's checkout signal")

        let records = requests.records
        run.check(records.map(\.step) == (0..<outcome.requests).map { $0 + 1 } && records.allSatisfy { $0.provider == provider },
                  "request log: \(records.count) records for \(outcome.requests) requests, one per step, in order")
        let shopRecords = shop.records
        if let signal = shopRecords.first(where: { $0.kind == .checkoutSignal }) {
            let after = records.filter { $0.time >= signal.time }
            run.check(after.isEmpty, "no request after the checkout signal: the last went \(records.last.map { "\(Int((signal.time.timeIntervalSince($0.time) * 1000).rounded())) ms" } ?? "never") before it" + (after.isEmpty ? "" : "; \(after.count) after it"))
            let lines = signal.signal?.lines.map { "\($0.name) \($0.size) ×\($0.quantity)" } ?? []
            run.note("checkout signal: \(lines.joined(separator: ", ")), total \(signal.signal.map { String(format: "$%d.%02d", $0.totalCents / 100, $0.totalCents % 100) } ?? "?")")
            run.check(shopRecords.filter { $0.kind == .checkoutSignal }.count == 1, "one checkout signal")
        } else {
            run.fail("the shop sent no checkout signal")
        }

        let logged = Dictionary(frames.records.map { ($0.sha256, $0) }, uniquingKeysWith: { first, _ in first })
        let carried = Set(records.flatMap(\.frames))
        let intact = frames.records.allSatisfy { record in
            (try? Data(contentsOf: frames.folder.appending(path: record.file)).sha256) == record.sha256
        }
        run.check(carried.allSatisfy { logged[$0] != nil } && intact,
                  "frame log: every frame the requests carried (\(carried.count)) is logged, and all \(frames.records.count) PNGs match their hashes")

        let requestsSeen = shopRecords.filter { $0.kind == .request && !($0.target ?? "").hasPrefix("/__layout") }
        let browsing = requestsSeen.map { "\($0.method ?? "?") \($0.target ?? "?") \($0.status ?? 0)" }
        run.note("shop requests: \(browsing.joined(separator: "; "))")
        let added = requestsSeen.contains { $0.method == "POST" && $0.target == "/cart/add" && $0.status == 303 }
        let checkedOut = requestsSeen.contains { $0.method == "GET" && $0.target == "/checkout" && $0.status == 200 }
        run.check(added && checkedOut && requestsSeen.allSatisfy { $0.authority == RunningShop.host },
                  "shop log: the cart (POST /cart/add → 303) and checkout (GET /checkout → 200) requests, all from \(RunningShop.host)")

        let timings = outcome.timings
        run.note("per step: provider \(timings.map(\.provider).meanAndP95); action \(timings.compactMap(\.action).nonEmpty?.meanAndP95 ?? "none"); screenshot \(timings.compactMap(\.screenshot).nonEmpty?.meanAndP95 ?? "none")")
    }
}

/// Claude's part of the report: what each step's Claude Code process did, and the checks on it.
@MainActor
private struct ClaudeReport {
    let run: RoomCheck
    let provider: ClaudeProvider
    /// Records in the request log.
    let requests: Int

    func write() {
        let records = provider.records
        run.note("")
        run.note("Claude Code, one process per step (\(provider.settings.model), \(provider.settings.executable.lastPathComponent)):")
        for record in records {
            let use = record.fiveHour.map { "plan use: five-hour \(percent($0))" + (record.sevenDay.map { ", seven-day \(percent($0))" } ?? "") } ?? "no rate-limit event"
            let requestCount = "\(record.requestIDs.count) model request\(record.requestIDs.count == 1 ? "" : "s")"
            let held = record.held.map { ", call held \($0.brief)" } ?? ""
            run.note("     step \(record.step): pid \(record.pid), \(record.exit) after \(record.took.brief)\(held), \(requestCount), \(use)"
                + (record.failure.map { "; refused: \($0)" } ?? ""))
        }
        run.check(!records.isEmpty && records.allSatisfy(\.initProblems.isEmpty),
                  "every step's init event listed only Threshold's \(ClaudeProvider.expectedTools.count) tools and its threshold server, connected, with apiKeySource none")
        run.check(records.count == requests && records.allSatisfy { $0.requestIDs.count == 1 },
                  "one Claude Code process and one model request per step: \(records.count) processes, \(records.map(\.requestIDs.count).reduce(0, +)) model requests, \(requests) logged requests")
        let toolSteps = records.filter { $0.tool != nil }
        run.check(toolSteps.allSatisfy { $0.exit.hasPrefix("SIGTERM") },
                  "every tool step (\(toolSteps.count)) was stopped at its first tool call by SIGTERM")
        let after = ClaudeProvider.thresholdProcesses(executable: provider.settings.executable)
        run.check(records.allSatisfy(\.leftover.isEmpty) && after.isEmpty,
                  "no Claude Code process of Threshold's left running after any step, or after the run (pgrep -f mcp__threshold__)" + (after.isEmpty ? "" : ": \(after)"))
        let blind = records.filter { !$0.rateLimitSeen }.map(\.step)
        run.check(!records.isEmpty && blind.isEmpty && !records.contains(where: \.overage),
                  "every step's rate-limit event showed the plan, and none drew on extra usage" + (blind.isEmpty ? "" : "; steps without one: \(blind)"))
        if let first = records.first(where: { $0.fiveHour != nil }), let last = records.last(where: { $0.fiveHour != nil }) {
            run.note("plan use: five-hour window \(percent(first.fiveHour!)) at step \(first.step), \(percent(last.fiveHour!)) at step \(last.step)"
                + (last.sevenDay.map { "; seven-day \(percent($0))" } ?? ""))
        }
    }

    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }
}

private extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}
