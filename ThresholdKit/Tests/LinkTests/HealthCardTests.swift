import Foundation
import Grants
import Synchronization
import Testing
@testable import Link

@Suite("The card agrees with the Health broker's log, source by source (milestone 8, C4)")
struct HealthCardTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar
    }()
    static let now = Date(timeIntervalSince1970: 1_797_854_400)
    static let task = UUID()

    struct Source: JournalSource {
        let records: [SyntheticJournal.Record]
        func needsAuthorization() async -> Bool { false }
        func requestAuthorization() async throws {}
        func samples(_ kinds: Set<JournalSample.Kind>, in window: DateInterval) async throws -> [JournalSample] { records.compactMap(\.sample) }
    }

    static func broker(ledger: GrantLedger) -> HealthBroker {
        HealthBroker(source: Source(records: SyntheticJournal.demo(now: now, calendar: calendar).records), ledger: ledger, standing: { true }, calendar: calendar, now: { now })
    }

    @Test("The card agrees with the log source by source; the phone's own uses aren't the Mac's")
    func agreement() async throws {
        let ledger = GrantLedger()
        let broker = Self.broker(ledger: ledger)
        let hours = Grant.hoursToAvoid(now: Self.now, task: Self.task)
        let outcome = await broker.run(hours)
        _ = await broker.summary(task: Self.task)
        let records = await ledger.records(for: Self.task)
        var footprint = Footprint(agents: [], roomErased: true, checksPassed: true)
        footprint.grants = [Footprint.GrantAsked(hours, outcome: outcome)]
        #expect(footprint.agrees(with: records) && footprint.agrees(with: records, source: .health))
        footprint.grants = [Footprint.GrantAsked(source: "health", operation: "hours", outcome: "not-found")]
        #expect(!footprint.agrees(with: records), "the control: a misreported outcome")
        footprint.grants = [Footprint.GrantAsked(operation: "hours", outcome: "hours")]
        #expect(!footprint.agrees(with: records), "the control: the wrong source")
        footprint.grants = []
        #expect(!footprint.agrees(with: records), "the control: a use left out")
    }

    @Test("A footprint line from before the source reads as the calendar's")
    func oldLine() throws {
        let line = try JSONDecoder().decode(Footprint.GrantAsked.self, from: Data(#"{"operation":"free","outcome":"free"}"#.utf8))
        #expect(line.source == "calendar")
    }
}
