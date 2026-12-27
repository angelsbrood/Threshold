import Fields
import Foundation
@testable import Local
import Synchronization
import Testing

/// An option one model picks from the ask goes in only once a second says yes to it by itself (`BriefFix.secondYes`; milestone 9).
struct SecondYesTests {
    /// Picks the option at `pick`, following from the source at `source`.
    struct Picks: OptionChooser {
        var pick: Int?
        var source = 0
        let name = "picks"
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0.7 }, none: 0.3) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == pick ? 0.9 : 0.01 }, none: pick == nil ? 0.9 : 0.05),
                          sources: (0..<(1 + request.notes.count + request.facts.count)).map { $0 == source ? 0.9 : 0.01 }, unsourced: 0.05)
        }
    }

    /// Says what it's told of each place, and keeps the places it was asked about.
    final class Judge: OptionJudge {
        let name = "judge"
        private let told: [Int: OptionJudgment]
        struct Unanswered: Error {}
        private let asked = Mutex<[Int]>([])
        var places: [Int] { asked.withLock { $0 } }
        init(_ told: [Int: OptionJudgment]) { self.told = told }
        func judge(_ place: Int, of request: OptionRequest, today: Date, calendar: Calendar) async throws -> OptionJudgment {
            asked.withLock { $0.append(place) }
            guard let said = told[place] else { throw Unanswered() }
            return said
        }
    }

    static let calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt; return calendar }()
    static let today = calendar.date(from: DateComponents(year: 2027, month: 2, day: 3, hour: 12))!
    static let request = OptionRequest(ask: "Can the inspection wait till the harvest's in?", question: "Why the date doesn't suit", options: ["Moving house", "Work", "Travel"])
    static let yes = OptionJudgment(word: .yes), no = OptionJudgment(word: .no), unsure = OptionJudgment(word: .cannotTell)
    static func no(_ instead: Int) -> OptionJudgment { OptionJudgment(word: .no, instead: instead) }

    static func chosen(_ told: [Int: OptionJudgment], pick: Int? = 0, source: Int = 0, notesToo: Bool = true, _ request: OptionRequest = request) async throws -> (made: SourcedChoice, asked: [Int]) {
        let judge = Judge(told)
        return (try await SecondYesChooser(Picks(pick: pick, source: source), judge: judge, today: today, calendar: calendar, notesToo: notesToo).choose(request), judge.places)
    }

    @Test("A yes lets the pick in; a no, a can't tell and a judge that fails leave the choice open")
    func onlyAYes() async throws {
        #expect(try await Self.chosen([0: Self.yes]).made.picked == 0)
        for said in [Self.no, Self.unsure, OptionJudgment(word: nil), OptionJudgment(word: nil, instead: 1)] {
            let (made, asked) = try await Self.chosen([0: said, 1: Self.yes])
            #expect(made.picked == nil && made.second?.first == 0 && asked == [0], "\(said)")
        }
        let failed = try await Self.chosen([:]).made
        #expect(failed.picked == nil && failed.second?.judged.map(\.error) == ["Unanswered"])
        // What the first model scored stays on the record.
        #expect(failed.scores.picked == 0 && failed.source == 0)
    }

    @Test("The option it names instead is judged by itself, once: a yes puts it in, anything else leaves the choice open")
    func another() async throws {
        let (put, asked) = try await Self.chosen([0: Self.no(1), 1: Self.yes])
        #expect(put.picked == 1 && asked == [0, 1] && put.second == SecondYes(first: 0, picked: 1, judged: put.second!.judged))
        #expect(try await Self.chosen([0: OptionJudgment(word: .cannotTell, instead: 1), 1: Self.yes]).made.picked == 1)
        // It names a third: nobody goes on from there. Nor from its own.
        let (open, twice) = try await Self.chosen([0: Self.no(1), 1: Self.no(2), 2: Self.yes])
        #expect(open.picked == nil && twice == [0, 1])
        #expect(try await Self.chosen([0: Self.no(0)]).asked == [0])
        // A yes names nothing else.
        let (stood, once) = try await Self.chosen([0: OptionJudgment(word: .yes, instead: 1), 1: Self.yes])
        #expect(stood.picked == 0 && once == [0])
        #expect(SecondYes.said([put, open, stood].compactMap(\.second)) == "3 judged once more by themselves: 1 stood, 1 gave way to another, 1 left open")
    }

    @Test("An option code left out is seen, and never goes in, whoever names it")
    func leftOut() async throws {
        var request = Self.request
        (request.options, request.offered) = (["Travel"], OptionRequest.Offered(options: Self.request.options, places: [2]))
        let (made, asked) = try await Self.chosen([2: Self.no(1), 1: Self.yes], request)
        #expect(made.picked == nil && asked == [2])
        #expect(try await Self.chosen([2: Self.yes], request).made.picked == 0)
        // Two are left, and the judge names the other of them, by its place among all.
        (request.options, request.offered) = (["Moving house", "Travel"], OptionRequest.Offered(options: Self.request.options, places: [0, 2]))
        #expect(try await Self.chosen([0: Self.no(2), 2: Self.yes], request).made.picked == 1)
    }

    @Test("Nothing picked is nothing to judge; a pick from a note isn't from the ask, but one from what was decided is, and one read with the site's own facts too")
    func whatIsJudged() async throws {
        #expect(try await Self.chosen([:], pick: nil).asked.isEmpty)
        var request = Self.request
        (request.notes, request.facts) = (["Barley comes in in August."], ["Work: a letter is needed"])
        let note = try await Self.chosen([0: Self.no], source: 1, notesToo: false, request)
        #expect(note.asked.isEmpty && note.made.picked == 0 && note.made.second == nil)
        #expect(try await Self.chosen([0: Self.no], source: 1, notesToo: true, request).made.picked == nil)
        for source in [0, 2] { #expect(try await Self.chosen([0: Self.no], source: source, notesToo: false, request).made.picked == nil, "\(source)") }
        // What a box asks is another question, and passes through.
        #expect(try await SecondYesChooser(Picks(pick: 0), judge: Judge([:]), today: Self.today, calendar: Self.calendar, notesToo: true).answer(to: "", ask: "", others: [], facts: ["a"]).options == [0.7])
    }

    @Test("A judgment that takes too long is no word; one cut short because the run was stopped is no judgment")
    func time() async throws {
        struct Slow: OptionJudge {
            let name = "slow"
            func judge(_ place: Int, of request: OptionRequest, today: Date, calendar: Calendar) async throws -> OptionJudgment {
                try await Task.sleep(for: .seconds(30))
                return OptionJudgment(word: .yes)
            }
        }
        struct Cut: OptionJudge {
            let name = "cut short"
            let stop: @Sendable () -> Void
            func judge(_ place: Int, of request: OptionRequest, today: Date, calendar: Calendar) async throws -> OptionJudgment {
                stop()
                throw URLError(.cancelled)
            }
        }
        let late = try await SecondYesChooser(Picks(pick: 0), judge: Slow(), today: Self.today, calendar: Self.calendar, notesToo: true, limit: .milliseconds(50)).choose(Self.request)
        #expect(late.picked == nil && late.second?.judged.map(\.error) == ["PageReaderFailure"] && SecondYesSpec.limit == .seconds(60))
        let run = Mutex<Task<SourcedChoice, any Error>?>(nil), task = Task {
            while run.withLock({ $0 == nil }) { await Task.yield() }
            return try await SecondYesChooser(Picks(pick: 0), judge: Cut { run.withLock { $0?.cancel() } }, today: Self.today, calendar: Self.calendar, notesToo: true).choose(Self.request)
        }
        run.withLock { $0 = task }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("The judge is told the day, the ask, what the picker was given beside it, every option with what the site says of it, and the pick; not that code left any out, nor who picked")
    func whatItReads() {
        let request = OptionRequest(ask: "Swap my \"late\" on Friday\nfor an early one", question: "Shifts", options: ["Friday late"], notes: ["Day: Friday"], facts: ["Early: from 7"],
                                    offered: OptionRequest.Offered(options: ["Friday late", "Monday early"], places: [0], says: ["Starts: Fri 5 Feb", ""]))
        #expect(SecondYesSpec.text(0, of: request, today: Self.today, calendar: Self.calendar) == """
            Today is Wednesday, 3 February 2027.

            What the person asked for:
            "Swap my 'late' on Friday for an early one"

            What else is known of the errand:
            - Day: Friday

            The website asks, or lists under this: "Shifts"
            Its options:
            o1: "Friday late", of which its records say: Starts: Fri 5 Feb
            o2: "Monday early"
            What the website says of its options:
            - Early: from 7

            The pick: o1, "Friday late"
            """)
        #expect(SecondYesSpec.read(#"{"answer":"no","instead":"o2"}"#, options: 2) == Self.no(1))
        #expect(SecondYesSpec.read(#"{"answer":"can't tell","instead":"none"}"#, options: 2) == Self.unsure)
        #expect(SecondYesSpec.read(#"{"answer":"no","instead":"o3"}"#, options: 2) == Self.no && SecondYesSpec.read("no", options: 2).word == nil)
        #expect(SecondYesSpec.words(2).fields?.map(\.choices) == [["yes", "no", "can't tell"], ["o1", "o2", "none"]])
    }

    @Test("Inkling judges in one request, and the same question again is not asked again")
    func inkling() async throws {
        let forwarded = Forwarded { _ in (streamedBrief(["answer": "no", "instead": "o2"]), "text/event-stream") }
        let models = OMLXModels(), wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("second.jsonl"), transport: forwarded.transport)
        defer { wire.close() }
        let judge = InklingOptionJudge(models: models, key: "k", wire: wire)
        for _ in 0..<2 {
            let said = try await judge.judge(0, of: Self.request, today: Self.today, calendar: Self.calendar)
            #expect(said.word == .no && said.instead == 1 && said.thinking != nil)
        }
        #expect(forwarded.requests.count == 1)
        _ = try await judge.judge(1, of: Self.request, today: Self.today, calendar: Self.calendar)
        #expect(forwarded.requests.count == 2)
    }

    @Test("In the first read a pick that isn't let in leaves its choice open, and one put in its place is the site's own option, from the ask; the record says so, and none of it says a word")
    func theFirstRead() async throws {
        let reason = SiteChoice(label: "Reason", options: ["Moving house", "Work"])
        func decided(_ told: [Int: OptionJudgment], seconds: Bool = true, notes: [String] = []) async throws -> SiteChoices.Decided {
            let layer = FactsLayer(decided: ScriptedDecidedWriter(), chooser: Picks(pick: 0, source: notes.count), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), seconds: seconds ? Judge(told) : nil)
            return try await SiteChoices.decide([reason], ask: Self.request.ask, notes: notes, entries: notes.map { _ in UUID() }, decided: [], chooser: layer.picker(today: Self.today, calendar: Self.calendar))
        }
        let open = try await decided([0: Self.no])
        #expect(open.facts.isEmpty && open.chosen.map(\.picked) == [nil] && open.chosen[0].path == "doubted" && open.chosen[0].from == nil && open.chosen[0].second?.first == 0)
        let put = try await decided([0: Self.no(1), 1: Self.yes])
        #expect(put.facts == [DecidedFact("Reason", .equal, [.option("Work")], source: .ask)] && put.options == [SiteChoices.Option(words: "Work", note: nil)])
        // Without the switch it goes in as it is; a note's isn't judged here.
        let today = try await decided([:], seconds: false)
        #expect(today.facts == [DecidedFact("Reason", .equal, [.option("Moving house")], source: .ask)] && today.chosen[0].second == nil)
        #expect(try await decided([:], notes: ["We move in March."]).facts.count == 1)
        #expect(!String(decoding: try JSONEncoder().encode(put.chosen), as: UTF8.self).contains("Work"))
    }

    @Test("Only the switch brings a judge: into the first read, and to a page's picks")
    func theSwitch() throws {
        for on in [false, true] {
            let models = FixesTests.models(LocalFixes(brief: on ? [.facts, .secondYes] : [.facts]))
            let layer = try LocalLayer.omlx(key: "k", log: try temporaryLog("local.jsonl"), models: models)
            #expect((layer.facts?.seconds != nil) == on && (layer.facts?.picker(today: Self.today, calendar: Self.calendar) is SecondYesChooser) == on)
            let page = try LocalLayer.Setup.omlx(key: "k", models: models).optionChooser(log: try temporaryLog("choices.jsonl"), today: Self.today, calendar: Self.calendar)
            #expect((page.chooser is SecondYesChooser) == on && page.wire != nil)
        }
        #expect(!LocalFixes.chosen.brief.contains(.secondYes))
    }
}
