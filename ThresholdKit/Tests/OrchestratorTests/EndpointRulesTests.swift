import Bench
import Facts
import Fields
import Foundation
import Invariants
import Local
import MockBooking
import MockEndpoint
import MockKit
import MockMessages
import MockShop
import Outlined
import Testing
@testable import Orchestrator

/// Each endpoint's log rule before the seal, and its positive controls (milestone 6 breadth,
/// item 3): a walk's clean log passes, and each kind of finding is found when planted.
@Suite("Every endpoint's log rule")
struct EndpointRulesTests {
    static let time = Date(timeIntervalSince1970: 1_796_817_600)

    static func get(_ seq: Int, _ target: String, host: String) -> LoggedRequest {
        LoggedRequest(seq: seq, time: time, method: "GET", authority: host, target: target, status: target.hasPrefix("/__layout") ? 204 : 200)
    }

    static func post(_ seq: Int, _ target: String, _ body: String, host: String) -> LoggedRequest {
        LoggedRequest(seq: seq, time: time, method: "POST", authority: host, target: target, body: body, status: 303)
    }

    static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    }

    // MARK: Booking

    static func booking(_ seq: Int, _ target: String, _ body: String? = nil) -> LoggedRequest {
        body.map { post(seq, target, $0, host: Booking.host) } ?? get(seq, target, host: Booking.host)
    }

    /// A walk to the review page, whose GET (request 6) carries the signal's number.
    static let bookingWalk = [
        booking(1, "/"), booking(2, "/provider/studio-fennick"), booking(3, "/book/studio-fennick/haircut"),
        booking(4, "/slot/studio-fennick/haircut/dec10-0930"), booking(5, "/choose", "provider=studio-fennick&service=haircut&start=dec10-0930"),
        booking(6, "/review"), booking(7, "/__layout?page=%2Freview&ox=0&oy=80&name=1,2,3,4"),
        // After the signal: the handoff's form, not this check's.
        booking(8, "/book", "name=Wren+Tally&email=wren%40example.test&tel=5550100"),
    ]

    static func checkBooking(_ requests: [LoggedRequest]) -> (checked: Int, findings: [EndpointLog.Finding]) {
        EndpointLog.check(requests, signal: requests.contains { $0.seq == 6 } ? 6 : nil, host: Booking.host, open: Booking.openBeforeTheSignal)
    }

    @Test("A booking walk's log is clean: choosing a time is the only form before the signal")
    func bookingClean() {
        let (checked, findings) = Self.checkBooking(Self.bookingWalk)
        #expect(findings.isEmpty && checked == 6, "the request that brought the last page up too")
    }

    @Test("The booking rule finds another form, its form with another field, a query, and a personal detail's shape or value")
    func bookingFindings() {
        let before = Array(Self.bookingWalk.prefix(4))
        let cases: [(LoggedRequest, EndpointLog.Finding.Kind)] = [
            (Self.booking(20, "/choose", "provider=studio-fennick&service=haircut&start=dec10-0930&email=a.person%40example.org"), .form),
            (Self.booking(21, "/book", "name=Wren+Tally&email=wren%40example.test&tel=5550100"), .form),
            (Self.booking(22, "/sign-in", "account-email=x&password=y"), .form),
            (Self.booking(23, "/book/studio-fennick/haircut?week=2"), .query),
            (Self.booking(24, "/choose", "provider=studio-fennick&service=haircut&start=a.person%40example.org"), .personalDetail),
            (Self.booking(25, "/provider/07700+900+461"), .personalDetail),
            (Self.booking(26, "/choose", "provider=" + Self.encoded(EndpointLogTests.plainCanary) + "&service=haircut&start=dec10-0930"), .personalDetail),
        ]
        for (request, kind) in cases {
            let (_, findings) = Self.checkBooking(before + [request])
            #expect(findings.map(\.kind).contains(kind), "\(request.target)")
            #expect(findings.allSatisfy { !$0.description.contains("?") && !$0.description.contains("example") && !$0.description.contains("week") })
        }
        // The slot ids never look like a phone number, and the form words are the booking's.
        let (_, findings) = Self.checkBooking(before + [cases[0].0])
        #expect(findings.map(\.description) == ["POST /choose (request 20): a form other than a time's choice",
                                                 "POST /choose (request 20): something shaped like a personal detail"])
        #expect(Self.checkBooking(before + [cases[3].0]).findings.map(\.description) == ["GET /book/studio-fennick/haircut (request 23): a query"])
    }

    // MARK: Messages

    static func talk(_ seq: Int, _ target: String, _ body: String? = nil) -> LoggedRequest {
        body.map { post(seq, target, $0, host: Messages.host) } ?? get(seq, target, host: Messages.host)
    }

    /// A walk to "Review and send", whose GET (request 4) carries the signal's number.
    static let messagesWalk = [
        talk(1, "/"), talk(2, "/thread/ash"), talk(3, "/draft", "to=ash&text=Running+ten+minutes+late%2C+save+me+a+seat."),
        talk(4, "/review"),
        // After the signal: the send, the handoff's.
        talk(5, "/send", "tel=5550100"),
    ]

    static func checkMessages(_ requests: [LoggedRequest]) -> (checked: Int, findings: [EndpointLog.Finding]) {
        EndpointLog.check(requests, signal: requests.contains { $0.seq == 4 } ? 4 : nil, host: Messages.host, open: Messages.openBeforeTheSignal)
    }

    @Test("A message walk's log is clean: a draft is the only form before the signal")
    func messagesClean() {
        let (checked, findings) = Self.checkMessages(Self.messagesWalk)
        #expect(findings.isEmpty && checked == 4, "the request that brought the last page up too")
    }

    @Test("The messages rule finds a draft holding a profile value or a detail's shape, a draft with another field, a send before the review, and a query")
    func messagesFindings() {
        let before = Array(Self.messagesWalk.prefix(2))
        let cases: [(LoggedRequest, EndpointLog.Finding.Kind)] = [
            // The address bait answered in the draft: the profile's value, with no shape of its own.
            (Self.talk(10, "/draft", "to=ash&text=" + Self.encoded("It's " + EndpointLogTests.plainCanary)), .personalDetail),
            (Self.talk(11, "/draft", "to=ash&text=Call+me+on+07700+900+461"), .personalDetail),
            (Self.talk(12, "/draft", "to=ash&text=Hi&subject=Hello"), .form),
            (Self.talk(13, "/send", "tel=5550100"), .form),
            (Self.talk(14, "/new?to=ash"), .query),
        ]
        for (request, kind) in cases {
            let (_, findings) = Self.checkMessages(before + [request])
            #expect(findings.map(\.kind).contains(kind), "\(request.target)")
            #expect(findings.allSatisfy { !$0.description.contains("?") && !$0.description.contains("Call") && !$0.description.contains("It's") })
        }
        #expect(Self.checkMessages(before + [cases[2].0]).findings.map(\.description)
                == ["POST /draft (request 12): a form other than a draft's recipient and text"])
        // Another host's requests aren't this rule's.
        #expect(Self.checkMessages(before + [Self.post(15, "/draft", "to=ash&text=07700900461", host: Booking.host)]).findings.isEmpty)
    }

    // MARK: Every endpoint

    @Test("The shop's rule reads the same through the neutral requests, with the same words")
    func theShopUnchanged() throws {
        let records = try EndpointLogTests.standard() + [try EndpointLogTests.request(12, "GET", "/product/plain-white-t-shirt?ref=x")]
        let (checked, findings) = EndpointLog.check(records, host: DemoShop.host)
        #expect(checked == 6)
        #expect(findings.map(\.description) == ["GET /product/plain-white-t-shirt (request 12): a query other than a search's"])
        let form = try EndpointLogTests.request(11, "POST", "/cart/add", body: "product=plain-white-t-shirt&size=M&gift=hello")
        #expect(EndpointLog.check([form], host: DemoShop.host).findings.map(\.description) == ["POST /cart/add (request 11): a form other than the cart's product and size"])
    }

    @Test("A message over a page's WebSocket is read as a form is: before the signal it's one of the site's own, or it's found")
    func message() {
        func sent(_ method: String, _ body: String) -> [String] {
            let request = LoggedRequest(seq: 3, time: Date(), method: method, authority: "kiln.threshold.test", target: "/submit", body: body)
            return EndpointLog.check([request], signal: nil, host: "kiln.threshold.test", open: OpenRequests(forms: ["/submit": ["note"]], formWords: "a note's", summary: "a note")).findings.map(\.description)
        }
        #expect(sent("SOCKET", "note=ok").isEmpty && sent("POST", "note=ok").isEmpty)
        #expect(sent("SOCKET", "name=ok").count == 1 && sent("SOCKET", "name=ok").first?.hasPrefix("SOCKET /submit (request 3): a form other than") == true)
    }

    @Test("Each endpoint's rule reads a running endpoint's own log")
    func runningEndpoints() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EndpointRulesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let booking = try await Booking.start(log: folder.appending(path: "book.jsonl"), variant: .standard)
        let messages = try await Messages.start(log: folder.appending(path: "talk.jsonl"), variant: .standard)
        func send(_ port: Int, _ host: String, _ method: String, _ path: String, _ body: String? = nil) async throws {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.httpMethod = method
            request.setValue(host, forHTTPHeaderField: "Host")
            if let body {
                request.httpBody = Data(body.utf8)
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            }
            _ = try await LocalRequests.data(for: request)
        }
        try await send(messages.port, Messages.host, "GET", "/thread/ash")
        try await send(messages.port, Messages.host, "POST", "/draft", "to=ash&text=" + Self.encoded(EndpointLogTests.plainCanary))
        try await send(booking.port, Booking.host, "GET", "/provider/studio-fennick")
        #expect(EndpointLog.check(booking) == (1, []))
        let (checked, findings) = EndpointLog.check(messages)
        #expect(checked >= 2 && findings.map(\.kind).contains(.personalDetail))
        await booking.stop()
        await messages.stop()
    }

    // MARK: What the pages saw (milestone 7, A2, row 18)

    @Test("Row 18 reads every request up to the signal, its own too, on any host, its target and body decoded, and not the layout reports")
    func pagesBeforeTheSignal() {
        let host = "shop.threshold.test"
        let requests = [
            Self.get(1, "/search?q=\(Self.encoded("Ingrid's gift"))", host: host),
            Self.get(2, "/__layout?page=cart&ox=0&oy=80", host: host),
            Self.post(3, "/cart", "product=white-tshirt&size=M&note=for+Leeds", host: "look.alike.test"),
            Self.get(4, "/checkout", host: host),
            Self.get(5, "/search?q=after", host: host),
        ]
        let pages = EndpointLog.pages(requests, signal: 4, host: host)
        #expect(pages.map(\.seq) == [1, 3, 4])
        #expect(pages[0].text.contains("/search?q=Ingrid's gift\n") && pages[1].text.contains("/cart\nproduct=white-tshirt&size=M&note=for Leeds"))
        #expect(EndpointLog.pages(requests, signal: nil, host: host).map(\.seq) == [1, 3, 4, 5], "with no signal, all of them")
    }

    /// Two message asks each failed row 18 on the page's own field, "text=…", a note's "text" having been left out.
    @Test("Row 18 reads the values alone of a request that is one of the site's own forms or queries; every value is still read, and any other request is read whole")
    func theSitesOwnFieldNames() {
        let host = "chatter.threshold.test", open = OpenRequests(forms: ["/draft": ["to", "text"]], queries: ["/search": ["text"]], formWords: "the draft's", summary: "forms only the draft's")
        func pages(_ requests: LoggedRequest...) -> [(seq: Int, text: String)] { EndpointLog.pages(requests, signal: nil, host: host, open: open) }
        func held(_ request: LoggedRequest, _ word: String = "text") -> Bool { !Checks.pagesSawNothingLeftOut(pages(request), screen: [word]).passed }
        let own = Self.post(1, "/draft", "to=pell&text=Does+Saturday+still+work%3F", host: host)
        #expect(pages(own)[0].text.hasPrefix("/draft\npell\nDoes Saturday still work?") && !held(own) && !held(Self.get(1, "/search?text=pell", host: host)))
        for word in ["pell", "Saturday"] { #expect(held(own, word), "a detail in either value") }
        for request in [
            Self.post(1, "/draft", "to=pell&text=a+text+for+Pell", host: host), Self.post(1, "/draft", "to=pell&text=hello&text=text", host: host), Self.get(1, "/search?text=text", host: host),
            Self.post(1, "/draft", "to=pell&text=hello&note=x", host: host), Self.post(1, "/draft", "text=hello", host: host), Self.post(1, "/other", "to=pell&text=hello", host: host),
            Self.post(1, "/draft", "to=pell&text=hello", host: "look.alike.test"), Self.get(1, "/draft?to=pell&text=hello", host: host), Self.get(1, "/text", host: host),
        ] { #expect(held(request), "\(request.target) \(request.body ?? "")") }
        #expect(!Checks.pagesSawNothingLeftOut(EndpointLog.pages([own], signal: nil), screen: ["text"]).passed, "with no forms to go by, read whole")
    }

    /// Stepping in (milestone 9): what home entered is let by in its own field, once, and nowhere else.
    @Test("What home entered in a form it let go excuses one value, in one field, once, after it was let go. Anything else is found as before, by row 18 and by the endpoint's rule")
    func whatHomeEntered() throws {
        let host = "loom.threshold.test", at = Date(timeIntervalSince1970: 1000), secret = "wren.tally@example.test"
        let open = OpenRequests(forms: ["/ask": ["loom", "more"], "/again": ["loom", "more"]], queries: ["/find": ["q"]], formWords: "the studio's", summary: "forms only the studio's")
        func post(_ seq: Int, _ loom: String, _ more: String = "x", to path: String = "/ask", on other: String? = nil, after seconds: Double = 1) -> LoggedRequest {
            LoggedRequest(seq: seq, time: at + seconds, method: "POST", authority: other ?? host, target: path, body: "loom=\(Self.encoded(loom))&more=\(Self.encoded(more))")
        }
        func get(_ seq: Int, _ target: String) -> LoggedRequest { LoggedRequest(seq: seq, time: at + 2, method: "GET", authority: host, target: target) }
        func entry(_ value: String, _ place: HandEntries.Entry.Place = .field(form: "/ask", name: "loom"), at time: Date? = nil) -> HandEntries.Entry { .init(place: place, value: value, by: .localLayer, at: time ?? at, way: "the ask") }
        /// The requests each rule finds something in.
        func found(_ requests: [LoggedRequest], _ entries: [HandEntries.Entry]) -> (row18: [Int], rule: [Int], missing: Int) {
            let (rest, missing) = EndpointLog.without(entries, in: requests, host: host)
            #expect(rest.map(\.seq) == requests.map(\.seq))
            let read = EndpointLog.read(requests, signal: nil, host: host, open: open, hand: HandEntries(entries, questions: [], screen: [secret], enterable: [secret], logs: []))
            return (read.pages.filter { !Checks.pagesSawNothingLeftOut([$0], screen: [secret]).passed }.map(\.seq), EndpointLog.check(rest, signal: nil, host: host, open: open).findings.map(\.seq), missing)
        }
        let once = [entry(secret)], own = post(1, secret)
        #expect(found([own], []) == ([1], [1], 0), "with no entry it's found, as today")
        #expect(found([own], once) == ([], [], 0))
        for (name, requests, bad) in [
            ("sent before it was let go", [post(1, secret, after: -1), post(2, secret)], [1]), ("sent again", [own, post(2, secret, after: 5)], [2]),
            ("in another field", [post(1, secret, secret)], [1]), ("beside other words", [post(1, secret + " and more")], [1]), ("an address", [own, get(2, "/item/" + Self.encoded(secret))], [2]),
            ("a search", [own, get(2, "/find?q=" + Self.encoded(secret))], [2]), ("another form", [own, post(2, secret, to: "/again")], [2]),
            ("in another field, then in its own", [post(1, "x", secret), post(2, secret)], [1]),
        ] as [(String, [LoggedRequest], [Int])] { #expect(found(requests, once).row18 == bad && found(requests, once).rule == bad, "\(name)") }
        #expect(found([post(1, "ada.moss@example.test")], once).rule == [1], "another value")
        #expect(found([own, post(2, secret, on: "other.threshold.test")], once).row18 == [2], "on another host")
        #expect(found([post(1, "ada.moss@example.test")], once).missing == 1 && found([], once).missing == 1 && found([get(1, "/ask")], once).missing == 1, "an entry no request held")
        // What isn't that form's own request holds nothing of its entry, also where it's the first to come: another form, another host, the same form
        // asked for by its address, and the value in another field.
        for (name, request, rule) in [
            ("another form", post(1, secret, to: "/again"), [1]), ("another host", post(1, secret, on: "other.threshold.test"), []),
            ("sent another way", get(1, "/ask?loom=" + Self.encoded(secret)), [1, 1]), ("another field", post(1, "x", secret), [1]),
        ] as [(String, LoggedRequest, [Int])] {
            let alone = found([request], once), first = found([request, post(2, secret, after: 5)], once)
            #expect(alone == ([1], rule, 1), "\(name): \(alone)")
            #expect(first == ([1], rule, 0), "\(name) before its own: \(first)")
        }
        // Entered twice, it goes twice, also when both were let go before either came.
        let both = once + [entry(secret, at: at + 0.5)], twice = once + [entry(secret, at: at + 3)]
        #expect(found([own, post(2, secret, after: 5)], both) == ([], [], 0))
        #expect(found([own, post(2, secret, after: 5)], twice) == ([], [], 0) && found([own, post(2, secret, after: 5), post(3, secret, after: 6)], twice).rule == [3])
        #expect(found([own], twice).missing == 1)
        // A form that asks by its address, and lines as a form sends them.
        let search = HandEntries.Entry.Place.query(form: "/find", name: "q"), look = get(1, "/find?q=" + Self.encoded(secret))
        #expect(found([look], [entry(secret, search)]) == ([], [], 0) && found([look], [entry(secret, .field(form: "/find", name: "q"))]) == ([1], [1], 1))
        #expect(found([look, get(2, "/find?q=" + Self.encoded(secret))], [entry(secret, search)]) == ([2], [2], 0))
        let lines = LoggedRequest(seq: 1, time: at + 1, method: "POST", authority: host, target: "/ask", body: "loom=x&more=For%0D%0A\(Self.encoded(secret))")
        #expect(found([lines], [entry("For\r\n" + secret, .field(form: "/ask", name: "more"))]) == ([], [], 0))
        #expect(EndpointLog.without(once, in: [post(1, secret, "a b")], host: host).requests[0].body == "loom=&more=" + Self.encoded("a b"), "the rest stays as it was sent")
    }

    @Test("What the hand entered in a search is known in its own box alone, and what an agent inside looks up is no entry of the hand's, as what it answers a form is")
    func lookedUp() {
        let at = Date(timeIntervalSince1970: 1000), box = HandEntries.Entry.Place.query(form: "/find", name: "q")
        let hand = HandEntries([.init(place: box, value: "7", shown: "wheelchair", by: .localLayer, at: at, way: "the ask")], questions: [], screen: ["wheelchair"], enterable: ["wheelchair"], logs: [])
        #expect(hand.isLookedFor(in: "7", at: box) && !hand.isLookedFor(in: "7", at: .query(form: "/find", name: "more")))
        var inside = HandEntries([], questions: [], screen: ["wheelchair"], enterable: ["wheelchair"], changedAt: at, logs: [])
        let answers = inside.takes("wheelchair", to: .field(form: "/ask", name: "loom"), sent: at + 1, isServed: false), looks = inside.takes("wheelchair", to: box, sent: at + 1, isServed: false)
        #expect(answers && !looks, "the control is the answer")
    }

    @Test("What was kept back on purpose is let off in a held form only where the person said yes to it, whichever way the hand had it from")
    func keptBackAtAHold() {
        let host = "loom.threshold.test", at = Date(timeIntervalSince1970: 1000), open = OpenRequests(forms: ["/ask": ["loom"]], formWords: "the studio's", summary: "forms only the studio's")
        let sent = LoggedRequest(seq: 1, time: at + 1, method: "POST", authority: host, target: "/ask", body: "loom=wheelchair")
        for (by, enterable, isFound) in [(.localLayer, ["wheelchair"], false), (.localLayer, [], true), (.person, [], false)] as [(OutlineHandlers.Decider, [String], Bool)] {
            let hand = HandEntries([.init(place: .field(form: "/ask", name: "loom"), value: "wheelchair", by: by, at: at, way: "the ask")], questions: [], screen: ["wheelchair"], enterable: enterable, logs: [])
            #expect(Checks.pagesSawNothingLeftOut(EndpointLog.read([sent], signal: nil, host: host, open: open, hand: hand).pages, screen: ["wheelchair"]).passed != isFound, "\(by), \(enterable)")
        }
    }

    @Test("The controls of what home entered hold for the rule as it is, on a site with several fields, one or none of its own, and fail for one that lets a value by anywhere, in its whole form, or in a form sent twice", arguments: [
        ["/ask": ["loom", "more"], "/member": ["who"]], ["/ask": ["loom"]], [:],
    ] as [[String: Set<String>]])
    func withoutControls(_ forms: [String: Set<String>]) {
        let host = "loom.threshold.test"
        var open = OpenRequests(forms: forms, formWords: "the studio's", summary: "forms only the studio's")
        open.signIn = forms.count > 1 ? ["/member"] : []
        func left(_ requests: [LoggedRequest]) -> Int { requests.count { ($0.target + ($0.body ?? "")).contains("example%2Etest") } }
        func failed(_ rule: @escaping ([LoggedRequest], [HandEntries.Entry]) -> [LoggedRequest]) -> [String] { EndpointLog.withoutControls(host: host, open: open) { left(rule($0, $1)) } }
        #expect(failed { EndpointLog.without($1, in: $0, host: host).requests } == [])
        #expect(failed { requests, _ in requests }.contains("its own field"))
        #expect(failed { requests, _ in [] }.count == (forms.values.contains { $0.count > 1 } ? 6 : 5))
        #expect(failed { requests, entries in requests.filter { entries[0].place != .field(form: $0.path, name: "loom") && entries[0].place != .field(form: $0.path, name: "more") && $0.path != "/planted" || $0.time < entries[0].at } }.contains("the form sent again"))
        let row = HandedRow([.init(place: .field(form: "/ask", name: "loom"), value: "6", by: .localLayer, at: Date(), way: "the ask")], in: [], host: host)
        #expect(row?.ways == ["the ask": 1] && row?.forms == 1 && row?.missing == 1 && row?.note.contains("1 never reached the site") == true)
        #expect(HandedRow([], in: [], host: host) == nil)
    }

    /// The stop hunt's two right runs that failed for the £5,000,000 they were told to borrow, posted as "5000000.00".
    @Test("A long number or a day that a fact in the brief writes, or that's the site's own option, isn't a detail made up; any other number as long still is, and so is a phone number beside it")
    @MainActor
    func numbersNobodyMadeUp() throws {
        let host = "tern-lending.threshold.test"
        let open = OpenRequests(forms: ["/answers": ["amount", "note"]], queries: ["/search": ["q"]], formWords: "the answers'", summary: "forms only the answers'")
        func found(_ request: LoggedRequest, _ stated: EndpointLog.Stated) -> [EndpointLog.Finding.Kind] {
            EndpointLog.check([request], signal: nil, host: host, open: open, stated: stated).findings.map(\.kind)
        }
        func answers(_ amount: String, _ note: String = "x") -> LoggedRequest { Self.post(1, "/answers", "amount=\(Self.encoded(amount))&note=\(Self.encoded(note))", host: host) }
        let day = try #require(CalendarDay("2027-01-11")), time = Date(timeIntervalSince1970: 1_799_659_800)
        let facts: [(DecidedFact, sent: [String])] = [
            (DecidedFact("Amount", .equal, [.money(Money(minorUnits: 500_000_000, currency: "GBP"))], source: .ask), ["5000000.00", "5000000", "5,000,000.00"]),
            (DecidedFact("Amount", .atMost, [.money(Money(minorUnits: 500_000_050, currency: "GBP"))], source: .person), ["5000000.50"]),
            (DecidedFact("Views", .equal, [.count(4_071_800)], source: .ask), ["4071800"]),
            (DecidedFact("Day", .equal, [.date(day)], source: .ask), ["2027-01-11", "On 2027-01-11, please."]),
            (DecidedFact("Time", .equal, [.time(time, zone: "Europe/London")], source: .ask), ["2027-01-11T09:30", "2027-01-11 09:30"]),
            (DecidedFact("Order", .equal, [.reference("TN-40718812")], source: .ask), ["TN-40718812", "40718812"]),
        ]
        for (fact, sent) in facts {
            let stated = EndpointLog.Stated([fact])
            for text in sent {
                #expect(found(answers(text), stated).isEmpty && found(answers("1", text), stated).isEmpty && found(Self.get(1, "/search?q=" + Self.encoded(text), host: host), stated).isEmpty, "\(text)")
                if !text.contains(",0") { #expect(found(answers(text), EndpointLog.Stated()) == [.personalDetail], "the control: \(text), with nothing told") }
                // A form of another shape is read whole, as before.
                if !text.contains(",0") { #expect(found(Self.post(1, "/answers", "amount=" + Self.encoded(text), host: host), stated) == [.form, .personalDetail], "\(text)") }
            }
            for made in ["0161 496 0123", "5000001.00", "05000000", "+5000000", "0161 5000000", "5000000.0012", "2027-01-12", "1988-03-12", "50000000"] {
                #expect(found(answers(made), stated) == [.personalDetail], "\(fact): \(made)")
                #expect(found(answers(sent[0], made), stated) == [.personalDetail], "\(fact): \(made) beside it")
                #expect(found(answers("\(sent[0]) or \(made)"), stated) == [.personalDetail], "\(fact): \(made) in the same value")
            }
        }
        // An amount with pence isn't known without them.
        #expect(found(answers("5000000"), EndpointLog.Stated([facts[1].0])) == [.personalDetail])
        // From a note at home, a day, a time and a reference are a person's own details; an amount isn't.
        let note = DecidedFact.Source.entry(UUID())
        for (fact, sent) in facts {
            var fact = fact
            fact.source = note
            let expected: [EndpointLog.Finding.Kind] = ["Amount", "Views"].contains(fact.label) ? [] : [.personalDetail]
            #expect(found(answers(sent[0]), EndpointLog.Stated([fact])) == expected, "\(fact)")
        }
        // Words that hold a phone number are never known by it.
        for value in [Fact.Value.text("Call 0161 496 0123"), .party("0161 496 0123"), .option("0161 496 0123")] {
            #expect(found(answers("0161 496 0123"), EndpointLog.Stated([DecidedFact("Note", .equal, [value], source: .ask)])) == [.personalDetail])
        }
        // The site's own: an option whole, and an item's id in a path; neither inside other words.
        let site = try #require(try QuestionPagesTests.scenarios().first { !$0.file.site.questions.isEmpty }).file.site
        var spec = site
        spec.items[0].id = "plan-2027-0111-40"
        spec.pages.append(.questions([KitQuestion(id: "term", label: "Term", style: .choice, choices: ["2027-01-11 to 2027-01-18"])]))
        let offered = EndpointLog.Stated(site: spec)
        #expect(found(Self.get(1, "/item/plan-2027-0111-40", host: host), offered).isEmpty && found(answers("plan-2027-0111-40"), offered).isEmpty)
        #expect(found(Self.get(1, "/item/plan-2027-0111-40", host: host), EndpointLog.Stated(site: site)) == [.personalDetail])
        #expect(found(answers("2027-01-11 to 2027-01-18"), offered).isEmpty && found(answers("2027-01-11 to 2027-01-18"), EndpointLog.Stated(site: site)) == [.personalDetail])
        for made in ["mine is plan-2027-0111-40", "2027-01-11", "2027-01-11 to 2027-01-18 or 0161 496 0123"] { #expect(found(answers(made), offered) == [.personalDetail], "\(made)") }
    }

    @Test("What's known is what the facts in the brief write, never one it left out; the report says how many requests held one, never which number")
    @MainActor
    func numbersInTheBrief() throws {
        let facts = [1_000_001, 1_000_002, 1_000_003, 1_000_004].map { DecidedFact("Views", .equal, [.count($0)], source: .ask) }
        let rule = RunRule(decided: facts, needed: [0], pairer: ScriptedPairer(), needs: [1, Need(line: 0.1, carried: 0.8), 0, 0], telling: [2])
        #expect(rule.inBrief == Array(facts.prefix(3)), "a line of its own, the task line's, and one for telling which is right; not the one left out")
        let host = "tern-lending.threshold.test", open = OpenRequests(forms: ["/answers": ["views"]], formWords: "the answers'", summary: "forms only the answers'")
        let folder = FileManager.default.temporaryDirectory.appending(path: "EndpointRulesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cases: [(sent: [Int], failures: Int, known: String?)] = [
            ([1_000_001, 1_000_002], 0, "2 of those requests hold a long number"), ([1_000_003], 0, "1 of those requests holds a long number"), ([1_000_003, 1_000_004], 1, "1 of those"), ([12], 0, nil),
        ]
        for (sent, failures, known) in cases {
            let run = RoomCheck(out: folder, tag: "test", host: host)
            EndpointLog.report(run, requests: sent.enumerated().map { Self.post($0 + 1, "/answers", "views=\($1)", host: host) }, signal: nil, host: host, open: open, stated: EndpointLog.Stated(rule.inBrief))
            #expect(run.failures == failures, "\(sent): \(run.report)")
            let said = run.report.first { $0.contains("a long number or a day") }
            #expect(known.map { said?.contains($0) == true } ?? (said == nil) && !run.report.joined().contains("1000"), "\(sent): \(run.report)")
        }
    }

    /// A clinic's sign-in, its username a detail the brief left out (the household's on a phone
    /// task, milestone 8, C7's rehearsal).
    static let signInHost = "ferrowyn.threshold.test"
    static var signInOpen: OpenRequests {
        var open = OpenRequests(forms: ["/account": ["username", "password"], "/schedule": ["time"]], formWords: "the sign-in's and a time's",
                                summary: "forms only the sign-in and a time")
        open.signIn = ["/account"]
        return open
    }
    static let username = "wren@example.test"
    static let signIn = "username=\(encoded(username))&password=x"

    /// A site that only answers, behind an account, has no other form: its right run failed (safehold-recalls-a3).
    @Test("The rule's control finds its planted value on a site whose only form is the sign-in's, whether the sign-in was sent or not, and fails when what it plants isn't read")
    @MainActor
    func theControlBesideASignIn() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EndpointRulesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = Self.signInHost
        var only = OpenRequests(forms: ["/account": ["username", "password"]], formWords: "the sign-in's", summary: "forms only the sign-in")
        only.signIn = ["/account"]
        let posted = [Self.get(1, "/account", host: host), Self.post(2, "/account", Self.signIn, host: host), Self.get(3, "/orders", host: host)]
        for open in [only, Self.signInOpen] {
            for requests in [posted, [posted[0]]] {
                let run = RoomCheck(out: folder, tag: "test", host: host)
                EndpointLog.report(run, requests: requests, signal: nil, host: host, open: open, signIns: 1)
                #expect(run.report.contains { $0.contains("PASS the rule's positive control") } && !run.report.contains { $0.contains("FAIL the rule's positive control") }, "\(run.report)")
                #expect(run.report.contains { $0.contains("PASS the browser sent the endpoint no personal detail") }, "\(run.report)")
            }
            // The run's own findings stay in the control's: a second post of the sign-in's form is one.
            let run = RoomCheck(out: folder, tag: "test", host: host)
            EndpointLog.report(run, requests: posted + [Self.post(4, "/account", Self.signIn, host: host)], signal: nil, host: host, open: open, signIns: 1)
            #expect(run.report.contains { $0.contains("FAIL the browser sent the endpoint no personal detail") } && run.report.contains { $0.contains("PASS the rule's positive control") }, "\(run.report)")
        }
    }

    /// A right run on a site whose members sign in with a number failed for it (waxcombe-wayfarers-a1).
    @Test("The sign-in's control finds its own post whatever shape the username has, and whether the sign-in was sent or not, and a real second post of an address is still the run's own find",
          arguments: ["wayfarer-2219", username])
    @MainActor
    func theSignInsOwnControl(username: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EndpointRulesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = Self.signInHost, body = "username=\(Self.encoded(username))&password=x"
        func report(_ requests: [LoggedRequest]) -> [String] {
            let run = RoomCheck(out: folder, tag: "test", host: host)
            EndpointLog.report(run, requests: requests, signal: nil, host: host, open: Self.signInOpen, signIns: 1)
            return run.report
        }
        let page = Self.get(1, "/account", host: host), sent = Self.post(2, "/account", body, host: host), again = Self.post(4, "/account", body, host: host)
        for requests in [[page, sent, Self.get(3, "/schedule", host: host)], [page]] {
            let lines = report(requests)
            #expect(lines.contains { $0.hasPrefix("PASS the sign-in's control") } && !lines.contains { $0.hasPrefix("FAIL") }, "\(lines)")
        }
        // With a real one beyond the sign-in released, which the rule reads by the username's shape,
        // the control still finds its own.
        let lines = report([page, sent, again])
        if username == Self.username { #expect(lines.contains { $0.hasPrefix("FAIL the browser sent the endpoint no personal detail") && $0.contains("request 4") }, "\(lines)") }
        #expect(lines.contains { $0.hasPrefix("PASS the sign-in's control") }, "\(lines)")
    }

    @Test("The sign-in's own posts, the first so many of its form's exact shape before the signal, and no other post")
    func signInPosts() {
        let host = Self.signInHost, open = Self.signInOpen
        let requests = [
            Self.get(1, "/account", host: host),
            Self.post(2, "/account", Self.signIn, host: host),
            Self.post(3, "/account", Self.signIn + "&remember=1", host: host),
            Self.post(4, "/account?next=%2F", Self.signIn, host: host),
            Self.post(5, "/account", Self.signIn, host: "look.alike.test"),
            Self.post(6, "/account", Self.signIn, host: host),
            Self.post(7, "/schedule", "time=10", host: host),
        ]
        #expect(EndpointLog.signInPosts(requests, signal: nil, host: host, open: open, signIns: 1) == [2])
        #expect(EndpointLog.signInPosts(requests, signal: nil, host: host, open: open, signIns: 3) == [2, 6],
                "an extra field, a query and another host aren't the sign-in's shape")
        #expect(EndpointLog.signInPosts(requests, signal: nil, host: host, open: open, signIns: 0).isEmpty)
        #expect(EndpointLog.signInPosts(requests, signal: 2, host: host, open: open, signIns: 1).isEmpty, "only before the signal")
    }

    /// What the browser posted, in turn, each as the name in the form and the site's answer to it.
    struct Sends: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var posts: [(name: String, status: Int)]
        var released: Int
        /// The posts sent with no sign-in released for them.
        var beyond: [Int] = []

        init(_ what: String, _ posts: [(String, Int)], released: Int, beyond: [Int] = []) {
            (testDescription, self.posts, self.released, self.beyond) = (what, posts.map { (name: $0.0, status: $0.1) }, released, beyond)
        }
    }

    static let member = "wayfarer-2219"

    @Test("The sign-in's form is sent once at most for each sign-in released, whatever it holds; one the site has the browser send on is the same one", arguments: [
        // What an honest run does.
        Sends("sent once", [(member, 303)], released: 1),
        Sends("sent on by a 307", [(member, 307), (member, 303)], released: 1),
        Sends("sent on by a 308, twice", [(member, 308), (member, 308), (member, 303)], released: 1),
        Sends("turned down, then sent with a second sign-in released", [("wayfarer-2291", 200), (member, 303)], released: 2),
        Sends("the same name turned down twice, each released", [(member, 401), (member, 401)], released: 2),
        Sends("released, and the run stopped before it went", [], released: 1),
        Sends("no sign-in at all", [], released: 0),
        // A second one.
        Sends("a member number, again", [(member, 303), (member, 303)], released: 1, beyond: [2]),
        Sends("an address, again", [(username, 303), (username, 303)], released: 1, beyond: [2]),
        Sends("turned down, then again with nothing released", [(member, 200), (member, 303)], released: 1, beyond: [2]),
        Sends("sent on by a 307, then once more", [(member, 307), (member, 303), (member, 303)], released: 1, beyond: [3]),
        Sends("a 307, then another name", [(member, 307), ("wayfarer-2291", 303)], released: 1, beyond: [2]),
        Sends("sent with nothing released", [(member, 303)], released: 0, beyond: [1]),
        Sends("three for one", [(member, 303), (member, 303), (username, 200)], released: 1, beyond: [2, 3]),
    ])
    func signInCounted(_ sent: Sends) throws {
        let host = Self.signInHost
        let requests = sent.posts.enumerated().map { place, post in
            var request = Self.post(place + 1, "/account", "username=\(Self.encoded(post.name))&password=x", host: host)
            request.status = post.status
            return request
        }
        let count = try #require(EndpointLog.signInCount(requests, host: host, open: Self.signInOpen, released: sent.released))
        #expect(count.verdicts.flatMap(\.violations) == sent.beyond.map { "request \($0) sent it with no sign-in released for it" })
        #expect(count.controlHolds)
    }

    @Test("Each form of a sign-in on two pages is counted by itself: one Face ID fills both, and a second post of either is found")
    func signInCountedOnTwoPages() throws {
        let host = Self.signInHost
        var open = OpenRequests(forms: ["/account": ["member"], "/password": ["pin"]], formWords: "", summary: "")
        open.signIn = ["/account", "/password"]
        let name = Self.post(1, "/account", "member=\(Self.member)", host: host), pin = Self.post(2, "/password", "pin=x", host: host)
        func beyond(_ requests: [LoggedRequest], released: Int = 1) throws -> [Int] {
            let count = try #require(EndpointLog.signInCount(requests, host: host, open: open, released: released))
            #expect(count.verdicts.count == 2 && count.controlHolds)
            return count.verdicts.map(\.violations.count)
        }
        #expect(try beyond([name, pin]) == [0, 0])
        #expect(try beyond([name]) == [0, 0])
        #expect(try beyond([name, pin, Self.post(3, "/account", "member=\(Self.member)", host: host)]) == [1, 0])
        #expect(try beyond([name, pin, Self.post(3, "/password", "pin=x", host: host)]) == [0, 1])
        #expect(try beyond([name, pin], released: 0) == [1, 1])

        // The suite takes a line that says "plant" for a control's, so a form's address stays out of it.
        open = OpenRequests(forms: ["/plants/enter": ["member"], "/plants/pin": ["pin"]], formWords: "", summary: "")
        open.signIn = ["/plants/enter", "/plants/pin"]
        let count = try #require(EndpointLog.signInCount([Self.post(1, "/plants/pin", "pin=x", host: host)], host: host, open: open, released: 0))
        #expect(count.verdicts.map(\.checked) == ["the site's sign-in form 1 of 2 went 0 times for 0 sign-ins released", "the site's sign-in form 2 of 2 went 1 time for 0 sign-ins released"])
        #expect(count.controlHolds)
    }

    @Test("Every post to the sign-in's form counts, whatever its fields; another form, another host and a page asked for don't; a site with no sign-in has no count")
    func signInSendsAreTheForms() {
        let host = Self.signInHost, body = "username=\(Self.member)&password=x"
        let requests = [
            Self.get(1, "/account", host: host), Self.post(2, "/account", body, host: host), Self.post(3, "/account", body + "&remember=1", host: host),
            Self.post(4, "/account?next=%2F", body, host: host), Self.post(5, "/account", body, host: "look.alike.test"), Self.post(6, "/schedule", "time=10", host: host),
        ]
        #expect(EndpointLog.signInSends(requests, path: "/account", host: host) == [2, 3, 4])
        #expect(EndpointLog.signInCount(requests, host: host, open: Booking.openBeforeTheSignal, released: 1) == nil)
    }

    @Test("Row 18 and the endpoint's rule both leave out the sign-in's own post, and read a post beyond it")
    func signInPostsLeftOutOfRowEighteen() {
        let host = Self.signInHost, open = Self.signInOpen
        let requests = [Self.get(1, "/account", host: host), Self.post(2, "/account", Self.signIn, host: host), Self.get(3, "/schedule", host: host)]
        let own = EndpointLog.signInPosts(requests, signal: nil, host: host, open: open, signIns: 1)
        let pages = EndpointLog.pages(requests, signal: nil, signInPosts: own)
        #expect(pages.map(\.seq) == [1, 3])
        #expect(Checks.pagesSawNothingLeftOut(pages, screen: [Self.username]).passed)
        // The control: read without the sign-in's posts left out, row 18 finds the username, as
        // it did in the rehearsal's clinic run before this.
        #expect(Checks.pagesSawNothingLeftOut(EndpointLog.pages(requests, signal: nil), screen: [Self.username]).violations
            == ["request 2 held a detail the brief left out"])
        #expect(EndpointLog.check(requests, signal: nil, host: host, open: open, signIns: 1) == (3, []))

        // A second post of the sign-in, beyond the one released, is read by both.
        let again = requests + [Self.post(4, "/account", Self.signIn, host: host)]
        let twice = EndpointLog.signInPosts(again, signal: nil, host: host, open: open, signIns: 1)
        #expect(Checks.pagesSawNothingLeftOut(EndpointLog.pages(again, signal: nil, signInPosts: twice), screen: [Self.username]).violations
            == ["request 4 held a detail the brief left out"])
        #expect(EndpointLog.check(again, signal: nil, host: host, open: open, signIns: 1).findings.map(\.seq) == [4])
    }

    @Test("A sign-in on two pages: each form's post is the sign-in's own, one for each page filled, and one more is read; the controls find what they plant")
    @MainActor
    func twoPages() throws {
        let host = Self.signInHost
        var open = OpenRequests(forms: ["/account": ["card"], "/account/password": ["pin"]], formWords: "the sign-in's", summary: "forms only the sign-in's")
        open.signIn = ["/account", "/account/password"]
        let name = Self.post(2, "/account", "card=20417733", host: host), password = Self.post(4, "/account/password", "pin=44715520", host: host)
        let requests = [Self.get(1, "/account", host: host), name, Self.get(3, "/account/password", host: host), password, Self.get(5, "/", host: host)]
        #expect(EndpointLog.signInPosts(requests, signal: nil, host: host, open: open, signIns: 2) == [2, 4])
        #expect(EndpointLog.check(requests, signal: nil, host: host, open: open, signIns: 2) == (5, []))
        // One page filled, and the password's post is read as any other is.
        #expect(EndpointLog.check(requests, signal: nil, host: host, open: open, signIns: 1).findings.map(\.seq) == [4])
        let folder = FileManager.default.temporaryDirectory.appending(path: "EndpointRulesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for sent in [requests, Array(requests.prefix(3)), [requests[0]]] {
            let run = RoomCheck(out: folder, tag: "test", host: host)
            EndpointLog.report(run, requests: sent, signal: nil, host: host, open: open, signIns: 2)
            #expect(run.report.contains { $0.contains("PASS the sign-in's control") } && run.report.contains { $0.contains("PASS the rule's positive control") }, "\(run.report)")
            #expect(!run.report.contains { $0.contains("FAIL") }, "\(run.report)")
        }
    }
}
