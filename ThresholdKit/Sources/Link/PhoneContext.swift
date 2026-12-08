import Foundation
import Household

/// The person's context for one task, from the iPhone over the link (milestone 5, item 2).
/// It asks for the compartment the moment it's made: the Mac app makes it as the task is
/// accepted, before the task waits its turn, since a phone that sent a task from Siri leaves
/// the link soon after. The compartment is held until the task ends, and only for it.
public final class PhoneContext: ContextSource {
    private let run: LinkDesk.Run
    private let read: Task<Compartment, Error>

    public init(run: LinkDesk.Run) {
        self.run = run
        read = Task { try await run.context() }
    }

    deinit {
        read.cancel()
    }

    public func compartment() async throws -> Compartment {
        try await withTaskCancellationHandler {
            try await read.value
        } onCancel: { [read] in
            read.cancel()
        }
    }

    /// Asks on the phone. The notification names the offered profiles by their labels.
    public func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        let compartment = try await compartment()
        let labels = question.profiles.compactMap { compartment.profile($0)?.label }
        return try await run.question(question, labels: labels)
    }

    public func show(_ line: DrawLine) async {
        await run.update(draw: line)
    }
}
