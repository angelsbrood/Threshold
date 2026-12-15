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

    /// A shop task's steps: the notes, the agent, Face ID, done. A task split between agents
    /// has its own (`TaskActivityState.steps`).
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

/// Where a task split between agents is (milestone 7, A5): its researcher's part, before the
/// person's pick, or its buyer's, after it. It says nothing of what the task is.
public enum Split: String, Codable, Hashable, Sendable, CaseIterable {
    case researching
    case buying
}

/// A task's Live Activity's content state: its phase, and for a task split between agents, its
/// part. The Mac's push carries it as JSON, which the system decodes into this type, so its
/// encoding is the push's: `split` is written only when there is one, so a shop task's state
/// is as it was.
public struct TaskActivityState: Codable, Hashable, Sendable {
    public var phase: TaskPhase
    public var split: Split?
    /// True while the task waits its turn behind another run, at the notes' step (milestone 8,
    /// B1). Written only when true, as `split` is, so every other state is as it was.
    public var queued: Bool?

    public init(phase: TaskPhase, split: Split? = nil, queued: Bool? = nil) {
        self.phase = phase
        self.split = split
        self.queued = queued == true && phase == .reading ? true : nil
    }

    /// A split task's steps: the researcher, the choice, the buyer, Face ID, done.
    public static let splitSteps = 5

    /// The task's own steps: a shop task's four, or a split task's five.
    public var steps: Int {
        split == nil ? TaskPhase.steps : Self.splitSteps
    }

    /// Which of its steps the task is at, or nil once it stopped short of done. A split task's
    /// question while its researcher works is the choice; the buyer's notes and its question
    /// are the buyer's step.
    public var step: Int? {
        guard let split else { return phase.step }
        switch (split, phase) {
        case (_, .stopped), (_, .failed): return nil
        case (_, .done): return 5
        case (.researching, .question): return 2
        case (.researching, _): return 1
        case (.buying, .faceID): return 4
        case (.buying, _): return 3
        }
    }
}
