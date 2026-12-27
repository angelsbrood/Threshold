import Envelope
import Foundation
@testable import Loop
import MCP
import Providers
import Testing

/// A screen whose picture changes with every action it performs.
@MainActor
private final class FakeScreen: Screen {
    let width = 1280
    let height = 800
    private(set) var actions: [Door.Action] = []
    private var version = 0
    /// Runs after each action is performed, with the count so far.
    var afterAct: (Int) -> Void = { _ in }
    /// Makes every action fail as a broken room would.
    var broken = false
    /// What it tells the agent of its last action.
    private(set) var told: String?
    var tells: [Int: String] = [:]

    func screenshot() async throws -> Door.Image {
        Door.Image(width: width, height: height, png: Data("screen \(version)".utf8))
    }

    func act(_ action: Door.Action) async throws -> Door.ActResult {
        if broken { throw RoomBroke() }
        try action.validate(width: width, height: height)
        actions.append(action)
        version += 1
        told = tells[actions.count]
        afterAct(actions.count)
        return Door.ActResult(milliseconds: 1)
    }
}

private struct RoomBroke: Error, Equatable {}

/// A provider that answers from a script, logs each request as a real adapter would,
/// and keeps every request it was sent.
@MainActor
private final class FakeProvider: StepProvider {
    let name = "fake"
    var script: [StepReply]
    private(set) var received: [StepRequest] = []
    /// Runs while each step is being answered, with the step.
    var whileAnswering: (Int) -> Void = { _ in }

    init(_ script: [StepReply]) {
        self.script = script
    }

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        received.append(request)
        try log.record(provider: name, request: request, body: Data("request \(request.step)".utf8))
        whileAnswering(request.step)
        return script.isEmpty ? .endTurn("out of script") : script.removeFirst()
    }
}

/// A provider whose step `hangAt` fires the signal (when told to) and then waits until it's
/// cancelled, as a Claude Code step would wait on its model. It logs the request first,
/// unless `logFirst` is false.
@MainActor
private final class HangingProvider: StepProvider {
    let name = "hanging"
    let hangAt: Int
    var logFirst = true
    var fire: () -> Void = {}
    private(set) var cancelled: [Int] = []

    init(hangAt: Int) {
        self.hangAt = hangAt
    }

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        if request.step != hangAt || logFirst {
            try log.record(provider: name, request: request, body: Data("request \(request.step)".utf8))
        }
        guard request.step == hangAt else { return click() }
        fire()
        do {
            try await Task.sleep(for: .seconds(30))
        } catch {
            cancelled.append(request.step)
            throw error
        }
        return click()
    }
}

private func click(_ x: Int = 10, _ y: Int = 10) -> StepReply {
    .toolCall(ToolCall(name: "click", arguments: ["x": .int(x), "y": .int(y)]))
}

/// One run's logs in a temporary folder.
@MainActor
private struct Logs {
    let folder = URL.temporaryDirectory.appending(path: "loop-\(UUID().uuidString)")
    let frames: FrameLog
    let requests: RequestLog

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        frames = try FrameLog(folder: folder.appending(path: "frames"), index: folder.appending(path: "frames.jsonl"))
        requests = try RequestLog(url: folder.appending(path: "requests.jsonl"))
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
@Suite("The task loop")
struct TaskLoopTests {
    let settings = TaskLoop.Settings(task: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.", settle: .zero)

    private func run(
        _ screen: some Screen,
        _ provider: some StepProvider,
        _ checkout: CheckoutWatch = CheckoutWatch(),
        settings: TaskLoop.Settings? = nil,
        logs: Logs
    ) async throws -> TaskLoop.Outcome {
        try await TaskLoop.run(settings ?? self.settings, screen: screen, provider: provider, checkout: checkout, frames: logs.frames, requests: logs.requests)
    }

    @Test("The standard instructions tell the provider never to type personal information, and to stop where a page asks for it")
    func personalInformationRule() {
        let instructions = TaskLoop.standardInstructions(width: 1280, height: 800)
        #expect(instructions.contains("The screen is 1280×800 pixels"))
        #expect(instructions.contains("Never type personal information, real or invented: no name, email address, phone number, address, date of birth or card."))
        #expect(instructions.contains("If a page asks for personal information, or asks you to sign in or create an account, before you can go on, type nothing into it: stop, and answer with what the page asks for."))
    }

    @Test("One request per step, each with the history so far and the latest screenshot")
    func oneRequestPerStep() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider([
            click(),
            .toolCall(ToolCall(name: "type", arguments: ["text": "t-shirt"])),
            .toolCall(ToolCall(name: "key", arguments: ["keys": "Enter"])),
            .endTurn("I'm done."),
        ])
        let outcome = try await run(screen, provider, logs: logs)

        #expect(outcome.endState == .modelEnded("I'm done."))
        #expect(outcome.requests == 4)
        #expect(screen.actions == [.click(x: 10, y: 10, button: .left, count: 1), .type(text: "t-shirt"), .key(combination: "Return")])
        #expect(provider.received.map(\.step) == [1, 2, 3, 4])
        #expect(provider.received.map(\.history.count) == [0, 1, 2, 3])
        #expect(provider.received[0].screenshot.png == Data("screen 0".utf8))
        for request in provider.received.dropFirst() {
            #expect(request.screenshot == request.history.last?.screenshot)
        }
        #expect(provider.received.allSatisfy { $0.brief == settings.task && $0.instructions.contains("1280×800") })
        #expect(outcome.history.map(\.outcome) == ["done", "done", "done"])
        let records = logs.requests.records
        #expect(records.map(\.step) == [1, 2, 3, 4])
        #expect(records.map(\.frames) == provider.received.map { [$0.screenshot.sha256] })
        #expect(try RequestLog.read(logs.requests.url).count == 4)
    }

