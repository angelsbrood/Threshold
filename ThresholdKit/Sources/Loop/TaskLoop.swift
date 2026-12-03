import Envelope
import Foundation
import Providers

/// A task's loop. Threshold keeps the history, and each step composes one request from
/// the brief, the history and the latest screenshot. The provider answers with one tool
/// call, which Threshold runs on the screen itself, and nothing runs between steps.
///
/// The loop stops on the checkout signal, on the model ending its turn, or at the step
/// limit. The signal is checked before every request and after every reply: once it
/// has fired, nothing more is sent, and a reply that arrives after it is never acted on.
public enum TaskLoop {
    public struct Settings: Sendable {
        /// The task, as the person stated it.
        public var task: String
        /// Where the browser starts. Threshold opens it before the first step, without a request.
        public var startURL: String?
        /// Threshold's own instructions. Nil for the standard ones, sized to the screen.
        public var instructions: String?
        public var maxSteps: Int
        /// How long to let the page react to an action before the screenshot.
        public var settle: Duration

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

        /// What the provider is told of the task. Milestone 1's brief is the task and where it starts.
        public var brief: String {
            guard let startURL else { return task }
            return "\(task)\n\nThe browser is already open at \(startURL)."
        }
    }

    public enum EndState: Sendable, Equatable, CustomStringConvertible {
        /// The shop's checkout signal came, and nothing more was sent. A stub state until milestone 2.
        case readyForAuthorization
        /// The model answered without asking for a tool.
        case modelEnded(String)
        /// The step limit was reached without the checkout signal.
        case stepLimit

        public var description: String {
            switch self {
            case .readyForAuthorization: "readyForAuthorization"
            case .modelEnded(let text): "modelEnded (\"\(text)\")"
            case .stepLimit: "stepLimit"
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
        /// True when the signal came while the provider was answering, so its reply was dropped.
        public var droppedReply: Bool
    }

    /// Threshold's standard instructions, the same for every provider.
    public static func standardInstructions(width: Int, height: Int) -> String {
        """
        You operate a web browser in a clean room, one action per turn, using only Threshold's tools. \
        Each turn shows you the task, what you've done so far, and a screenshot of the screen as it is now. \
        The screen is \(width)×\(height) pixels; give coordinates in screenshot pixels from the top-left corner. \
        Take exactly one action each turn. When the task is done, or can't be done, answer in one short sentence instead of taking an action.
        """
    }

    @MainActor
    public static func run(
        _ settings: Settings,
        screen: some Screen,
        provider: some StepProvider,
        checkout: CheckoutWatch,
        frames: FrameLog,
        requests: RequestLog
    ) async throws -> Outcome {
        precondition(settings.maxSteps >= 1, "a loop needs at least one step")
        let instructions = settings.instructions ?? standardInstructions(width: screen.width, height: screen.height)
        var history: [HistoryEntry] = []
        var timings: [StepTiming] = []
        var sent = 0
        func outcome(_ endState: EndState, droppedReply: Bool = false) -> Outcome {
            Outcome(endState: endState, requests: sent, history: history, timings: timings, droppedReply: droppedReply)
        }

        if let startURL = settings.startURL {
            try await screen.act(.key(combination: "ctrl+l"))
            try await screen.act(.type(text: startURL))
            try await screen.act(.key(combination: "Return"))
            try await Task.sleep(for: settings.settle)
        }
        var latest = try await frame(screen)

        for step in 1...settings.maxSteps {
            if checkout.fired { return outcome(.readyForAuthorization) }
            let request = StepRequest(step: step, instructions: instructions, brief: settings.brief, history: history, screenshot: latest)
            try frames.log(latest, step: step)
            let started = ContinuousClock.now
            let reply = try await provider.step(request, log: requests)
            sent += 1
            var timing = StepTiming(step: step, provider: started.duration(to: .now))
            if checkout.fired {
                timings.append(timing)
                return outcome(.readyForAuthorization, droppedReply: true)
            }
            let call: ToolCall
            switch reply {
            case .endTurn(let text):
                timings.append(timing)
                return outcome(.modelEnded(text))
            case .toolCall(let requested):
                call = requested
            }

            let result: String
            do {
                switch try ToolSet.command(for: call) {
                case .screenshot:
                    result = "done: the screenshot shows the screen now"
                case .act(let action):
                    let acting = ContinuousClock.now
                    try await screen.act(action)
                    timing.action = acting.duration(to: .now)
                    try await Task.sleep(for: settings.settle)
                    result = "done"
                }
            } catch let refusal as ToolCallError {
                result = "refused: \(refusal)"
            } catch let refusal as Door.ActionError {
                result = "refused: \(refusal)"
            }
            let shooting = ContinuousClock.now
            latest = try await frame(screen)
            timing.screenshot = shooting.duration(to: .now)
            history.append(HistoryEntry(step: step, call: call, outcome: result, screenshot: latest))
            timings.append(timing)
        }
        return outcome(checkout.fired ? .readyForAuthorization : .stepLimit)
    }

    @MainActor
    private static func frame(_ screen: some Screen) async throws -> Frame {
        let image = try await screen.screenshot()
        return Frame(png: image.png, width: image.width, height: image.height)
    }
}

/// Whether checkout has been reached, from a signal the caller supplies, such as the
/// mock shop's. The loop reads it before every request and after every reply.
@MainActor
public final class CheckoutWatch {
    /// When the first signal came.
    public private(set) var firedAt: Date?
    public var fired: Bool { firedAt != nil }

    public init() {}

    /// Watches `signals`, on the main actor, until the stream ends. Each element is one signal.
    public convenience init<Signal: Sendable>(_ signals: AsyncStream<Signal>) {
        self.init()
        Task { @MainActor [weak self] in
            for await _ in signals { self?.fire() }
        }
    }

    public func fire() {
        if firedAt == nil { firedAt = Date() }
    }
}
