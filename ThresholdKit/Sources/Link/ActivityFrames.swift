import Envelope
import Foundation
import Phases

// A task's Live Activity (milestone 6, item 7): the phone starts one when a task is sent and
// sends the Mac its push token (69); the Mac pushes the task's phase on each change, so the Lock
// Screen and the Dynamic Island follow the task with the app closed. Apple's push service
// carries the phase alone (`TaskActivityState`), never the task's words.

extension LinkWire {
    // MARK: - The Live Activity (69)

    /// Phone → Mac: task `task`'s Live Activity's push token, which ActivityKit gives the phone
    /// and may change. The Mac keeps the last for the task while it runs.
    public struct ActivityToken: WireFrame, Equatable {
        public static let frameType = FrameType.activityToken
        public var task: UUID
        public var token: Data

        public init(task: UUID, token: Data) {
            self.task = task
            self.token = token
        }
    }
}

extension TaskPhase {
    /// A card's phase, by its state, and whether a draw question is open for it: a question
    /// and the release's Face ID both put the card at "waiting for you". Both ends read it so:
    /// the Mac for its pushes, the phone for its own updates.
    public init(_ state: LinkWire.CardState, asking: Bool) {
        switch state {
        case .accepted: self = .reading
        case .working: self = .working
        case .waitingForYou: self = asking ? .question : .faceID
        case .completed: self = .done
        case .refused, .cancelled: self = .stopped
        case .failed: self = .failed
        }
    }
}

/// The Live Activity's APNs payload (milestone 6, item 7): the phase as the activity's content
/// state, an update while the task runs and its end once it's over, the activity staying on the
/// Lock Screen 15 minutes after. It passes the tripwire, as every push does.
public enum ActivityPush {
    /// How long a finished task's activity stays: 15 minutes.
    public static let lingers: TimeInterval = 15 * 60

    /// Nil only if it would trip the tripwire, which holds no word of the task's.
    public static func payload(_ state: TaskActivityState, now: Date = Date(), tripwire: LinkTripwire = .profile) -> Data? {
        guard let encoded = try? JSONEncoder().encode(state),
              let content = try? JSONSerialization.jsonObject(with: encoded) else { return nil }
        let seconds = Int(now.timeIntervalSince1970)
        var aps: [String: Any] = ["timestamp": seconds, "event": state.phase.isFinal ? "end" : "update", "content-state": content]
        if state.phase.isFinal { aps["dismissal-date"] = seconds + Int(lingers) }
        guard let data = try? JSONSerialization.data(withJSONObject: ["aps": aps], options: [.sortedKeys]), tripwire.admits(data) else { return nil }
        return data
    }
}