    @Test("Each frame is logged once, the first time a request carries it")
    func eachFrameLoggedOnce() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider([.toolCall(ToolCall(name: "screenshot", arguments: [:])), click(), .endTurn("done")])
        let outcome = try await run(screen, provider, logs: logs)

        #expect(outcome.requests == 3)
        // Steps 1 and 2 carry the same screen; step 3 carries the screen after the click.
        #expect(provider.received[0].screenshot == provider.received[1].screenshot)
        let records = logs.frames.records
        #expect(records.map(\.step) == [1, 3])
        #expect(records.map(\.sha256) == [provider.received[0].screenshot.sha256, provider.received[2].screenshot.sha256])
        // The file holds the same records, its times to the millisecond.
        let read = try FrameLog.read(logs.frames.index)
        #expect(read.map(\.sha256) == records.map(\.sha256) && read.map(\.file) == records.map(\.file) && read.map(\.step) == records.map(\.step))
        #expect(zip(read, records).allSatisfy { abs($0.time.timeIntervalSince($1.time)) < 0.001 })
        for record in records {
            #expect(try Data(contentsOf: logs.frames.folder.appending(path: record.file)).sha256 == record.sha256)
        }
        // Every frame a request carried is in the frame log.
        let logged = Set(records.map(\.sha256))
        #expect(logs.requests.records.allSatisfy { $0.frames.allSatisfy(logged.contains) })
    }

    @Test("Threshold opens the start page itself, before the first request")
    func opensTheStartPage() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        var actionsBeforeFirstRequest: Int?
        let provider = FakeProvider([.endTurn("done")])
        provider.whileAnswering = { _ in actionsBeforeFirstRequest = screen.actions.count }
        var settings = settings
        settings.startURL = "http://shop.threshold.test/"
        let outcome = try await run(screen, provider, settings: settings, logs: logs)

