import Foundation
import Grants

extension Footprint {
    /// The card agrees with the broker (milestone 6 grants, item 7), source by source (milestone
    /// 8, C4): the grants the Mac's footprint says it asked are the phone's log's for the task, in
    /// order, kind for kind and outcome for outcome. The uses the phone runs alone (the journal's
    /// summary and trigger check) aren't the Mac's, so they aren't in its footprint.
    public func agrees(with records: [GrantRecord]) -> Bool {
        GrantSource.allCases.allSatisfy { agrees(with: records, source: $0) }
    }

    /// The card agrees with the broker for `source`'s grants.
    public func agrees(with records: [GrantRecord], source: GrantSource) -> Bool {
        (grants ?? []).filter { $0.source == source.rawValue }
            == records.filter { $0.grant.source == source && $0.grant.operation.askedByMac }.map(Footprint.GrantAsked.init)
    }
}

extension Footprint.GrantAsked {
    /// As the phone's log records the grant.
    public init(_ record: GrantRecord) {
        self.init(source: record.grant.source.rawValue, operation: record.grant.operation.kind, outcome: record.outcome.rawValue,
                  reason: record.unavailable?.rawValue)
    }
}
