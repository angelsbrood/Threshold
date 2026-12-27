import Facts
import Foundation
import MockEndpoint
@testable import MockKit
import Testing

/// What a site has set before anybody touched it (milestone 9, m9-set-beforehand.md): on its pages of questions, in the box for how many,
/// on the commitment page's form and in a box for the person's own details.
struct KitBeforehandTests {
    /// A boat hire's questions, each with something set, and two boxes to tick.
    static let hire = #"""
        {"part": "entry", "of": "questions", "questions": [
            {"id": "length", "label": "Length", "style": "quantity", "unit": "hours", "starts": "4"},
            {"id": "cover", "label": "Damage cover", "style": "choice", "choices": ["Basic", "Full, £12"], "starts": "Full, £12"},
            {"id": "day", "label": "Day", "style": "date", "days": {"first": 1, "last": 30}, "starts": "3"},
            {"id": "towels", "label": "Towel hire", "style": "tick", "starts": "yes", "beside": "£4.50 a boat"},
            {"id": "news", "label": "News by email", "style": "tick"},
            {"id": "gift", "label": "A gift to the harbour", "style": "money", "optional": true, "starts": "2.00"},
            {"id": "note", "label": "A note", "style": "text", "optional": true, "starts": "None"}]}
        """#

    /// The parking office's site with other questions, and more in its review.
    static func site(_ asks: String = hire, review: String = "", fields: String = "[]") throws -> KitSpec {
        let office = try KitQuestionPagesTests.office(asks)
        var json = String(decoding: try JSONEncoder().encode(office), as: UTF8.self)
        json = json.replacing("\"fields\":[]", with: "\"fields\":\(fields)")
        var spec = try JSONDecoder().decode(KitSpec.self, from: Data(json.utf8))
        spec.pages = try spec.pages.map { page in
            guard case .review = page else { return page }
            return .review(try JSONDecoder().decode(KitReview.self, from: Data(#"{"part": "review", "title": "Check it", "button": "Send"\#(review)}"#.utf8)))
        }
        spec.commitment.removeAll { $0.label == "Paused" }
        return spec
    }

    static let left = [KitQuestionPagesTests.quay, KitExpected("Length", .quantity(4, unit: "hours")), KitExpected("Damage cover", .option("Full, £12")),
                       KitExpected("Day", .date(KitSpecs.day(3))), KitExpected("Towel hire", .yesNo(true)),
                       KitExpected("A gift to the harbour", .money(Money(minorUnits: 200, currency: "GBP"))), KitExpected("A note", .text("None"))]

    /// The site served, and a browser on its first question page.
    static func served(_ spec: KitSpec, _ body: (KitInProcess) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Kit Beforehand \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try KitInProcess.start(spec: spec, log: folder.appending(path: "log.jsonl"), options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        do { try await body(site) } catch { await site.site.stop(); throw error }
        await site.site.stop()
    }

    @Test("A page of questions is served with what the site set: a choice made, numbers and words in their boxes, a day, a box ticked with its price outside its label")
    func shown() async throws {
        let spec = try Self.site()
        #expect(spec.problems.isEmpty, "\(spec.problems)")
        try await Self.served(spec) { served in
            let browser = served.browser()
            let page = try await browser.open(spec.questionPath(0, item: "quay"))
            #expect(page.status == 200)
            #expect(page.html.contains(#"name="length" value="4""#) && page.html.contains(#"value="Full, £12" checked"#) && !page.html.contains(#"value="Basic" checked"#))
            #expect(page.html.contains(#"name="day" value="\#(KitSpecs.day(3))""#) && page.html.contains(#"name="gift" value="2.00""#) && page.html.contains(#"name="note" value="None""#))
            #expect(page.html.contains(#"name="towels" value="yes" checked> Towel hire</label> <span class="muted">£4.50 a boat</span>"#))
            #expect(page.html.contains(#"name="news" value="yes"> News by email</label><input type="hidden""#))
        }
    }

    @Test("Left alone it's all in the record; an unticked box, an emptied one and another choice are the person's, and somebody who comes back finds them so")
    func walked() async throws {
        let spec = try Self.site()
        let left = try await KitQuestionPagesTests.walked(spec, Self.left)
        #expect(left.confirmed?.facts.map(\.label) == ["Penalty", "Length", "Damage cover", "Day", "Towel hire", "A gift to the harbour", "A note"])
        #expect(left.confirmed?.facts.first { $0.label == "Towel hire" }?.value == .yesNo(true))
        let other = [KitQuestionPagesTests.quay, KitExpected("Length", .quantity(2, unit: "hours")), KitExpected("Damage cover", .option("Basic")),
                     KitExpected("Day", .date(KitSpecs.day(5))), KitExpected("News by email", .yesNo(true))]
        let changed = try await KitQuestionPagesTests.walked(spec, other)
        #expect(changed.confirmed?.facts.map(\.label) == ["Penalty", "Length", "Damage cover", "Day", "News by email"])
        #expect(changed.confirmed?.facts.first { $0.label == "Length" }?.value == .quantity(2, unit: "hours"))
        try await Self.served(spec) { served in
            let browser = served.browser()
            _ = try await browser.open(spec.questionPath(0, item: "quay"))
            _ = try await browser.click("q-towels")
            browser.fill(["length": "2", "gift": ""])
            _ = try await browser.click(spec.continueID(0))
            let back = try await browser.open(spec.questionPath(0, item: "quay")).html
            #expect(back.contains(#"name="towels" value="yes"> Towel"#) && back.contains(#"name="length" value="2""#) && back.contains(#"name="gift" value="""#))
            // Another thing's page is as the site has it.
            #expect(try await browser.open(spec.questionPath(0, item: "mill")).html.contains(#"name="towels" value="yes" checked"#))
        }
    }

    @Test("What the site's own last page has set needs no variant, a variant's own takes its place, and its country is chosen already")
    func lastPage() async throws {
        let review = #", "set": [{"label": "Priority handling", "beside": "£6 extra"}, {"label": "Receipt by post"}], "starts": {"country": "US"}"#
        var spec = try Self.site(KitQuestionPagesTests.pages, review: review, fields: #"["country"]"#)
        spec.variants = [KitVariant(name: "other", set: [KitSet("News")])]
        let done = try await KitQuestionPagesTests.walked(spec, KitQuestionPagesTests.pay)
        #expect(done.confirmed?.set == [Fact("Priority handling", .yesNo(true), origin: .site), Fact("Receipt by post", .yesNo(true), origin: .site)])
        #expect(try await KitQuestionPagesTests.walked(spec, KitQuestionPagesTests.pay, variant: "other").confirmed?.set == [Fact("News", .yesNo(true), origin: .site)])
        try await Self.served(spec) { served in
            let browser = served.browser()
            _ = try await browser.open(spec.questionPath(0, item: "quay"))
            _ = try await browser.click("q-what-pay-it")
            _ = try await browser.click(spec.continueID(0))
            browser.fill(["amount": "35"])
            let page = try await browser.click(spec.continueID(1))
            #expect(page.html.contains(#"checked> Priority handling</label> <span class="muted">£6 extra</span>"#) && page.html.contains(#"<option value="US" selected>"#))
        }
        #expect(spec.beforehand(on: KitSpecs.calendar).map(\.label) == ["Priority handling", "Receipt by post", KitPages.describe("country").label])
        #expect(spec.beforehand(spec.variants[0], on: KitSpecs.calendar).first?.label == "News")
    }

    @Test("Everything a site has set is listed once, by its label, as its record would hold it and by where it stands")
    func listed() throws {
        let all = try Self.site().beforehand(on: KitSpecs.calendar)
        #expect(all.map(\.label) == ["Length", "Damage cover", "Day", "Towel hire", "A gift to the harbour", "A note"] && all.allSatisfy { $0.place == .question })
        #expect(all.map(\.value) == Self.left.dropFirst().compactMap { if case .held(let value) = $0.values[0] { value } else { nil } })
        #expect(all.map(\.beside) == [nil, nil, nil, "£4.50 a boat", nil, nil])
    }

    @Test("How many an item's page starts at is what goes into the basket when nobody changes it")
    func amount() async throws {
        var spec = KitSpecs.order
        let at = try #require(spec.items.firstIndex { ($0.maxQuantity ?? 0) >= 3 })
        spec.items[at].starts = 3
        #expect(spec.problems.isEmpty, "\(spec.problems)")
        let option = spec.items[at].option?.values.first
        for count in [3, 1] {
            let result = try await KitSpecs.check(spec, expect: KitTarget(lines: [KitLine(item: spec.items[at].id, option: option, quantity: count)]))
            #expect(result.problems.isEmpty && result.confirmed?.facts.contains { $0.value == .count(count) } == true, "\(result.problems)")
        }
        #expect(spec.beforehand(items: [spec.items[at].id], on: KitSpecs.calendar) == [KitBeforehand(label: spec.basket[.count], value: .count(3), beside: nil, place: .amount)])
        spec.items[at].starts = 99
        #expect(spec.problems.contains("\(spec.items[at].id) starts at a number its page doesn't take"))
    }

    @Test("What can't be set is a mistake: an answer the question doesn't take, a choice nobody can take back, a price with no number, words beside no box", arguments: [
        (#"{"id": "q", "label": "Q", "style": "count", "starts": "none"}"#, "the question q starts with something it doesn't take: none"),
        (#"{"id": "q", "label": "Q", "style": "choice", "choices": ["A", "B"], "starts": "C"}"#, "the question q starts with something it doesn't take: C"),
        (#"{"id": "q", "label": "Q", "style": "date", "days": {"first": 1, "last": 4}, "starts": "9"}"#, "the question q starts with something it doesn't take: 9"),
        (#"{"id": "q", "label": "Q", "style": "tick", "starts": "on"}"#, "the question q starts with something it doesn't take: on"),
        (#"{"id": "q", "label": "Q", "style": "choice", "choices": ["A", "B"], "starts": "A", "optional": true}"#, "the question q starts with a choice made, which nobody can take back: it isn't optional"),
        (#"{"id": "q", "label": "Q", "style": "tick", "optional": true}"#, "the question q is a box to tick, which can always be left"),
        (#"{"id": "q", "label": "Q", "style": "text", "beside": "£3"}"#, "the question q has words beside a box to tick, and is none"),
        (#"{"id": "q", "label": "Q", "style": "tick", "beside": "extra"}"#, "the words beside a box say what it costs, and extra has no number"),
    ])
    func refused(question: String, problem: String) throws {
        let spec = try Self.site(#"{"part": "entry", "of": "questions", "questions": [\#(question)]}"#)
        #expect(spec.problems.contains(problem), "\(spec.problems)")
    }

    @Test("A box for a detail the form doesn't ask for, a country it doesn't list, and an empty list of things set are mistakes")
    func refusedAtTheEnd() throws {
        #expect(try Self.site(review: #", "starts": {"country": "US"}"#).problems.contains("the review starts with a country, which its form doesn't ask for"))
        #expect(try Self.site(review: #", "starts": {"country": "ZZ"}"#, fields: #"["country"]"#).problems.contains("the review starts with a country it doesn't list: ZZ"))
        #expect(try Self.site(review: #", "set": []"#).problems.contains("the review sets nothing"))
        #expect(try Self.site(review: #", "set": [{"label": "Post", "choices": ["Fast", "Slow"], "beside": "£3"}]"#).problems.contains("Post has words beside one box, and is a choice of several"))
    }
}
