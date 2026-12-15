#if DEBUG && targetEnvironment(simulator)
import Foundation
import Grants
import HealthKit

/// `-ThresholdSeedJournal` (milestone 8, C4): writes the demo headache journal
/// (`SyntheticJournal.demo`) into the Simulator's Health under Threshold's own source, ending
/// today, replacing what it wrote before, then reads it back through the broker's source. The
/// UI test allows it on iOS's Health sheet (`JournalSeedTests`). Its line is counts only, never
/// a time, a severity or a trigger. Simulator Debug builds only: the person's iPhone is seeded
/// only at the sitting.
@MainActor
enum JournalSeed {
    static let argument = "-ThresholdSeedJournal"
    /// Where the line goes, in the app's container, for the harness to read after the UI test
    /// has allowed iOS's Health sheet.
    static let report = URL.documentsDirectory.appending(path: "journal-seed.txt")

    static func runIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        try? FileManager.default.removeItem(at: report)
        Task {
            let line = await run()
            print(line)
            try? Data((line + "\n").utf8).write(to: report)
        }
    }

    static func run() async -> String {
        guard HKHealthStore.isHealthDataAvailable() else { return "JOURNALSEED FAIL no Health" }
        let store = HKHealthStore()
        let types = Set(HealthKitJournal.types.values.map { $0 as HKSampleType })
        do {
            try await store.requestAuthorization(toShare: types, read: HealthKitJournal.readTypes)
            var removed = 0
            for type in types { removed += try await deleteOwn(type, from: store) }
            let now = Date()
            let journal = SyntheticJournal.demo(now: now, calendar: .current)
            let samples = journal.records.filter(\.ownSource).compactMap { record -> HKCategorySample? in
                guard let type = HealthKitJournal.types[record.kind] else { return nil }
                return HKCategorySample(type: type, value: record.categoryValue ?? 0, start: record.start, end: record.end,
                                        metadata: record.metadata.isEmpty ? nil : record.metadata)
            }
            try await store.save(samples)
            let window = DateInterval(start: now.addingTimeInterval(-Double(HealthJournal.days) * 86_400), end: now)
            let read = try await HealthKitJournal().samples(Set(JournalSample.Kind.allCases), in: window)
            let counts = JournalSample.Kind.allCases.map { kind in read.filter { $0.kind == kind }.count }
            return "JOURNALSEED wrote \(samples.count), removed \(removed); read back \(counts[0]) headaches, \(counts[1]) nausea, \(counts[2]) nights"
        } catch {
            return "JOURNALSEED FAIL \(type(of: error))"
        }
    }

    private static func deleteOwn(_ type: HKSampleType, from store: HKHealthStore) async throws -> Int {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, any Error>) in
            store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(from: HKSource.default())) { _, count, error in
                // Nothing to delete comes back as an error on some releases (P2).
                if let error = error as? HKError, error.code == .errorNoData { continuation.resume(returning: 0) }
                else if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: count) }
            }
        }
    }
}
#endif
