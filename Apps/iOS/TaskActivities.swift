@preconcurrency import ActivityKit
import Foundation
import Link
import os
import Phases

/// Each task's Live Activity (milestone 6, item 7; DESIGN-Moments 5). One starts when a task
/// is sent from here, and shows its phase on the Lock Screen and in the Dynamic Island, never
/// its words. The app keeps it current while it runs (`show(_:)`); the Mac pushes each change to
/// it, by the token the activity gives, which goes to the Mac in `ActivityToken` (69), so it
/// follows the task with the app closed. It ends with the task, and leaves the Lock Screen 15
/// minutes after; a deleted task's goes at once.
@MainActor
final class TaskActivities {
    private let log = Logger(subsystem: "moon.Threshold", category: "activity")
    /// Where an activity's tokens go: the desk, for the Mac.
    private let tokens: @Sendable (UUID, Data) -> Void
    /// The activities whose tokens are watched, by task.
    private var watched: Set<UUID> = []

    init(tokens: @escaping @Sendable (UUID, Data) -> Void) {
        self.tokens = tokens
    }

    /// Starts task `task`'s activity at `state`, with a push token for the Mac. Nothing when
    /// Live Activities are off, or the app isn't in front (a task sent by Siri).
    func start(_ task: UUID, at state: TaskActivityState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            log.notice("activity: none: Live Activities are off")
            return
        }
        let content = ActivityContent(state: state, staleDate: nil)
        do {
            watch(try Activity.request(attributes: TaskActivity(task: task), content: content, pushType: .token))
            log.notice("activity: started")
        } catch {
            log.notice("activity: not started: \(String(describing: error), privacy: .public)")
        }
    }

    /// Brings each activity to its task's state in `states`: a running task's is updated, a
    /// finished one's ended, to leave the Lock Screen 15 minutes on; one whose task is gone
    /// (deleted, or from before the cards were cleared) ends now. A task split between agents
    /// counts its own steps (milestone 7, A5).
    func show(_ states: [UUID: TaskActivityState]) {
        for activity in Activity<TaskActivity>.activities {
            let task = activity.attributes.task
            guard let state = states[task] else {
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
                continue
            }
            guard activity.activityState == .active || activity.activityState == .stale else { continue }
            watch(activity)
            guard activity.content.state != state else { continue }
            let content = ActivityContent(state: state, staleDate: nil)
            if state.phase.isFinal {
                let until = Date().addingTimeInterval(ActivityPush.lingers)
                Task { await activity.end(content, dismissalPolicy: .after(until)) }
            } else {
                Task { await activity.update(content) }
            }
        }
    }

    /// Sends each token `activity` gives to the Mac, the first and each change.
    private func watch(_ activity: Activity<TaskActivity>) {
        let task = activity.attributes.task
        guard watched.insert(task).inserted else { return }
        let tokens = tokens
        Task {
            for await token in activity.pushTokenUpdates {
                tokens(task, token)
            }
        }
    }
}
