import Fields
import Foundation
import Grants
@testable import Link
import Synchronization
import Testing

/// The journal's marks on any site's rows (milestone 9): typed advisories by code wherever a site
/// types them, "Might" where a row says its format and genre, each row alone.
struct JournalMarksTests {
    static let now = Date(timeIntervalSince1970: 1_800_050_000)

    /// A journal of ten headaches, each noted after `triggers`, which counts its reads.
    final class Journal: JournalSource, Sendable {
        let triggers: Set<JournalTrigger>
        let reads = Mutex(0)

        init(_ triggers: Set<JournalTrigger>) { self.triggers = triggers }

        func needsAuthorization() async -> Bool { false }
        func requestAuthorization() async throws {}
        func samples(_ kinds: Set<JournalSample.Kind>, in window: DateInterval) async throws -> [JournalSample] {
            reads.withLock { $0 += 1 }
            return (1...10).map { day in
                let start = JournalMarksTests.now.addingTimeInterval(Double(-day) * 86_400)
                return JournalSample(kind: .headache, start: start, end: start.addingTimeInterval(3_600), severity: .moderate, triggers: triggers)
            }
        }
    }

    static func marks(_ rows: [ChoiceOption], _ journal: Journal, standing: Bool = true, ledger: GrantLedger = GrantLedger())
        async -> (marks: [ChoiceOption.ID: [ShowingMark]], checked: Int) {
        let broker = HealthBroker(source: journal, ledger: ledger, standing: { standing }, judge: ScriptedShowingJudge(), now: { now })
        return await broker.marks(for: LinkWire.ChoiceAsk(task: task, options: rows, expires: .distantFuture))
    }

    static let task = UUID()

    static func row(_ id: String, _ name: String, _ facts: [(String, Fact.Value)], _ advisories: [ShowingAdvisory] = []) -> ChoiceOption {
        ChoiceOption(id: id, host: "site.threshold.test",
                     facts: [Fact(ChoiceOption.Label.name, .text(name), origin: .site)] + facts.map { Fact($0.0, $0.1, origin: .site) }, advisories: advisories)
    }

    static func film(_ id: String, _ name: String, _ format: String, _ genre: String, _ advisories: [ShowingAdvisory] = []) -> ChoiceOption {
        row(id, name, [("Cinema", .text("Harbour Street")), ("Starts", .time(now, zone: "America/Los_Angeles")), ("Format", .text(format)), ("Genre", .text(genre))], advisories)
    }

    @Test("A theatre's typed flashing lights gets its Journal mark, with no format, genre or cinema's field; its other nights get none")
    func theatre() async {
        let found = await Self.marks([
            Self.row("a", "The Lamplighter", [("Curtain", .time(Self.now, zone: "America/Los_Angeles"))], [.flashingLights]),
            Self.row("b", "A Quiet House", [("Curtain", .time(Self.now, zone: "America/Los_Angeles"))]),
        ], Journal([.light]))
        #expect(found.marks == ["a": [ShowingMark(basis: .journal, trigger: .light, count: 10)]])
        #expect(found.checked == 1, "a row with nothing to check is no use of the grant")
        // The phone asks its journal by the same rule, with no start, format or genre to go by.
        #expect(Self.row("a", "The Lamplighter", [], [.flashingLights]).journalReads && Self.film("b", "Slow Tide", "2D", "Drama").journalReads)
        #expect(!Self.row("c", "A Quiet House", [("Starts", .time(Self.now, zone: "America/Los_Angeles")), ("Genre", .text("Drama"))]).journalReads)
    }

    @Test("A concert hall's very loud night is marked for a journal of loud sound, and not for one of light alone")
    func concertHall() async {
        let nights = [Self.row("a", "Brass at Full Tilt", [("Doors", .text("Stalls"))], [.veryLoud]), Self.row("b", "Solo Cello", [("Doors", .text("Circle"))])]
        #expect(await Self.marks(nights, Journal([.sound])).marks == ["a": [ShowingMark(basis: .journal, trigger: .sound, count: 10)]])
        #expect(await Self.marks(nights, Journal([.light])).marks.isEmpty, "the control: the journal never noted loud sound")
    }

    @Test("A cinema with no advisories tonight keeps its Might marks, and one row's advisory changes no other row's")
    func quietCinema() async {
        let quiet = [Self.film("a", "Strobe Nights", "2D", "Music"), Self.film("b", "Letters to Juniper", "2D", "Drama")]
        let might = [ShowingMark(basis: .might, trigger: .light, count: 10)]
        let tonight = await Self.marks(quiet, Journal([.light]))
        #expect(tonight.marks == ["a": might] && tonight.checked == 2)
        let beside = await Self.marks(quiet + [Self.film("c", "Nightjar Station", "2D", "Thriller", [.flashingLights])], Journal([.light]))
        #expect(beside.marks == ["a": might, "c": [ShowingMark(basis: .journal, trigger: .light, count: 10)]])
    }

    @Test("A named limit: a row is judged only when it says both its format and its genre")
    func judgedLimit() async {
        #expect(Self.film("a", "Strobe Nights", "2D", "Music").judgedFacts == ShowingFacts(title: "Strobe Nights", format: "2D", genre: "Music"))
        let concert = Self.row("a", "Strobe Nights", [("Genre", .text("Music"))])
        #expect(concert.judgedFacts == nil)
        #expect(await Self.marks([concert], Journal([.light])).marks.isEmpty)
    }

    @Test("Rows with nothing to check read nothing and log no use; with the grant off, none is marked")
    func nothingToCheck() async {
        let journal = Journal([.light]), ledger = GrantLedger()
        let shirts = [Self.row("a", "Linen shirt", [("Price", .money(Money(minorUnits: 6_400, currency: "USD")))]), Self.row("b", "Flash overshirt", [])]
        let found = await Self.marks(shirts, journal, ledger: ledger)
        #expect(found.marks.isEmpty && found.checked == 0 && journal.reads.withLock { $0 } == 0)
        #expect(await ledger.records(for: Self.task).isEmpty)
        #expect(await Self.marks([Self.row("a", "The Lamplighter", [], [.flashingLights])], journal, standing: false).marks.isEmpty)
        #expect(journal.reads.withLock { $0 } == 0)
    }
}
