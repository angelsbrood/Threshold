import Foundation
import Grants

/// The Mac's grants for one task, from the iPhone over the link (milestone 6 grants, item 6):
/// the sources the phone's latest `Hello` named, and each grant asked on the task's run.
public struct PhoneGrants: GrantChannel {
    private let run: LinkDesk.Run

    public init(run: LinkDesk.Run) {
        self.run = run
    }

    public var task: UUID { run.task.id }

    public var sources: [GrantSource] {
        get async { run.sources }
    }

    public var checksSiteTimes: Bool {
        get async { run.checksSiteTimes }
    }

    public func ask(_ grant: Grant) async throws -> GrantReply {
        try await run.grant(grant)
    }
}
