import Fields
import Foundation
import Link
@testable import MockKit
import Outline
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (the planner, 2026-12-23): a choice of more options than one ask on the phone
/// holds is asked in parts. Those the check found to fit come first, then the rest in the page's
/// order; each part says how many others there are, and the others bring on the next, round to the
/// first again. Fifteen rooms of a development site's kind are the page.
@MainActor
struct LongListTests {
    static let others = LinkWire.ChoiceAsk.others

    /// Parts asked round and round fail here, instead of never ending.
    struct AskedForever: Error {}

    /// Answers each part in turn, and keeps what each showed.
    final class Parts: Chooser {
        var answers: [ChoiceOption.ID?]
        var asked: [(ids: [ChoiceOption.ID], more: Int, question: String?)] = []
        /// How many of the last ask's rows a tripwire stopped, by part; every one, for a part in `held`.
        private(set) var dropped = 0
        var held: Set<ChoiceOption.ID> = []
        init(_ answers: [ChoiceOption.ID?]) { self.answers = answers }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { try await choose(options, more: 0, task: task, question: nil) }
        func choose(_ options: [ChoiceOption], more: Int, task: String, question: String?) async throws -> ChoiceOption.ID? {
            asked.append((options.map(\.id), more, question))
            guard asked.count <= 20 else { throw AskedForever() }
            dropped = options.count { held.contains($0.id) }
            guard dropped < options.count else { return nil }
            return answers.isEmpty ? nil : answers.removeFirst()
        }
    }

    static func rooms(_ count: Int) throws -> (site: KitSite, folder: URL) {
        var spec = try RunOfferedTests.clinic("merriwade-rooms").site
        let room = spec.items[0]
        spec.items = (0..<count).map { place in
            var item = room
            item.id = "room-\(place)"
            item.name = "Room \(place)"
            return item
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "LongList-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: RunShowtimesTests.today)).site, folder)
    }

    @Test("Fifteen items where four fit: the four first, then the others in the page's order, twelve at a time, each part saying how many more there are; a pick from any part is the page's own option, and the way round leads back to the first")
    func inParts() async throws {
        let (site, folder) = try Self.rooms(15)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, page = KeepsThePickTests.listing(spec), all = spec.items.map(\.id)
        let verdict = OutlineHandlers.Offered.narrowed(Array(0..<15), fits: [13, 4, 14, 9].sorted())
        let first = [4, 9, 13, 14, 0, 1, 2, 3, 5, 6, 7, 8].map { all[$0] }, second = [10, 11, 12].map { all[$0] }
        for (answers, place, parts) in [([all[13]], 13, [first]), ([Self.others, all[11]], 11, [first, second]), ([Self.others, Self.others, all[4]], 4, [first, second, first])] {
            let phone = Parts(answers)
            let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
            let marked = try await KeepsThePickTests.handlers(made, offered: { _ in verdict }).run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(phone.asked.map(\.ids) == parts && phone.asked.map(\.more) == parts.map { 15 - $0.count }, "\(answers)")
            #expect(marked.elements.dropFirst(2).map(\.handled).firstIndex(of: .chosenByYou) == place, "\(answers)")
            #expect(made.pickedItems.map(\.id) == [all[place]] && made.others.map(\.count) == [15] && made.otherPicks == [all[place]] && made.inParts == 1)
            #expect(made.answered == answers)
            #expect(made.picks.first?.row.id == all[place], "the row they tapped, as that part's frame held it")
        }
        // Turned down in any part, or answered with a row the part didn't show: nothing's picked, and the run stops.
        for answers in [[nil], [Self.others, nil], [all[12]]] as [[ChoiceOption.ID?]] {
            let made = RunShowtimes(chooser: Parts(answers), site: site, task: "", keepsThePick: true)
            await #expect(throws: OutlineHandlers.Stop.self) {
                try await KeepsThePickTests.handlers(made, offered: { _ in verdict }).run(on: page, site: RunOfferedTests.StillSite(page))
            }
            #expect(made.pickedItems.isEmpty && made.otherPicks.isEmpty)
        }
    }

