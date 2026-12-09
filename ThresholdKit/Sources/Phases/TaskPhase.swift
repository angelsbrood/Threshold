/// A task's phase, as the surfaces outside the app show it: its Live Activity, on the Lock
/// Screen and in the Dynamic Island (milestone 6, item 7; DESIGN-Moments 5 and 6.1). It says
/// where a task is and never what it is: no task's words, no shop, no field, no note, since
/// Apple's push service carries it.
public enum TaskPhase: String, Codable, Hashable, Sendable, CaseIterable {
    /// The Mac has the task, and reads the person's notes for it.
    case reading
    /// A draw question waits for the person.
    case question
    /// The agent's run.
    case working
    /// The release waits for the person's Face ID.
    case faceID = "face-id"
    case done
    /// Refused, declined or cancelled.
    case stopped
    case failed

    /// A shop task's steps: the notes, the agent, Face ID, done.
    public static let steps = 4

    /// Which of the four steps the task is at (a question is the notes' step), or nil once it
    /// stopped short of done.
    public var step: Int? {
        switch self {
        case .reading, .question: 1
        case .working: 2
        case .faceID: 3
        case .done: 4
        case .stopped, .failed: nil
        }
    }

    /// The task waits for the person: the surfaces turn orange and say so.
    public var needsYou: Bool {
        self == .question || self == .faceID
    }

    /// The task is over, and its phase won't change again.
    public var isFinal: Bool {
        self == .done || self == .stopped || self == .failed
    }
}

/// A task's Live Activity's content state: its phase alone. The Mac's push carries it as JSON,
/// which the system decodes into this type, so its encoding is the push's.
public struct TaskActivityState: Codable, Hashable, Sendable {
    public var phase: TaskPhase

    public init(phase: TaskPhase) {
        self.phase = phase
    }
}
