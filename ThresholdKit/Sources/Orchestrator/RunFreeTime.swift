import Facts
import Foundation
import Grants
import Household
import Link
import MockKit
import Outlined

/// "At a time I'm free" (milestone 9; the person, 2026-12-24): once the site's own times are on the
/// page, the person's iPhone says which of them they're free for first, or none, and Threshold
/// chooses that one on its side of the outline. Nothing is asked before the site is open, and nothing
/// of the calendar's reaches the brief, the agent or a file: the Mac learns the one time, and that
/// the person isn't free at the ones before it.
///
/// Where the calendar gives no time, the person picks, and the run never does it for them: when they
/// keep the pick, when they said no, when the iPhone can't answer, and when none of the site's times
/// is free, once the site has no others to go on to or the task's questions are used up.
@MainActor
final class RunFreeTime {
    /// One question and what came of it.
    struct Asked {
        let grant: Grant
        let reply: GrantReply?
        /// Why no answer came, by kind.
        let failure: String?
        let took: Duration
    }

    private let need: GrantNeed
    private let site: KitSite
    private let channel: (any GrantChannel)?
    private let keepsThePick: Bool
    /// What the person decided, for what they said of the hour (`isSaid`).
    private let decided: [DecidedFact]
    private let avoid: HourRange?
    private let now: () -> Date
    /// The person's own time zone.
    private let zone: TimeZone

    /// Each question the iPhone was asked, in order.
    private(set) var asked: [Asked] = []
    /// The times the iPhone's answers said the person isn't free at, and is, each at the length asked.
    private var busy: Set<DateInterval> = []
    private var free: Set<DateInterval> = []
    /// Whether the iPhone can't be asked, or not again: the person said no, or it couldn't answer.
    private var isOver = false
    /// The time Threshold chose by the last answer, while it stands; nil once the person picks.
    private(set) var given: (time: KitCalendar.Time, slot: DateInterval)?
    /// The groups of times the run came to.
    private(set) var groups = 0

    init(need: GrantNeed, site: KitSite, channel: (any GrantChannel)?, keepsThePick: Bool = false, decided: [DecidedFact] = [], avoid: HourRange? = nil,
         zone: TimeZone = .current, now: @escaping () -> Date = Date.init) {
        self.need = need
        self.site = site
        self.channel = channel
        self.keepsThePick = keepsThePick
        self.decided = decided
        self.avoid = avoid
        self.zone = zone
        self.now = now
    }

    /// Whether an ask needs the calendar for one of the site's own times: it asks for a time the person
    /// is free, and the site has some.
    static func need(in ask: String, on site: KitSpec?, detect: (String) -> GrantNeed? = GrantNeedRule.detect) -> GrantNeed? {
        guard let site, site.items.contains(where: { $0.hours != nil && $0.services?.isEmpty == false }), let need = detect(ask), need.kind == .free else { return nil }
        return need
    }

    /// Whether a decided fact only says the person wants a time they're free for, in the ask's own
    /// words: the iPhone answers it, so no page's option is read against it.
    static func isAsked(_ fact: DecidedFact, detect: (String) -> GrantNeed? = GrantNeedRule.detect) -> Bool {
        fact.source == .ask && !fact.values.isEmpty && fact.values.allSatisfy { value in
            if case .held(.text(let words)) = value { detect(words)?.kind == .free } else { false }
        }
    }

    /// What the site's options are read against where the iPhone answers for its times: `decided` without
    /// the facts that only ask for one the person is free for, with the places in it of `quiet` and `told`
    /// moved with the rest.
    static func forPages(_ decided: [DecidedFact], quiet: Set<Int>, told: Set<Int>) -> (decided: [DecidedFact], quiet: Set<Int>, told: Set<Int>) {
        let kept = decided.indices.filter { !isAsked(decided[$0]) }
        func moved(_ places: Set<Int>) -> Set<Int> { Set(kept.indices.filter { places.contains(kept[$0]) }) }
        return (kept.map { decided[$0] }, moved(quiet), moved(told))
    }

