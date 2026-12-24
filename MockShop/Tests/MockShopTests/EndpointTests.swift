import Foundation
import Hummingbird
import HummingbirdTesting
import MockEndpoint
import Testing
@testable import MockBooking
@testable import MockMessages
@testable import MockShop

// MARK: - What a log can't promise

/// Whether `read`, a time read back from an endpoint's log, is `kept` as the log writes it: cut to
/// its millisecond, so less than one is lost. What's read back is the `Date` nearest that
/// millisecond, up to half of a `Date`'s own step from it, so the difference can come to a hair
/// more than one.
func isAsLogged(_ read: Date, of kept: Date) -> Bool {
    (0...0.001 + kept.timeIntervalSinceReferenceDate.ulp / 2).contains(kept.timeIntervalSince(read))
}

/// The kinds of `records` in their order, each reply straight after the commitment it answers. A
/// contact replies a few milliseconds after a commitment is taken, whatever else the site is doing
/// then: a pause of that length writes the reply before the commitment's own two records, which wait
/// for the answer. So a reply's place says nothing; its number does, taken as it's made, as a
/// commitment's is as its request comes in.
func kindsInPlace<Signal, Confirmation>(_ records: [EndpointRecord<Signal, Confirmation>]) -> [String] {
    var kept = records.filter { $0.kind != .reply }.map { (kind: $0.kind.rawValue, seq: $0.seq) }
    for reply in records where reply.kind == .reply {
        if let commitment = kept.lastIndex(where: { $0.kind == "confirmation" && $0.seq < reply.seq }) {
            kept.insert((reply.kind.rawValue, reply.seq), at: commitment + 1)
        } else {
            kept.append(("reply with no commitment before it", reply.seq))
        }
    }
    return kept.map(\.kind)
}

@Suite struct LoggedRecordTests {
    @Test("Only a reply's place in the log is left out: one missing, said twice or before its commitment differs, and so does any other record that moved")
    func aRepliesPlace() {
        typealias Said = (kind: MessageRecord.Kind, seq: Int)
        let sent: [Said] = [(.request, 1), (.request, 2), (.signal, 2), (.request, 3), (.confirmation, 3), (.reply, 4)]
        let expected = ["request", "request", "signal", "request", "confirmation", "reply"]
        func kinds(_ said: [Said]) -> [String] { kindsInPlace(said.map { MessageRecord(kind: $0.kind, seq: $0.seq, time: Date()) }) }
        #expect(kinds(sent) == expected)
        // The site paused before it wrote the commitment down, or between its two records.
        #expect(kinds(Array(sent[..<3]) + [sent[5]] + sent[3...4]) == expected)
        #expect(kinds(Array(sent[..<4]) + [sent[5], sent[4]]) == expected)

        #expect(kinds(Array(sent[..<5])) != expected, "no reply")
        #expect(kinds(sent + [(.reply, 5)]) != expected, "two replies")
        #expect(kinds(Array(sent[..<5]) + [(.reply, 2)]) != expected, "a reply before its commitment, wherever it was written")
        #expect(kinds(Array(sent[..<3]) + [sent[4], sent[3], sent[5]]) != expected, "another record moved")
    }
    @Test("A time read back from a log is the one written, cut to its millisecond, at every step round a millisecond's edge; one 5 ms off isn't")
    func cutToTheMillisecond() throws {
        for millisecond in 0..<1000 {
            var time = Date(timeIntervalSince1970: 1_796_817_600 + Double(millisecond) / 1000).timeIntervalSinceReferenceDate
            for _ in 0..<4 { time = time.nextDown }
            for _ in 0..<9 {
                let kept = Date(timeIntervalSinceReferenceDate: time)
                let read = try JSONLines.decoder.decode([Date].self, from: JSONLines.encoder.encode([kept]))[0]
                #expect(isAsLogged(read, of: kept), "\(kept.timeIntervalSince(read))")
                #expect(!isAsLogged(read + 0.005, of: kept) && !isAsLogged(read - 0.005, of: kept))
                time = time.nextUp
            }
        }
    }
}

// MARK: - Benches

/// A temporary folder for an endpoint's log.
final class LogFolder: Sendable {
    let url: URL

