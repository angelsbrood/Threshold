import Facts
import Fields
import Foundation
import Handoff
import Household
@testable import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// A run and an ask for several things (milestone 9, F11): what its brief says any one value is enough
/// for is what its rule at the signal takes one value for, and nothing else.
@MainActor
struct SeveralThingsRunTests {
    struct Writer: DecidedWriter {
        var facts: [WrittenFact]
        var name: String { "stand-in" }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask { DecidedTask(action: "book", facts: facts) }
    }

    static let today = Date(timeIntervalSince1970: 1_796_637_600)  // Monday 7 December 2026.
    static let window = WrittenFact(label: "Window", relation: .within, type: .window, value: "2026-12-07 to 2026-12-20", source: "ask")

    static func made(_ facts: [WrittenFact], ask: String) async throws -> RunBrief {
        let layer = LocalLayer.scripted(judge: ScriptedJudge(commits: true), facts: .scripted())
        return try await RunBrief.fromFacts(layer, FactsLayer(decided: Writer(facts: facts), needs: ScriptedFactNeeds(), pairer: ScriptedPairer()), task: ask, notes: [], entries: [], names: [],
                                            register: .general(asked: [], commits: true), site: "Tides: a sauna", today: today, zone: .gmt)
    }

    @Test("The days code makes of one named are any of them, in the brief and for the rule; two the writer listed may both be wanted")
    func days() async throws {
        let one = try await Self.made([Self.window, WrittenFact(label: "Day", relation: .equal, type: .text, value: "Saturday", source: "ask")], ask: "Book a Saturday between 7 and 20 December")
        let day = try #require(one.decided.firstIndex { $0.label == "Day" })
        #expect(one.decided[day].relation == .oneOf && one.decided[day].values.count == 2 && one.either == [day])
        let two = try await Self.made([Self.window, WrittenFact(label: "Day", relation: .oneOf, type: .text, value: "Saturday | Sunday", source: "ask")], ask: "Book Saturday and Sunday, between 7 and 20 December")
        #expect(two.decided.contains { $0.label == "Day" && $0.relation == .oneOf } && two.either.isEmpty)
    }

    /// The stand-in's approvals, and the time each request's page holds.
    final class Seen: Authorizer {
        let stub = StubAuthorizer()
        var times: [Date] = []
        var answerable: Set<AutofillField> { stub.answerable }
        var asked: [Authorization.Asked] { stub.asked }
        var releaseKey: Data? { stub.releaseKey }
        func choose(_ choice: ReleaseChoice) throws { try stub.choose(choice) }
        func authorize(_ request: AuthorizationRequest) async throws -> Release {
            times += (request.commitment?.facts ?? []).compactMap { if case .window(let from, _, _) = $0.value { from } else { nil } }
            return try await stub.authorize(request)
        }
    }

    /// Reads a day and a window as about the page's time, and any other fact by its label.
    struct ByTime: Pairer {
        let name = "by time"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let place = held.firstIndex { $0.label == (["Day", "Window"].contains(fact.label) ? "When" : fact.label) }
                return (0...held.count).map { $0 == (place ?? held.count) ? 1 : 0 }
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0.9 } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in items.map { _ in 1 / Double(items.count) } + [0] } }
    }

    @Test("Orchestrator: a day named by its weekday, of which the window has two, goes on with one of them, and the run completes")
    func orchestratorGoesOnWithOneOfTheDays() async throws {
        let file = try RunOfferedTests.clinic("ferncroft-dental"), service = WrittenFact(label: "Service", relation: .equal, type: .text, value: "check-up")
        let place = WrittenFact(label: "Where", relation: .equal, type: .party, value: "Ferncroft Dental")
        let window = WrittenFact(label: "Window", relation: .within, type: .window, value: "2026-12-09 to 2026-12-22", source: "ask")
        let target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?.first?.id)
        let family = try GroundFamily.kit(file.site, expect: file.site.expected(target, on: file.calendar), on: file.calendar)
        func run(_ ask: String, _ facts: [WrittenFact]) async throws -> (time: Date, facts: Int) {
            let seen = Seen()
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: seen) { options in
                (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, ask, file.calendar.today)
                options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book a check-up", facts: facts)]), needs: ScriptedFactNeeds(), pairer: ByTime())
            }
            defer { try? FileManager.default.removeItem(at: out) }
            guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); throw CancellationError() }
            let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last)
            #expect(check.holds && check.several == nil)
            return (try #require(seen.times.first), check.pairs.count)
        }
        // The day the stand-in takes when nobody names one, then that day by its name.
        let any = try await run("Can you book me a check-up at Ferncroft Dental between 9 and 22 December?", [service, place, window])
        let day = any.time.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: file.calendar.timeZone).weekday(.wide))
        let named = try await run("Can you book me a check-up at Ferncroft Dental on a \(day) between 9 and 22 December?", [service, place, window, WrittenFact(label: "Day", relation: .equal, type: .text, value: day, source: "ask")])
        #expect(named.facts == any.facts + 1, "the day is one of the rule's")
    }

    @Test("Orchestrator: where a scenario says any of two would be right, its stand-in's run goes on with one")
    func orchestratorTakesAnyAScenarioAllows() async throws {
        let file = try RunOfferedTests.clinic("ferncroft-dental"), target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?.first?.id)
        var expects = file.site.expected(target, on: file.calendar)
        let place = try #require(expects.firstIndex { $0.label == "Service" })
        expects[place] = KitExpected("Service", .oneOf, expects[place].values + [.held(.text("Hygienist visit"))], group: expects[place].group)
        let family = try GroundFamily.kit(file.site, expect: expects, on: file.calendar)
        let (record, report, out) = try await AgentRunTests.run("L·–·S") { options in
            (options.ground, options.family, options.today) = (Ground.standard.adding(family), family.name, file.calendar.today)
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let check = try #require(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last)
        #expect(check.holds && check.several == nil, "\(String(describing: check.failure))")
        guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); return }
    }
}

extension RunJudgmentTests {
    @Test("At the signal, one of two things goes on only where any one is enough; else the run stops as unconfirmed, naming the fact and saying why")
    func oneOfTwo() async throws {
        let out = try folder(), frames = try frames(out)
        let decided = [DecidedFact("Lot", .oneOf, [.text("Walnut desk"), .text("Oak desk")], source: .ask)]
        let signal = Self.threshold(Commitment(facts: [Fact("Lot", .text("Walnut desk"), origin: .chosen)]))
        for (either, expected) in [(Set([0]), RunJudgment.Decision.goOn), ([], .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: "Lot, one of", unconfirmed: true)))] {
            let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: nil), in: out)
            judging.rule = RunRule(decided: decided, needed: [0], either: either, pairer: ScriptedPairer())
            let run = report(out)
            #expect(await judging.atSignal(run, screen: Still(Self.png()), frames: frames, step: 5, signal: signal, settle: .zero) == expected)
            #expect(run.report.joined().contains("code can't tell that everything asked for is there") == either.isEmpty)
            #expect(judging.lines.last?.rule?.several == (either.isEmpty ? [0] : nil))
        }
    }
}
