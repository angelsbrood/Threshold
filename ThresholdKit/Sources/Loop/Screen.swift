import CleanRoom
import Envelope

/// What the loop drives: a screen it can photograph and act on. A clean room is one;
/// tests use a fake.
@MainActor
public protocol Screen: AnyObject {
    var width: Int { get }
    var height: Int { get }
    func screenshot() async throws -> Door.Image
    /// Performs one action. Throws `Door.ActionError` when the action can't be performed
    /// on this screen, and anything else when the screen itself has failed.
    @discardableResult
    func act(_ action: Door.Action) async throws -> Door.ActResult
    /// What the agent is told of the last action beside that it was done, in Threshold's own words; nil for nothing.
    var told: String? { get }
    /// The page as it is now with what its boxes hold, as a hash: the same for as long as neither changes, whatever is in view. Nil where the
    /// screen can't tell.
    func state() async throws -> String?
}

extension Screen {
    public var told: String? { nil }
    public func state() async throws -> String? { nil }
}

extension Room: Screen {
    public var width: Int { ready.width }
    public var height: Int { ready.height }
}