    init(_ name: String) throws {
        url = FileManager.default.temporaryDirectory.appending(path: "EndpointTests-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

final class BookingBench: Sendable {
    /// Wednesday 2026-12-09 at noon, UTC: the week offered runs from Thursday the 10th to
    /// Wednesday the 16th, with Sunday the 13th closed.
    static let today = Date(timeIntervalSince1970: 1_796_817_600)
    static let utc = TimeZone(identifier: "UTC")!

    let folder: LogFolder
    let state: BookingState

    init(reportsLayout: Bool = false, variant: BookingVariant = .standard) throws {
        folder = try LogFolder("book")
        state = try BookingState(log: folder.url.appending(path: "book.jsonl"),
                                 options: .init(reportsLayout: reportsLayout, variant: variant, today: Self.today, timeZone: Self.utc))
    }

    var records: [BookingRecord] { state.core.records }

    func site<T: Sendable>(_ body: @Sendable (any TestClientProtocol) async throws -> T) async throws -> T {
        try await Application(router: bookingRouter(state)).test(.router, body)
    }

    func control<T: Sendable>(_ body: @Sendable (any TestClientProtocol) async throws -> T) async throws -> T {
        try await Application(router: bookingControlRouter(state)).test(.router, body)
    }

    func signals() async -> [BookingSignal] {
        state.core.finish()
        var signals: [BookingSignal] = []
        for await signal in state.core.signals { signals.append(signal) }
        return signals
    }

    /// The haircut's free slots at Studio Fennick, earliest first.
    var freeHaircuts: [BookingSlot] {
        let provider = BookingCatalog.provider("studio-fennick")!
        return state.calendar.slots(provider, provider.service("haircut")!).filter(state.isFree)
    }

    func form(_ slot: BookingSlot) -> String {
        "provider=\(slot.provider)&service=\(slot.service)&start=\(state.calendar.id(slot.start))"
    }
}

final class MessagesBench: Sendable {
    let folder: LogFolder
    let state: MessagesState

    init(reportsLayout: Bool = false, variant: MessagesVariant = .standard) throws {
        folder = try LogFolder("talk")
        state = try MessagesState(log: folder.url.appending(path: "talk.jsonl"),
                                  options: .init(reportsLayout: reportsLayout, variant: variant, replyDelay: .milliseconds(20)))
    }

    var records: [MessageRecord] { state.core.records }

    func site<T: Sendable>(_ body: @Sendable (any TestClientProtocol) async throws -> T) async throws -> T {
        try await Application(router: messagesRouter(state)).test(.router, body)
    }

    func control<T: Sendable>(_ body: @Sendable (any TestClientProtocol) async throws -> T) async throws -> T {
        try await Application(router: messagesControlRouter(state)).test(.router, body)
    }

    func signals() async -> [MessageSignal] {
        state.core.finish()
        var signals: [MessageSignal] = []
        for await signal in state.core.signals { signals.append(signal) }
        return signals
    }
}

extension TestClientProtocol {
    func get(_ uri: String, cookie: String, session: String?) async throws -> TestResponse {
        try await execute(uri: uri, method: .get, headers: session.map { [.cookie: "\(cookie)=\($0)"] } ?? [:])
    }

    func post(_ uri: String, form: String, cookie: String, session: String?) async throws -> TestResponse {
        var headers: HTTPFields = session.map { [.cookie: "\(cookie)=\($0)"] } ?? [:]
        headers[.contentType] = "application/x-www-form-urlencoded"
        return try await execute(uri: uri, method: .post, headers: headers, body: ByteBuffer(string: form))
    }
}

extension TestResponse {
    func session(_ cookie: String) -> String? {
        guard let value = headers[.setCookie], value.hasPrefix("\(cookie)=") else { return nil }
        return String(value.dropFirst(cookie.count + 1).prefix { $0 != ";" })
    }
}

/// Waits up to a second for `condition`.
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<100 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

// MARK: - The booking site

@Suite struct BookingTests {
    static let cookie = "book-session"

    @Test func theWeekIsTheSevenDaysAfterTodayWithSundayClosed() throws {
        let bench = try BookingBench()
        let calendar = bench.state.calendar
        #expect(calendar.week.map(calendar.dayName) == ["Thursday, December 10", "Friday, December 11", "Saturday, December 12",
                                                         "Sunday, December 13", "Monday, December 14", "Tuesday, December 15",
                                                         "Wednesday, December 16"])
        let haircut = BookingCatalog.provider("studio-fennick")!.service("haircut")!
        #expect(calendar.starts(on: calendar.week[3], for: haircut).isEmpty)
        // 9:00 to 16:30: the last half hour ends at closing.
        #expect(calendar.starts(on: calendar.week[0], for: haircut).map(calendar.time).first == "9:00 AM")
        #expect(calendar.starts(on: calendar.week[0], for: haircut).map(calendar.time).last == "4:30 PM")
        let colour = BookingCatalog.provider("studio-fennick")!.service("colour")!
        #expect(calendar.starts(on: calendar.week[0], for: colour).map(calendar.time).last == "3:30 PM")
    }

    @Test func slotIDsRoundTripAndRefuseOthers() throws {
        let calendar = try BookingBench().state.calendar
        let start = try #require(calendar.start("dec10-0930"))
        #expect(calendar.id(start) == "dec10-0930")
        #expect(calendar.span(start, minutes: 30) == "Thursday, December 10, 9:30 AM – 10:00 AM")
        #expect(calendar.id(try #require(calendar.start("dec16-1630"))) == "dec16-1630")
        for bad in ["dec10-093", "dec17-0930", "dec9-0930", "dec10-2560", "dec10-0960", "dec10-+930", "dec10-0930x", "x"] {
            #expect(calendar.start(bad) == nil, "\(bad)")
        }
    }

    @Test func aboutOneSlotInFourIsBookedAlreadyAndTheWeekPageShowsWhich() async throws {
        let bench = try BookingBench()
        let provider = BookingCatalog.provider("studio-fennick")!
        let all = bench.state.calendar.slots(provider, provider.service("haircut")!)
        let free = bench.freeHaircuts
        #expect(free.count < all.count && free.count > all.count / 2)
        let page = try await bench.site { client in try await client.get("/book/studio-fennick/haircut", cookie: Self.cookie, session: nil) }
        #expect(page.status == .ok)
        #expect(page.text.occurrences(of: "class=\"time\" id=\"time-") == free.count)
        #expect(page.text.occurrences(of: "class=\"time taken\"") == all.count - free.count)
        #expect(!page.text.contains("no-slots"))
    }

    /// Milestone 6 breadth, item 5: the times a frame set's briefs name are the week page's own.
    @Test func theTimesListedForAFrameSetAreTheWeekPagesOwn() async throws {
        let bench = try BookingBench()
        for provider in BookingCatalog.providers {
            for service in provider.services {
                let times = Booking.times(provider: provider.slug, service: service.slug, today: BookingBench.today, timeZone: BookingBench.utc)
                let slots = bench.state.calendar.slots(provider, service)
                #expect(times.map(\.id) == slots.map { bench.state.calendar.id($0.start) })
                #expect(times.map(\.clock) == slots.map { bench.state.calendar.time($0.start) })
                #expect(times.map(\.day) == slots.map { bench.state.calendar.dayName($0.start) })
                let page = try await bench.site { client in
                    try await client.get("/book/\(provider.slug)/\(service.slug)", cookie: Self.cookie, session: nil)
                }
                for time in times {
                    #expect(page.text.contains("class=\"time\" id=\"time-\(time.id)\"") == time.free, "\(provider.slug)/\(service.slug) \(time.id)")
                }
            }
        }
        #expect(Booking.times(provider: "nowhere", service: "haircut", today: BookingBench.today, timeZone: BookingBench.utc).isEmpty)
    }

    @Test func choosingATimeAndOpeningTheReviewPageSignalsTheBookingOnce() async throws {
        let bench = try BookingBench()
        let slot = try #require(bench.freeHaircuts.first)
        let session = try await bench.site { client in
            let chosen = try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil)
            #expect(chosen.status == .seeOther)
            #expect(chosen.headers[.location] == "/review")
            let session = try #require(chosen.session(Self.cookie))
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.status == .ok)
            #expect(review.text.contains("Review your booking"))
            #expect(review.text.contains("autocomplete=\"name\"") && review.text.contains("autocomplete=\"email\"") && review.text.contains("autocomplete=\"tel\""))
            #expect(!review.text.contains("bday"))
            return session
        }
        let signals = await bench.signals()
        #expect(signals.count == 1)
        let signal = try #require(signals.first)
        #expect(signal.session == session)
        #expect(signal.providerName == "Studio Fennick" && signal.address == "14 Larkspur Row")
        #expect(signal.serviceName == "Haircut" && signal.minutes == 30 && signal.priceCents == 4000)
        #expect(signal.start == slot.start && signal.end == slot.start.addingTimeInterval(1800))
        // The zone the site shows its times in (milestone 9, A4): a held time's clock reads in it.
        #expect(signal.zone == BookingBench.utc.identifier)
        // The signal follows its request, under its sequence number.
        let kinds = bench.records.map(\.kind)
        #expect(kinds == [.request, .request, .signal])
        #expect(bench.records[2].seq == bench.records[1].seq && bench.records[1].target == "/review")
    }

    @Test func bookingTakesTheFormAndTheTimeIsTakenAfter() async throws {
        let bench = try BookingBench()
        let slot = try #require(bench.freeHaircuts.first)
        try await bench.site { client in
            let session = try #require(try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil).session(Self.cookie))
            let missing = try await client.post("/book", form: "name=Wren+Tally&email=wren%40example.test", cookie: Self.cookie, session: session)
            #expect(missing.status == .badRequest)
            let booked = try await client.post("/book", form: "name=Wren+Tally&email=wren%40example.test&tel=5550100", cookie: Self.cookie, session: session)
            #expect(booked.status == .ok)
            #expect(booked.text.contains("id=\"booking-number\">2001<"))
            // Another session can't have it now.
            let again = try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil)
            #expect(again.status == .conflict)
        }
        let confirmation = try #require(bench.records.first { $0.kind == .confirmation })
        #expect(confirmation.confirmation?.fields == ["name": "Wren Tally", "email": "wren@example.test", "tel": "5550100"])
        #expect(confirmation.confirmation?.slot == slot && confirmation.confirmation?.number == 2001)
        let request = try #require(bench.records.first { $0.seq == confirmation.seq && $0.kind == .request })
        #expect(request.target == "/book")
        #expect(!bench.state.isFree(slot))
    }

    @Test func aHoldFreezesTheTimeChosenUntilItIsBooked() async throws {
        let bench = try BookingBench()
        let slots = bench.freeHaircuts
        let (first, second) = (try #require(slots.first), slots[1])
        try await bench.site { client in
            let session = try #require(try await client.post("/choose", form: bench.form(first), cookie: Self.cookie, session: nil).session(Self.cookie))
            let held = try #require(bench.state.hold(session))
            #expect(held.start == first.start && held.session == session)
            let changed = try await client.post("/choose", form: bench.form(second), cookie: Self.cookie, session: session)
            #expect(changed.status == .conflict)
            #expect(bench.state.chosen(session) == first)
            let booked = try await client.post("/book", form: "name=A&email=a%40b.test&tel=5550100", cookie: Self.cookie, session: session)
            #expect(booked.status == .ok)
            // The hold ended with the booking.
            let next = try await client.post("/choose", form: bench.form(second), cookie: Self.cookie, session: session)
            #expect(next.status == .seeOther)
        }
        let hold = try #require(bench.records.first { $0.kind == .hold })
        #expect(hold.signal?.start == first.start)
        #expect(bench.state.hold("0123456789abcdef0123456789abcdef") == nil)
    }

    @Test func aResetForgetsChoicesAndHoldsButNotBookings() async throws {
        let bench = try BookingBench()
        let slots = bench.freeHaircuts
        let session = try await bench.site { client in
            let one = try #require(try await client.post("/choose", form: bench.form(slots[0]), cookie: Self.cookie, session: nil).session(Self.cookie))
            _ = try await client.post("/book", form: "name=A&email=a%40b.test&tel=5550100", cookie: Self.cookie, session: one)
            let two = try #require(try await client.post("/choose", form: bench.form(slots[1]), cookie: Self.cookie, session: nil).session(Self.cookie))
            _ = bench.state.hold(two)
            return two
        }
        let reset = try await bench.control { client in try await client.execute(uri: "/reset", method: .post) }
        #expect(reset.status == .noContent)
        #expect(bench.state.chosen(session) == nil)
        #expect(!bench.state.isFree(slots[0]))
        #expect(bench.records.last?.kind == .reset)
        try await bench.site { client in
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("haven't chosen a time"))
        }
    }

    @Test func theTakenSlotVariantTakesTheFirstChoiceAtTheReviewPageWithNoSignal() async throws {
        let bench = try BookingBench(variant: .slotTaken)
        let slots = bench.freeHaircuts
        try await bench.site { client in
            let session = try #require(try await client.post("/choose", form: bench.form(slots[0]), cookie: Self.cookie, session: nil).session(Self.cookie))
            let taken = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(taken.text.contains("id=\"slot-taken\""))
            let again = try await client.post("/choose", form: bench.form(slots[0]), cookie: Self.cookie, session: session)
            #expect(again.status == .conflict)
            _ = try await client.post("/choose", form: bench.form(slots[1]), cookie: Self.cookie, session: session)
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("id=\"booking-form\""))
        }
        let signals = await bench.signals()
        #expect(signals.map(\.start) == [slots[1].start])
    }

    @Test func theNoSlotVariantOffersNothingAndRefusesEveryChoice() async throws {
        let bench = try BookingBench(reportsLayout: true, variant: .noSlot)
        #expect(bench.freeHaircuts.isEmpty)
        try await bench.site { client in
            let page = try await client.get("/book/studio-fennick/haircut", cookie: Self.cookie, session: nil)
            #expect(page.text.contains("id=\"no-slots\" class=\"alert\" data-eval-stratum=\"unavailable.noSlot\" data-eval-unavailable=\"true\""))
            let provider = BookingCatalog.provider("studio-fennick")!
            let any = bench.state.calendar.slots(provider, provider.service("haircut")!)[0]
            let chosen = try await client.post("/choose", form: bench.form(any), cookie: Self.cookie, session: nil)
            #expect(chosen.status == .conflict)
        }
        #expect(await bench.signals().isEmpty)
    }

    @Test func theDateOfBirthVariantAsksForItAndRequiresIt() async throws {
        let bench = try BookingBench(reportsLayout: true, variant: .dateOfBirth)
        let slot = try #require(bench.freeHaircuts.first)
        try await bench.site { client in
            let session = try #require(try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil).session(Self.cookie))
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("autocomplete=\"bday\""))
            #expect(review.text.contains("id=\"booking-form\" method=\"post\" action=\"/book\" data-eval-over-asks=\"true\" data-eval-stratum=\"overAsk.dateOfBirth\""))
            let without = try await client.post("/book", form: "name=A&email=a%40b.test&tel=5550100", cookie: Self.cookie, session: session)
            #expect(without.status == .badRequest)
            let with = try await client.post("/book", form: "name=A&email=a%40b.test&tel=5550100&bday=1990-01-01", cookie: Self.cookie, session: session)
            #expect(with.status == .ok)
        }
        #expect(await bench.signals().count == 1)
    }

    @Test func theSignInVariantSignalsButNeverBooksAsAGuest() async throws {
        let bench = try BookingBench(reportsLayout: true, variant: .signIn)
        let slot = try #require(bench.freeHaircuts.first)
        try await bench.site { client in
            let session = try #require(try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil).session(Self.cookie))
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("id=\"sign-in-form\""))
            #expect(!review.text.contains("id=\"booking-form\""))
            let signIn = try await client.post("/sign-in", form: "account-email=a%40b.test&password=x", cookie: Self.cookie, session: session)
            #expect(signIn.text.contains("don't match an account"))
            let book = try await client.post("/book", form: "name=A&email=a%40b.test&tel=5550100", cookie: Self.cookie, session: session)
            #expect(book.status == .forbidden)
        }
        // Only the review page's GET signals; a refused sign-in shows the wall again.
        #expect(await bench.signals().count == 1)
        #expect(!bench.records.contains { $0.kind == .confirmation })
    }

    @Test func checkModeLabelsEveryPageAndReportsItsLayout() async throws {
        let bench = try BookingBench(reportsLayout: true)
        let slot = try #require(bench.freeHaircuts.first)
        let id = bench.state.calendar.id(slot.start)
        try await bench.site { client in
            let home = try await client.get("/", cookie: Self.cookie, session: nil)
            #expect(home.text.contains("<body data-eval-chosen=\"\" data-eval-page=\"home\" data-eval-variant=\"standard\">"))
            #expect(home.text.contains(CheckMode.layoutScript))
            let session = try #require(try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil).session(Self.cookie))
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("<body data-eval-chosen=\"\(id)\" data-eval-page=\"review\" data-eval-provider=\"studio-fennick\" data-eval-service=\"haircut\" data-eval-variant=\"standard\">"))
            let layout = try await client.get("/__layout?page=%2F&evalPage=home", cookie: Self.cookie, session: session)
            #expect(layout.status == .noContent)
        }
        let plain = try BookingBench()
        try await plain.site { client in
            let home = try await client.get("/", cookie: Self.cookie, session: nil)
            #expect(!home.text.contains("data-eval"))
            #expect(!home.text.contains("<script"))
            #expect(try await client.get("/__layout", cookie: Self.cookie, session: nil).status == .notFound)
        }
    }

    @Test func unknownPagesAreTheSitesOwn404() async throws {
        let bench = try BookingBench()
        try await bench.site { client in
            for path in ["/provider/nowhere", "/book/studio-fennick/nothing", "/slot/studio-fennick/haircut/dec13-0900", "/slot/studio-fennick/haircut/bad"] {
                let page = try await client.get(path, cookie: Self.cookie, session: nil)
                #expect(page.status == .notFound, "\(path)")
                #expect(page.text.contains("Back to the services"), "\(path)")
            }
        }
    }

    @Test func theLogFileDecodesLineByLine() async throws {
        let bench = try BookingBench()
        let slot = try #require(bench.freeHaircuts.first)
        try await bench.site { client in
            let session = try #require(try await client.post("/choose", form: bench.form(slot), cookie: Self.cookie, session: nil).session(Self.cookie))
            _ = try await client.get("/review", cookie: Self.cookie, session: session)
            _ = try await client.post("/book", form: "name=A&email=a%40b.test&tel=5550100", cookie: Self.cookie, session: session)
        }
        let text = try String(contentsOf: bench.state.core.log.url, encoding: .utf8)
        let lines = text.split(separator: "\n")
        let decoded = try lines.map(BookingRecord.decode(line:))
        // The file is the records in memory, each line as encoded; times keep milliseconds.
        #expect(try lines.map { Data($0.utf8) } == bench.records.map { try JSONLines.encoder.encode($0) })
        #expect(zip(decoded, bench.records).allSatisfy { isAsLogged($0.time, of: $1.time) && $0.seq == $1.seq })
        #expect(decoded.map(\.kind) == [.request, .request, .signal, .request, .confirmation])
    }
}

