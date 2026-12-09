import ActivityKit
import Foundation
import Phases

/// A running task's Live Activity (milestone 6, item 7), shared by the app, which starts and
/// updates it, and its extension, which draws it. Its content state is the task's phase alone,
/// the state the Mac's push carries (`ActivityPush`); its one attribute is the task's id, which
/// names nothing of the task.
struct TaskActivity: ActivityAttributes {
    typealias ContentState = TaskActivityState

    /// The task's id: the app finds the task's activity by it.
    let task: UUID
}
