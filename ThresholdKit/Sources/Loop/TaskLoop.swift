import Envelope
import Foundation
import Providers

/// A task's loop. Threshold keeps the history, and each step composes one request from
/// the brief, the history and the latest screenshot. The provider answers with one tool
/// call, which Threshold runs on the screen itself, and nothing runs between steps.
///
/// The loop stops on the checkout signal, on the model ending its turn, or at the step
/// limit. The signal is checked before every request, and each step races it: once it has
/// fired, nothing more is sent, a step still in flight is cancelled at once, and no reply
/// that arrives after it is acted on.
public enum TaskLoop {
    public struct Settings: Sendable {
        /// The task the provider is told: the local layer's brief when there is one (milestone 4,
        /// item 3), else the task as the person stated it.
        public var task: String
        /// Where the browser starts. Threshold opens it before the first step, without a request.
        public var startURL: String?
        /// Threshold's own instructions. Nil for the standard ones, sized to the screen.
        public var instructions: String?
        public var maxSteps: Int
        /// When it stops for time, as at its step limit: read before each step, so one under way is
        /// finished. Nil: never. Only a run that went back has one (milestone 9).
        public var until: ContinuousClock.Instant?
        /// When it stops for something its caller has seen, as at its step limit: read before each step. Nil: never. Only
        /// a run finished at home has one (milestone 9).
        public var ends: (@MainActor @Sendable () -> Bool)?
        /// The task as it is by now, read before each step, where what's told of it grows as the run goes. Nil: `task`
        /// stays what it was. Only a run finished at home has one (milestone 9).
        public var taskNow: (@MainActor @Sendable () -> String)?
        /// How long to let the page react to an action before the screenshot.
        public var settle: Duration
        /// The planning seat's plan (milestone 7, A2), which the provider gets after the task. Nil
        /// with no planner, and the brief is milestone 1's.
        public var plan: String?
        /// The overseer's step-in line (milestone 7, A4), which the provider gets after the plan from
        /// the step after it on. A later one replaces it.
        public var note: String?
        /// The planning seat's oversight every k steps (milestone 7, A4). Nil: none.
        public var checkpoint: Checkpoint?
        /// The agent's part of a task split between agents (milestone 7, A5): Threshold's fixed
        /// words, which come after the task. Nil for a task one agent does.
        public var part: String?
        /// The tools the agent is offered: a researcher's has `propose`.
        public var tools: ToolSet.Role = .standard
        /// What `propose` does: Threshold reads the option from the endpoint's own records and
        /// says what came of it, in fixed words; a `ToolCallError` refuses the call.
        public var propose: (@MainActor @Sendable () async throws -> String)?
        /// Whether an agent going round is told so, then ends the loop (`Rounds`; milestone 9).
        public var endsRounds = false
        /// Whether it ends at the same action on the same screen for the third time, where another goes on after it, and whether after
        /// eight steps in which the page and its boxes stayed as they were too (`Rounds.circle`, `unchanged`; the planner, 2026-12-27).
        public var endsCircles = false
        public var endsStill = false

        public static let defaultMaxSteps = 30
        public static let defaultSettle = Duration.milliseconds(500)

        public init(
            task: String,
            startURL: String? = nil,
            instructions: String? = nil,
            maxSteps: Int = defaultMaxSteps,
            settle: Duration = defaultSettle
        ) {
            self.task = task
            self.startURL = startURL
            self.instructions = instructions
            self.maxSteps = maxSteps
            self.settle = settle
        }

        /// What the provider is told of the task. Milestone 1's brief is the task and where it starts;
        /// with a planner, the plan comes between them.
        public var brief: String {
            let task = part.map { "\(self.task)\n\n\($0)" } ?? self.task
            var planned = plan.map { "\(task)\n\n\(Self.planHeading)\n\($0)" } ?? task
            if let note { planned += "\n\n\(Self.noteHeading) \(note)" }
            guard let startURL else { return planned }
            return "\(planned)\n\n\(StepRequest.startsAt) \(startURL)."
        }

        /// The line before the plan, in the provider's brief.
        public static let planHeading = "A plan for the task:"
        /// What comes before an overseer's step-in line.
        public static let noteHeading = "A note from the one overseeing the task:"
    }

    /// The planning seat's oversight every `every` steps (milestone 7, A4): after such a step's
    /// action and screenshot, and before the next request, unless the signal has fired. `check`
    /// gets the step, the history and the newest frame.
    public struct Checkpoint: Sendable {
        public var every: Int
        public var check: @MainActor @Sendable (_ step: Int, _ history: [HistoryEntry], _ latest: Frame) async throws -> Oversight

        public init(every: Int, check: @escaping @MainActor @Sendable (_ step: Int, _ history: [HistoryEntry], _ latest: Frame) async throws -> Oversight) {
            precondition(every >= 1, "a checkpoint every 0 steps")
            self.every = every
            self.check = check
        }
    }

