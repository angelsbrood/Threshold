import Foundation
@testable import Grants
import Testing

/// Milestone 6, grants item 1: the grant as written down. Its Always limits as `breach` checks
/// them, what an answer may say (`admits`), and the shapes on the wire, pinned so a field added
/// to either fails here.
struct GrantTests {
    static let task = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
    static let id = UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let fortnight = DateInterval(start: start, duration: 14 * 86_400)

    static func body(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    // MARK: - The limits

    /// Three of a site's times, half an hour each, inside the fortnight.
    static let times = SiteTimes(site: "Ferrowyn Clinic", starts: [9, 10, 34].map { start.addingTimeInterval(86_400 + $0 * 3600) }, minutes: 30)

    @Test("A find grant reads titles and times and gives back one date; one about a site's times reads times alone")
    func theTwoOperations() {
        let find = Grant.findEvent(about: "the dinner with Wren", in: Self.fortnight, task: Self.task)
        #expect(find.reads == [.title, .time])
        #expect(find.givesBack == .oneDate)
        #expect(find.lasts == .thisTask)
        #expect(find.source == .calendar)
        #expect(find.breach == nil)
        let free = Grant.firstFree(of: Self.times, task: Self.task)
        #expect(free.reads == [.time])
        #expect(free.givesBack == .firstFree)
        #expect(free.window == DateInterval(start: Self.times.starts[0], end: Self.times.starts[2].addingTimeInterval(1800)))
        #expect(free.breach == nil && free.isAboutTimes && !find.isAboutTimes)
    }

    @Test("Each Always limit is a breach when it's broken: the window, what's read, what's given back, the about, the free time")
    func breaches() {
        var grant = Grant.findEvent(about: "the dinner with Wren", in: Self.fortnight, task: Self.task)
        #expect(grant.breach == nil)
        // The window: 31 days at most, and not empty.
        grant.window = DateInterval(start: Self.start, duration: Grant.longestWindow)
        #expect(grant.breach == nil)
        grant.window = DateInterval(start: Self.start, duration: Grant.longestWindow + 1)
        #expect(grant.breach == "its window is longer than 31 days")
        grant.window = DateInterval(start: Self.start, duration: 0)
        #expect(grant.breach == "its window is empty")
        grant.window = Self.fortnight
        // What's read: a find reads titles and times, no less and no more.
        grant.reads = [.time]
        #expect(grant.breach == "it reads more or other than its operation needs")
        grant.reads = [.title, .time]
        grant.givesBack = .firstFree
        #expect(grant.breach == "it gives back other than its operation's answer")
        grant.givesBack = .oneDate
        for nothing in ["  ", "\u{200B}", " \u{3164}"] {
            grant.operation = .findEvent(about: nothing)
            #expect(grant.breach == "its \"about\" is empty")
        }
        grant.operation = .findEvent(about: String(repeating: "a", count: Grant.longestAbout + 1))
        #expect(grant.breach == "its \"about\" is longer than 120 characters")

        var free = Grant.firstFree(of: Self.times, task: Self.task)
        free.reads = [.title, .time]
        #expect(free.breach == "it reads more or other than its operation needs")
        free.reads = [.time]
        #expect(free.breach == nil)
        free.window.duration += 60
        #expect(free.breach == "its window isn't its times'")
    }

    @Test("A site or a run can't ask about more than the design allows: how many times, over how long, how long each, in what order, under what name")
    func timesBreaches() {
        func breach(_ starts: [Date], minutes: Int = 30, site: String = "Ferrowyn Clinic") -> String? {
            Grant.firstFree(of: SiteTimes(site: site, starts: starts, minutes: minutes), task: Self.task).breach
        }
        func every(_ minutes: Int, _ count: Int) -> [Date] { (0..<count).map { Self.start.addingTimeInterval(Double($0 * minutes * 60)) } }
        #expect(breach(every(30, 200)) == nil)
        #expect(breach(every(30, 201)) == "it asks about 201 times, not 1 to 200")
        #expect(breach([]) != nil)
        // Thirty-one days, the last time's end with them.
        #expect(breach([Self.start, Self.start.addingTimeInterval(31 * 86_400 - 1800)]) == nil)
        #expect(breach([Self.start, Self.start.addingTimeInterval(31 * 86_400 - 1799)]) == "its window is longer than 31 days")
        #expect(breach(every(30, 3).reversed()) == "its window is empty")
        #expect(breach([Self.start, Self.start.addingTimeInterval(7200), Self.start.addingTimeInterval(3600), Self.start.addingTimeInterval(9000)]) == "its times aren't in order, each once")
        #expect(breach([Self.start, Self.start]) == "its times aren't in order, each once")
        for (minutes, fits) in [(4, false), (5, true), (1440, true), (1441, false)] { #expect((breach(every(30, 3), minutes: minutes) == nil) == fits, "\(minutes)") }
        for (site, fits) in [("", false), ("  ", false), (String(repeating: "a", count: 60), true), (String(repeating: "a", count: 61), false), ("Ferrowyn\nClinic", false)] {
            #expect((breach(every(30, 3), site: site) == nil) == fits, "\(site)")
        }
        // The old question, three sample times before any site was open, is neither asked nor answered.
        let old = Grant(task: Self.task, operation: .freeTime(minutes: 60), window: Self.fortnight, reads: [.time], givesBack: .freeTimes)
        #expect(old.breach == "it asks for free times without a site's own" && !old.admits(.free([])))
    }

    @Test("What an answer may say: a found date for a find, one of the site's own times at its whole length for those")
    func admits() {
        let find = Grant.findEvent(about: "the dinner with Wren", in: Self.fortnight, task: Self.task)
        let friday = DateInterval(start: Self.start.addingTimeInterval(3 * 86_400 + 19 * 3600), duration: 3 * 3600)
        #expect(find.admits(.found(friday)))
        #expect(find.admits(.notFound))
        #expect(find.admits(.declined))
        #expect(find.admits(.unavailable(.noModel)))
        // An event that starts before the window, or after it.
        #expect(!find.admits(.found(DateInterval(start: Self.start.addingTimeInterval(-3600), duration: 7200))))
        #expect(!find.admits(.found(DateInterval(start: Self.fortnight.end, duration: 3600))))
        // An event may run past the window's end.
        #expect(find.admits(.found(DateInterval(start: Self.fortnight.end.addingTimeInterval(-1800), duration: 3600))))
        // Free times are no answer to a find.
        #expect(!find.admits(.free([friday])))

        let free = Grant.firstFree(of: Self.times, task: Self.task)
        let slots = Self.times.starts.map(Self.times.slot)
        for slot in slots { #expect(free.admits(.free([slot]))) }
        #expect(free.admits(.notFound) && free.admits(.declined) && free.admits(.unavailable(.noCalendars)))
        #expect(!free.admits(.free([])))
        #expect(!free.admits(.free(Array(slots.prefix(2)))), "one time, never what else is free")
        #expect(!free.admits(.free([DateInterval(start: slots[0].start, duration: 900)])), "not the whole time")
        #expect(!free.admits(.free([DateInterval(start: slots[0].start, duration: 3600)])), "longer says more")
        #expect(!free.admits(.free([DateInterval(start: slots[0].start.addingTimeInterval(900), duration: 1800)])), "a time the site doesn't offer")
        #expect(!free.admits(.found(slots[0])))
    }

    // MARK: - On the wire

    @Test("The grant on the wire: its id, task, source, operation, window, reads, gives back and lasts, and nothing else")
    func grantShape() throws {
        let grant = Grant.findEvent(about: "the dinner with Wren", in: Self.fortnight, task: Self.task, id: Self.id)
        #expect(try Self.body(grant) == #"{"givesBack":"one-date","id":"00000000-0000-0000-0000-0000000000BB","lasts":"this-task","operation":{"find":{"about":"the dinner with Wren"}},"reads":["title","time"],"source":"calendar","task":"00000000-0000-0000-0000-0000000000AA","window":{"duration":1209600,"start":800000000}}"#)
        let free = Grant.firstFree(of: Self.times, task: Self.task, id: Self.id)
        #expect(try Self.body(free).contains(#""operation":{"first":{"minutes":30,"saysLength":true,"site":"Ferrowyn Clinic","starts":[800118800,800122400,800208800]}},"reads":["time"]"#))
        // One from before milestone 9, as an iPhone's log may hold it, still reads: the log is one file.
        let old = Grant(id: Self.id, task: Self.task, operation: .freeTime(minutes: 60), window: Self.fortnight, reads: [.time], givesBack: .freeTimes)
        #expect(try Self.body(old).contains(#""operation":{"free":{"minutes":60}},"reads":["time"]"#))
        for value in [grant, free, old] {
            #expect(try JSONDecoder().decode(Grant.self, from: Data(try Self.body(value).utf8)) == value)
        }
        #expect(Mirror(reflecting: grant).children.map(\.label) == ["id", "task", "source", "operation", "window", "reads", "givesBack", "lasts"])
    }

    @Test("A grant can't name a calendar or a field beyond its source's: the vocabularies are closed")
    func closedVocabularies() {
        // The journal's fields, answers and the standing grant are milestone 8's (C4).
        #expect(GrantField.allCases.map(\.rawValue) == ["title", "time", "headache-time", "headache-severity", "headache-triggers", "nausea-time", "sleep-time"])
        #expect(GivesBack.allCases.map(\.rawValue) == ["one-date", "free-times", "first-free", "hours", "release", "nothing"])
        #expect(Lasts.allCases.map(\.rawValue) == ["this-task", "standing"])
        #expect(GrantSource.allCases.map(\.rawValue) == ["calendar", "health"])
        var reaching = Grant.findEvent(about: "the dinner with Wren", in: Self.fortnight, task: Self.task)
        reaching.reads = [.title, .time, .headacheTime]
        #expect(reaching.breach != nil, "a calendar grant reads no journal field")
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(GrantField.self, from: Data(#""notes""#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(GrantOperation.self, from: Data(#"{"read":{"calendar":"Home"}}"#.utf8)) }
    }

    @Test("The answer holds no text: an id and a typed outcome, whose only strings are its kind and reason")
    func answerShape() throws {
        let friday = DateInterval(start: Self.start, duration: 3 * 3600)
        let cases: [(GrantOutcome, String)] = [
            (.found(friday), #"{"dates":[{"end":800010800,"start":800000000}],"kind":"found"}"#),
            (.free([friday]), #"{"dates":[{"end":800010800,"start":800000000}],"kind":"free"}"#),
            (.free([]), #"{"dates":[],"kind":"free"}"#),
            (.notFound, #"{"kind":"not-found"}"#),
            (.declined, #"{"kind":"declined"}"#),
            (.unavailable(.noModel), #"{"kind":"unavailable","reason":"no-model"}"#),
        ]
        for (outcome, wire) in cases {
            #expect(try Self.body(outcome) == wire)
            #expect(try JSONDecoder().decode(GrantOutcome.self, from: Data(wire.utf8)) == outcome)
        }
        let answer = GrantAnswer(grant: Self.id, outcome: .found(friday))
        #expect(try Self.body(answer) == #"{"grant":"00000000-0000-0000-0000-0000000000BB","outcome":{"dates":[{"end":800010800,"start":800000000}],"kind":"found"}}"#)
        // The pinned shape: a field added to the answer, a title say, fails here.
        #expect(Mirror(reflecting: answer).children.map(\.label) == ["grant", "outcome"])
        #expect(GrantOutcome.Kind.allCases.map(\.rawValue) == ["found", "free", "hours", "summarized", "marked", "not-found", "declined", "unavailable"])
        #expect(GrantUnavailable.allCases.map(\.rawValue) == ["no-model", "not-permitted", "no-calendars", "out-of-limits", "spent", "unreadable", "not-granted", "other"])
    }

    @Test("A reason a newer phone sends reads as other; a found outcome must hold exactly one date, and no date may end before it starts")
    func decodingIsStrict() throws {
        #expect(try JSONDecoder().decode(GrantOutcome.self, from: Data(#"{"kind":"unavailable","reason":"asleep"}"#.utf8)) == .unavailable(.other))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(GrantOutcome.self, from: Data(#"{"kind":"found","dates":[]}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(GrantOutcome.self, from: Data(#"{"kind":"found"}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(GrantOutcome.self, from: Data(#"{"kind":"free","dates":[{"start":10,"end":5}]}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(GrantOutcome.self, from: Data(#"{"kind":"maybe"}"#.utf8)) }
    }

    @Test("The broker's log holds the grant, the outcome's kind and counts: no title, no calendar, no event")
    func recordShape() throws {
        let grant = Grant.findEvent(about: "the dinner with Wren", in: Self.fortnight, task: Self.task, id: Self.id)
        let record = GrantRecord(grant: grant, answered: Self.start, outcome: .found(DateInterval(start: Self.start, duration: 3600)),
                                 counts: .init(events: 23, calendars: 2, titlesRead: 23, matched: 1, returned: 1))
        #expect(Mirror(reflecting: record).children.map(\.label) == ["grant", "answered", "outcome", "unavailable", "counts"])
        #expect(Mirror(reflecting: record.counts).children.map(\.label) == ["events", "calendars", "titlesRead", "matched", "returned", "times", "headaches", "nausea", "nights"])
        #expect(try JSONDecoder().decode(GrantRecord.self, from: Data(try Self.body(record).utf8)) == record)
        let unavailable = GrantRecord(grant: grant, answered: Self.start, outcome: .unavailable(.noModel), counts: .none)
        #expect(unavailable.outcome == .unavailable)
        #expect(unavailable.unavailable == .noModel)
        #expect(record.id == Self.id)
    }
}
