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
}

extension Room: Screen {
    public var width: Int { ready.width }
    public var height: Int { ready.height }
}
