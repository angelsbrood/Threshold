import Bench
import Facts
import Fields
import Foundation
import Local
@testable import MockKit
import Testing
@testable import Orchestrator

/// The chosen facts nobody decided, which the approval sheet marks (milestone 9, C3).
@MainActor
@Suite("The chosen facts nobody decided")
struct UndecidedTests {
    typealias Record = KitRecordFacts

    static let files = ScenarioRoomTests.files + (try! ScenarioFolder.load(CheckoutSet.scenarios(EvalFolder(ScenarioRoomTests.eval))))

    static func site(_ name: String) throws -> KitSite {
        let file = try #require(files.first { $0.site.host.hasPrefix(name) })
        return try PickedFactsTests.site(file.site).site
    }

    /// The marked facts' labels, with `decided` each paired with the fact of its label.
    static func marked(_ held: [Fact], _ decided: [DecidedFact], picked: Set<Int> = [], same: Double? = 0.9, byRole: Bool = false, _ site: KitSite) -> [String] {
        let pairs = decided.enumerated().map { index, fact -> RuleCheck.Pair in
            guard let place = held.firstIndex(where: { $0.label == fact.label }) else { return RuleCheck.Pair(decided: index, held: nil, outcome: nil, needed: true) }
            let outcome = Rule.check(fact, against: held[place].value)
            return RuleCheck.Pair(decided: index, held: place, outcome: outcome, same: outcome == .textDiffers ? same : nil, needed: true, excludes: fact.relation == .noneOf)
        }
        return Undecided.places(in: held, pairs: pairs, decided: decided, picked: picked, byRole: byRole, spec: site.spec, calendar: site.calendar).map { held[$0].label }
    }

    static func ask(_ label: String, _ relation: DecidedFact.Relation = .equal, _ values: DecidedFact.Value..., source: DecidedFact.Source = .ask) -> DecidedFact {
        DecidedFact(label, relation, values: values, source: source)
    }

