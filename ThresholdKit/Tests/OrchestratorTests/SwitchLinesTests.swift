import Foundation
import Local
import Testing

/// Every place a switch writes its line from, with a run in which it acts there (milestone 9). A switch
/// with no line would read as one that did nothing, so `local eval switches` scores none that isn't in
/// `Switch.places`, and none is in it without its runs here.
@Suite("Every switch that writes leaves its line")
@MainActor
struct SwitchLinesTests {
    /// A run on stand-ins with `name` on and `Options.notesSwitches`, in which it acts at `place`:
    /// `folder` runs it and gives the run's own folder.
    struct Acting: Sendable, CustomTestStringConvertible {
        var name: Switch
        var place: String
        var folder: @MainActor @Sendable () async throws -> URL
        var testDescription: String { "\(name.rawValue), \(place)" }
    }

    /// One for each place, by the switch's owner.
    nonisolated static let runs: [Acting] = [
        // A page the rule can't tell of goes on by the reader's word.
        Acting(name: .understand, place: "last page") {
            try await PageReadingRunTests.ran(PageReadingRunTests.quick, ask: PageReadingRunTests.ask, reader: PageReadingRunTests.Reader(PageReadingRunTests.asked, requests: 0), notesSwitches: true).out
        },
        // A page a model took for another of the site's items goes on by the reader's word.
        Acting(name: .readGuesses, place: "last page") {
            try await PageReadingRunTests.ran(PageReadingRunTests.theUsual, ask: PageReadingRunTests.usual, reader: PageReadingRunTests.Reader(PageReadingRunTests.asked, requests: 0),
                                              notesSwitches: true, adding: [.readGuesses], pairer: PageReadingRunTests.Guessing()).out
        },
    ]

    @Test("The list of switches that write and these runs name the same places")
    func everyPlaceHasItsRun() {
        #expect(Self.runs.map(\.testDescription).sorted() == Switch.places.flatMap { name, places in places.map { "\(name.rawValue), \($0)" } }.sorted())
        #expect(!Switch.places.values.contains([]))
    }

    @Test("In a run where it acts, its line is there, from that place", arguments: runs)
    func leavesItsLine(_ run: Acting) async throws {
        let folder = try await run.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let lines = try SwitchLog.read(folder)
        #expect(lines.contains { $0.name == run.name && $0.place == run.place && $0.acted }, "\(lines.map { "\($0.name.rawValue), \($0.place), \($0.without.rawValue)" })")
    }
}
