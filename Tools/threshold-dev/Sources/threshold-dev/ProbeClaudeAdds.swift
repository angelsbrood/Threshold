// What Claude Code adds to a step, asked of Claude itself (milestone 9): the standing check, after
// every update of Claude Code and before a recorded pass. It prints kinds, yes and no, never a value.

import ArgumentParser
import CoreGraphics
import Foundation
import ImageIO
import Loop
import Orchestrator
import Providers
import UniformTypeIdentifiers

extension Probe {
    struct ClaudeAddsProbe: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "claude-adds",
            abstract: "Ask Claude, in two harmless requests through the real step, what Claude Code added to them; a pass lets steps run on this version of Claude Code."
        )

        @Option(help: "Claude Code executable.") var claude: String = ThresholdPaths.claudeExecutable.path
        @Option(help: "Threshold's Claude Code configuration directory.") var configDir: String = ThresholdPaths.claudeConfig.path
        @Option(help: "The ledger its two requests are entered in.") var ledger: String = ThresholdPaths.claudeUse.path
        @Option(help: "How many times it's asked.") var requests: Int = 2

        func validate() throws {
            guard requests >= 1 else { throw ValidationError("--requests needs at least 1") }
        }

        func run() async throws {
            try await claudeAdds(self)
        }
    }
}

@MainActor
private func claudeAdds(_ options: Probe.ClaudeAddsProbe) async throws {
    let executable = URL(filePath: options.claude).resolvingSymlinksInPath(), configDirectory = URL(filePath: options.configDir)
    // Nothing of a step is kept: its request log goes with this folder.
    let folder = URL.temporaryDirectory.appending(path: "claude-adds-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let budget = try ClaudeBudget(ledger: ClaudeLedger(url: URL(filePath: options.ledger)), pass: "claude-adds-\(ThresholdPaths.stamp())", cap: options.requests,
                                  milestoneCap: ClaudeBudget.current.cap, milestone: ClaudeBudget.current.milestone)
    var settings = ClaudeProvider.Settings(executable: executable, configDirectory: configDirectory, budget: budget)
    settings.anyVersion = true
    let provider = ClaudeProvider(settings: settings)
    let requests = try RequestLog(url: folder.appending(path: "requests.jsonl"))
    let blank = Frame(png: try blankPicture(width: 1280, height: 800), width: 1280, height: 800)

    var answers: [[Bool]?] = []
    for number in 1...options.requests {
        let request = StepRequest(step: number, instructions: TaskLoop.standardInstructions(width: blank.width, height: blank.height),
                                  brief: ClaudeAdds.question, history: [], screenshot: blank)
        // Its words are read for yes and no alone, and never shown.
        if case .endTurn(let answer) = try await provider.step(request, log: requests) { answers.append(ClaudeAdds.read(answer)) } else { answers.append(nil) }
    }
    let versions = Set(provider.records.compactMap(\.claudeVersion))
    print("Claude Code \(versions.sorted().joined(separator: ", ")), \(answers.count) request\(answers.count == 1 ? "" : "s")")
    // A request with anything more has thrown by now, by kind.
    print("  read by code as they were made: \(provider.records.map(\.requestsRead).reduce(0, +)), each with Threshold's own, the date and Claude Code's fixed lines alone")
    for (index, kind) in ClaudeAdds.kinds.enumerated() {
        print("  \(kind.name): " + answers.map { $0.map { $0[index] ? "yes" : "no" } ?? "not read" }.joined(separator: ", ") + (kind.isKept ? " (kept)" : ""))
    }
    let strangers = Set(answers.compactMap { $0 }.flatMap(ClaudeAdds.strangers))
    guard strangers.isEmpty, !answers.contains(where: { $0 == nil }), versions.count == 1, let version = versions.first else {
        print("NOT PASSED: " + (strangers.isEmpty ? "an answer or the version couldn't be read" : "\(strangers.count) kind\(strangers.count == 1 ? "" : "s") that may not reach it"))
        throw ExitCode.failure
    }
    try ClaudeStepModule.enter(checked: version, beside: configDirectory)
    print("PASSED, by code and by Claude's own word: the message and the date alone reached it; steps run on Claude Code \(version)")
}

private func blankPicture(width: Int, height: Int) throws -> Data {
    let data = NSMutableData()
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ExitCode.failure }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ExitCode.failure }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw ExitCode.failure }
    return data as Data
}
