import Foundation
import Grants
import HealthKit

/// The headache journal in Health, as the Health broker reads it (milestone 8, C4): the
/// journal's three types, and only Threshold's own samples, by the source predicate in the query
/// and the read limit (`JournalSample.ownSource`) after it. Reading asks iOS for those three
/// types alone, never to write; the Simulator's seed asks to write them (`JournalSeed`). Nothing
/// here keeps or logs a value.
final class HealthKitJournal: JournalSource, @unchecked Sendable {
    /// The journal's types in Health.
    static let types: [JournalSample.Kind: HKCategoryType] = [
        .headache: HKCategoryType(.headache),
        .nausea: HKCategoryType(.nausea),
        .sleep: HKCategoryType(.sleepAnalysis),
    ]
    static var readTypes: Set<HKObjectType> { Set(types.values.map { $0 as HKObjectType }) }

    private let store = HKHealthStore()

    func needsAuthorization() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        return (try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)) != .unnecessary
    }

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    func samples(_ kinds: Set<JournalSample.Kind>, in window: DateInterval) async throws -> [JournalSample] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: window.start, end: window.end, options: [.strictStartDate]),
        ])
        var read: [JournalSample] = []
        for kind in JournalSample.Kind.allCases where kinds.contains(kind) {
            guard let type = Self.types[kind] else { continue }
            let descriptor = HKSampleQueryDescriptor(predicates: [.categorySample(type: type, predicate: predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
            for sample in try await descriptor.result(for: store) {
                let own = sample.sourceRevision.source == HKSource.default()
                if let journal = JournalSample(kind: kind, start: sample.startDate, end: sample.endDate, categoryValue: sample.value,
                                               metadata: sample.metadata, ownSource: own) {
                    read.append(journal)
                }
            }
        }
        return read
    }
}
