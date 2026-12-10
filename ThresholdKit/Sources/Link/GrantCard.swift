import Foundation
import Grants

extension Footprint {
    /// The card agrees with the broker (milestone 6 grants, item 7): the grants the Mac's
    /// footprint says it asked are the phone's log's for the task, in order, kind for kind and
    /// outcome for outcome.
    public func agrees(with records: [GrantRecord]) -> Bool {
        (grants ?? []) == records.map(Footprint.GrantAsked.init)
    }
}

extension Footprint.GrantAsked {
    /// As the phone's log records the grant.
    public init(_ record: GrantRecord) {
        self.init(operation: record.grant.operation.kind, outcome: record.outcome.rawValue, reason: record.unavailable?.rawValue)
    }
}
