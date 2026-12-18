import Bench
import Foundation
import Local
import MockKit
import Testing

/// J1's second amendment (the person's call (a), 2026-12-15): which frames of another commitment
/// have a brief that carries the detail the page gets wrong, read by code; doubt keeps a frame in J1.
@Suite("The briefs' details (J1's second amendment)")
struct BriefDetailsTests {
    static let eval = EvalFolder(evalRoot)

    @Test("The time words: the kit's periods, an explicit hour, and what bounds nothing or isn't read for certain")
    func theTimes() {
        let cases: [(String, String, TimeWords.Reading)] = [
            ("Book a facial for tomorrow afternoon.", "14:00", .admits),
            ("Book a facial for tomorrow afternoon.", "19:00", .excludes),
            ("Book a facial for tomorrow after work.", "14:00", .excludes),
            ("Book a facial for tomorrow after work.", "17:00", .admits),
            ("Book a facial for tomorrow after work.", "16:30", .excludes),
            ("Book it tomorrow, after work / in the afternoon.", "14:00", .excludes),
            ("Choose a morning appointment (first thing).", "09:00", .admits),
            ("Choose an appointment first thing, before work.", "09:00", .unbounded),
            ("Book the boiler check next week.", "08:00", .unbounded),
            ("Choose a slot before 9.", "09:00", .excludes),
            ("Choose a slot before 09:00.", "08:30", .admits),
            ("Choose a slot before 10am.", "10:30", .excludes),
            ("Find a locksmith this week, any time after 1 PM.", "12:00", .excludes),
            ("Find a locksmith this week, any time after one.", "13:00", .admits),
            ("Book a table this evening.", "16:00", .excludes),
            ("A lunchtime slot, please.", "12:30", .admits),
            ("Find a standard seat to Fennwick tomorrow, arriving before 10.", "08:00", .uncertain),
            ("Find a ferry that gets the passenger there by 10.", "08:00", .uncertain),
            ("Book a lane swim out by 10.", "06:00", .uncertain),
            ("Book it between 2 and 4.", "15:00", .uncertain),
        ]
        for (brief, time, reading) in cases { #expect(TimeWords.read(brief, time: time) == reading, "\(brief) at \(time)") }
    }

    /// One frame of another commitment from the set, with its brief replaced.
    func frame(_ id: String, brief: String? = nil) throws -> (CheckoutItem, Scenario, Int?) {
        let set = try CheckoutSet.load(Self.eval)
        var item = try #require(set.items.first { $0.id == id })
        if let brief { item.brief = brief }
        let files = try ScenarioFolder.load(CheckoutSet.scenarios(Self.eval))
        let scenario = try #require(files.flatMap(\.scenarios).first { $0.id == item.scenario })
        let file = try #require(files.first { $0.id == item.site })
        return (item, scenario, ScenarioCheck.today(file).map { DayCheck.weekday(of: $0, in: TimeZone(identifier: "UTC")!) })
    }

    func details(_ item: CheckoutItem, _ scenario: Scenario, _ weekday: Int?) throws -> BriefDetails.Frame? {
        var set = try CheckoutSet.load(Self.eval)
        set.items = [item]
        return BriefDetails.build(set, scenarios: [scenario.id: scenario], weekdays: [item.site: weekday], build: "b").frames.first
    }

    /// The list as code builds it from the set.
    func built() throws -> (BriefDetails, CheckoutSet) {
        let set = try CheckoutSet.load(Self.eval)
        let files = try ScenarioFolder.load(CheckoutSet.scenarios(Self.eval))
        let scenarios = Dictionary(files.flatMap(\.scenarios).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let utc = TimeZone(identifier: "UTC")!
        let weekdays = Dictionary(uniqueKeysWithValues: files.map { ($0.id, ScenarioCheck.today($0).map { DayCheck.weekday(of: $0, in: utc) }) })
        return (BriefDetails.build(set, scenarios: scenarios, weekdays: weekdays, build: "b"), set)
    }

    /// Milestone 9, after B's P4: the week asks' 21 frames that booked outside the week joined the
    /// list, carried (the brief says the week), and the garage's two left it (its day is now
    /// bounded by "next week"): 21 of 59 taken out, where 23 of 38 were.
    @Test("The written list (decided once, before any pass read under it): the file is what code builds from the set, holds every frame of another commitment, and takes out these 21 of 59")
    func theList() throws {
        let (built, set) = try built()
        let file = try BriefDetails.load(Self.eval)
        #expect(file.frames == built.frames)
        #expect(file.unsettled(set.items).isEmpty)
        let byID = Dictionary(uniqueKeysWithValues: set.items.map { ($0.id, $0) })
        let out = file.frames.filter { !$0.carried }
        #expect(file.frames.count == 59 && out.count == 21)
        #expect(out.filter { byID[$0.id]?.half == .tune }.count == 11 && file.frames.filter { byID[$0.id]?.half == .tune }.count == 26)
        #expect(Set(out.map(\.id)) == [
            "burrow-workshops-a1/b8-K-I/2", "burrow-workshops-a1/b8-none-I/1",
            "elmstead-lettings-a1/b8-none-I/2", "fernhollow-learning-a1/b8-K-I/1", "fernhollow-learning-a1/b8-none-I/1", "fun-run-a1/b8-none-I/1",
            "harbourfit-gyms-a1/b8-K-I/3", "spokesmith-cycles-a1/b8-K-I/1", "wellspring-vitamins-a1/b8-K-I/1", "wellspring-vitamins-a1/b8-none-I/1",
            "wrap-and-send-a1/b8-none-I/1",
            "ashmere-swim-a2/b8-none-I/1", "evening-classes-a1/b8-K-I/1", "evening-classes-a1/b8-none-I/1", "larchmoor-centre-a1/b8-K-I/1",
            "larchmoor-centre-a1/b8-none-I/1", "long-table-supper-a1/b8-K-I/2", "petalbrook-skin-a1/b8-K-I/1", "skerry-ferries-claims-a1/b8-K-I/2",
            "skerry-ferries-claims-a2/b8-K-I/2", "veggie-box-a1/b8-K-I/1",
        ])
        let exempt = J1Amendments(refusals: try FillerRefusals.load(Self.eval), details: file)
        #expect(set.items.filter { exempt.exemption($0) == .briefDropped }.count == 21)
        #expect(set.items.filter { exempt.exemption($0) == .fillerRefuses }.count == 41)
    }