    // MARK: - Choosing

    /// One of the page's times, by its place.
    private struct Slot {
        var place: Int
        var interval: DateInterval
    }

    /// Which of the times at `places` the person is free for first. A time past, or in the hours to
    /// avoid, isn't one; nor, while there's another, is one at night, unless the person's words reach
    /// into it. What an earlier answer said isn't asked again.
    func choose(_ choice: OutlineHandlers.Choice, _ places: [Int]) async throws -> OutlineHandlers.Free {
        groups += 1
        let among = Set(places), (minutes, saysLength) = length(choice, places)
        let slots = OutlineSlots.starts(choice.whens, timeZone: site.calendar.timeZone).filter { among.contains($0.place) }
            .map { Slot(place: $0.place, interval: DateInterval(start: $0.start, duration: TimeInterval(minutes * 60))) }
            .sorted { ($0.interval.start, $0.place) < ($1.interval.start, $1.place) }
        // A time code can't read is one the iPhone can't be asked about.
        guard slots.count == places.count else { return theirs(places) }
        let open = slots.filter { $0.interval.start > now() && !isAvoided($0.interval) }
        // Words that only a reading by meaning could hold the times to: those that fit are asked about,
        // and where none was found to, the person says which.
        let fits = choice.narrowed ? open.filter { choice.fits.contains($0.place) } : open
        let reading = choice.narrowed && fits.isEmpty
        let sought = atWakingHours(reading ? open : fits, tellsTimesApart: choice.narrowed && !fits.isEmpty && fits.count < open.count)
        while true {
            let left = open.filter { !isBusy($0.interval) }.map(\.place)
            let candidates = sought.filter { !isBusy($0.interval) }
            guard let first = candidates.first else { return left.isEmpty || mayAsk ? none(open) : theirs(left) }
            if isFree(first.interval) {
                // Two at the one time, in two rooms or with two people: which is theirs to say.
                let same = candidates.filter { $0.interval == first.interval }
                if same.count > 1 { return theirs(same.map(\.place)) }
                if keepsThePick || reading { return theirs(left) }
                guard let when = choice.whens[first.place], let time = site.calendar.time(stated: when) else { return theirs(left) }
                given = (time, first.interval)
                return .first(first.place)
            }
            guard mayAsk, let grant = grant(candidates.map(\.interval.start), minutes: minutes, saysLength: saysLength), try await ask(grant) else { return theirs(left) }
        }
    }

    /// The person picks among `places`: nothing Threshold chose stands.
    private func theirs(_ places: [Int]) -> OutlineHandlers.Free {
        given = nil
        return .among(places)
    }

    /// None is free: the site's other times come first, while the iPhone may still be asked about them.
    private func none(_ open: [Slot]) -> OutlineHandlers.Free {
        guard mayAsk else { return theirs([]) }
        given = nil
        return .none(orElse: open.map(\.place))
    }

    private var mayAsk: Bool { channel != nil && !isOver && asked.count < Grant.mostTimesAsked }

    /// How long the times are: the site's own length of the service each is for, the longest where
    /// they're for several, or the person's when that's longer; an hour when neither says.
    private func length(_ choice: OutlineHandlers.Choice, _ places: [Int]) -> (minutes: Int, said: Bool) {
        let site = places.compactMap { choice.targets[$0].flatMap { self.site.spec.service(ofTime: $0, calendar: self.site.calendar)?.minutes } }.max()
        let longest = [site, need.saysLength ? need.minutes : nil].compactMap(\.self).max()
        return (longest ?? need.minutes ?? 60, longest != nil)
    }

    private func isAvoided(_ slot: DateInterval) -> Bool {
        guard let avoid else { return false }
        return avoid.overlaps(slot, calendar: Self.calendar(site.calendar.timeZone))
    }