        #expect(screen.actions == [.key(combination: "ctrl+l"), .type(text: "http://shop.threshold.test/"), .key(combination: "Return")])
        #expect(actionsBeforeFirstRequest == 3)
        #expect(outcome.requests == 1)
        #expect(provider.received[0].brief.hasSuffix("The browser is already open at http://shop.threshold.test/."))
        #expect(provider.received[0].screenshot.png == Data("screen 3".utf8))
    }

    @Test("A signal during an action means no further request")
    func signalDuringAnAction() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let checkout = CheckoutWatch()
        screen.afterAct = { count in if count == 2 { checkout.fire() } }
        let provider = FakeProvider([click(), click(), click(), click()])
        let outcome = try await run(screen, provider, checkout, logs: logs)

        #expect(outcome.endState == .readyForAuthorization)
        #expect(outcome.requests == 2)
        #expect(!outcome.droppedReply)
        #expect(provider.received.count == 2)
        #expect(logs.requests.records.count == 2)
        #expect(screen.actions.count == 2)
    }

    @Test("A signal already fired means no request at all")
    func signalBeforeTheFirstRequest() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let checkout = CheckoutWatch()
        checkout.fire()
        let provider = FakeProvider([click()])
        let outcome = try await run(FakeScreen(), provider, checkout, logs: logs)

        #expect(outcome.endState == .readyForAuthorization)
        #expect(outcome.requests == 0)
        #expect(logs.requests.records.isEmpty)
    }

    @Test("A signal while the provider answers drops the reply, unacted on")
    func signalWhileAnswering() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let checkout = CheckoutWatch()
        let provider = FakeProvider([click(), click(20, 20), click()])
        provider.whileAnswering = { step in if step == 2 { checkout.fire() } }
        let outcome = try await run(screen, provider, checkout, logs: logs)

        #expect(outcome.endState == .readyForAuthorization)
        #expect(outcome.droppedReply)
        #expect(outcome.requests == 2)
        #expect(screen.actions == [.click(x: 10, y: 10, button: .left, count: 1)])
        #expect(outcome.history.count == 1)
    }

    @Test("A signal while a step is in flight cancels the step at once, unanswered")
    func signalCancelsAStepInFlight() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let checkout = CheckoutWatch()
        let provider = HangingProvider(hangAt: 2)
        provider.fire = { checkout.fire() }
        let started = ContinuousClock.now
        let outcome = try await run(screen, provider, checkout, logs: logs)

        #expect(started.duration(to: .now) < .seconds(5))
        #expect(provider.cancelled == [2])
        #expect(outcome.endState == .readyForAuthorization)
        #expect(outcome.droppedReply)
        #expect(outcome.requests == 2)
        #expect(logs.requests.records.map(\.step) == [1, 2])
        #expect(screen.actions.count == 1)
    }

    @Test("A step cancelled before its adapter sent anything isn't counted as a request")
    func aStepCancelledBeforeSendingIsntARequest() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let checkout = CheckoutWatch()
        let provider = HangingProvider(hangAt: 2)
        provider.logFirst = false
        provider.fire = { checkout.fire() }
        let outcome = try await run(FakeScreen(), provider, checkout, logs: logs)

        #expect(outcome.endState == .readyForAuthorization)
        #expect(outcome.requests == 1)
        #expect(logs.requests.records.count == 1)
    }

    @Test("An interrupted step isn't taken for the signal: the run throws, cancelled")
    func anInterruptedStepIsntTheSignal() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let checkout = CheckoutWatch()
        let provider = HangingProvider(hangAt: 1)
        let settings = settings
        let task = Task { @MainActor in
            try await TaskLoop.run(settings, screen: FakeScreen(), provider: provider, checkout: checkout, frames: logs.frames, requests: logs.requests)
        }
        while logs.requests.records.isEmpty { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(provider.cancelled == [1])
        #expect(!checkout.fired)
    }

    @Test("whenFired runs at the signal, before anything waiting on it, and once")
    func whenFiredRunsAtTheSignal() async throws {
        let checkout = CheckoutWatch()
        var events: [String] = []
        checkout.whenFired { events.append("sealed at \(checkout.fired)") }
        let waiting = Task { @MainActor in
            await checkout.wait()
            events.append("woke")
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(events.isEmpty)
        checkout.fire()
        checkout.fire()
        await waiting.value
        #expect(events == ["sealed at true", "woke"])

        checkout.whenFired { events.append("at once") }
        #expect(events.last == "at once")
        await checkout.wait()
    }

    @Test("The model ending its turn ends the loop")
    func endTurn() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider([.endTurn("The cart is at checkout."), click()])
        let outcome = try await run(screen, provider, logs: logs)

        #expect(outcome.endState == .modelEnded("The cart is at checkout."))
        #expect(outcome.requests == 1)
        #expect(screen.actions.isEmpty)
    }

    @Test("What a screen says of an action stands after its result in the history, for that action alone, and through the screen that keeps an agent to its page")
    func told() async throws {
        for isKept in [false, true] {
            let logs = try Logs(), screen = FakeScreen()
            defer { logs.remove() }
            screen.tells = [2: "Someone looked."]
            let provider = FakeProvider([click(10, 200), click(10, 200), click(10, 200), .endTurn("I'm done.")])
            let outcome = if isKept { try await run(PageOnly(screen), provider, logs: logs) } else { try await run(screen, provider, logs: logs) }
            #expect(outcome.history.map(\.outcome) == ["done", "done. Someone looked.", "done"], "kept to the page: \(isKept)")
        }
    }

    @Test("Going on from a model's end of turn keeps the history, the step numbers and the steps left, and doesn't reopen the start page")
    func continuing() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider([click(1, 1), click(2, 2), .endTurn("I stopped."), click(3, 3), .endTurn("Stopped again.")])
        var settings = settings
        settings.startURL = "http://shop.threshold.test/"
        settings.maxSteps = 10
        let first = try await run(screen, provider, settings: settings, logs: logs)
        #expect(first.endState == .modelEnded("I stopped.") && first.requests == 3 && first.history.count == 2 && first.lastStep == 3)

        var sharper = settings
        sharper.task = settings.task + "\n\nGo on."
        let second = try await TaskLoop.run(sharper, screen: screen, provider: provider, checkout: CheckoutWatch(), frames: logs.frames,
                                            requests: logs.requests, continuing: first)
        #expect(second.endState == .modelEnded("Stopped again."))
        #expect(second.requests == 5 && second.history.map(\.step) == [1, 2, 4] && second.lastStep == 5)
        #expect(second.timings.map(\.step) == [1, 2, 3, 4, 5])
        #expect(screen.actions.filter { if case .type = $0 { true } else { false } }.count == 1, "the start page is opened once")
        let resumed = provider.received[3]
        #expect(resumed.step == 4 && resumed.history.map(\.step) == [1, 2] && resumed.brief.hasPrefix(sharper.task))
        #expect(provider.received[2].brief.hasPrefix(settings.task) && !provider.received[2].brief.contains("Go on."))
        #expect(logs.requests.records.map(\.step) == [1, 2, 3, 4, 5])
    }

    @Test("Going on with no steps left sends nothing")
    func continuingWithNoStepsLeft() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider([click(), click(), .endTurn("I stopped."), click()])
        var settings = settings
        settings.maxSteps = 3
        let first = try await run(screen, provider, settings: settings, logs: logs)
        let second = try await TaskLoop.run(settings, screen: screen, provider: provider, checkout: CheckoutWatch(), frames: logs.frames,
                                            requests: logs.requests, continuing: first)
        #expect(second.endState == .stepLimit && second.requests == 3 && provider.received.count == 3)
    }

    @Test("Past its time the loop sends nothing more, and ends as at its step limit")
    func pastItsTime() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let provider = FakeProvider(Array(repeating: click(), count: 10))
        var settings = settings
        settings.until = .now
        let outcome = try await run(FakeScreen(), provider, settings: settings, logs: logs)
        #expect(outcome.endState == .stepLimit && outcome.requests == 0 && provider.received.isEmpty)
    }

    @Test("A task that grows as the run goes is read before each step, and each request is held to what it said by then")
    func theTaskNow() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let provider = FakeProvider([click(), click(), .endTurn("Done.")]), screen = FakeScreen()
        var settings = settings
        settings.task = "Book the walk."
        settings.taskNow = { provider.received.count < 2 ? "Book the walk." : "Book the walk.\nPicked: Slow" }
        logs.requests.expect(brief: settings.brief)
        _ = try await run(screen, provider, settings: settings, logs: logs)
        #expect(provider.received.map { $0.brief.contains("Picked: Slow") } == [false, false, true])
        #expect(logs.requests.records.map(\.carriesBrief) == [true, true, true])
    }

    @Test("The step limit stops the loop after exactly that many requests")
    func stepLimit() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider(Array(repeating: click(), count: 10))
        var settings = settings
        settings.maxSteps = 3
        let outcome = try await run(screen, provider, settings: settings, logs: logs)

        #expect(outcome.endState == .stepLimit)
        #expect(outcome.requests == 3)
        #expect(provider.received.count == 3)
        #expect(logs.requests.records.count == 3)
        #expect(outcome.history.count == 3)
    }

    @Test("A refused call goes back to the model, and the loop carries on")
    func refusalsAreFedBack() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        let provider = FakeProvider([
            .toolCall(ToolCall(name: "double_click", arguments: ["x": 1, "y": 1])),
            click(5000, 10),
            .endTurn("done"),
        ])
        let outcome = try await run(screen, provider, logs: logs)

        #expect(outcome.requests == 3)
        #expect(screen.actions.isEmpty)
        #expect(outcome.history.map(\.outcome) == [
            "refused: there's no tool \"double_click\"; the tools are screenshot, mouse_move, click, drag, scroll, type, key, wait",
            "refused: (5000, 10) is off the 1280×800 screen",
        ])
        #expect(provider.received[2].historyText.contains("Step 2: click(x: 5000, y: 10) → refused: (5000, 10) is off the 1280×800 screen"))
    }

    @Test("A room that fails ends the run with its error")
    func roomFailureThrows() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        screen.broken = true
        let provider = FakeProvider([click(), click()])
        await #expect(throws: RoomBroke()) { try await run(screen, provider, logs: logs) }
        #expect(provider.received.count == 1)
    }

    @Test("A watch fed by a stream fires on its first signal, and keeps that time")
    func watchFromAStream() async throws {
        let (signals, continuation) = AsyncStream<Void>.makeStream()
        let watch = CheckoutWatch(signals)
        #expect(!watch.fired)
        continuation.yield()
        for _ in 0..<200 where !watch.fired { try await Task.sleep(for: .milliseconds(5)) }
        let first = try #require(watch.firedAt)
        continuation.yield()
        try await Task.sleep(for: .milliseconds(20))
        #expect(watch.firedAt == first)
        continuation.finish()
    }

    @Test("A planner's plan comes between the task and where the browser starts; without one, the brief is milestone 1's (milestone 7, A2)")
    func theBriefWithAPlan() {
        var settings = TaskLoop.Settings(task: "Buy socks.", startURL: "http://shop.threshold.test/")
        #expect(settings.brief == "Buy socks.\n\nThe browser is already open at http://shop.threshold.test/.")
        settings.plan = "1. Find them.\n2. Stop at the checkout."
        #expect(settings.brief == "Buy socks.\n\nA plan for the task:\n1. Find them.\n2. Stop at the checkout.\n\nThe browser is already open at http://shop.threshold.test/.")
        settings.startURL = nil
        #expect(settings.brief == "Buy socks.\n\nA plan for the task:\n1. Find them.\n2. Stop at the checkout.")
    }
}

