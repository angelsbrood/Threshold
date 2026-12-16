import Foundation

/// A pass stopped from outside (milestone 8, A6): Ctrl-C, a signal, the task cancelled. An item
/// that fails for that reason didn't fail: a pass writes no line for it and ends, so a resume asks
/// it again. Before, a stopped `local eval needs` wrote each ask still in flight, and every ask
/// after it, as answered, "the draw sent no health or circumstance note (CancellationError())",
/// and `--resume` would have skipped them.
public enum PassStop {
    /// Whether `error` is the pass being stopped rather than the item failing: a cancellation, a
    /// request cancelled under it, or any error thrown once the current task is cancelled.
    public static func stopped(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled
    }
}
