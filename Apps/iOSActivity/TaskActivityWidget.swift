import ActivityKit
import Phases
import SwiftUI
import WidgetKit

@main
struct ThresholdActivities: WidgetBundle {
    var body: some Widget {
        TaskActivityWidget()
    }
}

/// A running task's Live Activity (milestone 6, item 7; DESIGN-Moments 5): its phase and its
/// step on the Lock Screen and in the Dynamic Island (of four, or of five for a task split
/// between agents, milestone 7, A5), orange with "Needs you" when the task waits for the person. Never the task's words: the activity holds only its phase. A tap
/// opens Threshold.
struct TaskActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaskActivity.self) { context in
            LockScreenView(state: context.state)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: state.symbol)
                        .font(.title2)
                        .foregroundStyle(state.tint)
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StepView(state: context.state)
                        .font(.subheadline)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.title)
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // The region clips to a shape inside the island's corners, and the line sits
                    // low in them: it's centered and kept off the corners, so its first and last
                    // letters aren't cut (the iPhone, 2026-12-09).
                    VStack(spacing: 6) {
                        BarView(state: context.state)
                        Text(state.line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 14)
                    }
                }
            } compactLeading: {
                Image(systemName: state.symbol)
                    .foregroundStyle(state.tint)
                    .accessibilityLabel(Text(state.title))
            } compactTrailing: {
                StepView(state: context.state)
                    .font(.caption.weight(.medium))
            } minimal: {
                Image(systemName: state.symbol)
                    .foregroundStyle(state.tint)
                    .accessibilityLabel(Text(state.title))
            }
            .keylineTint(state.tint)
        }
    }
}

/// The Lock Screen's: the app's name, the phase in a word and a symbol, its step, a bar, and
/// what to do.
struct LockScreenView: View {
    let state: TaskActivityState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Threshold", comment: "The Live Activity's header: the app's name.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(state.title)
                } icon: {
                    Image(systemName: state.symbol)
                        .foregroundStyle(state.tint)
                }
                .font(.headline)
                Spacer()
                StepView(state: state)
                    .font(.subheadline)
            }
            BarView(state: state)
            Text(state.line)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .accessibilityElement(children: .combine)
    }
}

/// "Needs you" in orange when the task waits for the person, else its step of the task's own:
/// "2 of 4", or "3 of 5" for a split task. Nothing once it stopped short.
struct StepView: View {
    let state: TaskActivityState

    var body: some View {
        if state.phase.needsYou {
            Text("Needs you", comment: "The Live Activity, when the task waits for the person's answer or Face ID.")
                .fontWeight(.semibold)
                .foregroundStyle(.orange)
        } else if let step = state.step {
            Text("\(step) of \(state.steps)", comment: "The Live Activity's step: the first variable is the step, the second how many, as in 2 of 4.")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

/// The step as a bar, in the phase's colour: orange when the task needs the person, green done.
struct BarView: View {
    let state: TaskActivityState

    var body: some View {
        if let step = state.step {
            ProgressView(value: Double(step), total: Double(state.steps))
                .tint(state.phase.needsYou ? .orange : state.phase == .done ? .green : .blue)
                .accessibilityHidden(true)
        }
    }
}

extension TaskActivityState {
    /// The phase's words, symbol and colour, but while the task waits its turn behind another
    /// run, at the notes' step (milestone 8, B1): then the card's words for that.
    var title: LocalizedStringResource {
        queued == true ? LocalizedStringResource("Waiting its turn", comment: "A task's phase on the Lock Screen: another task runs first, and this one waits.") : phase.title
    }

    var line: LocalizedStringResource {
        queued == true ? LocalizedStringResource("Your Mac runs one task at a time.", comment: "The Live Activity's line while the task waits its turn behind another.") : phase.line
    }

    var symbol: String { queued == true ? "clock" : phase.symbol }

    var tint: Color { phase.tint }
}

extension TaskPhase {
    /// The phase in a word or two: the card's words (DESIGN-Moments 6.1).
    var title: LocalizedStringResource {
        switch self {
        case .reading: LocalizedStringResource("Reading your notes", comment: "A task's phase on the Lock Screen: the Mac reads the person's notes for it.")
        case .question: LocalizedStringResource("Needs an answer", comment: "A task's phase on the Lock Screen: a question waits for the person.")
        case .working: LocalizedStringResource("Working", comment: "A task's phase on the Lock Screen: the agent's run.")
        case .faceID: LocalizedStringResource("Ready for Face ID", comment: "A task's phase on the Lock Screen: what's to be sent waits for the person's Face ID.")
        case .done: LocalizedStringResource("Done", comment: "A task's phase on the Lock Screen: it finished.")
        case .stopped: LocalizedStringResource("Stopped", comment: "A task's phase on the Lock Screen: refused, declined or cancelled.")
        case .failed: LocalizedStringResource("Didn't finish", comment: "A task's phase on the Lock Screen: it failed.")
        }
    }

    /// What it means, or what to do, in one line.
    var line: LocalizedStringResource {
        switch self {
        case .reading: LocalizedStringResource("Your Mac is reading your notes for it.", comment: "The Live Activity's line while the Mac reads the notes.")
        case .question: LocalizedStringResource("Open Threshold to answer.", comment: "The Live Activity's line when a question waits.")
        case .working: LocalizedStringResource("The agent is working on it.", comment: "The Live Activity's line during the agent's run.")
        case .faceID: LocalizedStringResource("Open Threshold to check it and send it.", comment: "The Live Activity's line when an order, booking, message or form waits for Face ID. It never says which.")
        case .done: LocalizedStringResource("Open Threshold to see who learned what.", comment: "The Live Activity's line once the task is done.")
        case .stopped: LocalizedStringResource("Open Threshold to see why.", comment: "The Live Activity's line once the task stopped.")
        case .failed: LocalizedStringResource("Open Threshold to see what happened.", comment: "The Live Activity's line once the task failed.")
        }
    }

    var symbol: String {
        switch self {
        case .reading: "text.magnifyingglass"
        case .question: "questionmark.bubble"
        case .working: "ellipsis.circle"
        case .faceID: "faceid"
        case .done: "checkmark.circle"
        case .stopped: "stop.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    /// The symbol's colour, as the card's: orange when the task needs the person.
    var tint: Color {
        switch self {
        case .reading: .secondary
        case .working: .blue
        case .question, .faceID, .stopped: .orange
        case .done: .green
        case .failed: .red
        }
    }
}