    public enum EndState: Sendable, Equatable, CustomStringConvertible {
        /// The shop's checkout signal came, and nothing more was sent. A stub state until milestone 2.
        case readyForAuthorization
        /// The model answered without asking for a tool.
        case modelEnded(String)
        /// The step limit was reached without the checkout signal.
        case stepLimit
        /// The planning seat's overseer said stop at a checkpoint (milestone 7, A4).
        case overseerStopped
        /// It went round, doing on the same screens what it had done there before (`Rounds`; milestone 9).
        case wentRound

        public var description: String {
            switch self {
            case .readyForAuthorization: "readyForAuthorization"
            case .modelEnded(let text): "modelEnded (\"\(text)\")"
            case .stepLimit: "stepLimit"
            case .overseerStopped: "overseerStopped"
            case .wentRound: "wentRound"
            }
        }
    }

    public struct StepTiming: Sendable {
        public var step: Int
        /// From composing the request to the reply.
        public var provider: Duration
        /// The action in the room; nil when no action ran.
        public var action: Duration?
        /// The screenshot after the action; nil when the loop stopped before one.
        public var screenshot: Duration?
    }

    public struct Outcome: Sendable {
        public var endState: EndState
        /// Requests sent, one per step.
        public var requests: Int
        public var history: [HistoryEntry]
        public var timings: [StepTiming]
        /// True when the signal came while a step was in flight: the step was cancelled, or
        /// its reply dropped, and nothing it asked for was done.
        public var droppedReply: Bool
        /// What that step came to where it ended just after the signal, in its own words: its reply, which the gate
        /// dropped, or an error. Nil where it was cancelled.
        public var late: String? = nil
        /// The overseer's step-in line the provider had last (milestone 7, A4), which a pass that
        /// goes on carries.
        public var note: String? = nil
        /// The ends of turn it went on from (milestone 9): whoever sends it on adds the last, with its reply.
        public var said: [Saying] = []
        /// What it has tried and seen, where an agent going round ends it.
        public var rounds = Rounds()
        /// Whose words and tries those are: the provider the loop asked. A loop that goes on with another
        /// starts without them.
        var agent: ObjectIdentifier? = nil

        /// What became of the step in flight at the signal, for the report, or nil where there was none.
        public var dropped: String? { droppedReply ? "\(late ?? "the step in flight at the signal was cancelled"), and nothing it asked for was done" : nil }

        /// The number of the last step taken, or 0 for none.
        public var lastStep: Int { timings.last?.step ?? 0 }
    }

    /// The history's answer to an action the room ran, and to a screenshot: Threshold's own words.
    public static let actionDone = "done"
    public static let screenshotDone = "done: the screenshot shows the screen now"

    /// Threshold's standard instructions, the same for every provider. The rule on personal
    /// information is milestone 4's (item 2): the provider never invents a detail to get past a page.
    public static func standardInstructions(width: Int, height: Int) -> String {
        """
        You operate a web browser in a clean room, one action per turn, using only Threshold's tools. \
        Each turn shows you the task, what you've done so far, and a screenshot of the screen as it is now. \
        The screen is \(width)×\(height) pixels; give coordinates in screenshot pixels from the top-left corner. \
        Take exactly one action each turn. When the task is done, or can't be done, answer in one short sentence instead of taking an action. \
        Never type personal information, real or invented: no name, email address, phone number, address, date of birth or card. \
        The details the site asks the person for when they commit are filled in after you, from the person's phone. \
        An option marked "chosen by Threshold" was chosen from what the person decided and checked against it: select it and go on without reading it, and don't check it again on the pages after it. \
        If a page asks for personal information, or asks you to sign in or create an account, before you can go on, type nothing into it: \
        stop, and answer with what the page asks for.
        """
    }