    @Test("A part none of whose rows can be shown goes on to the next, each other part still asked; with none in any part nothing is picked, and it ends; a no on a part with one row left out is a no")
    func unshownParts() async throws {
        let (site, folder) = try Self.rooms(15)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, page = KeepsThePickTests.listing(spec), all = spec.items.map(\.id)
        func ask(_ answers: [ChoiceOption.ID?], held: some Sequence<ChoiceOption.ID>) async throws -> (asked: Int, picked: [ChoiceOption.ID], stopped: Bool) {
            let phone = Parts(answers)
            phone.held = Set(held)
            let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
            var stopped = false
            do { _ = try await KeepsThePickTests.handlers(made).run(on: page, site: RunOfferedTests.StillSite(page)) } catch is OutlineHandlers.Stop { stopped = true }
            return (phone.asked.count, made.pickedItems.map(\.id), stopped)
        }
        #expect(try await ask([all[13]], held: all[..<12]) == (2, [all[13]], false))
        #expect(try await ask([Self.others, all[2]], held: all[12...]) == (3, [all[2]], false))
        #expect(try await ask([], held: all) == (2, [], true))
        #expect(try await ask([nil], held: all[..<1]) == (1, [], true))
    }

    @Test("What code ruled out isn't offered, and those that fit keep their own places; twelve that are left are one ask in the page's order, as ever; nothing known to fit leaves the page's order")
    func ruledOut() async throws {
        let (site, folder) = try Self.rooms(15)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site.spec, page = KeepsThePickTests.listing(spec), all = spec.items.map(\.id)
        func asked(_ verdict: OutlineHandlers.Offered) async throws -> [(ids: [ChoiceOption.ID], more: Int, question: String?)] {
            let phone = Parts([all[14]])
            let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
            let marked = try await KeepsThePickTests.handlers(made, offered: { _ in verdict }).run(on: page, site: RunOfferedTests.StillSite(page))
            #expect(marked.elements.last?.handled == .chosenByYou)
            return phone.asked
        }
        let left = try await asked(.narrowed(Array(1..<15), fits: [14]))
        #expect(left.map(\.ids) == [([14] + Array(1..<12)).map { all[$0] }] && left.map(\.more) == [2])
        let twelve = try await asked(.narrowed(Array(3..<15), fits: [14]))
        #expect(twelve.map(\.ids) == [Array(all[3...])] && twelve.map(\.more) == [0])
        let phone = Parts([Self.others, all[14]])
        let made = RunShowtimes(chooser: phone, site: site, task: "", keepsThePick: true)
        _ = try await KeepsThePickTests.handlers(made).run(on: page, site: RunOfferedTests.StillSite(page))
        #expect(phone.asked.map(\.ids) == [Array(all[..<12]), Array(all[12...])])
    }

    @Test("A long list no record types is asked in parts too, in the page's words under its question; the stand-in goes through the parts to the row it expects, and with none expected picks nothing until it has seen them all")
    func inThePagesWords() async throws {
        let (site, folder) = try Self.rooms(3)
        defer { try? FileManager.default.removeItem(at: folder) }
        let words = (0..<30).map { "Kind \($0)" }
        let choice = OutlineHandlers.Choice(kind: .choice, options: words, whens: words.map { _ in nil }, heading: "Kinds")
        let phone = Parts([Self.others, Self.others, "page=29"])
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        #expect(try await made.wrapping(nil)(choice) == OutlineHandlers.Pick(index: 29, by: .person))
        #expect(phone.asked.map(\.ids.count) == [12, 12, 6] && phone.asked.map(\.more) == [18, 18, 24] && phone.asked.allSatisfy { $0.question == "Kinds" } && made.inSiteWords == 1)
        for (expected, place, answers, byFirst) in [("page=25", 25, 3, 0), ("page=3", 3, 1, 0), ("none", 24, 3, 1)] {
            let standIn = ScriptedPhoneChooser(picks: [expected], now: RunShowtimesTests.today)
            let run = RunShowtimes(chooser: standIn, site: site, task: "")
            #expect(try await run.wrapping(nil)(choice) == OutlineHandlers.Pick(index: place, by: .person), "\(expected)")
            #expect(standIn.answers.count == answers && standIn.byFirst == byFirst && run.answered == standIn.answers.map(\.pick), "\(expected)")
        }
    }

    @Test("The check says which options fit: those that hold every fact paired with the group, by code or by meaning, among those code didn't rule out")
    func whichFit() throws {
        let kind = DecidedFact("Kind", .equal, [.text("a bat")], source: .ask), price = DecidedFact("Price", .atMost, [.money(Money(minorUnits: 100, currency: "GBP"))], source: .ask)
        let outcomes: [[Rule.Outcome?]] = [[.holds, .holds], [.fails, .holds], [.holds, .fails], [.holds, .holds], [.holds, .incomparable]]
        let byMeaning = outcomes.map { _ in [true, false] }
        #expect(OfferedCheck.verdict(outcomes, byMeaning: byMeaning, pairs: [kind, price]) == .narrowed([0, 1, 3, 4], fits: [0, 3]))
    }
}