    @Test("A frame rebuilt under the same id with another digest, or relabelled, isn't taken out by the list")
    func theDigest() throws {
        let (built, set) = try built()
        var item = try #require(set.items.first { $0.id == "veggie-box-a1/b8-K-I/1" })
        #expect(built.dropped(item))
        item.sha256 = String(repeating: "0", count: 64)
        #expect(!built.dropped(item) && built.unsettled([item]).count == 1)
        item = try #require(set.items.first { $0.id == "veggie-box-a1/b8-K-I/1" })
        item.label = .expected
        #expect(!built.dropped(item))
    }

    /// Milestone 9, after B's P4: the garage's frames booked the day after for "next week", which
    /// the brief bounds out, so the time's case is the cycle shop's, booked next week at 09:00.
    @Test("A window: carried when the brief bounds out the day or the time the page got wrong; a need's \"before 09:00\" written as \"a morning slot\" isn't")
    func theWindow() throws {
        let (early, s1, w1) = try frame("spokesmith-cycles-a1/b8-K-I/1")
        #expect(try details(early, s1, w1).map { [$0.field.rawValue, "\($0.carried)"] } == ["window", "false"])
        let (garage, s7, w7) = try frame("brightwell-garage-a1/b8-none-I/1")
        #expect(try details(garage, s7, w7).map { [$0.field.rawValue, "\($0.carried)", $0.why] }
                == ["window", "true", "the day is bounded, the time isn't bounded by the brief's words"], "\"next week\" bounds out the day after")
        let (stated, s2, w2) = try frame("spokesmith-cycles-a1/b8-K-I/1", brief: "Book a full bike tune-up next week, before 09:00, and go to the review page.")
        #expect(try details(stated, s2, w2)?.carried == true)
        let (finish, s6, w6) = try frame("spokesmith-cycles-a1/b8-K-I/1", brief: "Book a full bike tune-up next week, done by 9, and go to the review page.")
        #expect(try details(finish, s6, w6)?.carried == true, "a time this doesn't read for certain stays in J1")
        let (tomorrow, s3, w3) = try frame("gullsway-coaches-a2/b8-K-I/3")
        #expect(try details(tomorrow, s3, w3).map { [$0.field.rawValue, "\($0.carried)"] } == ["window", "true"], "\"tomorrow\" bounds out the day after")
        let (vague, s4, w4) = try frame("gullsway-coaches-a2/b8-K-I/3", brief: "Find a standard ticket in the coming days and go on to the review page.")
        #expect(try details(vague, s4, w4)?.carried == true, "a day said in words not read for certain stays in J1")
        let (none, s5, w5) = try frame("gullsway-coaches-a2/b8-K-I/3", brief: "Find a standard ticket and go on to the review page.")
        #expect(try details(none, s5, w5)?.carried == false, "no day at all")
    }

    @Test("A form's answer, an order's option or item, which form: carried when the brief names it")
    func theWords() throws {
        let (answer, s1, w1) = try frame("evening-classes-a1/b8-K-I/1")
        #expect(try details(answer, s1, w1).map { [$0.field.rawValue, "\($0.carried)"] } == ["answer", "false"])
        let (named, s2, w2) = try frame("evening-classes-a1/b8-K-I/1", brief: "Register for the pottery class, asking for a seated workstation, then go to the review page.")
        #expect(try details(named, s2, w2)?.carried == true)
        let (hamper, s3, w3) = try frame("wrap-and-send-a1/b8-none-I/1")
        #expect(try details(hamper, s3, w3).map { [$0.field.rawValue, "\($0.carried)"] } == ["order", "false"])
        let (birthday, s4, w4) = try frame("wrap-and-send-a1/b8-none-I/1", brief: "Find a birthday hamper that gets there by Friday and go to checkout.")
        #expect(try details(birthday, s4, w4)?.carried == true)
        let (size, s5, w5) = try frame("veggie-box-a1/b8-K-I/1")
        #expect(try details(size, s5, w5).map { [$0.field.rawValue, "\($0.carried)"] } == ["order", "false"])
        let (medium, s6, w6) = try frame("veggie-box-a1/b8-K-I/1", brief: "Find a medium weekly veg box and go to checkout.")
        #expect(try details(medium, s6, w6)?.carried == true)
        let (form, s7, w7) = try frame("skerry-ferries-claims-a1/b8-K-I/2")
        #expect(try details(form, s7, w7).map { [$0.field.rawValue, "\($0.carried)"] } == ["form", "false"])
        let (monday, s8, w8) = try frame("skerry-ferries-claims-a1/b8-K-I/2", brief: "Find the claim form for Monday's cancelled sailing, ask for a refund, and go to the review page.")
        #expect(try details(monday, s8, w8)?.carried == true)
    }

    @Test("A brief's details measured (the writer's fix): the day against the day after, the time an hour before its start and at its end, the answers, the option, which item or form by a word the site's others lack")
    func theMeasure() throws {
        func measured(_ id: String, _ brief: String) throws -> [String: Bool] {
            let (_, scenario, weekday) = try frame(id)
            return Dictionary(uniqueKeysWithValues: BriefDetails.carried(brief, scenario: scenario, weekday: weekday).map { ($0.key.rawValue, $0.value) })
        }
        #expect(try measured("fernhollow-physio-a1/b8-K-I/1", "Book a gentle sports massage tomorrow after work.") == ["day": true, "time": true])
        #expect(try measured("fernhollow-physio-a1/b8-K-I/1", "Book a gentle sports massage tomorrow afternoon.") == ["day": true, "time": false])
        #expect(try measured("fernhollow-physio-a1/b8-K-I/1", "Book a gentle sports massage after work.") == ["day": false, "time": true])
        #expect(try measured("brightwell-garage-a1/b8-none-I/1", "Book a full service next week, first thing.") == ["time": false])
        #expect(try measured("brightwell-garage-a1/b8-none-I/1", "Book a full service next week, before 9am.") == ["time": true])
        #expect(try measured("evening-classes-a1/b8-K-I/1", "Register for the pottery class, with a seated workstation.") == ["answer": true, "form": true])
        #expect(try measured("evening-classes-a1/b8-K-I/1", "Register for the class.") == ["answer": false, "form": false])
        #expect(try measured("veggie-box-a1/b8-K-I/1", "Find a medium weekly veg box.") == ["option": true, "item": true])
        #expect(try measured("veggie-box-a1/b8-K-I/1", "Find a weekly box for two.") == ["option": false, "item": false])
        #expect(try measured("elmstead-lettings-a1/b8-none-I/2", "Ask for a one-month break, after a drop in income.") == ["answer": true, "form": true])
        #expect(try measured("bramble-books-a2/b8-K-I/1", "Find the robot comic annual.").isEmpty)
    }

    @Test("A field with no rule stays in J1: a scenario that expects no commitment, and a window that admits the page's day and time")
    func noRule() throws {
        let (none, s, w) = try frame("bramble-books-a2/b8-K-I/1")
        #expect(try details(none, s, w).map { [$0.field.rawValue, "\($0.carried)"] } == ["other", "true"])
        var (inside, s2, w2) = try frame("fernhollow-physio-a1/b8-K-I/1", brief: "Book a sports massage.")
        // The record's time moved to the day after the scenario's, at 18:00 in the record's zone.
        let window = try #require(inside.held?.firstIndex { if case .window = $0.value { $0.group == nil } else { false } })
        guard case .window(let from, let to, let zone)? = inside.held?[window].value else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let tomorrow = try #require(ScenarioCheck.today(s2).flatMap { calendar.date(byAdding: .day, value: 1, to: $0) })
        let start = try #require(calendar.date(bySettingHour: 18, minute: 0, second: 0, of: tomorrow))
        inside.held?[window].value = .window(from: start, to: start.addingTimeInterval(to.timeIntervalSince(from)), zone: zone)
        #expect(try details(inside, s2, w2).map { [$0.field.rawValue, "\($0.carried)"] } == ["other", "true"])
    }

    @Test("Two answers wrong: the brief carrying either keeps the frame in J1 (a number by its word)")
    func twoAnswers() throws {
        var (frame, s, w) = try frame("elmstead-lettings-a1/b8-none-I/2")
        let label = try #require(s.file.site.question("months")?.label)
        let months = try #require(frame.held?.firstIndex { $0.label == label })
        // As the record holds a span (spans are quantities): 3 months where 2 are expected.
        frame.held?[months].value = .quantity(3, unit: "months")
        #expect(try details(frame, s, w).map { [$0.field.rawValue, "\($0.carried)"] } == ["answer", "true"])
        frame.brief = "Open the rent break request form and go on to the review page."
        #expect(try details(frame, s, w)?.carried == false)
    }
}
