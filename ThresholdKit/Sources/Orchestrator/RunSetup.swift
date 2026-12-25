import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Local
import MockKit
import Providers

// Milestone 9, B2 (the planner, 2026-12-23): one source for what the app and the bench set for a
// run. A phone's task (`PhoneTask`) and a scenario's (`ScenarioSetup`) start from the same options
// and seat the same way, so a pass measures the run the person's phone makes; what each sets
// apart is its own, and a test names every one with its reason (`RunSetupTests`).

extension Orchestrator.Options {
    /// What every run of an ask starts from, whoever answers for the person: the ask, its folder,
    /// the room, the report's opening lines, and a booking's notes that disagree about the time of
    /// day put to the person.
    static func asked(_ ask: String, out: URL, room: RoomManager.Settings, notes: [String]) -> Self {
        var options = Self(task: ask, execution: .scripted, out: out, room: room)
        options.notes = notes
        options.contradictions = true
        return options
    }

    /// The names of the options `other` sets otherwise, in their order. Every stored one is read by
    /// reflection, so one added later is compared with nothing named here. A closure, and what else
    /// can't be read, is compared by whether it's set. Names alone, never what one holds.
    public func differing(from other: Self) -> [String] {
        func held(_ value: Any) -> [Substring] {
            var text = ""
            dump(value, to: &text)
            // A set's order is no difference.
            return text.split(separator: "\n").sorted()
        }
        return zip(Mirror(reflecting: self).children, Mirror(reflecting: other).children).compactMap { mine, theirs in
            held(mine.value) == held(theirs.value) ? nil : mine.label
        }
    }
}

/// A run's seats, their settings, its step limit and its Claude budget: how the leader's run is
/// seated in the app (`TaskArrangement.runSeats`) and in a pass alike.
public struct RunSeats: Sendable {
    /// The local layer in the orchestration seat; nil for none.
    public var local: LocalLayer.Setup?
    public var arrangement: Arrangement
    /// Nil: the default for the kind of run.
    public var maxSteps: Int?
    /// Nil, as for the rest: the seat's own default.
    public var executorEffort: String?
    public var executorScreens: Int?
    public var plannerEffort: String?
    public var overseeEvery: Int?
    public var claudeBudget: ClaudeBudget?

    public init(local: LocalLayer.Setup?, arrangement: Arrangement, maxSteps: Int? = nil, executorEffort: String? = nil, executorScreens: Int? = nil,
                plannerEffort: String? = nil, overseeEvery: Int? = nil, claudeBudget: ClaudeBudget? = nil) {
        self.local = local
        self.arrangement = arrangement
        self.maxSteps = maxSteps
        self.executorEffort = executorEffort
        self.executorScreens = executorScreens
        self.plannerEffort = plannerEffort
        self.overseeEvery = overseeEvery
        self.claudeBudget = claudeBudget
    }

    public func apply(to options: inout Orchestrator.Options) throws {
        options.local = local
        try options.arrange(arrangement)
        options.maxSteps = maxSteps
        options.executorEffort = executorEffort
        options.executorScreens = executorScreens
        options.plannerEffort = plannerEffort
        if let overseeEvery { options.overseeEvery = overseeEvery }
        options.claudeBudget = claudeBudget
    }
}

/// A scenario's run, with nobody at a phone (milestone 7, B6): the options a phone's task starts
/// from, with a stand-in for each thing the phone answers and the scenario's labels for the report
/// to read. Made for the scenarios passes and the kit's own runs in a fake room.
@MainActor
public struct ScenarioSetup {
    public var ask: String
    public var site: KitSpec
    /// The site's family, which the run starts on. Nil: the run routes the ask itself.
    public var family: GroundFamily?
    /// The families the run can reach; `family` is added.
    public var ground = Ground.standard
    /// The scenario's household and its answers, in the phone's place.
    public var context: any ContextSource
    /// The household's profiles, which the stand-in for Face ID releases under.
    public var profiles: Set<UUID>
    /// Whose details the person's stand-in picks at the approval, where the draw isn't sure.
    public var picks: (([UUID]) -> UUID?)?
    /// The scenario's own day; nil for today.
    public var today: Date?
    /// The commitment the ask is for, as facts, or nil for a scenario that makes none.
    public var expects: [KitExpected]?
    /// What the person's stand-in picks on the phone's sheet, and the rows its journal should mark.
    public var target: KitTarget?
    public var marked: [String]?
    /// The scenario ends short of any commitment.
    public var stops = false
    /// The phone's calendar answers, as the labels expect (`ScriptedCalendar`). Off, as when the
    /// person says "not now", but where the site's commitment carries what the phone makes.
    public var calendar = false
    /// The phrases no provider may be sent that a text holds.
    public var hears: (@Sendable (String) -> [String])?

    public init(ask: String, site: KitSpec, family: GroundFamily?, context: any ContextSource, profiles: Set<UUID>, picks: (([UUID]) -> UUID?)? = nil, today: Date?) {
        self.ask = ask
        self.site = site
        self.family = family
        self.context = context
        self.profiles = profiles
        self.picks = picks
        self.today = today
    }

    /// The run's options, seated as `seats` says.
    public func options(out: URL, room: RoomManager.Settings, notes: [String] = [], seats: RunSeats) throws -> Orchestrator.Options {
        var options = Orchestrator.Options.asked(ask, out: out, room: room, notes: notes)
        try seats.apply(to: &options)
        options.context = context
        options.ground = family.map(ground.adding) ?? ground
        if let family { options.family = family.name }
        options.today = today
        if site.review != nil { options.kitExpect = expects }
        if stops { options.kitEnd = .stopped }
        options.watch = hears
        if let today {
            // Calendar and Health where the site's commitment carries what the phone makes (C5).
            if site.carriesMade {
                options.grants = ScriptedHealth.channel(now: today)
            } else if calendar {
                options.grants = ScriptedCalendar.channel(expects: expects, now: today)
            }
            // The phone's "Which one?" sheet: its trigger check marks rows from the demo journal on
            // its own side, and the person's stand-in picks the scenario's item, or the first row
            // the scenario's expectations hold, counted as its own (milestone 9, C2).
            options.chooser = ScriptedPhoneChooser(picks: ScriptedPhoneChooser.expected(target), now: today, labels: marked.map(Set.init), expects: expects ?? [],
                                                   right: ScriptedPhoneChooser.answers(target, on: site))
        }
        return options
    }

    /// The stand-in for Face ID: the household's profiles, the synthetic values standing in for
    /// theirs, and what the phone makes where the site's commitment carries it.
    public func authorizer() -> StubAuthorizer {
        let stub = StubAuthorizer(standingIn: profiles, picks: picks)
        if site.carriesMade, let today { stub.content = ScriptedHealth.content(now: today) }
        return stub
    }
}
