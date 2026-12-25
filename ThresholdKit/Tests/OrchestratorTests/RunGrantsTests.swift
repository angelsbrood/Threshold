import Foundation
import Grants
import Household
import Link
@testable import Orchestrator
import Synchronization
import Testing

/// The Mac's grant in a run (milestone 6 grants, item 6), with no room: when it's asked, its
/// note for the brief, the date question when the phone couldn't say, what goes on without a
/// date, what stops the run, and the footprint and report in kinds.
@MainActor
@Suite("The run's grant")
struct RunGrantsTests {
    nonisolated static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// Monday 7 December 2026, 09:00 UTC.
    nonisolated static let now = Date(timeIntervalSince1970: 1_796_634_000)
    nonisolated static let dinner = DateInterval(start: now + 4 * 86_400 + 10 * 3600, duration: 3 * 3600) // Friday 11 December, 19:00
    nonisolated static let ask = "Buy a birthday card for Wren, arriving before the dinner with Wren"

    func grants(_ ask: String = Self.ask, sources: [GrantSource] = [.calendar], source: (any ContextSource)? = nil,
                _ answer: @escaping @Sendable (Grant) throws -> GrantOutcome) async throws -> (RunGrants?, ScriptedGrants) {
        let channel = ScriptedGrants(sources: sources, answer: answer)
        let run = try await RunGrants.run(ask: ask, channel: channel, source: source, now: Self.now, calendar: Self.utc)
        return (run, channel)
    }

    @Test("Asked only when the phone offers its calendar and the ask needs a date")
    func onlyWhenNeeded() async throws {
        let (none, unoffered) = try await grants(sources: []) { _ in .found(Self.dinner) }
        #expect(none == nil && unoffered.asked.isEmpty)
        let (plain, unneeded) = try await grants("Buy a plain white t-shirt, size M") { _ in .found(Self.dinner) }
        #expect(plain == nil && unneeded.asked.isEmpty)
    }

    @Test("A found event: one find grant in the ask's words, and its note for the brief")
    func found() async throws {
        let (run, channel) = try await grants { _ in .found(Self.dinner) }
        let grant = try #require(channel.asked.first)
        #expect(channel.asked.count == 1)
        #expect(grant.operation == .findEvent(about: "the dinner with Wren") && grant.task == channel.task && grant.breach == nil)
        #expect(grant.window == DateInterval(start: Self.now, duration: 31 * 86_400))
        #expect(run?.notes == ["[calendar] the dinner with Wren: Friday 11 December, 7 pm"])
        #expect(run?.asked == nil)
        #expect(run?.footprint() == [Footprint.GrantAsked(operation: "find", outcome: "found")])
    }

    @Test("A time the person is free for is asked about before nothing: no sample times are sent, and the brief has no note of any")
    func free() async throws {
        let (run, channel) = try await grants("Book a haircut when I'm free next week") { _ in .free([DateInterval(start: Self.now + 3600, duration: 3600)]) }
        #expect(run == nil && channel.asked.isEmpty)
        // The control: the same phone is asked for an event's date before the site is open.
        #expect(try await grants { _ in .found(Self.dinner) }.1.asked.count == 1)
    }

    @Test("Not found, or no model: the person is asked to go on without a date")
    func asksForADate() async throws {
        for outcome in [GrantOutcome.notFound, .unavailable(.noModel)] {
            let source = try Answering("missing:go")
            let (run, _) = try await grants(source: source) { _ in outcome }
            #expect(source.asked.withLock { $0 } == [DrawQuestion(missingDate: true)])
            #expect(run?.asked?.missingDate == true && run?.notes == [])
        }
        let stopping = try Answering("missing:cancel")
        await #expect(throws: ContextError.cancelled) { _ = try await grants(source: stopping) { _ in .notFound } }
    }

    @Test("Any other outcome goes on without a date, and without a question")
    func goesOnWithout() async throws {
        for outcome in [GrantOutcome.declined, .unavailable(.notPermitted), .unavailable(.noCalendars), .unavailable(.spent), .found(Self.dinner)] {
            let source = try Answering()
            let (run, _) = try await grants(source: source) { _ in outcome }
            #expect(source.asked.withLock { $0 }.isEmpty)
            #expect(run?.notes.isEmpty == (outcome != .found(Self.dinner)))
        }
        let (expired, _) = try await grants { _ in throw ContextError.expired }
        #expect(expired?.failure == "expired" && expired?.notes == [] && expired?.footprint() == nil)
    }

