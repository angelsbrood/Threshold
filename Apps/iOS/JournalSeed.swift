#if DEBUG
import Foundation
import Grants
import HealthKit

/// `-ThresholdSeedJournal` (milestone 8, C4): writes the demo headache journal
/// (`SyntheticJournal.demo`) into Health under Threshold's own source, ending today, replacing
/// what it wrote before, then reads it back through the broker's source. On the Simulator the UI
/// test allows it on iOS's Health sheet (`JournalSeedTests`); on the person's iPhone it runs only
/// at the sitting, after their yes (decision 8), launched with the argument, and the person
/// allows it on the sheet themselves. `-ThresholdDeleteJournal` (C7) deletes every sample of the
/// journal's types that Threshold wrote, by the source predicate, never another source's, and
/// reads back what's left of its own. Each line is counts only, never a time, a severity or a
/// trigger. Debug builds only.
@MainActor
enum JournalSeed {
    static let argument = "-ThresholdSeedJournal"
    static let deleteArgument = "-ThresholdDeleteJournal"
    /// Where each line goes, in the app's container, for the harness to read (the Simulator's
    /// container, or the iPhone's pulled with devicectl).
    static let report = URL.documentsDirectory.appending(path: "journal-seed.txt")
    static let deleteReport = URL.documentsDirectory.appending(path: "journal-delete.txt")

    static func runIfAsked() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(argument) { write(report) { await run() } }
        if arguments.contains(deleteArgument) { write(deleteReport) { await delete() } }
    }

    private static func write(_ file: URL, _ line: @escaping @MainActor () async -> String) {
        try? FileManager.default.removeItem(at: file)
        Task {
            let line = await line()
            print(line)
            try? Data((line + "\n").utf8).write(to: file)
        }
    }

    private static var types: Set<HKSampleType> { Set(HealthKitJournal.types.values.map { $0 as HKSampleType }) }

    static func run() async -> String {
        guard HKHealthStore.isHealthDataAvailable() else { return "JOURNALSEED FAIL no Health" }
        let store = HKHealthStore()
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
            let counts = try await ownCounts(in: window)
            return "JOURNALSEED wrote \(samples.count), removed \(removed); read back \(counts[0]) headaches, \(counts[1]) nausea, \(counts[2]) nights"
        } catch {
            return "JOURNALSEED FAIL \(type(of: error))"
        }
    }

    /// Deletes Threshold's own samples of the journal's types, then reads back its own over a
    /// year either side of today, wider than any seed: none should be left.
    static func delete() async -> String {
        guard HKHealthStore.isHealthDataAvailable() else { return "JOURNALDELETE FAIL no Health" }
        let store = HKHealthStore()
        do {
            try await store.requestAuthorization(toShare: types, read: HealthKitJournal.readTypes)
            var removed = 0
            for type in types { removed += try await deleteOwn(type, from: store) }
            let now = Date(), year = 366.0 * 86_400
            let counts = try await ownCounts(in: DateInterval(start: now.addingTimeInterval(-year), end: now.addingTimeInterval(year)))
            return "JOURNALDELETE removed \(removed); read back \(counts[0]) headaches, \(counts[1]) nausea, \(counts[2]) nights"
        } catch {
            return "JOURNALDELETE FAIL \(type(of: error))"
        }
    }

    /// Threshold's own samples in `window`, by kind, through the broker's source.
    private static func ownCounts(in window: DateInterval) async throws -> [Int] {
        let read = try await HealthKitJournal().samples(Set(JournalSample.Kind.allCases), in: window)
        return JournalSample.Kind.allCases.map { kind in read.filter { $0.kind == kind }.count }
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