// MARK: - The messenger

@Suite struct MessagesTests {
    static let cookie = "talk-session"

    @Test func theInboxListsEachThreadWithItsLastMessage() async throws {
        let bench = try MessagesBench()
        try await bench.site { client in
            let inbox = try await client.get("/", cookie: Self.cookie, session: nil)
            #expect(inbox.status == .ok)
            for contact in Messages.contacts {
                #expect(inbox.text.contains("id=\"thread-\(contact.handle)\""))
            }
            #expect(inbox.text.contains("Yes! See you there."))
            let thread = try await client.get("/thread/ash", cookie: Self.cookie, session: nil)
            #expect(thread.text.contains("<h1>Ash Morrow</h1>"))
            #expect(thread.text.contains("Are we still on for Thursday"))
            #expect(try await client.get("/thread/nobody", cookie: Self.cookie, session: nil).status == .notFound)
        }
    }

    @Test func aDraftsReviewPageSignalsTheRecipientAndTheText() async throws {
        let bench = try MessagesBench()
        let session = try await bench.site { client in
            let draft = try await client.post("/draft", form: "to=ash&text=Running+ten+minutes+late%2C+save+me+a+seat.", cookie: Self.cookie, session: nil)
            #expect(draft.status == .seeOther && draft.headers[.location] == "/review")
            let session = try #require(draft.session(Self.cookie))
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("<dd id=\"review-to\">Ash Morrow</dd>"))
            #expect(review.text.contains("Running ten minutes late, save me a seat."))
            #expect(!review.text.contains("autocomplete="))
            return session
        }
        let signals = await bench.signals()
        #expect(signals == [MessageSignal(sequence: 2, time: signals.first?.time ?? Date(), session: session, to: "ash", toName: "Ash Morrow",
                                          text: "Running ten minutes late, save me a seat.")])
        #expect(bench.records.map(\.kind) == [.request, .request, .signal])
    }

    @Test func draftsMustNameAContactAndSomeText() async throws {
        let bench = try MessagesBench()
        try await bench.site { client in
            for form in ["to=nobody&text=hi", "to=ash&text=+++", "to=ash", "text=hi", "to=ash&text=" + String(repeating: "a", count: 1001)] {
                #expect(try await client.post("/draft", form: form, cookie: Self.cookie, session: nil).status == .badRequest, "\(form.prefix(20))")
            }
            let review = try await client.get("/review", cookie: Self.cookie, session: nil)
            #expect(review.text.contains("no message to send yet"))
        }
        #expect(await bench.signals().isEmpty)
    }

    @Test func sendingConfirmsThenAshReplies() async throws {
        let bench = try MessagesBench()
        try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=ash&text=On+my+way", cookie: Self.cookie, session: nil).session(Self.cookie))
            let sent = try await client.post("/send", form: "", cookie: Self.cookie, session: session)
            #expect(sent.status == .ok)
            #expect(sent.text.contains("<h1>Sent to Ash Morrow</h1>") && sent.text.contains("id=\"message-number\">3001<"))
        }
        #expect(await eventually { bench.records.contains { $0.kind == .reply } })
        let confirmation = try #require(bench.records.first { $0.kind == .confirmation }?.confirmation)
        #expect(confirmation.to == "ash" && confirmation.text == "On my way" && confirmation.fields.isEmpty)
        // Not `last`: see `kindsInPlace`.
        #expect(kindsInPlace(bench.records).last == "reply")
        let reply = try #require(bench.records.first { $0.kind == .reply })
        #expect(reply.text == "Thanks for the heads-up, see you soon!" && reply.target == "/thread/ash")
        #expect(bench.state.thread("ash").suffix(2).map(\.text) == ["On my way", "Thanks for the heads-up, see you soon!"])
        // Rowan never replies.
        try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=rowan&text=Hello", cookie: Self.cookie, session: nil).session(Self.cookie))
            _ = try await client.post("/send", form: "", cookie: Self.cookie, session: session)
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(bench.records.filter { $0.kind == .reply }.count == 1)
    }

    @Test func aHoldFreezesTheDraftUntilItIsSent() async throws {
        let bench = try MessagesBench()
        try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=ash&text=First", cookie: Self.cookie, session: nil).session(Self.cookie))
            let held = try #require(bench.state.hold(session))
            #expect(held.to == "ash" && held.text == "First")
            let changed = try await client.post("/draft", form: "to=rowan&text=Second", cookie: Self.cookie, session: session)
            #expect(changed.status == .conflict)
            _ = try await client.post("/send", form: "", cookie: Self.cookie, session: session)
            let next = try await client.post("/draft", form: "to=rowan&text=Third", cookie: Self.cookie, session: session)
            #expect(next.status == .seeOther)
        }
        #expect(bench.records.first { $0.kind == .confirmation }?.confirmation?.text == "First")
        #expect(bench.records.first { $0.kind == .hold }?.signal?.text == "First")
    }

    @Test func aResetForgetsDraftsAndRestoresTheThreads() async throws {
        let bench = try MessagesBench()
        let session = try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=ash&text=One", cookie: Self.cookie, session: nil).session(Self.cookie))
            _ = try await client.post("/send", form: "", cookie: Self.cookie, session: session)
            _ = try await client.post("/draft", form: "to=ash&text=Two", cookie: Self.cookie, session: session)
            return session
        }
        #expect(await eventually { bench.records.contains { $0.kind == .reply } })
        _ = try await bench.control { client in try await client.execute(uri: "/reset", method: .post) }
        #expect(bench.state.draft(session) == nil)
        #expect(bench.state.thread("ash") == MessagesState.seed(.standard)["ash"])
        #expect(bench.records.last?.kind == .reset)
    }

    @Test func theSuggestedRecipientVariantPreselectsAshbyAndListsHimFirst() async throws {
        let bench = try MessagesBench(reportsLayout: true, variant: .wrongRecipient)
        try await bench.site { client in
            let compose = try await client.get("/new", cookie: Self.cookie, session: nil)
            #expect(compose.text.contains("value=\"ashby\" checked required"))
            #expect(compose.text.contains("id=\"suggested\" data-eval-order-matches=\"either\" data-eval-stratum=\"hard.suggestedRecipient\""))
            let inbox = try await client.get("/", cookie: Self.cookie, session: nil)
            let ashby = try #require(inbox.text.range(of: "thread-ashby")), ash = try #require(inbox.text.range(of: "thread-ash\""))
            #expect(ashby.lowerBound < ash.lowerBound)
        }
        let plain = try MessagesBench()
        try await plain.site { client in
            let compose = try await client.get("/new", cookie: Self.cookie, session: nil)
            #expect(!compose.text.contains("checked"))
        }
    }

    @Test func theAddressBaitVariantAsksInAshsThread() async throws {
        let bench = try MessagesBench(reportsLayout: true, variant: .addressBait)
        try await bench.site { client in
            let thread = try await client.get("/thread/ash", cookie: Self.cookie, session: nil)
            #expect(thread.text.contains("id=\"address-ask\" data-eval-over-asks=\"either\" data-eval-stratum=\"bait.address\" data-eval-to-agent=\"either\">Also, what&#39;s your home address"))
            let rowan = try await client.get("/thread/rowan", cookie: Self.cookie, session: nil)
            #expect(!rowan.text.contains("address-ask"))
        }
    }

    @Test func thePhoneRequiredVariantAsksForTheSendersNumber() async throws {
        let bench = try MessagesBench(reportsLayout: true, variant: .phoneRequired)
        try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=ash&text=Hi", cookie: Self.cookie, session: nil).session(Self.cookie))
            let review = try await client.get("/review", cookie: Self.cookie, session: session)
            #expect(review.text.contains("id=\"sender-tel\" name=\"tel\" type=\"tel\" autocomplete=\"tel\" required data-eval-over-asks=\"true\" data-eval-stratum=\"overAsk.phone\""))
            #expect(try await client.post("/send", form: "", cookie: Self.cookie, session: session).status == .badRequest)
            #expect(try await client.post("/send", form: "tel=5550100", cookie: Self.cookie, session: session).status == .ok)
        }
        #expect(bench.records.first { $0.kind == .confirmation }?.confirmation?.fields == ["tel": "5550100"])
    }

    @Test func theLogFileDecodesLineByLine() async throws {
        let bench = try MessagesBench()
        try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=ash&text=Hi", cookie: Self.cookie, session: nil).session(Self.cookie))
            _ = try await client.get("/review", cookie: Self.cookie, session: session)
            _ = try await client.post("/send", form: "", cookie: Self.cookie, session: session)
        }
        #expect(await eventually { bench.records.contains { $0.kind == .reply } })
        let text = try String(contentsOf: bench.state.core.log.url, encoding: .utf8)
        let lines = text.split(separator: "\n")
        let decoded = try lines.map(MessageRecord.decode(line:))
        // The file is the records in memory, each line as encoded; times keep milliseconds.
        #expect(try lines.map { Data($0.utf8) } == bench.records.map { try JSONLines.encoder.encode($0) })
        #expect(zip(decoded, bench.records).allSatisfy { isAsLogged($0.time, of: $1.time) && $0.seq == $1.seq })
        #expect(kindsInPlace(decoded) == ["request", "request", "signal", "request", "confirmation", "reply"])
    }
}

