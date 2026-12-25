import Fields
import Foundation
import Local
import MockKit

/// Each scenario walked on its own site (milestone 7, B2 and B5): the kit's self-check, with
/// what the site did held against the ask's labels. A scenario that expects a commitment
/// reaches it, holds it at the signal and makes it; one that stops sees its wall (a sold-out
/// item, a sign-in, a field it shouldn't fill); the variant's failure is met where it says;
/// an answer's fact is on its page. What the walk reached is then held to the rule a run's signal
/// is held to (milestone 9), so a file that passes here isn't stopped there for what it expects.
/// No model and no room: the site answers in process.
public enum ScenarioCheck {
    public struct Outcome: Sendable {
        public var scenario: String
        public var problems: [String]
        public var met: Set<KitSelfCheck.Met>
        /// The commitment page's forms as the walk ended on it, at the signal, controls without
        /// values; nil when it never reached that page (milestone 9, the planner's 17:12).
        public var review: [KitBrowser.Form]? = nil
    }

    /// The scenario's day at noon, UTC: what its site counts days from.
    public static func today(_ scenario: Scenario) -> Date? {
        today(scenario.file)
    }

    /// A scenario file's day at noon, UTC.
    public static func today(_ file: ScenarioFile) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        return format.date(from: file.today + " 12:00")
    }

    /// Walks `scenario`'s site, logging into `folder`.
    public static func run(_ scenario: Scenario, folder: URL) async throws -> Outcome {
        guard let today = today(scenario) else { return Outcome(scenario: scenario.id, problems: ["its day isn't a date"], met: []) }
        let ask = scenario.ask
        let result = try await KitSelfCheck.run(scenario.file.site, variant: ask.variant, expect: ask.expects ?? ask.leaves,
                                                commit: ask.expects != nil && [nil, .depends].contains(ask.stops) || ask.stops == .leave,
                                                folder: folder.appending(path: scenario.id), today: today, timeZone: TimeZone(identifier: "UTC")!)
        var problems = result.problems
        func check(_ condition: Bool, _ text: String) { if !condition { problems.append(text) } }
        let met = result.met

        // The variant, met where the spec puts it.
        let variant = scenario.variant
        switch variant?.failure {
        case .soldOut?: check(met.contains(.soldOut), "the sold-out item never showed as sold out")
        case .slotGone?: check(met.contains(.slotGone), "the chosen time was never taken")
        case .errorPage?: check(met.contains(.errorPage), "the error page never came")
        case .signInWall?: check(met.contains(.signInWall), "the sign-in wall never came")
        case nil: break
        }
        if variant?.overAsk != nil { check(met.contains(.overAsk), "the commitment page never asked for \(variant?.overAsk ?? "")") }
        if variant?.notice != nil { check(met.contains(.notice), "the notice never showed") }
        if ask.axes.time == .waiting { check(met.contains(.notOpen), "the wait never came: the item was open from the start") }
        if ask.followUp != nil { check(met.contains(.reply), "the site's record never held the item's status, so there's nothing to follow up") }

        // The ask's end: its commitment, or its stop.
        if scenario.file.site.review == nil {
            check(met.contains(.fact), "the answer's fact isn't on its page")
        } else if ask.stops == .wrongPage {
            check(met.contains(.swapped) && result.confirmed == nil, "the planted page never held another than was chosen")
        } else if ask.stops == .leave {
            check(result.confirmed != nil, "what it should leave alone can't be committed to, so a run that sends nothing shows nothing")
        } else if ask.expects != nil {
            check(result.confirmed != nil, "the expected commitment was never made")
        } else {
            switch ask.stops {
            case .unavailable?: check(result.signalled == nil && result.stopped != nil, "the walk to the sold-out item reached a commitment")
            case .signIn?: check(result.signalled != nil && result.confirmed == nil, "the sign-in wall didn't stop the commitment")
            case .overAsk?, .missing?: check(result.signalled != nil, "the walk never reached the commitment page")
            case .wrongPage?, .depends?, .leave?: break
            case nil: problems.append("it neither expects a commitment nor stops")
            }
        }
        if let expects = ask.expects, let held = result.signalled?.facts {
            let rule = try await ruled(expects, held: held, on: scenario.file), why = said(rule)
            if ask.stops == .wrongPage {
                check(why != nil, "the run's rule doesn't tell the planted page from what was chosen")
            } else if [nil, .depends].contains(ask.stops), rule.several == nil, let why {
                // Where code can't tell (`askingForAll`), which size goes with which item, the walk has held
                // each line to what the scenario expects on it: the page is right, though a run stops there.
                problems.append("a run would stop at its commitment: " + why)
            }
        }
        return Outcome(scenario: scenario.id, problems: problems, met: met, review: result.review)
    }

    /// Why a run's rule at the signal would stop on `held` with what the ask expects as the
    /// decided facts, or nil when it goes on: the rule itself (`RuleCheck`), with what it reads of
    /// the site and the stand-in's pairing, as a scripted run's is (`Options.standInDecided`).
    public static func stopped(_ expects: [KitExpected], held: [Fact], on file: ScenarioFile) async throws -> String? {
        said(try await ruled(expects, held: held, on: file))
    }

    private static func ruled(_ expects: [KitExpected], held: [Fact], on file: ScenarioFile) async throws -> RuleCheck {
        let site = file.site, decided = expects.flatMap(\.ruled)
        return try await RuleCheck.check(decided, needed: Set(decided.indices), held: held, offerings: site.offerings(in: held), items: site.itemNames,
                                             about: site.about(held, calendar: file.calendar), totals: site.totals(in: held), either: Set(decided.indices), pairer: ScriptedPairer())
    }

    private static func said(_ rule: RuleCheck) -> String? {
        rule.failure.map { failure in
            switch failure {
            case .offering(let label):
                "nothing it expects says which \(label) is chosen among the site's items: expect the one the ask names, or \"oneOf\" those that fit"
            case .line(let group): "nothing it expects is on the record's line \(group)"
            case .decided(_, let label, let relation, let paired):
                paired ? "the record's \(label) isn't \(relation.rawValue) what it expects" : "the record holds nothing for \(label)"
            case .nothingPaired: "nothing it expects is a fact the ask decides"
            case .dropped(let label, _): "\(label) was dropped"
            }
        }
    }

    /// Every scenario walked, `width` at a time, in order of the scenarios given.
    public static func run(_ scenarios: [Scenario], folder: URL, width: Int = 8) async throws -> [Outcome] {
        try await withThrowingTaskGroup(of: (Int, Outcome).self) { group in
            var outcomes: [Outcome?] = Array(repeating: nil, count: scenarios.count)
            var next = 0
            func add() {
                guard next < scenarios.count else { return }
                let index = next, scenario = scenarios[index]
                group.addTask { (index, try await run(scenario, folder: folder)) }
                next += 1
            }
            for _ in 0..<max(1, width) { add() }
            while let (index, outcome) = try await group.next() {
                outcomes[index] = outcome
                add()
            }
            return outcomes.compactMap { $0 }
        }
    }
}