    @Test("The task's withdrawal or cancel stops the run")
    func stops() async throws {
        await #expect(throws: ContextError.withdrawn) { _ = try await grants { _ in throw ContextError.withdrawn } }
        await #expect(throws: ContextError.cancelled) { _ = try await grants { _ in throw ContextError.cancelled } }
    }

    @Test("The brief's line counts the calendar's note apart from the draw's")
    func briefSources() {
        #expect(RunBrief.sources(draw: 2, calendar: 0) == " and the draw's 2 notes")
        #expect(RunBrief.sources(draw: 0, calendar: 1) == " and the calendar's 1 note")
        #expect(RunBrief.sources(draw: 1, calendar: 1) == " and the draw's 1 note and the calendar's 1 note")
        #expect(RunBrief.sources(draw: 0, calendar: 0) == "")
    }

    @Test("The note's time: hours, minutes, noon and midnight")
    func when() {
        let day = Date(timeIntervalSince1970: 1_796_601_600) // Monday 7 December 2026, 00:00 UTC
        #expect(RunGrants.when(day, calendar: Self.utc) == "Monday 7 December, 12 am")
        #expect(RunGrants.when(day + 12 * 3600, calendar: Self.utc) == "Monday 7 December, 12 pm")
        #expect(RunGrants.when(day + 9 * 3600 + 15 * 60, calendar: Self.utc) == "Monday 7 December, 9:15 am")
    }

    @Test("The missing-date question reads and writes as before, with its date key only when set")
    func dateQuestion() throws {
        let plain = try JSONEncoder().encode(DrawQuestion(missing: true))
        #expect(String(decoding: plain, as: UTF8.self).contains("\"date\"") == false)
        let date = DrawQuestion(missingDate: true)
        #expect(date.missing && date.missingDate)
        #expect(try JSONDecoder().decode(DrawQuestion.self, from: JSONEncoder().encode(date)) == date)
        let frame = LinkWire.DrawQuestion(request: UUID(), task: UUID(), question: date, expires: Self.now)
        #expect(try JSONDecoder().decode(LinkWire.DrawQuestion.self, from: JSONEncoder().encode(frame)).question == date)
        #expect(try JSONDecoder().decode(DrawQuestion.self, from: Data(#"{"profiles":[],"sensitive":[],"missing":true}"#.utf8)) == DrawQuestion(missing: true))
    }

