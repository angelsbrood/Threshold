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
///
/// When the task needs the person (Face ID or a question), the update carries the alert, in the
/// push's fixed words (`PushSummary`): the iPhone lights up and shows the activity expanded, and
/// a paired Watch shows the words. For a task with an activity that's the only alert; the
/// notification goes only to a task without one (the person, 2026-12-09: "one or the other").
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
        if let (title, body) = alert(for: state.phase) {
            aps["alert"] = ["title": ["loc-key": title], "body": ["loc-key": body], "sound": "default"]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["aps": aps], options: [.sortedKeys]), tripwire.admits(data) else { return nil }
        return data
    }

    /// The alert a phase carries: the push's words for the request that waits, or none.
    public static func alert(for phase: TaskPhase) -> (title: String, body: String)? {
        switch phase {
        case .faceID: (PushSummary.title, PushSummary.body)
        case .question: (PushSummary.questionTitle, PushSummary.questionBody)
        default: nil
        }
    }
}