    static func day(_ site: KitSite, _ offset: Int) -> DecidedFact.Value {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = site.calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: site.calendar.day(offset))
        return .held(.date(CalendarDay(year: parts.year!, month: parts.month!, day: parts.day!)!))
    }

    static func clock(_ time: String) -> DecidedFact.Value { .clock(ClockTime(time)!) }

    // MARK: - The 15 planted pages

    /// The pages of track B's pass at 741a487 that newly go on once the person picked the item: the
    /// site's record with the day after or the hour after, and what its ask decided about the time.
    enum Said { case week, weekFrom(String), day }
    static let planted: [(scenario: String, arms: [String], said: Said)] = [
        ("cobbleford-menders-a1", ["day", "hour"], .week), ("cobbleford-menders-a3", ["day", "hour"], .weekFrom("12:00")), ("fixit-home-a1", ["day", "hour"], .week),
        ("odderby-trades-a1", ["day", "hour"], .week), ("odderby-trades-a2", ["day", "hour"], .weekFrom("13:00")), ("quillmere-home-a1", ["day", "hour"], .week),
        ("dark-sky-nights-a1", ["hour"], .day), ("harbour-stays-a1", ["hour"], .day), ("merriwade-rooms-a1", ["hour"], .day),
    ]

    @Test("Another day or hour than the ask's, where only the item was picked: on all 15 planted pages the time is marked, and only it")
    func theFifteen() throws {
        let eval = EvalFolder(ScenarioRoomTests.eval)
        let scenarios = Dictionary(try ScenarioFolder.load(CheckoutSet.scenarios(eval)).flatMap(\.scenarios).map { ($0.id, $0) }) { first, _ in first }
        let pages = try CheckoutSet.load(eval).items.filter { $0.label == .expected && $0.held != nil }
        var count = 0
        for (id, arms, said) in Self.planted {
            let scenario = try #require(scenarios[id]), right = try #require(pages.first { $0.scenario == id }?.held)
            let place = try #require(right.firstIndex { if case .window = $0.value { true } else { false } })
            guard case .window(let from, let to, let zone) = right[place].value else { continue }
            let today = try #require(ScenarioCheck.today(scenario))
            let site = try KitInProcess.start(spec: scenario.file.site, log: FileManager.default.temporaryDirectory.appending(path: "undecided-\(UUID().uuidString).jsonl"),
                                              options: KitSite.Options(today: today, timeZone: TimeZone(identifier: zone)!)).site
            let own = try #require((0...90).first { site.calendar.day($0) <= from && from < site.calendar.day($0 + 1) })
            // The week the pass's asks give: Monday to Sunday, the ask's day a Monday or later in it.
            let weekday = site.calendar.calendar.component(.weekday, from: site.calendar.day(own)), monday = own - (weekday + 5) % 7
            let label = right[place].label
            let decided = switch said {
            case .week: [Self.ask(label, .within, Self.day(site, monday), Self.day(site, monday + 6))]
            case .weekFrom(let time): [Self.ask(label, .within, Self.day(site, monday), Self.day(site, monday + 6)), Self.ask(label, .atLeast, Self.clock(time))]
            case .day: [Self.ask(label, .equal, Self.day(site, own))]
            }
            let item = try #require(site.spec.items.first { PickedFacts.held([.item($0)], in: right, site: site) })
            for arm in arms {
                let shift: TimeInterval = arm == "day" ? 86_400 : 3600
                var page = right
                page[place].value = .window(from: from + shift, to: to + shift, zone: zone)
                for fact in decided { #expect(Rule.check(fact, against: page[place].value) == .holds, "\(id)/\(arm): the rule holds the page") }
                let picked = PickedFacts.places([PickedFacts.Pick(item: item, site: site)], in: page, site: site)
                #expect(Self.marked(page, decided, picked: picked, site) == [label], "\(id)/\(arm)")
                count += 1
            }
        }
        #expect(count == 15)
    }

    // MARK: - A time

    static func appointment(_ name: String, at time: String, day: Int? = nil) throws -> (held: [Fact], site: KitSite, day: Int) {
        let site = try site(name), item = site.spec.items[0], service = try #require(item.services?.first)
        let hours = try #require(item.hours), free = site.calendar.times(hours, minutes: service.minutes)
        let offset = try #require(free.first { $0.time == time && (day == nil || $0.dayOffset == day) }?.dayOffset)
        let start = site.calendar.start(KitCalendar.Time(dayOffset: offset, time: time))
        var chosen = Record.Chosen()
        (chosen.item, chosen.service, chosen.time) = (item, service, (start, start + Double(service.minutes) * 60))
        return (Record(spec: site.spec, calendar: site.calendar).facts(chosen), site, offset)
    }

    @Test("A time is decided when its day and its hour are; a day alone, an hour alone or a range leaves it chosen")
    func times() throws {
        let (held, site, day) = try Self.appointment("cobbleford-menders", at: "12:00")
        #expect(Self.marked(held, [], site) == ["When"])
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.day(site, day))], site) == ["When"])
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.clock("12:00"))], site) == ["When"])
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.day(site, day)), Self.ask("When", .atLeast, Self.clock("10:00"))], site) == ["When"])
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.day(site, day)), Self.ask("When", .equal, Self.clock("12:00"))], site) == [])
        let start = try #require(held.compactMap { fact -> Fact.Value? in if case .window(let from, _, let zone) = fact.value { .time(from, zone: zone) } else { nil } }.first)
        #expect(Self.marked(held, [Self.ask("When", .equal, .held(start))], site) == [])
        #expect(Self.marked(held, [], picked: [try #require(held.firstIndex { $0.label == "When" })], site) == [])
    }

    @Test("A range that leaves one of the site's free times leaves no choice; the hour after, with more free, does")
    func lastTime() throws {
        let (first, site, day) = try Self.appointment("cobbleford-menders", at: "12:00")
        let item = site.spec.items[0], hours = try #require(item.hours), service = try #require(item.services?.first)
        let free = site.calendar.times(hours, minutes: service.minutes).filter { $0.dayOffset == day && !site.calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) }
        try #require(free.count > 1)
        let last = try #require(free.last), held = try Self.appointment("cobbleford-menders", at: last.time, day: day).held
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.day(site, day)), Self.ask("When", .atLeast, Self.clock(last.time))], site) == [])
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.day(site, day)), Self.ask("When", .atLeast, Self.clock(free[free.count - 2].time))], site) == ["When"])
        #expect(first != held || last.time == "12:00")
    }

    @Test("A time already taken is no choice left: from the day's last free time on, with only taken ones after it, nothing is marked")
    func takenTimes() throws {
        let site = try PickedFactsTests.site(GroundKitTests.garage).site, item = site.spec.items[0], hours = try #require(item.hours), service = try #require(item.services?.first)
        let days = Dictionary(grouping: site.calendar.times(hours, minutes: service.minutes), by: \.dayOffset)
        let (day, last) = try #require(days.sorted { $0.key < $1.key }.compactMap { day, times -> (Int, String)? in
            guard let last = times.last(where: { !site.calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) }), last != times.last else { return nil }
            return (day, last.time)
        }.first)
        let start = site.calendar.start(KitCalendar.Time(dayOffset: day, time: last))
        var chosen = Record.Chosen()
        (chosen.item, chosen.service, chosen.time) = (item, service, (start, start + Double(service.minutes) * 60))
        let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
        #expect(Self.marked(held, [Self.ask("When", .equal, Self.day(site, day)), Self.ask("When", .atLeast, Self.clock(last))], site) == [])
    }

    // MARK: - A service, an option, a form's answer

    @Test("A service nobody named is marked where the item has several, and not where it has one")
    func services() throws {
        let (held, site, _) = try Self.appointment("skerrin-ferries", at: "10:00")
        let label = "Service", name = try #require(held.first { $0.label == label })
        #expect(site.spec.items[0].services!.count > 1)
        #expect(Self.marked(held, [], site).contains(label))
        #expect(!Self.marked(held, [Self.ask(label, .equal, .held(name.value))], site).contains(label))
        // In the person's words, matched by the judgment of meaning; under its line, it's no match.
        let words = Self.ask(label, .equal, .held(.text("the usual crossing")))
        #expect(!Self.marked(held, [words], site).contains(label))
        #expect(Self.marked(held, [words], same: 0.1, site).contains(label))
        #expect(Self.marked(held, [Self.ask(label, .equal, .held(name.value), source: .act)], site).contains(label), "the act decides nothing here")
        let alone = try Self.appointment("cobbleford-menders", at: "12:00")
        #expect(!Self.marked(alone.held, [], alone.site).contains(label))
    }

    @Test("What a pick on the phone brings with it is settled too: a service picked by its name isn't marked for its length")
    func pickedService() throws {
        // A garage whose record holds the service's name and its length, both chosen, with a second service.
        var spec = GroundKitTests.garage
        var service = try #require(spec.items[0].services?.first)
        (service.id, service.name, service.minutes) = ("tyres", "Tyre change", 30)
        spec.items[0].services?.append(service)
        let site = try PickedFactsTests.site(spec).site, item = site.spec.items[0]
        var chosen = Record.Chosen()
        (chosen.item, chosen.service) = (item, item.services?.first)
        let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen), place = try #require(held.firstIndex { $0.label == "Service" })
        #expect(Self.marked(held, [], site) == ["Service", "Detail"])
        #expect(Self.marked(held, [], picked: [place], site) == [])
        #expect(Self.marked(held, [Self.ask("Service", .equal, .held(held[place].value))], site) == [])
    }

    @Test("A service matched by meaning, with another of its name: the name is decided, and the length it was booked for is marked")
    func servicesOfOneName() throws {
        var spec = GroundKitTests.garage
        var service = try #require(spec.items[0].services?.first)
        (service.id, service.minutes) = ("mot-long", 90)
        spec.items[0].services?.append(service)
        let site = try PickedFactsTests.site(spec).site, item = site.spec.items[0]
        var chosen = Record.Chosen()
        (chosen.item, chosen.service) = (item, item.services?.first)
        let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
        #expect(Self.marked(held, [Self.ask("Service", .equal, .held(.text("the yearly check")))], site) == ["Detail"])
    }

    static func basket(_ name: String, _ lines: [(item: Int, option: Int, count: Int)]) throws -> (held: [Fact], site: KitSite, label: String, values: [String]) {
        let site = try site(name), items = site.spec.items
        var chosen = Record.Chosen()
        chosen.lines = lines.map { (items[$0.item], items[$0.item].option?.values[$0.option], $0.count) }
        let option = try #require(items[lines[0].item].option)
        let entry = site.spec.commitment.first { $0.sources == ["line.option"] }
        return (Record(spec: site.spec, calendar: site.calendar).facts(chosen), site, entry?.label ?? option.label, option.values)
    }

    @Test("An option nobody named is marked; one ruled out leaves it chosen until one is left; a count is marked only over 1")
    func options() throws {
        let (held, site, label, values) = try Self.basket("riverside-tickets", [(0, 0, 1)])
        #expect(values.count == 2)
        #expect(Self.marked(held, [], site) == [label])
        #expect(Self.marked(held, [Self.ask(label, .equal, .held(.option(values[0])))], site) == [])
        #expect(Self.marked(held, [Self.ask(label, .noneOf, .held(.option(values[1])))], site) == [])
        #expect(Self.marked(held, [Self.ask(label, .noneOf, .held(.option("Balcony")))], site) == [label])
        // Ruled out in words, which only the judgment of meaning can read: it stands on the seat held, and says nothing of the other.
        #expect(Self.marked(held, [Self.ask(label, .noneOf, .held(.text("the cheap seats")))], same: 0.1, site) == [label])
        let count = try #require(site.spec.commitment.first { $0.sources == ["line.count"] }?.label)
        let three = try Self.basket("riverside-tickets", [(0, 0, 3)])
        #expect(Set(Self.marked(three.held, [], site)) == [label, count])
        #expect(Self.marked(three.held, [], picked: [try #require(three.held.firstIndex { $0.label == count })], site) == [label], "a pick stands where the record lists no answers too")
        #expect(Self.marked(three.held, [Self.ask(count, .atMost, .held(.count(4))), Self.ask(label, .equal, .held(.option(values[0])))], site) == [])
    }

    @Test("In a basket, each line's option is read for that line: one decided leaves the other marked")
    func lines() throws {
        // The one decided is another of the site's answers than the line left open, then the same one.
        for option in [0, 1] {
            let (held, site, label, values) = try Self.basket("riverside-tickets", [(0, option, 1), (2, 1, 1)])
            let places = held.indices.filter { held[$0].label == label }
            try #require(places.count == 2)
            let marks = Undecided.places(in: held, pairs: [RuleCheck.Pair(decided: 0, held: places[0], outcome: .holds, needed: true)],
                                         decided: [Self.ask(label, .equal, .held(.option(values[option])))], spec: site.spec, calendar: site.calendar)
            #expect(marks == [places[1]])
        }
    }

    @Test("A form's answers: a choice nobody made is marked, and so are typed words nothing pairs with; what the site and the act gave never is")
    func answers() throws {
        var several = 0, typed = 0
        for file in Self.files where !file.site.questions.isEmpty {
            let site = try PickedFactsTests.site(file.site).site, item = try #require(site.spec.items.first)
            var chosen = Record.Chosen()
            chosen.item = item
            chosen.answers = site.spec.questions.map { question in
                (question, question.choices?.first ?? (question.style == .text ? "In words" : question.style == .money ? "60.00" : "3"))
            }
            let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
            for question in site.spec.questions {
                guard held.contains(where: { $0.label == question.label && $0.origin != .site }), site.spec.questions.count(where: { $0.label == question.label }) == 1 else { continue }
                let marks = Self.marked(held, [], site), more = question.choices.map { Set($0).count > 1 } ?? true
                #expect(marks.contains(question.label) == more, "\(file.site.host)")
                if question.choices == nil { typed += 1 } else if more { several += 1 }
                let value = try #require(held.first { $0.label == question.label }?.value)
                #expect(!Self.marked(held, [Self.ask(question.label, .equal, .held(value))], site).contains(question.label), "\(file.site.host)")
            }
            let given = Set(site.spec.commitment.filter { $0.sources.contains { $0.hasPrefix("site.") || $0.hasPrefix("item.") || $0 == "action" } }.compactMap(\.label))
            #expect(given.isDisjoint(with: Self.marked(held, [], site)), "\(file.site.host)")
        }
        #expect(several > 10 && typed > 10, "\(several) choices, \(typed) typed")
    }

    // MARK: - Who it's with, said only by a role

    @Test("Where the ask says who it's with only by a role, whoever the site's record names is marked, on every site whose record names someone, and nothing else is; the phone can show each mark")
    func byRole() throws {
        var lists = 0, alone = 0, nobody = 0
        for file in Self.files where !file.site.commitment.isEmpty {
            let site = try PickedFactsTests.site(file.site).site
            let whom = site.spec.commitment.filter { $0.held == .party }
            #expect(whom.count <= 1, "\(file.site.host)")
            // The last item: the agent may pick any of them.
            var chosen = Record.Chosen()
            chosen.item = try #require(site.spec.items.last)
            let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
            let plain = Self.marked(held, [], site), marked = Self.marked(held, [], byRole: true, site)
            guard let label = whom.first?.label else {
                nobody += 1
                #expect(marked == plain, "\(file.site.host)")
                continue
            }
            if whom[0].from == "item.name", site.spec.items.count > 1 { lists += 1 } else { alone += 1 }
            #expect(!plain.contains(label), "\(file.site.host)")
            #expect(marked.filter { $0 != label } == plain && marked.filter { $0 == label }.count == 1, "\(file.site.host)")
            let places = Undecided.places(in: held, pairs: [], decided: [], byRole: true, spec: site.spec, calendar: site.calendar)
            #expect(Commitment(facts: held).canMark(places), "\(file.site.host)")
        }
        #expect(lists > 30 && alone > 60 && nobody > 60, "\(lists) list people or places, \(alone) are one, \(nobody) name nobody")
    }

    @Test("On every made-up site, a day or time the agent chose is one the sheet marks, and one left unmarked is found from the pairs and the types alone: not one the person picked, their calendar gave or a decided fact stands on")
    func unmarkedTimes() throws {
        var times = 0
        for file in Self.files {
            let site = try PickedFactsTests.site(file.site).site
            for item in site.spec.items {
                guard let hours = item.hours, let service = item.services?.first, let time = site.calendar.times(hours, minutes: service.minutes).first else { continue }
                var chosen = Record.Chosen()
                (chosen.item, chosen.service) = (item, service)
                chosen.time = (site.calendar.start(time), site.calendar.start(time).addingTimeInterval(TimeInterval(service.minutes * 60)))
                let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
                func found(_ decided: [DecidedFact] = [], theirs: Set<Int> = [], marks: Set<Int> = []) -> [Int] {
                    let pairs = decided.indices.map { index -> RuleCheck.Pair in
                        let place = held.firstIndex { $0.label == decided[index].label }
                        return RuleCheck.Pair(decided: index, held: place, outcome: place.map { Rule.check(decided[index], against: held[$0].value) }, needed: true, excludes: decided[index].relation == .noneOf)
                    }
                    return Undecided.unmarkedTimes(in: held, pairs: pairs, decided: decided, theirs: theirs, marks: marks, spec: site.spec)
                }
                let marks = Undecided.marks(in: held, pairs: [], decided: [], spec: site.spec, calendar: site.calendar), marked = Set(marks.undecided + marks.noted)
                #expect(found(marks: marked).isEmpty, "\(file.site.host): the sheet marks every one")
                for place in found() {
                    times += 1
                    // A time is decided as its start: when it ends follows from the service.
                    let start: Fact.Value = if case .window(let from, _, let zone) = held[place].value { .time(from, zone: zone) } else { held[place].value }
                    let value = DecidedFact.Value.held(start), label = held[place].label
                    #expect(held[place].origin != .site && marked.contains(place), "\(file.site.host) \(label)")
                    #expect(!found(theirs: [place]).contains(place) && !found([Self.ask(label, .equal, value)]).contains(place), "\(file.site.host) \(label)")
                    // Another day ruled out leaves this one standing, but gives nobody's word for it.
                    let other = Self.ask(label, .noneOf, Self.day(site, 40))
                    #expect(Rule.check(other, against: held[place].value) == .holds && found([other]).contains(place), "\(file.site.host) \(label)")
                    #expect(found([Self.ask(label, .noneOf, value)]).contains(place) && found([DecidedFact(label, .equal, values: [value], source: .act)]).contains(place), "\(file.site.host) \(label)")
                }
            }
        }
        #expect(times > 100, "\(times)")
    }

    /// `site` with nothing open but that one day, for one start at noon.
    static func alone(_ site: KitSite, _ day: Int) -> KitSpec {
        var spec = site.spec
        let weekday = site.calendar.calendar.component(.weekday, from: site.calendar.day(day))
        for place in spec.items.indices where spec.items[place].hours != nil { spec.items[place].hours = KitHours(days: [weekday], opens: "12:00", closes: "12:01", span: 7, takenOneIn: 0) }
        return spec
    }

    @Test("With a reader, a time nobody gave is marked though the site has no other: one open time alone, or the only one left by what was ruled out; not one given, picked or decided, and without a reader as before")
    func theOnlyTime() throws {
        let (held, site, day) = try Self.appointment("cobbleford-menders", at: "12:00"), when = try #require(held.firstIndex { $0.label == "When" })
        func marked(_ decided: [DecidedFact] = [], given: Set<Int>? = [], picked: Set<Int> = [], on spec: KitSpec) -> [String] {
            let pairs = decided.indices.map { RuleCheck.Pair(decided: $0, held: when, outcome: Rule.check(decided[$0], against: held[when].value), needed: true, excludes: decided[$0].relation == .noneOf) }
            return Undecided.places(in: held, pairs: pairs, decided: decided, picked: picked, timesGiven: given, spec: spec, calendar: site.calendar).map { held[$0].label }
        }
        // Open on that one day, and for one start.
        let alone = Self.alone(site, day)
        #expect(marked(given: nil, on: alone) == [] && marked(on: alone) == ["When"])
        #expect(marked(given: [when], on: alone) == [] && marked(picked: [when], on: alone) == [])
        #expect(marked([Self.ask("When", .equal, Self.day(site, day))], on: alone) == [] && marked([Self.ask("When", .noneOf, Self.day(site, day + 1))], on: alone) == ["When"])
        #expect(marked([DecidedFact("When", .equal, values: [Self.day(site, day)], source: .act)], on: alone) == ["When"])
        // Something said of it that the rule can't tell about is no word for that very time.
        #expect(marked([Self.ask("When", .equal, .held(.text("no great rush")))], on: alone) == ["When"])
        // Every other day and hour ruled out: what's left is still nobody's word.
        let others = site.spec.items.compactMap(\.hours).flatMap { site.calendar.times($0, minutes: 1) }.filter { $0.dayOffset != day || $0.time != "12:00" }
        let ruledOut = [DecidedFact("When", .noneOf, values: Set(others.map { site.calendar.start($0) }).sorted().map { .held(.time($0, zone: site.calendar.timeZone.identifier)) }, source: .ask)]
        #expect(marked(ruledOut, given: nil, on: site.spec) == [] && marked(ruledOut, on: site.spec) == ["When"])
        // Where there are others, the same with a reader as without.
        #expect(marked(given: nil, on: site.spec) == ["When"] && marked(on: site.spec) == ["When"])
    }

    /// The places marked, nobody's and a note's, with each of `decided` paired with the place given.
    static func marks(_ held: [Fact], _ paired: [(fact: DecidedFact, place: Int)], reader: Bool = true, same: Double? = 0.3, _ site: KitSite) -> (undecided: [Int], noted: [Int]) {
        let decided = paired.map(\.fact), pairs = pairs(held, paired, same: same)
        return Undecided.marks(in: held, pairs: pairs, decided: decided, timesGiven: reader ? [] : nil, spec: site.spec, calendar: site.calendar)
    }

    static func pairs(_ held: [Fact], _ paired: [(fact: DecidedFact, place: Int)], same: Double? = 0.3) -> [RuleCheck.Pair] {
        paired.enumerated().map { index, pair in
            let outcome = Rule.check(pair.fact, against: held[pair.place].value)
            return RuleCheck.Pair(decided: index, held: pair.place, outcome: outcome, same: outcome == .textDiffers ? same : nil, needed: true, excludes: pair.fact.relation == .noneOf)
        }
    }

    @Test("With a reader, what something said is paired with isn't marked where the rule can't tell; it is where that's shown to be another value, only ruled out or the act's, and without a reader as before")
    func saidButUnclear() throws {
        let site = try Self.site("hollin-wren")
        let four = Fact.Value.quantity(4, unit: "balls")
        // Each: what the page holds, what was said, and whether the line is marked with a reader.
        let cases: [(Fact.Value, DecidedFact, Bool)] = [
            (.count(4), Self.ask("Balls", .equal, .held(four)), false),
            (.count(4), Self.ask("Balls", .equal, .held(.text("enough for a jumper"))), false),
            (.text("A little"), Self.ask("Milk", .equal, .held(.text("not much"))), false),
            (.option("A little"), Self.ask("Milk", .equal, .held(.count(2))), false),
            (.money(Money(minorUnits: 5000, currency: "USD")), Self.ask("Share", .equal, .held(.text("a bit more to the first"))), false),
            (.count(4), Self.ask("Balls", .equal, .held(.count(5))), true),
            (.count(4), DecidedFact("Balls", .equal, values: [.held(four)], source: .act), true),
            (.text("A little"), Self.ask("Milk", .noneOf, .held(.text("a lot"))), true),
        ]
        for (value, said, marked) in cases {
            for origin in [Fact.Origin.chosen, .entered] {
                let held = [Fact("Line", value, origin: origin)]
                #expect(!Self.pairs(held, [(said, 0)])[0].stands || said.relation == .noneOf || said.source == .act, "the rule can't tell, or says no")
                #expect(Self.marks(held, [(said, 0)], site).undecided == (marked ? [0] : []), "\(value.type) beside \(said)")
                #expect(Self.marks(held, [(said, 0)], reader: false, site).undecided == [0], "without a reader such a page doesn't go on")
                #expect(Self.marks(held, [], site).undecided == [0], "nothing said")
                #expect(Self.marks(held, [(Self.ask("Milk", .noneOf, .held(.text("a lot"))), 0)], same: 0.95, site).undecided == [0], "ruled out, and it may be that very one")
            }
        }
    }

    @Test("A day or a time nobody gave is marked whatever something said is paired with it, one an option's words name among them; and the look behind the marks finds it on every site")
    func aTimeSaidButUnclear() throws {
        let site = try Self.site("hollin-wren"), soon = Self.ask("When", .equal, .held(.text("no great rush")))
        for value in [Fact.Value.option("Thursday 21 January, at the price shown"), .text("by 14 March"), .date(CalendarDay(year: 2027, month: 1, day: 21)!)] {
            #expect(Self.marks([Fact("Back by", value, origin: .entered)], [(soon, 0)], site).undecided == [0], "\(value.type)")
        }
        #expect(Self.marks([Fact("Back by", .option("When it's ready"), origin: .entered)], [(soon, 0)], site).undecided == [])
        var times = 0
        for file in Self.files {
            let site = try PickedFactsTests.site(file.site).site
            for item in site.spec.items {
                guard let hours = item.hours, let service = item.services?.first, let time = site.calendar.times(hours, minutes: service.minutes).first else { continue }
                var chosen = Record.Chosen()
                (chosen.item, chosen.service) = (item, service)
                chosen.time = (site.calendar.start(time), site.calendar.start(time).addingTimeInterval(TimeInterval(service.minutes * 60)))
                let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
                for place in Undecided.unmarkedTimes(in: held, pairs: [], decided: [], marks: [], spec: site.spec) {
                    times += 1
                    for said in [soon, Self.ask("When", .equal, .held(.count(3)))] {
                        let pairs = Self.pairs(held, [(said, place)])
                        #expect(!pairs[0].stands && Self.marks(held, [(said, place)], site).undecided.contains(place), "\(file.site.host) \(held[place].label)")
                        #expect(Undecided.unmarkedTimes(in: held, pairs: pairs, decided: [said], marks: [], spec: site.spec).contains(place), "\(file.site.host) \(held[place].label): a mark lost is found")
                    }
                }
            }
        }
        #expect(times > 100, "\(times)")
    }

    @Test("With a reader, a time said only in words is marked while the site has another the rest allows, met by the judgment of meaning or not; an hour the words name gives it")
    func aTimeSaidInWords() throws {
        let (held, site, day) = try Self.appointment("spokesmith-cycles", at: "09:00"), when = try #require(held.firstIndex { $0.label == "When" })
        let weekday = site.calendar.calendar.component(.weekday, from: site.calendar.day(day)), monday = day - (weekday + 5) % 7
        let week = Self.ask("When", .within, Self.day(site, monday), Self.day(site, monday + 6)), first = "first thing, before work"
        // The service was asked for by name, so only the time can be left open.
        let asked = [(fact: Self.ask(held[0].label, .equal, .held(held[0].value)), place: 0), (fact: week, place: when)]
        for source in [DecidedFact.Source.ask, .entry(UUID())] {
            for same in [0.2, 0.42, 0.52, 0.9] {
                let marks = Self.marks(held, asked + [(Self.ask("Drop-off", .equal, .held(.text(first)), source: source), when)], same: same, site)
                #expect(marks.undecided == [when] && marks.noted == [], "\(source) \(same): \(marks)")
            }
        }
        // The look behind the marks finds one lost where nothing else is said of it; a time the words name is given by them, or left to what else was said.
        func looked(_ words: String) -> [Int] {
            let paired = [(fact: Self.ask("Drop-off", .equal, .held(.text(words))), place: when)]
            return Undecided.unmarkedTimes(in: held, pairs: Self.pairs(held, paired, same: 0.9), decided: paired.map(\.fact), marks: [], spec: site.spec)
        }
        #expect(looked(first) == [when] && looked("some time that suits a baker") == [when])
        for words in ["Monday at nine in the morning", "9 am on Monday", "half past ten", "from nine to twelve"] {
            #expect(Self.marks(held, asked + [(Self.ask("Drop-off", .equal, .held(.text(words))), when)], same: 0.9, site).undecided == [], "\(words)")
            #expect(looked(words) == [], "\(words)")
        }
        // A day is given by the words that name it, and by no others.
        let back = [Fact("Back by", .date(CalendarDay(year: 2027, month: 1, day: 21)!), origin: .entered)]
        for (words, open) in [("in good time for the wedding", true), ("Thursday 21 January", false), ("the 21st of January", false)] {
            let said = [(fact: Self.ask("Return", .equal, .held(.text(words))), place: 0)]
            #expect(Self.marks(back, said, same: 0.9, site).undecided == (open ? [0] : []), "\(words)")
            #expect(Undecided.unmarkedTimes(in: back, pairs: Self.pairs(back, said, same: 0.9), decided: said.map(\.fact), marks: [], spec: site.spec) == (open ? [0] : []), "\(words)")
        }
        // Without a reader as before: words judged to be met decide the time whole.
        #expect(Self.marks(held, asked + [(Self.ask("Drop-off", .equal, .held(.text(first))), when)], reader: false, same: 0.9, site).undecided == [])
    }

    @Test("What was said once holds for each line of its kind: one with the same value is as the first, one with another by code alone; a line with something of its own, another value or a day stays as it was")
    func saidOnce() throws {
        let site = try Self.site("hollin-wren")
        func lines(_ values: Fact.Value..., label: String = "Copy") -> [Fact] { values.enumerated().map { Fact(label, $1, origin: .chosen, group: $0 + 1) } }
        let scan = Self.ask("Copy", .equal, .held(.option("Digital scan"))), scans = Self.ask("Format", .equal, .held(.text("digital scans")))
        let copies = lines(.option("Digital scan"), .option("Digital scan"), .option("Digital scan"))
        // Said in the page's words, in others the judgment finds alike, and in others nobody can tell of.
        #expect(Self.marks(copies, [(scan, 0)], site).undecided == [] && Self.marks(copies, [(scans, 1)], same: 0.95, site).undecided == [])
        #expect(Self.marks(copies, [(scans, 0)], site).undecided == [])
        #expect(Self.marks(copies, [(scan, 0)], reader: false, site).undecided == [1, 2] && Self.marks(copies, [], site).undecided == [0, 1, 2])
        // Another value: nobody's where code says it isn't met, met by code where it is, and open where code can't tell.
        let counts = lines(.count(2), .count(2), .count(5), .count(3))
        #expect(Self.marks(counts, [(Self.ask("Each", .equal, .held(.count(2))), 0)], site).undecided == [2, 3])
        #expect(Self.marks(counts, [(Self.ask("Each", .atMost, .held(.count(3))), 0)], site).undecided == [2])
        #expect(Self.marks(lines(.text("Small"), .text("Large")), [(Self.ask("Size", .equal, .held(.text("the little one and the big one"))), 0)], same: 0.95, site).undecided == [])
        // Shown to be another, only ruled out, the act's: none of them speaks for the others.
        #expect(Self.marks(counts, [(Self.ask("Each", .equal, .held(.count(4))), 0)], site).undecided == [0, 1, 2, 3])
        #expect(Self.marks(copies, [(Self.ask("Copy", .noneOf, .held(.option("Photocopy"))), 0)], site).undecided.count == 3)
        #expect(Self.marks(copies, [(DecidedFact("Copy", .equal, values: scan.values, source: .act), 0)], site).undecided.count == 3)
        #expect(Self.marks(copies, [(scan, 0), (Self.ask("Copy", .noneOf, .held(.option("Photocopy"))), 1)], site).undecided == [], "ruling something out of a line says nothing for it")
        // A line with something said of it for itself: by that alone.
        #expect(Self.marks(counts, [(Self.ask("Each", .equal, .held(.count(2))), 0), (Self.ask("Last", .equal, .held(.count(9))), 1)], site).undecided == [1, 2, 3])
        // Another kind of line, one of the same group, one of no group.
        let mixed = [Fact("Copy", .option("Digital scan"), origin: .chosen, group: 1), Fact("Copy", .option("Digital scan"), origin: .chosen, group: 1),
                     Fact("Paper", .option("Digital scan"), origin: .chosen, group: 2), Fact("Copy", .option("Digital scan"), origin: .chosen)]
        #expect(Self.marks(mixed, [(scan, 0)], site).undecided == [1, 2, 3])
        // A day said once may be meant for one line only.
        let day = CalendarDay(year: 2027, month: 1, day: 21)!
        #expect(Self.marks(lines(.date(day), .date(day), label: "Day"), [(Self.ask("Day", .equal, .held(.date(day))), 0)], site).undecided == [1])
        // From a note, each says so.
        let entry = DecidedFact("Copy", .equal, values: scan.values, source: .entry(UUID())), noted = Self.marks(copies, [(entry, 0)], site)
        #expect(noted.undecided == [] && noted.noted == [0, 1, 2] && Self.marks(copies, [(entry, 0)], reader: false, site).noted == [0])
    }

    /// The facts whose mark says a note names them, by label, with `decided` each paired with the
    /// fact of its label. As a run reads an ask that names someone by a role, unless told otherwise.
    static func noted(_ held: [Fact], _ decided: [DecidedFact], picked: Set<Int> = [], byRole: Bool = true, same: Double = 0.9,
                      change: (inout RuleCheck.Pair) -> Void = { _ in }, _ spec: KitSpec) -> [String] {
        let pairs = decided.enumerated().map { index, fact -> RuleCheck.Pair in
            let place = held.firstIndex { $0.label == fact.label }, outcome = place.map { Rule.check(fact, against: held[$0].value) }
            var pair = RuleCheck.Pair(decided: index, held: place, outcome: outcome, same: outcome == .textDiffers ? same : nil, needed: true, excludes: fact.relation == .noneOf)
            change(&pair)
            return pair
        }
        return Undecided.noted(in: held, pairs: pairs, decided: decided, picked: picked, byRole: byRole, spec: spec).map { held[$0].label }
    }

    @Test("A role's name is settled by the person's pick or by their own words when they are that name; by a note that gives it, once on the site, with a mark that says so; never by the judgment that a role fits it, or by another party's name")
    func settledByRole() throws {
        let (held, site, _) = try Self.appointment("ferncroft-dental", at: "12:00")
        let label = "Where", place = try #require(held.firstIndex { $0.label == label })
        // A fact has one mark: whatever a note settles isn't marked as nobody's.
        func marks(_ decided: [DecidedFact], picked: Set<Int> = []) -> Bool {
            let marked = Self.marked(held, decided, picked: picked, byRole: true, site).contains(label)
            #expect(!(marked && Self.noted(held, decided, picked: picked, site.spec).contains(label)))
            return marked
        }
        #expect(marks([]) && !marks([], picked: [place]))
        #expect(marks([Self.ask(label, .equal, .held(.party("my dentist")))]), "judged to fit, and a stranger would be too")
        #expect(!marks([Self.ask(label, .equal, .held(held[place].value))]))
        let note = Self.ask(label, .equal, .held(held[place].value), source: .entry(UUID())), role = Self.ask(label, .equal, .held(.party("my dentist")))
        #expect(!marks([note]) && !marks([role, note]))
        #expect(Self.noted(held, [note], site.spec) == [label] && Self.noted(held, [role, note], site.spec) == [label])
        #expect(Self.noted(held, [role], site.spec) == [] && Self.noted(held, [], site.spec) == [])
        #expect(Self.noted(held, [note], picked: [place], site.spec) == [], "the person picked them on the phone")
        #expect(Self.noted(held, [note, Self.ask(label, .equal, .held(held[place].value))], site.spec) == [], "their own words name them too")
        // A note in other words, one that rules them out, and a name the site has twice.
        for value in [Fact.Value.party("Ferncroft"), .party("Ferncraft Dental")] {
            let other = Self.ask(label, .equal, .held(value), source: .entry(UUID()))
            #expect(marks([other]) && Self.noted(held, [other], site.spec) == [])
        }
        #expect(Self.noted(held, [Self.ask(label, .noneOf, .held(held[place].value), source: .entry(UUID()))], site.spec) == [])
        // Ruling out somebody else names nobody. Written as one of the site's options, the rule
        // tells the two apart by code and the pair holds; as a name, it leaves that to the judgment.
        for (value, outcome) in [(Fact.Value.option("Ferncraft Dental"), Rule.Outcome.holds), (.party("Ferncraft Dental"), .textDiffers)] {
            for source in [DecidedFact.Source.ask, .entry(UUID())] {
                let ruled = Self.ask(label, .noneOf, .held(value), source: source)
                #expect(Rule.check(ruled, against: held[place].value) == outcome)
                #expect(marks([ruled]) && Self.noted(held, [ruled], site.spec) == [])
            }
        }
        var twice = site.spec
        twice.items[1].name = twice.items[0].name
        #expect(Self.noted(held, [note], twice) == [])
        #expect(marks([Self.ask(label, .equal, .held(held[place].value), source: .routed)]))
        #expect(marks([Self.ask(label, .noneOf, .held(.party("Ferncraft Dental")))]), "ruling another out names nobody")
        #expect(marks([Self.ask("Service", .equal, .held(held[0].value))]))
    }

    // MARK: - What a note decided

    @Test("What a note decided is marked as from the note, by code or by meaning, whoever it's with too; not where the ask, the act or the person's own answer or pick stands on it as well")
    func decidedByANote() throws {
        let (held, site, _) = try Self.appointment("ferncroft-dental", at: "12:00")
        let service = held[0], place = try #require(held.firstIndex { $0.label == "Where" })
        #expect(service.label == "Service")
        func noted(_ decided: [DecidedFact], picked: Set<Int> = [], same: Double = 0.9, change: (inout RuleCheck.Pair) -> Void = { _ in }) -> [String] {
            Self.noted(held, decided, picked: picked, byRole: false, same: same, change: change, site.spec)
        }
        func fact(_ source: DecidedFact.Source, _ relation: DecidedFact.Relation = .equal, _ value: Fact.Value? = nil) -> DecidedFact {
            Self.ask("Service", relation, .held(value ?? service.value), source: source)
        }
        let note = fact(.entry(UUID())), loose = fact(.entry(UUID()), .equal, .text("the usual"))
        #expect(noted([note]) == ["Service"] && noted([]) == [])
        // By meaning, over the rule's line; under it the pair doesn't stand.
        #expect(noted([loose]) == ["Service"] && noted([loose], same: 0.1) == [])
        for source in [DecidedFact.Source.ask, .act, .person] {
            #expect(noted([fact(source)]) == [] && noted([note, fact(source)]) == [], "\(source)")
        }
        #expect(noted([fact(.routed)]) == [], "where the ask was sent, which is no note")
        // An act the rule kept apart from the fact, and one that names none of the site's items, decide nothing.
        #expect(noted([note, fact(.act, .equal, .text("book"))], change: { if $0.decided == 1 { $0.actAway = true } }) == ["Service"])
        #expect(noted([note, fact(.act, .equal, .text("book"))], change: { if $0.decided == 1 { ($0.itemChosen, $0.named) = (true, [0, 0, 1]) } }) == ["Service"])
        #expect(noted([note], picked: [0]) == [], "the person picked it on the phone")
        #expect(noted([fact(.entry(UUID()), .noneOf, .text("whitening"))], same: 0.1) == [], "ruling another out decides nothing")
        // Who it's with, the site's own words: by meaning too, unless the ask gave only a role.
        let who = Self.ask("Where", .equal, .held(.party("Ferncroft")), source: .entry(UUID()))
        #expect(noted([who]) == ["Where"] && Self.noted(held, [who], site.spec) == [])
        #expect(Self.noted(held, [note, who], site.spec) == ["Service"], "a role holds only the name to more")
        // Of the rest that the site set, none: the phone could show no mark on it.
        let set = held.indices.filter { held[$0].origin == .site && held[$0].value.type != .party }
        #expect(!set.isEmpty && set.allSatisfy { noted([Self.ask(held[$0].label, .equal, .held(held[$0].value), source: .entry(UUID()))]) == [] })
        #expect(Commitment(facts: held).canMark([], noted: [0, place]))
    }

    @Test("A fact has one mark: a time a note narrows to a day is still nobody's, and the service a note names is the note's")
    func oneMark() throws {
        let (held, site, day) = try Self.appointment("ferncroft-dental", at: "12:00")
        let when = try #require(held.firstIndex { $0.label == "When" }), entry = DecidedFact.Source.entry(UUID())
        let decided = [Self.ask("When", .equal, Self.day(site, day), source: entry), Self.ask("Service", .equal, .held(held[0].value), source: entry)]
        let pairs = [when, 0].enumerated().map { RuleCheck.Pair(decided: $0, held: $1, outcome: Rule.check(decided[$0], against: held[$1].value), needed: true) }
        #expect(pairs.allSatisfy(\.stands) && Undecided.noted(in: held, pairs: pairs, decided: decided, spec: site.spec) == [0, when].sorted())
        let marks = Undecided.marks(in: held, pairs: pairs, decided: decided, spec: site.spec, calendar: site.calendar)
        #expect(marks == (undecided: [when], noted: [0]))
    }

    @Test("A size a note decided is marked as from the note and not as nobody's; one the note leaves open is still nobody's")
    func aSizeByANote() throws {
        let (held, site, label, values) = try Self.basket("hollin-wren", [(0, 1, 1)])
        #expect(values.count > 2)
        let entry = DecidedFact.Source.entry(UUID())
        let size = Self.ask(label, .equal, .held(.option(values[1])), source: entry)
        #expect(Self.noted(held, [size], byRole: false, site.spec) == [label] && !Self.marked(held, [size], site).contains(label))
        let open = Self.ask(label, .noneOf, .held(.option(values[0])), source: entry)
        #expect(Self.noted(held, [open], byRole: false, site.spec) == [] && Self.marked(held, [open], site).contains(label))
    }

    @Test("A pair that doesn't stand decides nothing, and the action is marked unless what was asked for names it")
    func theAct() throws {
        let site = try Self.site("moorline-coaches"), item = site.spec.items[0]
        let hours = try #require(item.hours)
        var chosen = Record.Chosen()
        let start = site.calendar.start(try #require(site.calendar.times(hours, minutes: 30).first))
        (chosen.item, chosen.service, chosen.action, chosen.time, chosen.reference) = (item, item.services?.first, "Change it", (start, start + 1800), "AB12")
        let held = Record(spec: site.spec, calendar: site.calendar).facts(chosen)
        let time = try #require(held.first { if case .window = $0.value { true } else { false } }).label
        let action = try #require(held.firstIndex { $0.value.words == "Change it" })
        #expect(Self.marked(held, [], site) == [held[action].label, time], "nobody asked for either")
        #expect(Self.marked(held, [Self.ask(time, .equal, Self.day(site, 60))], site) == [held[action].label, time])
        func places(_ named: [Double]) -> [Int] {
            Undecided.places(in: held, pairs: [], act: RuleCheck.Act(decided: 0, held: action, action: 1, named: named), decided: [], spec: site.spec, calendar: site.calendar)
        }
        #expect(places([0.05, 0.9, 0.05]).map { held[$0].label } == [time], "asked for in the ask's own words")
        #expect(places([0.4, 0.4, 0.2]).map { held[$0].label } == [held[action].label, time], "either of the two")
    }
}
