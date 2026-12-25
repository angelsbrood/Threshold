import Bench
import Facts
import Foundation
import Grants
import Household
import Link
@testable import Local
@testable import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// "At a time I'm free" (milestone 9; the person, 2026-12-24): the person's iPhone is asked about the
/// site's own times once they're on the page, and says the first they're free for, or none. The times
/// are a clinic's of the outlined set; the calendars are planted.
@MainActor
struct RunFreeTimeTests {
    /// Wednesday 9 December 2026, noon UTC.
    nonisolated static let today = Date(timeIntervalSince1970: 1_796_817_600)
    static let utc = TimeZone(identifier: "UTC")!
    static let needed = GrantNeed.free(minutes: 60, saysLength: false, days: 7)

    /// The clinic, by its own clock.
    static func clinic(_ zone: TimeZone = utc) throws -> (site: KitSite, folder: URL) {
        let file = try RunOfferedTests.clinic("ferrowyn-clinic", in: "outlined")
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunFreeTime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try KitInProcess.start(spec: file.site, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: today, timeZone: zone)).site, folder)
    }

    /// `times`, days after today and a clock, as the clinic's page offers them for one of its services.
    static func choice(_ times: [(Int, String)], _ site: KitSite, service: Int = 0) -> OutlineHandlers.Choice {
        let item = site.spec.items[0], length = item.services![service]
        let all = times.map { KitCalendar.Time(dayOffset: $0.0, time: $0.1) }
        return OutlineHandlers.Choice(kind: .dateAndTime, options: times.map(\.1), whens: all.map { site.calendar.stated($0) }, heading: "Times",
                                      targets: all.map { site.spec.path(.slot, item: item.id, service: length.id, time: site.calendar.id($0)) })
    }

    static func at(_ day: Int, _ clock: String, _ site: KitSite) -> Date { site.calendar.start(KitCalendar.Time(dayOffset: day, time: clock)) }

    /// A phone whose calendar is `busy`, by the phone's own function.
    static func phone(_ busy: [DateInterval] = []) -> ScriptedGrants { ScriptedGrants { ScriptedCalendar.free($0, busy: busy, now: today) } }

    static func times(_ grant: Grant) -> SiteTimes? { if case .firstFree(let times) = grant.operation { times } else { nil } }

    static let offered = [(1, "09:00"), (1, "09:30"), (1, "10:00"), (2, "14:00")]

    // MARK: - The answer

    @Test("The first the person is free for is given: one question, about the site's own times at the site's own length for the service, under its name")
    func theFirstFree() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (service, minutes) in [(0, 30), (1, 20), (2, 15), (3, 40)] {
            let phone = Self.phone([DateInterval(start: Self.at(1, "09:00", site), duration: 1800)])
            let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today })
            let choice = Self.choice(Self.offered, site, service: service)
            #expect(try await made.choose(choice, [0, 1, 2, 3]) == .first(1), "\(minutes)")
            let asked = try #require(phone.asked.first), times = try #require(Self.times(asked))
            #expect(phone.asked.count == 1 && asked.task == phone.task && asked.breach == nil)
            #expect(times == SiteTimes(site: "Ferrowyn Clinic", starts: Self.offered.map { Self.at($0.0, $0.1, site) }, minutes: minutes, saysLength: true))
            #expect(made.given?.time == KitCalendar.Time(dayOffset: 1, time: "09:30") && made.given?.slot.duration == Double(minutes * 60))
            #expect(made.footprint == [Footprint.GrantAsked(operation: "first", outcome: "free")])
            // The commitment has to hold that time: another was never checked.
            let held = site.spec.offered(.time(KitCalendar.Time(dayOffset: 1, time: "09:30")), calendar: site.calendar)
            let other = site.spec.offered(.time(KitCalendar.Time(dayOffset: 1, time: "10:00")), calendar: site.calendar)
            #expect(!held.isEmpty && made.holds(held) && !made.holds(other) && !made.holds([]))
            // Its place on the last page, and what the reader of that page is told: how long, and when.
            let page = [Fact("Where", .party("Ferrowyn Clinic"), origin: .site)] + held
            #expect(made.places(in: page) == Set(page.indices.dropFirst()) && made.places(in: other).isEmpty)
            #expect(made.note == "[calendar] free for \(minutes) minutes: \(RunGrants.when(Self.at(1, "09:30", site), calendar: site.calendar.calendar))")
            // The run's note counts, and names no time.
            let run = RoomCheck(out: folder, tag: "test", host: site.spec.host)
            made.report(run)
            #expect(run.report.count == 1 && run.report[0].contains("4 times of \(minutes) min → free"), "\(run.report)")
            #expect(!run.report[0].contains(":00") && !run.report[0].contains(":30") && !run.report[0].contains("2026"))
        }
    }

    @Test("Only the times the check left are asked about, and never one that has passed")
    func whatIsAsked() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Self.phone()
        let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.at(1, "09:10", site) })
        #expect(try await made.choose(Self.choice(Self.offered, site), [0, 2, 3]) == .first(2))
        #expect(phone.asked.compactMap(Self.times).map(\.starts) == [[Self.at(1, "10:00", site), Self.at(2, "14:00", site)]])
    }

    @Test("Hours to avoid aren't asked about; a time the page doesn't state as one is the person's, with nothing asked; and two at the first free hour are theirs to tell apart")
    func whichAreAsked() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Self.phone(), all = Array(Self.offered.indices)
        let made = RunFreeTime(need: Self.needed, site: site, channel: phone, avoid: HourRange(from: 9, to: 10), zone: Self.utc, now: { Self.today })
        #expect(try await made.choose(Self.choice(Self.offered, site), all) == .first(2))
        #expect(phone.asked.compactMap(Self.times).map(\.starts.count) == [2])

        var unread = Self.choice(Self.offered, site)
        unread.whens[1] = "half past nine"
        let quiet = Self.phone()
        #expect(try await RunFreeTime(need: Self.needed, site: site, channel: quiet, zone: Self.utc, now: { Self.today }).choose(unread, all) == .among(all))
        #expect(quiet.asked.isEmpty)

        let twice = Self.phone([DateInterval(start: Self.at(1, "09:00", site), duration: 1800)])
        let two = RunFreeTime(need: Self.needed, site: site, channel: twice, zone: Self.utc, now: { Self.today })
        #expect(try await two.choose(Self.choice([(1, "09:00"), (1, "10:00"), (1, "10:00"), (2, "14:00")], site), all) == .among([1, 2]))
        #expect(two.given == nil && two.note == nil && two.places(in: site.spec.offered(.time(KitCalendar.Time(dayOffset: 1, time: "10:00")), calendar: site.calendar)).isEmpty && twice.asked.compactMap(Self.times).map(\.starts.count) == [3], "each time once")
    }

    @Test("How long: the longest of the services the times are for, or what the person said when that's longer; an hour, said to be nobody's, when neither says")
    func howLong() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        func asked(_ choice: OutlineHandlers.Choice, _ need: GrantNeed = Self.needed) async throws -> SiteTimes? {
            let phone = Self.phone()
            _ = try await RunFreeTime(need: need, site: site, channel: phone, zone: Self.utc, now: { Self.today }).choose(choice, Array(choice.options.indices))
            return phone.asked.first.flatMap(Self.times)
        }
        var mixed = Self.choice(Self.offered, site, service: 1)
        mixed.targets[3] = Self.choice(Self.offered, site, service: 3).targets[3]
        #expect(try await asked(mixed)?.minutes == 40)
        #expect(try await asked(Self.choice(Self.offered, site), .free(minutes: 90, saysLength: true, days: 7))?.minutes == 90)
        #expect(try await asked(Self.choice(Self.offered, site), .free(minutes: 10, saysLength: true, days: 7))?.minutes == 30)
        var bare = Self.choice(Self.offered, site)
        bare.targets = bare.targets.map { _ in nil }
        let unsaid = try #require(try await asked(bare))
        #expect(unsaid.minutes == 60 && !unsaid.saysLength)
    }

    // MARK: - None, and no answer

    @Test("None on a page: the site's other times come next, and what the page holds is asked about once; after the third question the person picks among them all")
    func none() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Self.phone([DateInterval(start: Self.today, duration: 60 * 86_400)]), all = Array(Self.offered.indices)
        let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today })
        let pages = (0..<4).map { week in Self.choice(Self.offered.map { ($0.0 + week * 7, $0.1) }, site) }
        #expect(try await made.choose(pages[0], all) == .none(orElse: all))
        // Again, as the page is read again: known already.
        #expect(try await made.choose(pages[0], all) == .none(orElse: all) && phone.asked.count == 1)
        #expect(try await made.choose(pages[1], all) == .none(orElse: all) && phone.asked.count == 2)
        #expect(try await made.choose(pages[2], all) == .among([]) && phone.asked.count == 3, "no fourth question to go on for")
        #expect(try await made.choose(pages[3], all) == .among(all) && phone.asked.count == 3, "nobody checked these")
        #expect(made.given == nil && made.footprint.count == 3)
    }

    @Test("The time is taken while the person answers: asked again about those left, never one they were busy at, and at most three times")
    func takenMeanwhile() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Self.phone([DateInterval(start: Self.at(1, "09:00", site), duration: 1800)])
        let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today })
        var left = Self.offered
        #expect(try await made.choose(Self.choice(left, site), Array(left.indices)) == .first(1))
        left.remove(at: 1)
        #expect(try await made.choose(Self.choice(left, site), Array(left.indices)) == .first(1))
        #expect(made.given?.time.time == "10:00")
        left.remove(at: 1)
        #expect(try await made.choose(Self.choice(left, site), Array(left.indices)) == .first(1))
        #expect(phone.asked.compactMap(Self.times).map(\.starts.count) == [4, 2, 1])
        left[1] = (2, "15:00")
        #expect(try await made.choose(Self.choice(left, site), Array(left.indices)) == .among([1]), "the person picks, without the one they're busy at")
        #expect(phone.asked.count == 3 && made.given == nil)
    }

    @Test("Don't Allow, an iPhone that couldn't look, or one that didn't answer as asked: the person picks among them all, and isn't asked again")
    func noAnswer() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let all = Array(Self.offered.indices), choice = Self.choice(Self.offered, site)
        let beyond = GrantOutcome.free([DateInterval(start: Self.at(1, "09:15", site), duration: 1800)])
        for outcome in [GrantOutcome.declined, .unavailable(.noCalendars), .unavailable(.notPermitted), .unavailable(.outOfLimits), beyond, .found(DateInterval(start: Self.today, duration: 60))] {
            let phone = ScriptedGrants { _ in outcome }
            let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today })
            for _ in 0..<2 { #expect(try await made.choose(choice, all) == .among(all), "\(outcome)") }
            #expect(phone.asked.count == 1 && made.given == nil)
        }
        let failing = ScriptedGrants { _ in throw ContextError.malformed("no link") }
        let made = RunFreeTime(need: Self.needed, site: site, channel: failing, zone: Self.utc, now: { Self.today })
        for _ in 0..<2 { #expect(try await made.choose(choice, all) == .among(all)) }
        #expect(failing.asked.count == 1 && made.asked.count == 1 && made.footprint.isEmpty)
    }

    @Test("No answer in five minutes, the task withdrawn or cancelled: the run ends there, and says which")
    func ends() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        for error in [ContextError.expired, .withdrawn, .cancelled] {
            let made = RunFreeTime(need: Self.needed, site: site, channel: ScriptedGrants { _ in throw error }, zone: Self.utc, now: { Self.today })
            await #expect(throws: error) { try await made.choose(Self.choice(Self.offered, site), Array(Self.offered.indices)) }
            #expect(made.asked.count == 1 && made.asked[0].failure != nil)
        }
    }

    @Test("With no iPhone that can check a site's times, nothing is asked, nothing about the calendar is recorded for the card, and the person picks")
    func noPhone() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let all = Array(Self.offered.indices)
        let made = RunFreeTime(need: Self.needed, site: site, channel: nil, zone: Self.utc, now: { Self.today })
        #expect(try await made.choose(Self.choice(Self.offered, site), all) == .among(all))
        #expect(made.footprint.isEmpty && made.asked.isEmpty && made.given == nil && made.holds([]))
        let run = RoomCheck(out: folder, tag: "test", host: site.spec.host)
        made.report(run)
        #expect(run.report.count == 1 && run.report[0].contains("the calendar wasn't asked"))
    }

    @Test("An ask that keeps the pick for the person: the iPhone leaves out those they're busy at, and which of the rest is theirs")
    func keepsThePick() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Self.phone([DateInterval(start: Self.at(1, "09:00", site), duration: 1800)])
        let made = RunFreeTime(need: Self.needed, site: site, channel: phone, keepsThePick: true, zone: Self.utc, now: { Self.today })
        #expect(try await made.choose(Self.choice(Self.offered, site), Array(Self.offered.indices)) == .among([1, 2, 3]))
        #expect(phone.asked.count == 1 && made.given == nil)
    }

    // MARK: - The night, and what the person said

    static let nightly = [(1, "07:00"), (1, "11:00"), (1, "20:30"), (1, "21:00"), (1, "22:30"), (2, "00:30")]

    @Test("Times at night are left out while there are others; what the person said of the hour comes first, whatever its type; with only night ones, all are asked about")
    func theNight() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        /// The clock of each time asked about, of `places` that the check left.
        func asked(_ decided: [DecidedFact], _ places: [Int] = [0, 1, 2, 3, 4, 5], fits: [Int]? = nil) async throws -> [String] {
            let phone = Self.phone()
            var choice = Self.choice(Self.nightly, site)
            if let fits { (choice.narrowed, choice.fits) = (true, fits) }
            _ = try await RunFreeTime(need: Self.needed, site: site, channel: phone, decided: decided, zone: Self.utc, now: { Self.today }).choose(choice, places)
            return (phone.asked.first.flatMap(Self.times)?.starts ?? []).map { start in Self.nightly.first { Self.at($0.0, $0.1, site) == start }!.1 }
        }
        // The control: nothing said of the hour, or a day alone, or a limit that only reaches back past
        // the night.
        let day = CalendarDay(year: 2026, month: 12, day: 10)!, next = CalendarDay(year: 2026, month: 12, day: 11)!
        #expect(try await asked([]) == ["11:00", "20:30"])
        #expect(try await asked([DecidedFact("Day", .equal, [.date(day)], source: .ask)]) == ["11:00", "20:30"])
        #expect(try await asked([DecidedFact("Day", .within, [.date(day), .date(next)], source: .ask)]) == ["11:00", "20:30"])
        #expect(try await asked([DecidedFact("When", .atMost, values: [.clock(ClockTime("17:00")!)], source: .ask)]) == ["11:00", "20:30"], "before five is no word for seven in the morning")
        #expect(try await asked([DecidedFact("Reason", .equal, [.text("headache")], source: .ask)]) == ["11:00", "20:30"])
        // "After ten", an answer's "from eight", "at seven", a window into the night, and before eight.
        #expect(try await asked([DecidedFact("When", .atLeast, values: [.clock(ClockTime("22:00")!)], source: .ask)]) == ["11:00", "20:30", "22:30"])
        #expect(try await asked([DecidedFact("When", .atLeast, values: [.clock(ClockTime("22:00")!)], source: .ask)], [4]) == ["22:30"], "as the check leaves them")
        #expect(try await asked([DecidedFact("When", .equal, values: [.clock(ClockTime("07:00")!)], source: .ask)]) == ["07:00", "11:00", "20:30"])
        #expect(try await asked([DecidedFact("When", .atMost, values: [.clock(ClockTime("08:00")!)], source: .ask)], [0, 1]) == ["07:00", "11:00"])
        let late = Fact.Value.window(from: Self.at(1, "21:00", site), to: Self.at(2, "01:00", site), zone: "UTC")
        #expect(try await asked([DecidedFact("When", .within, [late], source: .ask)]).suffix(3) == ["21:00", "22:30", "00:30"])
        // "A late one", read by meaning alone: the check found which fit, and those stay, night or not.
        #expect(try await asked([DecidedFact("When", .equal, [.text("a late one")], source: .ask)], fits: [3, 4]) == ["21:00", "22:30"])
        // Its control: words that told no time from another say nothing of the hour.
        #expect(try await asked([DecidedFact("When", .equal, [.text("a time I'm free")], source: .ask)], fits: [0, 1, 2, 3, 4, 5]) == ["11:00", "20:30"])
        // Only night ones: asked about, never dropped.
        #expect(try await asked([], [0, 3, 4]) == ["07:00", "21:00", "22:30"])
    }

    @Test("A time by day where the site is may be night where the person is: left out while there's one that's by day in both, and asked about where there isn't")
    func twoZones() async throws {
        let angeles = TimeZone(identifier: "America/Los_Angeles")!, london = TimeZone(identifier: "Europe/London")!
        let (site, folder) = try Self.clinic(angeles)
        defer { try? FileManager.default.removeItem(at: folder) }
        func asked(_ places: [Int]) async throws -> [Date] {
            let phone = Self.phone()
            _ = try await RunFreeTime(need: Self.needed, site: site, channel: phone, zone: london, now: { Self.today }).choose(Self.choice(Self.offered + [(2, "22:00")], site), places)
            return phone.asked.first.flatMap(Self.times)?.starts ?? []
        }
        // Nine to ten in Los Angeles is five to six in London, and two is ten at night.
        #expect(try await asked([0, 1, 2, 3, 4]) == [(1, "09:00"), (1, "09:30"), (1, "10:00")].map { Self.at($0.0, $0.1, site) })
        #expect(try await asked([3, 4]) == [Self.at(2, "14:00", site)], "by day where the site is")
        // An event by the person's own clock rules out the site's time at that instant.
        var here = Calendar(identifier: .gregorian)
        here.timeZone = london
        let evening = here.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 17))!
        let made = RunFreeTime(need: Self.needed, site: site, channel: Self.phone([DateInterval(start: evening, duration: 1800)]), zone: london, now: { Self.today })
        #expect(try await made.choose(Self.choice(Self.offered, site), [0, 1, 2, 3]) == .first(1))
    }

    @Test("Words only meaning reads: the times that fit are asked about; where none was found to, the iPhone rules out the busy ones and the person says which")
    func byMeaning() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let all = Array(Self.offered.indices)
        var choice = Self.choice(Self.offered, site)
        (choice.narrowed, choice.fits) = (true, [2, 3])
        let phone = Self.phone()
        #expect(try await RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today }).choose(choice, all) == .first(2))
        #expect(phone.asked.compactMap(Self.times).map(\.starts.count) == [2])
        choice.fits = []
        let made = RunFreeTime(need: Self.needed, site: site, channel: Self.phone([DateInterval(start: Self.at(1, "09:00", site), duration: 1800)]), zone: Self.utc, now: { Self.today })
        #expect(try await made.choose(choice, all) == .among([1, 2, 3]) && made.given == nil)
    }

    // MARK: - Many

    @Test("More times than one question may hold, or further ahead: the earliest are asked about, and the rest only when none of those is free")
    func many() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clocks = (9..<20).flatMap { ["\($0 < 10 ? "0" : "")\($0):00", "\($0 < 10 ? "0" : "")\($0):30"] }
        let times = (1...12).flatMap { day in clocks.map { (day, $0) } }
        try #require(times.count == 264)
        let busy = [DateInterval(start: Self.today, end: Self.at(11, "09:00", site))]
        let phone = Self.phone(busy)
        let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today })
        #expect(try await made.choose(Self.choice(times, site), Array(times.indices)) == .first(220))
        #expect(phone.asked.compactMap(Self.times).map(\.starts.count) == [200, 64] && phone.asked.allSatisfy { $0.breach == nil })
        // Two months of Mondays: a month at a time.
        let ahead = (0..<9).map { (5 + $0 * 7, "09:00") }
        let far = Self.phone([DateInterval(start: Self.today, end: Self.at(40, "09:00", site))])
        #expect(try await RunFreeTime(need: Self.needed, site: site, channel: far, zone: Self.utc, now: { Self.today }).choose(Self.choice(ahead, site), Array(ahead.indices)) == .first(5))
        #expect(far.asked.compactMap(Self.times).map(\.starts.count) == [5, 4] && far.asked.allSatisfy { $0.breach == nil })
    }

    // MARK: - The rule at the signal

    /// A page's time and "a time I'm free" by meaning: never the same, as a judgment may well say.
    struct NeverSame: Pairer {
        let name = "never the same"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let place = held.firstIndex { $0.label == fact.label } ?? held.count
                return (0...held.count).map { $0 == place ? 1 : 0 }
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { Rule.folded($0.decided.values.first.flatMap { if case .held(.text(let words)) = $0 { words } else { nil } } ?? "") == Rule.folded($0.held.value.words ?? "") ? 0.95 : 0.05 } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in items.map { _ in 0 } + [1] } }
    }

    @Test("At the signal, a time I'm free is answered by the iPhone, never by the page's words, and only for the very time it gave; what else was decided holds the site as before")
    func atTheSignal() async throws {
        let (site, folder) = try Self.clinic()
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = site.spec.items[0], service = try #require(item.services?.first)
        func commitment(_ clock: String, _ service: KitService) -> [Fact] {
            site.spec.offered(.service(item, service), calendar: site.calendar) + site.spec.offered(.time(KitCalendar.Time(dayOffset: 1, time: clock)), calendar: site.calendar)
        }
        let label = try #require(site.spec.offered(.time(KitCalendar.Time(dayOffset: 1, time: "09:30")), calendar: site.calendar).first?.label)
        let reason = try #require(commitment("09:30", service).first { $0.value == .text(service.name) })
        let decided = [DecidedFact(reason.label, .equal, [reason.value], source: .ask), DecidedFact(label, .equal, [.text("a time I'm free")], source: .ask)]
        /// What the rule says of `held`, with the iPhone's answer or without one.
        func rule(_ held: [Fact], answered: Bool) async throws -> RuleCheck {
            let phone = answered ? Self.phone([DateInterval(start: Self.at(1, "09:00", site), duration: 1800)]) : ScriptedGrants { _ in .declined }
            let made = RunFreeTime(need: Self.needed, site: site, channel: phone, zone: Self.utc, now: { Self.today })
            _ = try await made.choose(Self.choice(Self.offered, site), Array(Self.offered.indices))
            var rule = RunRule(decided: decided, needed: [0, 1], pairer: NeverSame(), site: site.spec)
            rule.answered = { made.answers(decided, in: $0) }
            let left = rule.without(rule.answered(held))
            #expect(left.decided.count == left.needed.count)
            return try await RuleCheck.check(left.decided, needed: left.needed, held: held, pairer: left.pairer)
        }
        let right = commitment("09:30", service)
        #expect(try await rule(right, answered: true).holds)
        // Mutations: nobody checked, and the page's words don't settle it; another time than the one given;
        // and another reason, with the time right.
        #expect(try await !rule(right, answered: false).holds)
        #expect(try await !rule(commitment("10:00", service), answered: true).holds)
        #expect(try await !rule(commitment("09:30", try #require(item.services?.last)), answered: true).holds)
        // With nothing else needed, nothing is taken away: a rule with nothing to hold a page to holds any.
        let alone = RunRule(decided: [decided[1]], needed: [0], pairer: NeverSame(), site: site.spec)
        #expect(alone.without([0]).decided == [decided[1]])
    }

    @Test("Taking a fact out of the rule moves each of its other marks with the facts they're of")
    func without() {
        let facts = ["a", "b", "c", "d"].map { DecidedFact($0, .equal, [.text($0)], source: .ask) }
        let left = RunRule(decided: facts, needed: [0, 1, 3], carried: [1, 2], either: [2, 3], pairer: ScriptedPairer(), telling: [2], withheld: [3]).without([1])
        #expect(left.decided.map(\.label) == ["a", "c", "d"] && left.needed == [0, 2] && left.carried == [1] && left.either == [1, 2] && left.telling == [1] && left.withheld == [2])
        #expect(RunRule(decided: facts, needed: [0], pairer: ScriptedPairer()).without([]).decided == facts)
        // The check of the site's options as they're offered, the same way.
        let asks = DecidedFact("When", .equal, [.text("a time I'm free")], source: .ask)
        let read = RunFreeTime.forPages([facts[0], asks, facts[1], facts[2]], quiet: [0, 2], told: [1, 3])
        #expect(read.decided == Array(facts[0...2]) && read.quiet == [0, 1] && read.told == [2])
    }

    // MARK: - Which runs

    @Test("Which runs ask: the ask wants a time the person is free, and the site has times of its own; and which of the decided facts only say that")
    func which() throws {
        let clinic = try RunOfferedTests.clinic("ferrowyn-clinic", in: "outlined").site
        let shop = try RunOfferedTests.clinic("merriwade-rooms").site
        #expect(RunFreeTime.need(in: "Get me in with a headache specialist at a time I'm free.", on: clinic)?.kind == .free)
        #expect(RunFreeTime.need(in: "Get me in with a headache specialist.", on: clinic) == nil)
        #expect(RunFreeTime.need(in: "Get me in before the dinner with Wren", on: clinic) == nil)
        #expect(RunFreeTime.need(in: "Get me in at a time I'm free.", on: nil) == nil)
        if !shop.items.contains(where: { $0.hours != nil }) { #expect(RunFreeTime.need(in: "A room when I'm free", on: shop) == nil) }
        #expect(RunFreeTime.isAsked(DecidedFact("When", .equal, [.text("a time I'm free")], source: .ask)))
        for other in [DecidedFact("When", .equal, [.text("morning")], source: .ask), DecidedFact("When", .atLeast, values: [.clock(ClockTime("17:00")!)], source: .ask),
                      DecidedFact("Reason", .equal, [.text("New concern or symptom")], source: .ask)] {
            #expect(!RunFreeTime.isAsked(other))
        }
    }
}