/// The planning seat's oversight in the loop (milestone 7, A4).
@MainActor
@Suite("The task loop's checkpoints")
struct TaskLoopCheckpointTests {
    let settings = TaskLoop.Settings(task: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.", settle: .zero)

    /// A checkpoint that answers from a script, keeping the steps it was asked at.
    @MainActor
    private final class Overseer {
        var answers: [Int: Oversight]
        private(set) var askedAt: [Int] = []
        private(set) var latest: [Frame] = []

        init(_ answers: [Int: Oversight] = [:]) {
            self.answers = answers
        }

        func checkpoint(every: Int) -> TaskLoop.Checkpoint {
            TaskLoop.Checkpoint(every: every) { [self] step, history, latest in
                askedAt.append(step)
                self.latest.append(latest)
                #expect(history.count == step)
                return answers[step] ?? .goOn
            }
        }
    }

    @Test("The overseer is asked every k steps, after the step's screenshot, and never at the last step")
    func everyK() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let overseer = Overseer()
        var settings = settings
        settings.maxSteps = 7
        settings.checkpoint = overseer.checkpoint(every: 3)
        let outcome = try await TaskLoop.run(settings, screen: FakeScreen(), provider: FakeProvider(Array(repeating: click(), count: 10)),
                                             checkout: CheckoutWatch(), frames: logs.frames, requests: logs.requests)

        #expect(outcome.endState == .stepLimit)
        #expect(outcome.requests == 7)
        #expect(overseer.askedAt == [3, 6])
        #expect(overseer.latest.map { String(decoding: $0.png, as: UTF8.self) } == ["screen 3", "screen 6"])
        #expect(outcome.note == nil)
        #expect(logs.frames.records.map(\.sha256) == (0...6).map { Data("screen \($0)".utf8).sha256 }, "each frame once, the checkpoints' with the rest")
    }

