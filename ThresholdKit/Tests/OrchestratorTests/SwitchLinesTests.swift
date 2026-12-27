import Foundation
@testable import Local
@testable import Orchestrator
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
        // An ask that hangs on something starts, told in its own words.
        Acting(name: .noEarlyStop, place: "start") { try await hanging() },
        Acting(name: .ownWords, place: "brief") { try await hanging() },
        // An ask that says who likes them goes without it.
        Acting(name: .ownCut, place: "brief") {
            let ask = "Rooms by the weir", judge = RunOwnWordsTests.Judge([ask: 1])
            judge.place = nil
            let folder = FileManager.default.temporaryDirectory.appending(path: "switch-lines-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try await AskReadingRunTests.run(ask + ", Juno likes them", asks: nil) { options in
                options.facts = FactsLayer(decided: RunOwnWordsTests.Writer(task: DecidedTask(action: "book"), cut: ask, place: nil), needs: judge, pairer: ScriptedPairer(), asks: ScriptedAskReader())
                (options.factsFixes, options.notesSwitches, options.out) = ([.ownWords, .ownCut], true, folder)
            }
            return folder
        },
        // An ask that hangs on what only the person can say starts, since they keep the pick.
        Acting(name: .tellsChoices, place: "start") { try await ChosenToldTests.folder(hanging: true).url },
        // The outside agent hears which they picked, and goes on.
        Acting(name: .tellsChoices, place: "question") { try await ChosenToldTests.folder(hanging: false).url },
        // The agent inside is told that the page it's on is the one the pick led to.
        Acting(name: .saysOpened, place: "next step") { try await FinisherTests.opening(leavesFolder: true).out },
        // What the person answered isn't among the lines read.
        Acting(name: .settledApart, place: "last page") { try await ObjectionRunTests.run(reader: ObjectionRunTests.Looking([PageReadingRunTests.asked]), adding: [.settledApart]).out },
        // An objection that doesn't stand by itself is gone.
        Acting(name: .objectionAlone, place: "last page") {
            try await PageReadingRunTests.ran(PageReadingRunTests.exact(), ask: PageReadingRunTests.plain, reader: ObjectionRunTests.Looking([ObjectionRunTests.different, PageReadingRunTests.asked], looks: [.falls]), notesSwitches: true, adding: [.objectionAlone]).out
        },
        // A reading that took longer than the old limit counts.
        Acting(name: .longReading, place: "last page") {
            try await PageReadingRunTests.ran(PageReadingRunTests.exact(), ask: PageReadingRunTests.plain, reader: ObjectionRunTests.Looking([PageReading(answer: .asked, seconds: 61)]), notesSwitches: true, adding: [.longReading]).out
        },
        // The reader has the note itself, not its limit's line.
        Acting(name: .wholeNotes, place: "last page") { try await ObjectionRunTests.noted(ObjectionRunTests.Looking([PageReadingRunTests.asked]), adding: [.wholeNotes]).out },
        // A vote is held to the line it's about, and a right page goes on to the reader.
        Acting(name: .withinGroups, place: "last page") { try await RunJudgmentTests().ballot(on: true).out },
    ]

    static func hanging() async throws -> URL {
        try await NoEarlyStopRunTests.run(PageReadingRunTests.Reader(NoEarlyStopRunTests.asked, requests: 0), notesSwitches: true).out
    }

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