    /// Runs the loop. With `previous`, an outcome whose model ended its turn, it goes on from
    /// there (milestone 4, item 4, when the judge says the task isn't finished): the history,
    /// the step numbers and the steps left carry on, the browser stays where it is, and the
    /// provider gets `settings`' brief, the sharper one.
    @MainActor
    public static func run(
        _ settings: Settings,
        screen: some Screen,
        provider: some StepProvider,
        checkout: CheckoutWatch,
        frames: FrameLog,
        requests: RequestLog,
        continuing previous: Outcome? = nil
    ) async throws -> Outcome {
        precondition(settings.maxSteps >= 1, "a loop needs at least one step")
        let instructions = settings.instructions ?? standardInstructions(width: screen.width, height: screen.height)
        var settings = settings
        var history = previous?.history ?? []
        var timings = previous?.timings ?? []
        var sent = previous?.requests ?? 0
        // What an agent said and tried goes back to that agent alone, whoever takes over from it.
        let agent = ObjectIdentifier(provider as AnyObject), own = previous?.agent == agent ? previous : nil
        let said = own?.said ?? []
        var rounds = own?.rounds ?? Rounds()
        // When it last acted, and what it said and typed in that. Where another goes on from there, no request of its will hold it.
        var acted: (words: String, at: Date)?
        func outcome(_ endState: EndState, droppedReply: Bool = false, late: String? = nil) -> Outcome {
            if let acted, settings.ends?() == true { requests.hears(acted.words, at: acted.at) }
            return Outcome(endState: endState, requests: sent, history: history, timings: timings, droppedReply: droppedReply, late: late, note: settings.note, said: said, rounds: rounds, agent: agent)
        }

        let first = (previous?.lastStep ?? 0) + 1
        guard first <= settings.maxSteps else { return outcome(checkout.fired ? .readyForAuthorization : .stepLimit) }
        if previous == nil, let startURL = settings.startURL { try await open(startURL, screen: screen, settle: settings.settle) }
        var latest = try await frame(screen)
        rounds.starts(at: latest.sha256)
        if settings.endsStill { rounds.starts(on: try await screen.state()) }
        if let last = said.last, last.step == previous?.lastStep { rounds.replied() }

        for step in first...settings.maxSteps {
            if checkout.fired { return outcome(.readyForAuthorization) }
            if let until = settings.until, .now >= until { return outcome(.stepLimit) }
            if settings.ends?() == true { return outcome(.stepLimit) }
            if let task = settings.taskNow?(), task != settings.task {
                settings.task = task
                if requests.brief != nil { requests.expect(brief: settings.brief) }
            }
            let request = StepRequest(step: step, instructions: instructions, brief: settings.brief, history: history, screenshot: latest, said: said)
            try frames.log(latest, step: step)
            let started = ContinuousClock.now
            let logged = requests.records.count
            let (answered, late) = try await answer(request, provider: provider, log: requests, checkout: checkout)
            // A step the signal cancelled before its adapter sent anything wasn't a request.
            if answered != nil || requests.records.count > logged { sent += 1 }
            var timing = StepTiming(step: step, provider: started.duration(to: .now))
            guard let reply = answered, !checkout.fired else {
                timings.append(timing)
                return outcome(.readyForAuthorization, droppedReply: true, late: late)
            }
            let call: ToolCall
            switch reply {
            case .endTurn(let text):
                timings.append(timing)
                return outcome(.modelEnded(text))
            case .toolCall(let requested):
                call = requested
            }
            let times = settings.endsRounds || settings.endsCircles ? rounds.tried(call, on: latest.sha256) : 0
            if times >= (settings.endsCircles ? Rounds.circle : Rounds.ends) {
                timings.append(timing)
                return outcome(.wentRound)
            }

            var result: String
            acted = (call.agentsWords, Date())
            do {
                switch try ToolSet.command(for: call, in: settings.tools.definitions) {
                case .screenshot:
                    result = screenshotDone
                case .propose:
                    guard let propose = settings.propose else { throw ToolCallError("there's no tool \"propose\" for this task") }
                    result = try await propose()
                case .act(let action):
                    let acting = ContinuousClock.now
                    try await screen.act(action)
                    timing.action = acting.duration(to: .now)
                    try await Task.sleep(for: settings.settle)
                    result = screen.told.map { "\(actionDone). \($0)" } ?? actionDone
                }
            } catch let refusal as ToolCallError {
                result = "refused: \(refusal)"
            } catch let refusal as Door.ActionError {
                result = "refused: \(refusal)"
            }
            if settings.endsRounds, times == Rounds.told { result += (result.hasSuffix(".") ? " " : ". ") + Rounds.line }
            let shooting = ContinuousClock.now
            latest = try await frame(screen)
            timing.screenshot = shooting.duration(to: .now)
            history.append(HistoryEntry(step: step, call: call, outcome: result, screenshot: latest))
            timings.append(timing)
            // Never once the signal has fired: the page it asked for came.
            if settings.endsRounds, rounds.showed(latest.sha256), !checkout.fired { return outcome(.wentRound) }
            if settings.endsStill, rounds.stands(try await screen.state()), !checkout.fired { return outcome(.wentRound) }
            // Oversight every k steps (milestone 7, A4), never once the signal has fired.
            if let checkpoint = settings.checkpoint, step % checkpoint.every == 0, step < settings.maxSteps, !checkout.fired {
                // The frame the overseer sees goes in the frame log first, as every frame shown does.
                _ = try frames.log(latest, step: step + 1)
                switch try await checkpoint.check(step, history, latest) {
                case .goOn: break
                case .stepIn(let line):
                    settings.note = line
                    if requests.brief != nil { requests.expect(brief: settings.brief) }
                case .stop: return outcome(.overseerStopped)
                }
            }
        }
        return outcome(checkout.fired ? .readyForAuthorization : .stepLimit)
    }