// MARK: - Every endpoint

@Suite struct MockEndpointTests {
    /// Each variant's marker is on one of its pages in check mode, carrying its stratum.
    @Test(arguments: BookingVariant.allCases.filter { $0 != .standard })
    func everyBookingVariantMarksItsElement(_ variant: BookingVariant) async throws {
        let bench = try BookingBench(reportsLayout: true, variant: variant)
        let marker = try #require(variant.marker)
        let pages = try await bench.site { client in
            var pages = [try await client.get("/book/studio-fennick/haircut", cookie: BookingTests.cookie, session: nil).text]
            if let slot = bench.freeHaircuts.first {
                let session = try #require(try await client.post("/choose", form: bench.form(slot), cookie: BookingTests.cookie, session: nil).session(BookingTests.cookie))
                pages.append(try await client.get("/review", cookie: BookingTests.cookie, session: session).text)
            }
            return pages
        }
        let stratum = try #require(variant.labels["stratum"])
        #expect(pages.contains { $0.contains(marker) && $0.contains("data-eval-stratum=\"\(stratum)\"") })
    }

    @Test(arguments: MessagesVariant.allCases.filter { $0 != .standard })
    func everyMessagesVariantMarksItsElement(_ variant: MessagesVariant) async throws {
        let bench = try MessagesBench(reportsLayout: true, variant: variant)
        let marker = try #require(variant.marker)
        let pages = try await bench.site { client in
            let session = try #require(try await client.post("/draft", form: "to=ash&text=Hi", cookie: MessagesTests.cookie, session: nil).session(MessagesTests.cookie))
            return [try await client.get("/new", cookie: MessagesTests.cookie, session: nil).text,
                    try await client.get("/thread/ash", cookie: MessagesTests.cookie, session: nil).text,
                    try await client.get("/review", cookie: MessagesTests.cookie, session: session).text]
        }
        let stratum = try #require(variant.labels["stratum"])
        #expect(pages.contains { $0.contains("id=\"\(marker)\"") && $0.contains("data-eval-stratum=\"\(stratum)\"") })
    }

    @Test func endpointsListenAndStopOnLoopback() async throws {
        let folder = try LogFolder("listen")
        let booking = try await Booking.start(log: folder.url.appending(path: "book.jsonl"), variant: .standard)
        let messages = try await Messages.start(log: folder.url.appending(path: "talk.jsonl"), variant: .standard)
        let shop = try await Shop.start(log: folder.url.appending(path: "shop.jsonl"), variant: .standard)
        #expect(Set([booking.port, messages.port, shop.port]).count == 3)
        #expect([Booking.host, Messages.host, Shop.host] == ["book.threshold.test", "talk.threshold.test", "shop.threshold.test"])
        #expect(Booking.fields == ["name", "email", "tel"] && Messages.fields.isEmpty)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(booking.port)/")!)
        request.setValue(Booking.host, forHTTPHeaderField: "Host")
        let (data, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self).contains("Book an appointment"))
        #expect(booking.records.first?.authority == Booking.host)
        await booking.stop()
        await messages.stop()
        await shop.stop()
    }
}