    @Test("The answer's shape: a real answer has no text, and a title on it is caught")
    func answerShape() throws {
        for outcome in [GrantOutcome.found(Self.dinner), .free([Self.dinner]), .notFound, .declined, .unavailable(.noModel)] {
            let body = try JSONEncoder().encode(LinkWire.GrantAnswer(request: UUID(), outcome: outcome))
            let shape = try GrantAnswerShape.read(body)
            #expect(shape.outside.isEmpty && shape.strings >= 3, "\(outcome)")
        }
        // The positive control: the same answer with the event's title beside its dates.
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(LinkWire.GrantAnswer(request: UUID(), outcome: .found(Self.dinner)))) as? [String: Any])
        object["title"] = "Dinner with Wren"
        let planted = try GrantAnswerShape.read(JSONSerialization.data(withJSONObject: object))
        #expect(Set(planted.outside) == ["title", "Dinner with Wren"])
        // A reason in words, not from the fixed set, is caught too.
        let reason = Data(#"{"request":"\#(UUID().uuidString)","outcome":{"kind":"unavailable","reason":"Wren cancelled"}}"#.utf8)
        #expect(try GrantAnswerShape.read(reason).outside == ["Wren cancelled"])
    }

    @Test("The canary: found in a file, the notes or the brief, by where it is")
    func canary() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "RunGrantsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "logs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("nothing here".utf8).write(to: folder.appending(path: "report.txt"))
        let canary = SyntheticCalendar.canary
        #expect(RunGrants.canary(canary, in: folder, texts: [("its notes", "[calendar] the dinner with Wren: Friday 11 December, 7 pm")]) == (1, []))
        try Data("a log line: \(canary) tasting menu".utf8).write(to: folder.appending(path: "logs/shop.jsonl"))
        let found = RunGrants.canary(canary, in: folder, texts: [("its notes", "[calendar] x (\(canary))"), ("its brief", "Buy a card")])
        #expect(found.files == 2 && found.places == ["logs/shop.jsonl", "its notes"])
    }

    @Test("The paste control: the canary goes into the note, where the row finds it")
    func pasted() async throws {
        let channel = ScriptedGrants { _ in .found(Self.dinner) }
        let run = try await RunGrants.run(ask: Self.ask, channel: channel, source: nil, now: Self.now, calendar: Self.utc, pasted: SyntheticCalendar.canary)
        #expect(run?.notes.first?.contains(SyntheticCalendar.canary) == true)
    }

    @Test("The Health hours (milestone 8, C4): asked only with health on and Health offered; never in a note; on the footprint by source")
    func healthHours() async throws {
        let hours = HourRange(from: 15, to: 19)
        func run(_ ask: String, sources: [GrantSource], health: Bool, pasted: String? = nil) async throws -> (RunGrants?, ScriptedGrants) {
            let channel = ScriptedGrants(sources: sources) { grant in grant.source == .health ? .hours(hours) : .found(Self.dinner) }
            return (try await RunGrants.run(ask: ask, channel: channel, source: nil, now: Self.now, calendar: Self.utc, pasted: pasted, health: health), channel)
        }
        let plain = "Book an appointment at the clinic"
        let (off, unasked) = try await run(plain, sources: [.calendar, .health], health: false)
        #expect(off == nil && unasked.asked.isEmpty, "not asked without the run's switch")
        let (unoffered, notOffered) = try await run(plain, sources: [.calendar], health: true)
        #expect(unoffered == nil && notOffered.asked.isEmpty, "not asked when the phone doesn't offer Health")
        let (asked, channel) = try await run(plain, sources: [.calendar, .health], health: true)
        let grant = try #require(channel.asked.first)
        #expect(channel.asked.count == 1 && grant.operation == .hoursToAvoid && grant.source == .health && grant.breach == nil && grant.task == channel.task)
        #expect(asked?.health?.hours == hours && asked?.notes == [], "the hours, and no note: they never reach a brief")
        #expect(asked?.footprint() == [Footprint.GrantAsked(source: "health", operation: "hours", outcome: "hours")])
        let (both, twice) = try await run(Self.ask, sources: [.calendar, .health], health: true)
        #expect(twice.asked.map(\.source) == [.calendar, .health] && both?.notes.count == 1 && both?.footprint()?.map(\.source) == ["calendar", "health"])
        let (pasted, _) = try await run(plain, sources: [.calendar, .health], health: true, pasted: SyntheticJournal.canary)
        #expect(pasted?.notes == ["(\(SyntheticJournal.canary))"], "the paste control's own note")
        // An answer the grant doesn't admit gives the handler nothing.
        let wide = ScriptedGrants(sources: [.health]) { _ in .hours(HourRange(from: 8, to: 20)) }
        let refused = try await RunGrants.run(ask: plain, channel: wide, source: nil, now: Self.now, calendar: Self.utc, health: true)
        #expect(refused?.health != nil && refused?.health?.hours == nil)
    }

    @Test("The card agrees with the broker: the footprint's grants are the log's, and a wrong one is caught")
    func cardAgrees() throws {
        let grant = try #require(GrantNeed.find("the dinner with Wren").grant(task: UUID(), from: Self.now))
        let record = GrantRecord(grant: grant, answered: Self.now, outcome: .found(Self.dinner), counts: .init(events: 3, calendars: 2, titlesRead: 3, matched: 1, returned: 1))
        let footprint = Footprint(agents: [], grants: [Footprint.GrantAsked(grant, outcome: .found(Self.dinner))], roomErased: true, checksPassed: true)
        #expect(footprint.agrees(with: [record]))
        var wrong = footprint
        wrong.grants = [Footprint.GrantAsked(grant, outcome: .notFound)]
        #expect(!wrong.agrees(with: [record]))
        wrong.grants = nil
        #expect(!wrong.agrees(with: [record]))
        #expect(wrong.agrees(with: []))
    }
}