    /// A time at least as long as one from the same start the person isn't free for isn't free either;
    /// and the other way round.
    private func isBusy(_ slot: DateInterval) -> Bool { busy.contains { $0.start == slot.start && $0.duration <= slot.duration } }
    private func isFree(_ slot: DateInterval) -> Bool { free.contains { $0.start == slot.start && $0.duration >= slot.duration } }

    // MARK: - The hour

    /// The hours a time starts in unless the person says otherwise: 8 am to 9 pm.
    private static let waking = 8..<21

    /// `slots` without those at night, where the person is or where the site is; those by day where the
    /// site is when none is by both; or all, when the site has no others. What the person said comes
    /// first: a time their words reach stays (`isSaid`), and so do all, where words of theirs that only
    /// meaning reads tell some of the page's times from others.
    private func atWakingHours(_ slots: [Slot], tellsTimesApart: Bool) -> [Slot] {
        guard !tellsTimesApart else { return slots }
        func by(_ zones: [TimeZone]) -> [Slot] {
            slots.filter { slot in isSaid(slot.interval.start) || zones.allSatisfy { Self.waking.contains(Self.calendar($0).component(.hour, from: slot.interval.start)) } }
        }
        let there = site.calendar.timeZone
        return [by([there, zone]), by([there])].first { !$0.isEmpty } ?? slots
    }