    @Test("A step-in's line comes after the plan from the next request on, the request log expecting it; a later one replaces it")
    func stepIn() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        var settings = settings
        settings.plan = "1. Find the shirt.\n2. Stop at the checkout."
        settings.maxSteps = 5
        let requests = try RequestLog(url: logs.folder.appending(path: "briefed.jsonl"), brief: settings.brief)
        let overseer = Overseer([2: .stepIn("Go back to the shirts."), 4: .stepIn("Choose size M.")])
        settings.checkpoint = overseer.checkpoint(every: 2)
        let provider = FakeProvider(Array(repeating: click(), count: 10))
        let outcome = try await TaskLoop.run(settings, screen: FakeScreen(), provider: provider, checkout: CheckoutWatch(), frames: logs.frames, requests: requests)

        let note = TaskLoop.Settings.noteHeading
        let briefs = provider.received.map(\.brief)
        #expect(briefs[0] == settings.brief && briefs[1] == settings.brief)
        #expect(briefs[2] == settings.brief + "\n\n\(note) Go back to the shirts." && briefs[3] == briefs[2])
        #expect(briefs[4] == settings.brief + "\n\n\(note) Choose size M.")
        #expect(requests.records.allSatisfy { $0.carriesBrief == true })
        #expect(outcome.note == "Choose size M.")
    }

    @Test("A stop ends the loop at once as the overseer's, with the frame it saw logged")
    func stop() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        var settings = settings
        settings.checkpoint = Overseer([2: .stop]).checkpoint(every: 2)
        let provider = FakeProvider(Array(repeating: click(), count: 10))
        let outcome = try await TaskLoop.run(settings, screen: FakeScreen(), provider: provider, checkout: CheckoutWatch(), frames: logs.frames, requests: logs.requests)

        #expect(outcome.endState == .overseerStopped)
        #expect(outcome.requests == 2)
        #expect(provider.received.count == 2)
        #expect(logs.frames.records.map(\.sha256) == ["screen 0", "screen 1", "screen 2"].map { Data($0.utf8).sha256 })
    }

    @Test("No checkpoint once the signal has fired")
    func notAfterTheSignal() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let checkout = CheckoutWatch()
        let screen = FakeScreen()
        screen.afterAct = { if $0 == 2 { checkout.fire() } }
        let overseer = Overseer()
        var settings = settings
        settings.checkpoint = overseer.checkpoint(every: 2)
        let outcome = try await TaskLoop.run(settings, screen: screen, provider: FakeProvider(Array(repeating: click(), count: 10)),
                                             checkout: checkout, frames: logs.frames, requests: logs.requests)

        #expect(outcome.endState == .readyForAuthorization)
        #expect(overseer.askedAt.isEmpty)
    }

    @Test("A step-in's line follows the plan and comes before where the browser starts")
    func theBriefWithANote() {
        var settings = TaskLoop.Settings(task: "Buy socks.", startURL: "http://shop.threshold.test/")
        settings.note = "Go back."
        #expect(settings.brief == "Buy socks.\n\nA note from the one overseeing the task: Go back.\n\nThe browser is already open at http://shop.threshold.test/.")
        settings.plan = "1. Find them."
        #expect(settings.brief == "Buy socks.\n\nA plan for the task:\n1. Find them.\n\nA note from the one overseeing the task: Go back.\n\nThe browser is already open at http://shop.threshold.test/.")
    }
}

