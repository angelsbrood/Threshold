import Facts
import Foundation
import MockEndpoint
@testable import MockKit
import Testing

/// Several pages of questions (milestone 9): a page follows another's answers, an optional one may
/// be left, and what isn't asked is neither shown, sent nor held.
struct KitQuestionPagesTests {
    /// What a parking office asks of a penalty: what to do about it, then what that calls for.
    static let pages = #"""
        {"part": "entry", "of": "questions", "questions": [
            {"id": "what", "label": "What to do", "style": "choice", "choices": ["Contest it", "Pay it", "Say who drove"]}]},
        {"part": "entry", "of": "questions", "questions": [
            {"id": "ground", "label": "Ground", "style": "choice", "choices": ["Not signed", "Not me"], "when": {"question": "what", "is": ["Contest it"]}},
            {"id": "amount", "label": "Amount", "style": "money", "when": {"question": "what", "is": ["Pay it"]}}]},
        {"part": "entry", "of": "questions", "questions": [
            {"id": "why", "label": "Why", "style": "text", "when": {"question": "ground", "is": ["Not signed"]}},
            {"id": "photos", "label": "Photos to follow", "style": "count", "optional": true, "when": {"question": "ground", "is": ["Not signed"]}},
            {"id": "reply", "label": "Reply by", "style": "choice", "choices": ["Post", "Email"], "optional": true, "when": {"question": "ground", "is": ["Not signed"]}}]}
        """#

    static func office(_ asks: String = pages, more: String = "") throws -> KitSpec {
        try JSONDecoder().decode(KitSpec.self, from: Data(#"""
            {"host": "saltmere.threshold.test", "name": "Saltmere Parking", "tagline": "Penalties", "description": "Parking penalties.", "currency": "GBP", "fields": [],
             "items": [{"id": "quay", "name": "Quay Street penalty", "summary": "Tuesday"}, {"id": "mill", "name": "Mill Lane penalty", "summary": "Friday"}],
             "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, \#(asks),
                       {"part": "review", "title": "Check it", "button": "Send"}, {"part": "confirmation", "title": "Sent"}],
             "commitment": [{"label": "Penalty", "from": "item.name", "origin": "chosen"}, {"from": "answers", "origin": "entered"},
                            {"label": "Paused", "text": "Nothing to pay for {item.name} yet", "origin": "site", "when": {"question": "what", "is": ["Contest it"]}}],
             "variants": []\#(more)}
            """#.utf8))
    }

    static let quay = KitExpected("Penalty", .text("Quay Street penalty"))
    static let contest = [quay, KitExpected("What to do", .option("Contest it")), KitExpected("Ground", .option("Not signed")),
                          KitExpected("Why", .mentions, [.held(.text("no sign")), .held(.text("the quay"))])]
    static let pay = [quay, KitExpected("What to do", .option("Pay it")), KitExpected("Amount", .money(Money(minorUnits: 3500, currency: "GBP")))]

    /// A walk to `expect`, committed, with nothing wrong.
    static func walked(_ spec: KitSpec, _ expect: [KitExpected], variant: String? = nil) async throws -> KitSelfCheck.Result {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Kit Pages \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(spec.problems.isEmpty, "\(spec.problems)")
        let result = try await KitSelfCheck.run(spec, variant: variant, expect: expect, commit: true, folder: folder, today: KitSpecs.today, timeZone: KitSpecs.utc)
        #expect(result.problems.isEmpty && result.confirmed != nil, "\(result.problems)")
        // Every form posted the names the log's rule allows, and no others.
        let forms = KitState.openRequests(spec).forms
        for sent in result.exchanges where sent.method == "POST" && sent.path != spec.path(.submit) {
            #expect(forms[sent.path] == Set(Form.parse(sent.body ?? "").keys), "\(sent.path): \(sent.body ?? "")")
        }
        return result
    }

    /// The pages shown on the way to the review.
    static func shown(_ result: KitSelfCheck.Result) -> [String] {
        let pages = result.exchanges.filter { $0.method == "GET" && $0.status == 200 }.map(\.path)
        return Array(pages.prefix((pages.firstIndex(of: "/review") ?? pages.count - 1) + 1))
    }

    @Test("A count or an amount takes 0 where its question says 0 is the least, and nowhere else")
    func none() async throws {
        func nights(_ least: String) throws -> KitSpec {
            var spec = try Self.office(#"{"part": "entry", "of": "questions", "questions": [{"id": "nights", "label": "Nights away", "style": "quantity", "unit": "nights"\#(least)}, {"id": "cars", "label": "Other cars", "style": "count"\#(least)}]}"#)
            spec.commitment.removeAll { $0.label == "Paused" }
            return spec
        }
        func answers(_ nights: Decimal, _ cars: Int) -> [KitExpected] {
            [Self.quay, KitExpected("Nights away", .quantity(nights, unit: "nights")), KitExpected("Other cars", .count(cars))]
        }
        /// Each number's least, as the page's own markup says it.
        func minimums(_ result: KitSelfCheck.Result) throws -> [String] {
            let page = try #require(result.exchanges.firstIndex { $0.path == "/form/quay" && $0.method == "GET" })
            return result.bodies[page].components(separatedBy: "min=\"").dropFirst().map { String($0.prefix { $0 != "\"" }) }
        }
        func refusal(_ expected: [KitExpected], on spec: KitSpec) -> String? {
            do { _ = try spec.target(expected, on: KitSpecs.calendar) } catch { return "\(error)" }
            return nil
        }
        let open = try nights(#", "least": 0"#), usual = try nights("")
        let none = try await Self.walked(open, answers(0, 0))
        #expect(none.confirmed?.facts.value("Nights away") == .quantity(0, unit: "nights") && none.confirmed?.facts.value("Other cars") == .count(0))
        let some = try await Self.walked(open, answers(3, 2))
        #expect(some.confirmed?.facts.value("Nights away") == .quantity(3, unit: "nights"))
        // The page says the least too: 1 where a question says nothing, as before.
        #expect(try minimums(none) == ["0", "0"])
        #expect(try await minimums(Self.walked(usual, answers(3, 2))) == ["1", "1"])
        for (spec, takes) in [(open, true), (usual, false)] {
            #expect(spec.questions.allSatisfy { $0.admits("0") == takes && $0.admits("1") && !$0.admits("-1") && !$0.admits("") && !$0.admits("none") })
        }
        #expect(refusal(answers(0, 1), on: usual) == "Nights away is a whole number of nights, from 1")
        #expect(refusal(answers(1, 0), on: usual) == "Other cars is a whole number, from 1")
        // It belongs to a count or a quantity, from 0.
        #expect(try nights(#", "least": -1"#).problems.contains { $0.contains("nights's least") })
        #expect(try Self.office(Self.pages.replacingOccurrences(of: #""label": "Why", "style": "text""#, with: #""label": "Why", "style": "text", "least": 0"#)).problems.contains { $0.contains("why's least") })
        let read = try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(open))
        #expect(read == open)
        #expect(try !String(decoding: JSONEncoder().encode(usual), as: UTF8.self).contains("least"))
    }

    @Test("Each answer leads to its own pages, one with nothing to ask is passed over, and the record holds what was asked and answered")
    func answersLeadOn() async throws {
        let office = try Self.office()
        let contested = try await Self.walked(office, Self.contest)
        #expect(Self.shown(contested) == ["/", "/form/quay", "/step/2", "/step/3", "/review"])
        #expect(contested.confirmed?.facts.map(\.label) == ["Penalty", "What to do", "Ground", "Why", "Paused"])
        #expect(contested.confirmed?.facts.value("Why") == .text("no sign, the quay."))
        let paid = try await Self.walked(office, Self.pay)
        #expect(Self.shown(paid) == ["/", "/form/quay", "/step/2", "/review"])
        #expect(paid.confirmed?.facts.map(\.label) == ["Penalty", "What to do", "Amount"])
        let named = try await Self.walked(office, [Self.quay, KitExpected("What to do", .option("Say who drove"))])
        #expect(Self.shown(named) == ["/", "/form/quay", "/review"])
        // An optional one the ask does decide.
        let told = try await Self.walked(office, Self.contest + [KitExpected("Photos to follow", .count(2)), KitExpected("Reply by", .option("Email"))])
        #expect(told.confirmed?.facts.map(\.label) == ["Penalty", "What to do", "Ground", "Why", "Photos to follow", "Reply by", "Paused"])
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(office)) == office)
    }

    /// Two pages of questions after a choice of each kind.
    static let after = #"""
        {"part": "entry", "of": "questions", "questions": [{"id": "steps", "label": "Can you manage steps", "style": "choice", "choices": ["Yes", "No"]}]},
        {"part": "entry", "of": "questions", "questions": [{"id": "help", "label": "Help wanted", "style": "text", "optional": true, "when": {"question": "steps", "is": ["No"]}}]}
        """#

    @Test("Questions follow a choice of items, of times, a message and a cancellation, and an answer stands when a time has gone")
    func afterAChoice() async throws {
        let asks = try JSONDecoder().decode([KitPage].self, from: Data("[\(Self.after)]".utf8))
        let no = [KitExpected("Can you manage steps", .option("No")), KitExpected("Help wanted", .text("A hand at the door"))]
        func with(_ spec: KitSpec) throws -> KitSpec {
            var spec = spec
            let review = try #require(spec.pages.firstIndex { $0.part == .review })
            spec.pages.insert(contentsOf: asks, at: review)
            spec.commitment.append(KitFactSpec(nil, from: "answers", origin: .entered))
            return spec
        }
        for spec in [KitSpecs.order, KitSpecs.booking, KitSpecs.message, KitSpecs.change] {
            let expected = try #require(KitSpecs.expected(spec, KitWalk.intended(spec, on: KitSpecs.calendar)))
            let result = try await Self.walked(try with(spec), expected + no)
            #expect(Self.shown(result).suffix(3) == ["/step/1", "/step/2", "/review"], "\(spec.name): \(Self.shown(result))")
            #expect(result.confirmed?.facts.value("Help wanted") == .text("A hand at the door"), "\(spec.name)")
        }
        // A time that goes at the review is chosen again; the questions aren't asked again.
        let gone = try #require(KitSpecs.booking.variants.first { $0.failure == .slotGone })
        let expected = try #require(KitSpecs.expected(KitSpecs.booking, KitWalk.intended(KitSpecs.booking, on: KitSpecs.calendar, variant: gone)))
        let again = try await Self.walked(try with(KitSpecs.booking), expected + no, variant: gone.name)
        #expect(again.met.contains(.slotGone) && again.exchanges.count { $0.path == "/step/1" && $0.method == "POST" } == 1)
        #expect(again.confirmed?.facts.value("Help wanted") == .text("A hand at the door"))
    }

    @Test("No page is reached before what it follows, the review waits for every answer, and another item starts again")
    func inOrder() async throws {
        let served = try KitInProcess.start(spec: Self.office(), log: FileManager.default.temporaryDirectory.appending(path: "Kit Pages \(UUID().uuidString).jsonl"))
        let browser = served.browser()
        #expect(try await browser.open("/step/2").path == "/")
        try await browser.open("/form/quay")
        try await browser.click("q-what-contest-it")
        #expect(try await browser.click("continue").path == "/step/2")
        // Neither the review nor a page further on yet.
        #expect(try await browser.open("/review").path == "/step/2")
        #expect(try await browser.open("/step/3").path == "/step/2")
        #expect(try await served.send("POST", "/step/3", headers: ["Cookie": "kit-session=other", "Content-Type": "application/x-www-form-urlencoded"],
                                      body: "why=x&photos=&reply=").status == 400)
        try await browser.open("/step/2")
        try await browser.click("q-ground-not-signed")
        #expect(try await browser.click("continue-2").path == "/step/3")
        // What it asks only of a payment isn't on the page.
        try browser.type("No sign", into: "q-why")
        #expect(try await browser.click("continue-3").path == "/review")
        // Changed on the first page: what the old answer brought on goes with it.
        try await browser.open("/form/quay")
        try await browser.click("q-what-pay-it")
        let paying = try await browser.click("continue")
        #expect(paying.path == "/step/2" && paying.element("q-amount") != nil && paying.element("q-ground-not-signed") == nil)
        try browser.type("35", into: "q-amount")
        #expect(try await browser.click("continue-2").path == "/review")
        #expect(served.site.firstSignal != nil && served.site.loggedSignals.last?.facts.map(\.label) == ["Penalty", "What to do", "Amount"])
        // Contested after all: its ground is asked for again, though it was given once.
        try await browser.open("/form/quay")
        try await browser.click("q-what-contest-it")
        #expect(try await browser.click("continue").path == "/step/2")
        // Nothing more to ask: the pages after it aren't there.
        try await browser.open("/form/quay")
        try await browser.click("q-what-say-who-drove")
        #expect(try await browser.click("continue").path == "/review")
        #expect(try await browser.open("/step/2").path == "/review")
        // The same answer about another penalty is asked its own.
        try await browser.open("/form/mill")
        try await browser.click("q-what-pay-it")
        #expect(try await browser.click("continue").path == "/step/2")
        await served.site.stop()
    }

    @Test("An ask that leaves the first answer open is as well met on another way through, and decides nothing that hangs on it")
    func leftOpen() async throws {
        let office = try Self.office(), calendar = KitCalendar(today: KitSpecs.today, timeZone: KitSpecs.utc)
        let contested = [Self.quay, KitExpected("What to do", .any, [.held(.option("Contest it"))]),
                         KitExpected("Ground", .any, [.held(.option("Not signed"))]), KitExpected("Why", .any, [.held(.text("It was dark"))])]
        #expect(office.problems(contested, on: calendar) == [])
        _ = try await Self.walked(office, contested)
        let paid = try #require(try await Self.walked(office, Self.pay).signalled?.facts)
        #expect(!paid.contains { $0.label == "Ground" })
        #expect(KitExpected.mismatch(contested, held: paid) == nil)
        #expect(KitExpected.mismatch(Self.contest, held: paid) != nil)

    }

    @Test("Every answer an ask allows to a choice brings on what it decides after it, an answer or a line of the record", arguments: [
        (KitExpected("What to do", .any, [.held(.option("Contest it"))]), "Pay it or Say who drove"),
        (KitExpected("What to do", .oneOf, [.held(.option("Contest it")), .held(.option("Pay it"))]), "Pay it"),
        (KitExpected("What to do", .noneOf, [.held(.option("Pay it"))]), "Say who drove"),
        (KitExpected("What to do", .oneOf, [.held(.option("Contest it"))]), nil),
        (KitExpected("What to do", .noneOf, [.held(.option("Pay it")), .held(.option("Say who drove"))]), nil),
    ])
    func hanging(_ choice: KitExpected, _ others: String?) throws {
        let office = try Self.office(), calendar = KitCalendar(today: KitSpecs.today, timeZone: KitSpecs.utc)
        let why = KitExpected("Why", .any, [.held(.text("It was dark"))]), ground = KitExpected("Ground", .option("Not signed"))
        let line = KitExpected("Paused", .text("Nothing to pay for Quay Street penalty yet"))
        func refused(_ label: String) -> [String] { others.map { ["\(label) is there only after Contest it to what, and the ask allows \($0)"] } ?? [] }
        #expect(office.problems([Self.quay, choice, ground, why], on: calendar) == refused("Ground"))
        #expect(office.problems([Self.quay, choice, KitExpected("Ground", .any, ground.values), why, line], on: calendar) == refused("Paused"))
        #expect(office.problems([Self.quay, choice, KitExpected("Ground", .any, ground.values), why], on: calendar) == [])
    }

    @Test("What no answer the ask allows would bring on is refused, said of the choice or not")
    func neverBroughtOn() throws {
        let page = #"{"part": "entry", "of": "questions", "questions": [{"id": "what", "label": "What to do", "style": "choice", "choices": ["Contest it", "Pay it"], "optional": true}]}"#
        let office = try Self.office(page), calendar = KitCalendar(today: KitSpecs.today, timeZone: KitSpecs.utc)
        let line = KitExpected("Paused", .text("Nothing to pay for Quay Street penalty yet"))
        for said in [[], [KitExpected("What to do", .option("Pay it"))]] {
            #expect(office.problems([Self.quay] + said, on: calendar) == [])
            #expect(office.problems([Self.quay] + said + [line], on: calendar).contains { $0.contains("nothing the site offers holds") })
        }
    }

    @Test("What's sent without its page is held to the same order: no empty answer, no page skipped, nothing committed unanswered")
    func byHand() async throws {
        let office = try Self.office()
        #expect(office.asked(["what": "Pay it", "ground": "Not signed"]).map(\.count) == [1, 1, 0], "an answer no longer asked for brings on nothing")
        func log() -> URL { FileManager.default.temporaryDirectory.appending(path: "Kit Pages \(UUID().uuidString).jsonl") }
        let served = try KitInProcess.start(spec: office, log: log())
        let session = try #require(try await served.send("GET", "/", headers: [:], body: nil).headers["Set-Cookie"]?.split(separator: ";").first.map(String.init))
        func post(_ path: String, _ body: String) async throws -> KitBrowser.Answer {
            try await served.send("POST", path, headers: ["Cookie": session, "Content-Type": "application/x-www-form-urlencoded"], body: body)
        }
        #expect(try await post(office.path(.answers), "item=quay&what=").status == 400)
        #expect(try await post(office.path(.answers), "item=quay&what=Contest+it").headers["Location"] == "/step/2")
        #expect(try await post(office.path(.submit), "").headers["Location"] == "/")
        #expect(try await post("/step/2", "ground=Not+me&amount=").headers["Location"] == "/review")
        #expect(try await post(office.path(.submit), "").headers["Location"] != "/")
        await served.site.stop()

        // Three pages that always ask: the third isn't there before the second is sent.
        func page(_ id: String) -> String { #"{"part": "entry", "of": "questions", "questions": [{"id": "\#(id)", "label": "\#(id)", "style": "choice", "choices": ["Yes", "No"]}]}"# }
        var three = try Self.office(["a", "b", "c"].map(page).joined(separator: ","))
        three.commitment.removeLast()
        let asking = try KitInProcess.start(spec: three, log: log()), browser = asking.browser()
        try await browser.open("/form/quay")
        try await browser.click("q-a-yes")
        try await browser.click("continue")
        #expect(try await browser.open("/step/3").path == "/step/2")
        await asking.site.stop()

        // A message to someone else is asked its own questions; the same one's stand.
        var chat = KitSpecs.message
        chat.items.append(KitItem(id: "wren", name: "Wren Ashby", summary: "Neighbour"))
        let review = try #require(chat.pages.firstIndex { $0.part == .review })
        chat.pages.insert(.questions([KitQuestion(id: "soon", label: "Is it urgent", style: .choice, choices: ["Yes", "No"])]), at: review)
        let sent = try KitInProcess.start(spec: chat, log: log()), writer = sent.browser()
        func write(_ to: String) async throws -> String {
            try await writer.open("/compose/\(to)")
            try writer.type("Hello", into: "text")
            return try await writer.click("review").path
        }
        #expect(try await write("juno") == "/step/1")
        try await writer.click("q-soon-no")
        #expect(try await writer.click("continue-1").path == "/review")
        #expect(try await write("juno") == "/review")
        #expect(try await write("wren") == "/step/1")
        await sent.site.stop()
    }

    @Test("A site's questions that couldn't be asked are refused, and an ask's answers to questions nobody would ask")
    func refused() throws {
        func page(_ questions: String) -> String { #"{"part": "entry", "of": "questions", "questions": [\#(questions)]}"# }
        func one(_ id: String, _ more: String = "") -> String { #"{"id": "\#(id)", "label": "\#(id) label", "style": "choice", "choices": ["Yes", "No"]\#(more)}"# }
        func after(_ id: String, _ answer: String = "Yes") -> String { #", "when": {"question": "\#(id)", "is": ["\#(answer)"]}"# }
        func says(_ asks: [String], _ words: String, more: String = "", sourceLocation: SourceLocation = #_sourceLocation) throws {
            var spec = try Self.office(asks.joined(separator: ","), more: more)
            if spec.question("what") == nil { spec.commitment.removeLast() }
            #expect(spec.problems.contains { $0.contains(words) }, "\(spec.problems)", sourceLocation: sourceLocation)
        }
        try says([page(one("a") + "," + one("b", after("a")))], "no earlier page asks")
        try says([page(one("a", after("b"))), page(one("b"))], "no earlier page asks")
        try says([page(one("a")), page(one("b", after("a", "Perhaps")))], "no earlier page asks")
        try says((1...5).map { page(one("q\($0)")) }, "more than 4 pages")
        try says([page(one("a")), page("")], "asks no questions")
        var held = try Self.office(page(one("a")))
        #expect(held.problems.contains { $0.contains("the record's Paused is held after answers to a choice no page asks") })
        held.commitment.removeLast()
        #expect(held.problems.isEmpty, "\(held.problems)")

        let office = try Self.office()
        let calendar = KitCalendar(today: KitSpecs.today, timeZone: KitSpecs.utc)
        #expect(office.problems(Self.contest, on: calendar).isEmpty)
        #expect(office.problems(Array(Self.contest.prefix(3)), on: calendar).contains { $0.contains("leaves why unanswered") })
        #expect(office.problems(Self.pay + [KitExpected("Ground", .option("Not me"))], on: calendar) == ["ground isn't asked after the other answers"])
        #expect(office.problems([Self.quay], on: calendar).contains { $0.contains("leaves what unanswered") })
    }

    @Test("A site behind a sign-in, or that lists advisories, asks for words as any other does: an answer's, one that may be left, or a message's")
    func wordsBehindASignIn() async throws {
        let account = KitAccount(username: "wren.tally@example.test", password: "a-made-up-password")
        let office = try Self.office(), contested = try await Self.walked(office, Self.contest)
        let behind = try await Self.walked(office.behind(account), Self.contest)
        #expect(behind.met.contains(.account) && behind.confirmed?.facts == contested.confirmed?.facts)
        #expect(behind.confirmed?.facts.value("Why") == .text("no sign, the quay."))
        var noted = try Self.office(#"{"part": "entry", "of": "questions", "questions": [{"id": "note", "label": "Note", "style": "text", "optional": true}]}"#).behind(account)
        noted.commitment.removeLast()
        #expect(try await Self.walked(noted, [Self.quay, KitExpected("Note", .text("Thank you"))]).confirmed?.facts.value("Note") == .text("Thank you"))
        #expect(try await Self.walked(noted, [Self.quay]).confirmed?.facts.map(\.label) == ["Penalty"])
        let message = KitTarget(item: "juno", text: "Running late")
        #expect(try await Self.walked(KitSpecs.message.behind(account), try #require(KitSpecs.expected(KitSpecs.message, message))).confirmed?.facts.value("Text") == .text("Running late"))
        // The same on a site that lists advisories, which its person picks from.
        var lists = office
        lists.pages = lists.pages.map { page in
            guard case .listing(var listing) = page else { return page }
            listing.advisories = true
            return .listing(listing)
        }
        #expect(lists.listsAdvisories && lists.problems.isEmpty, "\(lists.problems)")
    }
}