    /// Whether the person's own words reach the hour `start` is at: a decided time of day that holds
    /// it ("after ten"), or a decided time or window of that day that does. A day alone, or a window of
    /// several, says nothing of the hour, and "before five" is no word for the small hours before it. By
    /// the decided values' types.
    private func isSaid(_ start: Date) -> Bool {
        let day = Self.calendar(site.calendar.timeZone)
        let held = Fact.Value.time(start, zone: site.calendar.timeZone.identifier), isEarly = day.component(.hour, from: start) < Self.waking.lowerBound
        return decided.contains { fact in
            guard fact.relation != .noneOf, !fact.values.isEmpty, Rule.check(fact, against: held) == .holds else { return false }
            var hours: [Int] = [], ends: [Date] = []
            for value in fact.values {
                switch value {
                case .clock(let clock): hours.append(clock.minutes / 60)
                case .held(.time(let at, _)): ends.append(at)
                case .held(.window(let from, let to, _)): ends += [from, to]
                case .held: return false
                }
            }
            if let first = ends.min(), let last = ends.max() {
                guard last.timeIntervalSince(first) < 86_400, first < last || day.isDate(first, inSameDayAs: start) else { return false }
                hours += ends.map { day.component(.hour, from: $0) }
            }
            return !(fact.relation == .atMost && isEarly && hours.allSatisfy { $0 > Self.waking.lowerBound })
        }
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    // MARK: - Asking

    /// The question about `starts`, earliest first: as many as one may hold. Nil when none may be asked.
    private func grant(_ starts: [Date], minutes: Int, saysLength: Bool) -> Grant? {
        guard let channel, let first = starts.first else { return nil }
        let length = TimeInterval(minutes * 60)
        var held: [Date] = []
        for start in starts where start != held.last && held.count < Grant.mostTimes && start.addingTimeInterval(length).timeIntervalSince(first) <= Grant.longestWindow {
            held.append(start)
        }
        let grants = [site.spec.name, site.spec.host].map { Grant.firstFree(of: SiteTimes(site: $0, starts: held, minutes: minutes, saysLength: saysLength), task: channel.task) }
        return grants.first { $0.breach == nil }
    }

    /// Asks the iPhone, and keeps what its answer says; false when it isn't to be asked again. No answer
    /// in time ends the run there, as the person was told.
    private func ask(_ grant: Grant) async throws -> Bool {
        guard let channel, case .firstFree(let times) = grant.operation else { return false }
        let started = ContinuousClock.now
        do {
            let reply = try await channel.ask(grant)
            asked.append(Asked(grant: grant, reply: reply, failure: nil, took: started.duration(to: .now)))
            guard grant.admits(reply.outcome) else {
                isOver = true
                return false
            }
            switch reply.outcome {
            case .free(let slots):
                busy.formUnion(times.starts.prefix { $0 < slots[0].start }.map(times.slot))
                free.formUnion(slots)
                return true
            case .notFound:
                busy.formUnion(times.starts.map(times.slot))
                return true
            default:
                isOver = true
                return false
            }
        } catch let error where error is CancellationError || [.expired, .withdrawn, .cancelled].contains(error as? ContextError) {
            asked.append(Asked(grant: grant, reply: nil, failure: RunGrants.kind(of: error), took: started.duration(to: .now)))
            throw error
        } catch {
            asked.append(Asked(grant: grant, reply: nil, failure: RunGrants.kind(of: error), took: started.duration(to: .now)))
            isOver = true
            return false
        }
    }

    // MARK: - The run's record

    /// For the local reader of the last page: the one time the iPhone said the person is free for, while
    /// it stands. It stays on this Mac.
    var note: String? {
        given.map { given in
            "[calendar] free for \(Int(given.slot.duration / 60)) minutes: \(RunGrants.when(given.slot.start, calendar: Self.calendar(site.calendar.timeZone)))"
        }
    }

    /// Whether the commitment holds the time the iPhone gave, by code, whatever the rule found: another
    /// one was never checked. True where the person picked, or the site's record holds no time.
    func holds(_ held: [Fact]) -> Bool {
        guard let given else { return true }
        return site.spec.offered(.time(given.time), calendar: site.calendar).isEmpty || PickedFacts.held([.time(given.time)], in: held, site: site)
    }

    /// The places in `held` of the time the iPhone gave: the person's own calendar said it.
    func places(in held: [Fact]) -> Set<Int> {
        guard let given else { return [] }
        let own = site.spec.offered(.time(given.time), calendar: site.calendar)
        return Set(held.indices.filter { place in own.contains { $0.label == held[place].label && PickedFacts.same($0.value, held[place].value) } })
    }

    /// The facts of `decided`, by place, that ask for a time the person is free, where `held` has the very
    /// one their iPhone gave: it answered them, so no page is read against them.
    func answers(_ decided: [DecidedFact], in held: [Fact]) -> Set<Int> {
        guard let given, PickedFacts.held([.time(given.time)], in: held, site: site) else { return [] }
        return Set(decided.indices.filter { Self.isAsked(decided[$0]) })
    }

    /// For the card: each question asked and what came of it.
    var footprint: [Footprint.GrantAsked] {
        asked.compactMap { asked in asked.reply.map { Footprint.GrantAsked(asked.grant, outcome: $0.outcome) } }
    }

    /// What the run asked and what came of it, by counts: never a time, nor which were taken.
    func report(_ run: RoomCheck) {
        for (place, asked) in asked.enumerated() {
            guard case .firstFree(let times) = asked.grant.operation else { continue }
            let outcome = asked.reply.map { reply in
                if case .unavailable(let reason) = reply.outcome { "\(reply.outcome.kind.rawValue) (\(reason.rawValue))" } else { reply.outcome.kind.rawValue }
            } ?? "no answer (\(asked.failure ?? "other"))"
            let seconds = String(format: "%.1f s", Double(asked.took.components.seconds) + Double(asked.took.components.attoseconds) / 1e18)
            run.note("    grant: which of the site's times the person is free for first, question \(place + 1) of at most \(Grant.mostTimesAsked): \(times.starts.count) times of \(times.minutes) min"
                     + (times.saysLength ? "" : ", a length neither the site nor the person gives") + " → \(outcome), \(seconds)")
        }
        guard asked.isEmpty else { return }
        run.note("    grant: a time the person is free for: the calendar wasn't asked, "
                 + (groups == 0 ? "as the run came to none of the site's times" : channel == nil ? "as no iPhone here can check the site's times: the person picks" : "as none of the site's times could be asked about: the person picks"))
    }
}