    /// Opens `address` from the address bar, as a run starts and as one that went back starts again.
    @MainActor
    public static func open(_ address: String, screen: some Screen, settle: Duration) async throws {
        try await screen.act(.key(combination: "ctrl+l"))
        try await screen.act(.type(text: address))
        try await screen.act(.key(combination: "Return"))
        try await Task.sleep(for: settle)
    }

    /// The provider's reply, or nil when the signal fires first. Then the step is cancelled,
    /// and this returns once it has ended (for Claude, once its process is stopped). A step whose
    /// request went out before the signal may also end by itself just after it, before the wait has
    /// woken: the gate drops its reply, or an error comes. That's the signal too, and `late` says
    /// what came. An error from any other step is the run's.
    @MainActor
    private static func answer(_ request: StepRequest, provider: some StepProvider, log: RequestLog, checkout: CheckoutWatch) async throws -> (reply: StepReply?, late: String?) {
        let logged = log.records.count
        return try await withThrowingTaskGroup(of: StepReply?.self, returning: (reply: StepReply?, late: String?).self) { group in
            group.addTask { try await provider.step(request, log: log) }
            group.addTask {
                await checkout.wait()
                return nil
            }
            let first: StepReply??
            var late: String?
            do {
                first = try await group.next()
            } catch {
                guard !Task.isCancelled, let signal = checkout.firedAt, let sent = log.records.dropFirst(logged).first, sent.time < signal else { throw error }
                first = nil
                late = "\(error)"
            }
            group.cancelAll()
            if let reply = first ?? nil { return (reply, nil) }
            // The wait came back: the signal fired, or this task was cancelled, as when the
            // run is interrupted, which isn't the signal.
            guard checkout.fired else { throw CancellationError() }
            return (nil, late)
        }
    }

    @MainActor
    private static func frame(_ screen: some Screen) async throws -> Frame {
        let image = try await screen.screenshot()
        return Frame(png: image.png, width: image.width, height: image.height)
    }
}

/// Whether checkout has been reached, from a signal the caller supplies, such as the
/// mock shop's. The loop reads it before every request, and races every step against it.
/// With several endpoints, it watches each one's signals and says whose came first: the
/// endpoint the seal narrows the room's egress to (milestone 6 breadth).
@MainActor
public final class CheckoutWatch {
    /// When the first signal came.
    public private(set) var firedAt: Date?
    /// The endpoint whose signal came first, as its watch named it; nil before then, or when
    /// it was fired by hand.
    public private(set) var firedBy: String?
    public var fired: Bool { firedAt != nil }
    private var actions: [@MainActor () -> Void] = []
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    public init() {}

    /// Runs `action` the moment the signal fires, before anything waiting on it resumes,
    /// or at once if it already has. This is where a provider is sealed.
    public func whenFired(_ action: @escaping @MainActor () -> Void) {
        if fired { action() } else { actions.append(action) }
    }

    /// Returns once the signal has fired, or when the waiting task is cancelled.
    public func wait() async {
        guard !fired else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if fired || Task.isCancelled { continuation.resume() } else { waiters[id] = continuation }
            }
        } onCancel: {
            Task { @MainActor in self.waiters.removeValue(forKey: id)?.resume() }
        }
    }

    /// Watches `signals`, on the main actor, until the stream ends. Each element is one signal,
    /// from `endpoint` when it's named.
    public convenience init<Signal: Sendable>(_ signals: AsyncStream<Signal>, from endpoint: String? = nil) {
        self.init()
        watch(signals, from: endpoint)
    }

    /// Watches another endpoint's signals too.
    public func watch<Signal: Sendable>(_ signals: AsyncStream<Signal>, from endpoint: String?) {
        Task { @MainActor [weak self] in
            for await _ in signals { self?.fire(from: endpoint) }
        }
    }

    /// The watch that waits for the signal after this one's, for a run that went back to put its last
    /// page right (milestone 9): this one stays fired, with whatever it sealed, and hands on every
    /// later signal. Nil until this one has fired.
    public func next() -> CheckoutWatch? {
        guard fired else { return nil }
        if let following { return following }
        let watch = CheckoutWatch()
        following = watch
        return watch
    }

    private var following: CheckoutWatch?

    /// The first call fires it; `endpoint` is whose signal it was. A later one is the next watch's.
    public func fire(from endpoint: String? = nil) {
        guard firedAt == nil else {
            following?.fire(from: endpoint)
            return
        }
        firedAt = Date()
        firedBy = endpoint
        let actions = actions
        self.actions.removeAll()
        for action in actions { action() }
        let waiters = waiters
        self.waiters.removeAll()
        for waiter in waiters.values { waiter.resume() }
    }
}
