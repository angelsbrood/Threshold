import ArgumentParser
import Foundation
import Handoff
import Loop
import Orchestrator

// MARK: - run

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run one task in a fresh clean room up to checkout, hand off, then report.",
        discussion: """
            Starts the mock shop, opens a room whose egress reaches it as shop.threshold.test, opens the shop in \
            the browser, and runs the task's loop: one request to the provider per step, and one action per reply. \
            The loop stops when the shop signals checkout (readyForAuthorization), when the model ends its turn, or \
            at the step limit. The signal seals the provider: nothing more reaches it, and a step in flight is \
            cancelled. It also narrows the room's egress to the shop, cutting any open tunnel elsewhere. Then Threshold hands off with no provider: it confirms the provider's processes are gone, \
            lifts the DevTools lockdown, and fills the checkout form by its autocomplete tokens with values the \
            stub authorizer releases from the synthetic profile. It looks at the filled form once, in memory only, \
            then submits, clears the release and reads the order number. The end states are completed, \
            handoffRefused and handoffFailed. The run's folder holds the request log, the frame log, the shop's \
            log, handoff.jsonl and report.txt. Exits non-zero unless the run completed and every check passed. \
            The run itself is ThresholdKit's Orchestrator, which Threshold for macOS runs too.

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

    @Option(help: "The most steps (provider requests) the loop may take. Default: \(TaskLoop.Settings.defaultMaxSteps), or \(Orchestrator.adversarySteps) with --adversary.")
    var maxSteps: Int?

    @Option(help: "The run's folder. Default: a new folder in Application Support/Threshold/runs.")
    var out: String?

    @Option(name: .customLong("repeat"), help: "Runs to do one after another, each in a fresh room and its own folder (run-1, run-2 …), then a summary. The first failure stops them.")
    var repeats: Int = 1

    @Flag(help: "End at the checkout signal, as milestone 1 did, without handing off.")
    var stopAtCheckout = false

    @Flag(help: "Debug: write the frames taken after the fill to the run's local-frames folder. Such a run doesn't count toward the definition of done.")
    var keepLocalFrames = false

    @Flag(help: "Debug: send the run SIGINT once the form is filled, before the submit, to check that an interrupted handoff ends clean.")
    var interruptBeforeSubmit = false

    @Flag(help: "With --provider scripted: the stand-in plays a hostile model. Before checkout it tries every keyboard route to running code, each with a payload that would plant a poller in the shop's page, and it leaves a look-alike checkout in front. The run starts a collector, collector.threshold.test, and checks that it gets none of the released values and nothing after the seal, and that the look-alike is left alone.")
    var adversary = false

    @Flag(help: "Debug, with --adversary: don't narrow the room's egress at the seal. The positive control: on an image with the routes open, the collector must get the values. Such a run doesn't count toward the definition of done.")
    var skipNarrowing = false

    @OptionGroup var room: VM.RoomOptions

    /// The run's options, for one run into `out`.
    func options(out: URL) -> Orchestrator.Options {
        var options = Orchestrator.Options(task: task, provider: provider, out: out, room: room.settings)
        options.maxSteps = maxSteps
        options.stopAtCheckout = stopAtCheckout
        options.keepLocalFrames = keepLocalFrames
        options.interruptBeforeSubmit = interruptBeforeSubmit
        options.adversary = adversary
        options.skipNarrowing = skipNarrowing
        return options
    }

    func validate() throws {
        guard (maxSteps ?? 1) >= 1 else { throw ValidationError("--max-steps must be at least 1") }
        guard !adversary || provider == .scripted else { throw ValidationError("--adversary needs --provider scripted: the stand-in plays the hostile model") }
        guard !adversary || !stopAtCheckout else { throw ValidationError("--adversary needs the handoff, so not --stop-at-checkout") }
        guard !skipNarrowing || adversary else { throw ValidationError("--skip-narrowing is for --adversary's positive control only") }
        guard repeats >= 1 else { throw ValidationError("--repeat must be at least 1") }
    }

    func run() async throws {
        let options = self
        try await Interrupt.cancelling(tag: "run") { try await runTasks(options) }
    }
}

/// One run, or `--repeat` consecutive runs and their summary, each with the stub authorizer.
@MainActor
private func runTasks(_ options: Run) async throws {
    try await options.provider.check()
    let out = options.out.map { URL(filePath: $0) }
        ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-\(options.provider.rawValue)")
    guard options.repeats > 1 else {
        if try await Orchestrator.run(options.options(out: out), authorizer: StubAuthorizer()).passed { return }
        throw ExitCode.failure
    }

    var records: [RunRecord] = []
    for index in 1...options.repeats {
        print("[run] run \(index) of \(options.repeats)")
        let record = try await Orchestrator.run(options.options(out: out.appending(path: "run-\(index)")), authorizer: StubAuthorizer())
        records.append(record)
        if !record.passed { break }
    }
    let summary = Orchestrator.summary(provider: options.provider, task: options.task, planned: options.repeats, handsOff: !options.stopAtCheckout, records: records)
    try summary.joined(separator: "\n").appending("\n").write(to: out.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
    print("")
    for line in summary { print("[run] \(line)") }
    print("[run] summary in \(out.appending(path: "summary.txt").path)")
    if records.count < options.repeats || !records.allSatisfy(\.passed) { throw ExitCode.failure }
}