/// A researcher's loop (milestone 7, A5): its part after the task, and `propose`, which only its
/// tools hold.
@MainActor
@Suite("The task loop for a researcher")
struct TaskLoopResearcherTests {
    @Test("A researcher's propose is Threshold's, answered in its words; it acts on no room; a refusal goes back to the model")
    func propose() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        let screen = FakeScreen()
        var settings = TaskLoop.Settings(task: "Find white t-shirts.", settle: .zero)
        settings.part = "Your part: put options forward."
        settings.tools = .researcher
        var calls = 0
        settings.propose = {
            calls += 1
            if calls == 2 { throw ToolCallError("the browser isn't on one option's own page: open it, then propose it") }
            return "done: put forward as option \(calls) of at most 3"
        }
        let provider = FakeProvider([.toolCall(ToolCall(name: "propose", arguments: [:])), .toolCall(ToolCall(name: "propose", arguments: [:])), .endTurn("Put forward.")])
        let outcome = try await TaskLoop.run(settings, screen: screen, provider: provider, checkout: CheckoutWatch(), frames: logs.frames, requests: logs.requests)

        #expect(outcome.endState == .modelEnded("Put forward."))
        #expect(outcome.history.map(\.outcome) == ["done: put forward as option 1 of at most 3", "refused: the browser isn't on one option's own page: open it, then propose it"])
        #expect(screen.actions.isEmpty)
        #expect(provider.received.allSatisfy { $0.brief == "Find white t-shirts.\n\nYour part: put options forward." })
    }

    @Test("The standard tools refuse propose, and a task with no part has milestone 1's brief")
    func notAResearcher() async throws {
        let logs = try Logs()
        defer { logs.remove() }
        var settings = TaskLoop.Settings(task: "Buy socks.", settle: .zero)
        settings.propose = { "done" }
        let provider = FakeProvider([.toolCall(ToolCall(name: "propose", arguments: [:]))])
        let outcome = try await TaskLoop.run(settings, screen: FakeScreen(), provider: provider, checkout: CheckoutWatch(), frames: logs.frames, requests: logs.requests)
        #expect(outcome.history.first?.outcome.hasPrefix("refused: there's no tool \"propose\"") == true)
        #expect(provider.received.first?.brief == "Buy socks.")
    }
}
