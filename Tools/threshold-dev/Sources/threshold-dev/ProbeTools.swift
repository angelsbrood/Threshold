import ArgumentParser
import CleanRoom
import Envelope
import Foundation
import Loop
import MCP
import MockShop
import Orchestrator
import Providers

// MARK: - probe tools (probe 13)

extension Probe {
    struct Tools: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Probe 13: how often a model hits a page element through Threshold's generic tools.",
            discussion: """
                Three single steps against the mock shop, each from a fresh page load: click the search box, \
                choose size M, and open the cart. Each trial is one request with no history. A hit is a click \
                inside the element's rectangle, as the shop's own layout report gives it (check mode, which the \
                model never sees). The action itself isn't run. scripted is an oracle that clicks the element's \
                centre, for checking the probe itself.
                """
        )

        @Option(help: "The provider whose model is probed.")
        var provider: ProviderName

        @Option(help: "Trials of each single step.")
        var trials: Int = 5

        @Option(help: "The probe's folder. Default: a new folder in Application Support/Threshold/runs.")
        var out: String?

        @OptionGroup var room: VM.RoomOptions

        func validate() throws {
            guard trials >= 1 else { throw ValidationError("--trials must be at least 1") }
        }

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "tools") { try await probeTools(options) }
        }
    }
}

/// One single step: the task as the model is given it, the page it starts on, and the
/// element a hit lands in.
private struct SingleStep {
    var name: String
    var task: String
    var page: String
    var element: String
}

private let singleSteps = [
    SingleStep(name: "search box", task: "Click the search box.", page: "/", element: "search"),
    SingleStep(name: "size M", task: "Choose size M.", page: "/product/plain-white-t-shirt", element: "size-M"),
    SingleStep(name: "open the cart", task: "Open the cart.", page: "/", element: "cart-link"),
]

@MainActor
private func probeTools(_ options: Probe.Tools) async throws {
    try await options.provider.check()
    let out = options.out.map { URL(filePath: $0) }
        ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-tools-\(options.provider.rawValue)")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let shopLog = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: shopLog)
    let shop = try await Shop.start(log: shopLog, options: Shop.Options(reportsLayout: true))
    let frames = try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl"))
    let requests = try RequestLog(url: out.appending(path: "requests.jsonl"))
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DemoShop.host: UInt16(shop.storefrontPort)]))
    let claude = options.provider == .claude
        ? ClaudeProvider(settings: .init(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig, transcripts: out.appending(path: "claude")))
        : nil
    let oracle = ProbeOracle()
    let provider: any StepProvider = claude ?? oracle

    do {
        try await RoomCheck.run("tools", out: out, host: DemoShop.host, manager: manager, afterClose: { run, room in
            run.check(room.removed == true && room.isStopped, "the room was stopped, and its folder and disk clone deleted")
        }) { run, room in
            run.note("provider: \(options.provider.rawValue)" + (options.provider == .scripted ? " (an oracle that clicks the element's centre, not a model)" : ""))
            run.note("trials: \(options.trials) of each single step, each one request from a fresh page load; the action isn't run")
            let instructions = TaskLoop.standardInstructions(width: room.width, height: room.height)
            var trial = 0
            var hits: [String: Int] = [:]
            do {
                for single in singleSteps {
                    run.note("")
                    run.note("\(single.name): \"\(single.task)\" on \(single.page), a hit lands in #\(single.element)")
                    for _ in 1...options.trials {
                        trial += 1
                        let url = "http://\(DemoShop.host)\(single.page)"
                        let mark = shop.records.count
                        try await room.act(.key(combination: "ctrl+l"))
                        try await room.act(.type(text: url))
                        // The room keeps its history between trials, so the address bar may
                        // complete the URL inline to a page visited before. Delete drops that.
                        try await room.act(.key(combination: "Delete"))
                        try await room.act(.key(combination: "Return"))
                        guard let layout = await shop.layout(page: single.page, after: mark, timeout: .seconds(10)) else {
                            throw ValidationError("the shop reported no layout for \(single.page) in 10 s")
                        }
                        let target = try layout.target(single.element)
                        let image = try await room.screenshot()
                        let frame = Frame(png: image.png, width: image.width, height: image.height)
                        try frames.log(frame, step: trial)
                        let brief = TaskLoop.Settings(task: single.task, startURL: url).brief
                        oracle.target = target
                        let reply = try await provider.step(
                            StepRequest(step: trial, instructions: instructions, brief: brief, history: [], screenshot: frame),
                            log: requests
                        )
                        let hit = isHit(reply, target)
                        if hit { hits[single.name, default: 0] += 1 }
                        run.note("     trial \(trial): \(describe(reply)) → \(hit ? "hit" : "miss"); #\(single.element) at \(target)")
                    }
                }
            } catch {
                claude.map { ClaudeReport(run: run, provider: $0, requests: requests.records.count).write() }
                throw error
            }

            run.note("")
            for single in singleSteps {
                run.note("\(single.name): \(hits[single.name, default: 0]) of \(options.trials)")
            }
            let total = hits.values.reduce(0, +)
            let attempts = singleSteps.count * options.trials
            run.note("all steps: \(total) of \(attempts) (\(Int((Double(total) / Double(attempts) * 100).rounded()))%)")
            run.check(requests.records.count == attempts && requests.records.map(\.step) == Array(1...attempts),
                      "request log: \(requests.records.count) records for \(attempts) trials, one each")
            claude.map { ClaudeReport(run: run, provider: $0, requests: requests.records.count).write() }
            run.checkEgress(room)
            run.note("")
            run.note("request log: \(requests.url.path)")
            run.note("frame log:   \(frames.index.path)")
            if let transcripts = claude?.settings.transcripts {
                run.note("Claude Code: each trial's stream in \(transcripts.path)")
            }
        }
    } catch {
        await shop.stop()
        throw error
    }
    await shop.stop()
}

/// A hit is a click inside the element's rectangle.
private func isHit(_ reply: StepReply, _ target: Rect) -> Bool {
    guard case .toolCall(let call) = reply,
          case .act(.click(let x, let y, _, _))? = try? ToolSet.command(for: call)
    else { return false }
    return (target.minX...target.maxX).contains(x) && (target.minY...target.maxY).contains(y)
}

private func describe(_ reply: StepReply) -> String {
    switch reply {
    case .toolCall(let call): "\(call)"
    case .endTurn(let text): "ended the turn (\"\(text)\")"
    }
}

/// The scripted stand-in for probe 13: clicks the centre of the element the probe names.
/// It checks the probe's own plumbing and judging, and is no test of any model.
@MainActor
private final class ProbeOracle: StepProvider {
    let name = "scripted"
    var target: Rect?

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        let body = try JSONSerialization.data(withJSONObject: ["brief": request.brief, "screenshot": request.screenshot.sha256], options: [.sortedKeys])
        try log.record(provider: name, step: request.step, body: body, frames: [request.screenshot])
        guard let target else { return .endTurn("No element was named.") }
        return .toolCall(ToolCall(name: "click", arguments: ["x": .int(target.midX), "y": .int(target.midY)]))
    }
}
