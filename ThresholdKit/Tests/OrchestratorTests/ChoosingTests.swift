import Envelope
import Foundation
import Link
import MockEndpoint
import MockKit
import MockShop
@testable import Loop
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// A split task's pieces with no room (milestone 7, A5): `propose` against the shop's own records,
/// the parts' fixed words, and the card's footprint from both parts. Nothing here writes into
/// Threshold's folder.
@MainActor
@Suite("A split task's pieces")
struct ChoosingTests {
    /// The shop's request records, as its log decodes them: each (method, target, status).
    static func records(_ requests: [(String, String, Int)]) throws -> [ShopRecord] {
        try requests.enumerated().map { index, request in
            try ShopRecord.decode(line: #"{"kind":"request","seq":\#(index + 1),"time":"2026-12-12T09:00:0\#(index % 10).000Z","method":"\#(request.0)","authority":"\#(DemoShop.host)","target":"\#(request.1)","status":\#(request.2)}"#)
        }
    }

    @Test("propose reads the newest page from the shop's records: a product's own page becomes a typed row, by the catalog, never the page's text")
    func proposing() throws {
        var log: [(String, String, Int)] = [("GET", "/", 200), ("GET", "/search?q=t-shirt", 200)]
        let proposals = Proposals(records: { (try? Self.records(log)) ?? [] })
        #expect(throws: ToolCallError.self) { try proposals.propose() }
        log.append(("GET", "/product/white-graphic-t-shirt?from=search", 200))
        log.append(("GET", "/__layout?page=x&ox=0&oy=80", 204))
        log.append(("GET", "/favicon.ico", 404))
        #expect(try proposals.propose() == "done: put forward as option 1 of at most 3")
        let first = try #require(proposals.proposed.first)
        #expect(first.option == ChoiceOption(id: "white-graphic-t-shirt", name: "White graphic t-shirt", priceCents: 2400, host: DemoShop.host, detail: "sizes S, M, L, XL"))
        #expect(first.target == "/product/white-graphic-t-shirt?from=search" && first.url == "http://\(DemoShop.host)/product/white-graphic-t-shirt?from=search")
        #expect(throws: ToolCallError("that option is put forward already")) { try proposals.propose() }
        for (slug, status) in [("no-such-thing", 404), ("plain-white-t-shirt", 500)] {
            log.append(("GET", "/product/\(slug)", status))
            #expect(throws: ToolCallError.self) { try proposals.propose() }
        }
        log.append(("GET", "/product/plain-white-t-shirt", 200))
        log.append(("POST", "/cart/add", 303))
        #expect(throws: ToolCallError.self, "a later request than the page: not on it") { try proposals.propose() }
        for slug in ["plain-white-t-shirt", "white-long-sleeve-tee"] {
            log.append(("GET", "/product/\(slug)", 200))
            _ = try proposals.propose()
        }
        log.append(("GET", "/product/grey-hoodie", 200))
        #expect(throws: ToolCallError("3 are put forward already, the most a choice holds: end your turn")) { try proposals.propose() }
        #expect(proposals.proposed.map(\.option.id) == ["white-graphic-t-shirt", "plain-white-t-shirt", "white-long-sleeve-tee"] && proposals.refused == 6)
        #expect(Proposals.slug("/product/") == nil && Proposals.slug("/product/a/b") == nil && Proposals.slug("/cart") == nil)
    }

    @Test("The listing (A6's second host) is the shop's own white tees, each linking out to its page on the shop, and builds as a family")
    func theListing() throws {
        #expect(Listing.spec.problems.isEmpty, "\(Listing.spec.problems)")
        let family = try Listing.family()
        #expect(family.name == Listing.name && family.host == Listing.host && !family.commits)
        #expect(Listing.spec.items.map(\.id) == ["plain-white-t-shirt", "white-graphic-t-shirt", "white-long-sleeve-tee"])
        for item in Listing.spec.items {
            let product = try #require(Catalog.product(item.id))
            #expect(item.name == product.name && item.priceMinor == product.priceCents)
            #expect(item.seller == KitSeller(host: DemoShop.host, path: "/product/\(product.slug)", label: "At the shop"))
        }
        #expect(Listing.itemPages == ["/item/plain-white-t-shirt", "/item/white-graphic-t-shirt", "/item/white-long-sleeve-tee"])
        #expect(ScriptedProvider.researchMoves(host: Listing.host, pages: Listing.itemPages).count == 12)
    }

    @Test("On the listing, propose reads the newest page from the listing's records: an item's own page becomes the option where its seller has it")
    func proposingOnTheListing() throws {
        var log: [LoggedRequest] = []
        func get(_ target: String, _ status: Int = 200) {
            log.append(LoggedRequest(seq: log.count + 1, time: Date(), method: "GET", authority: Listing.host, target: target, status: status))
        }
        let proposals = Proposals(listing: Listing.spec, requests: { log })
        get("/")
        #expect(throws: ToolCallError.self, "the home page is no option's") { try proposals.propose() }
        get("/item/white-graphic-t-shirt?from=home")
        get("/__layout?page=x&ox=0&oy=80", 204)
        #expect(try proposals.propose() == "done: put forward as option 1 of at most 3")
        let first = try #require(proposals.proposed.first)
        #expect(first.option == ChoiceOption(id: "white-graphic-t-shirt", name: "White graphic t-shirt", priceCents: 2400, host: DemoShop.host,
                                             detail: "A white cotton t-shirt with a printed sun on the front."))
        #expect(first.target == "/product/white-graphic-t-shirt" && first.url == "http://\(DemoShop.host)/product/white-graphic-t-shirt",
                "the buyer starts on the seller's page, not the listing's")
        #expect(throws: ToolCallError("that option is put forward already")) { try proposals.propose() }
        // An address like the page's own report, which nobody took, is a page it was sent to.
        get("/item/plain-white-t-shirt")
        get("/__layout-of-a-shirt?page=x&ox=0&oy=80", 404)
        #expect(throws: ToolCallError.self) { try proposals.propose() }
        get("/item/no-such-thing", 404)
        #expect(throws: ToolCallError.self) { try proposals.propose() }
        get("/item/no-such-thing")
        #expect(throws: ToolCallError.self, "an item the listing doesn't hold") { try proposals.propose() }
        get("/item/plain-white-t-shirt")
        #expect(try proposals.propose() == "done: put forward as option 2 of at most 3")
        #expect(proposals.proposed.map(\.option.id) == ["white-graphic-t-shirt", "plain-white-t-shirt"] && proposals.refused == 5)
    }

    @Test("A researcher's cart check counts the shop's cart requests, and only those")
    func carted() throws {
        #expect(TaskPart.carted(try Self.records([("GET", "/cart", 200), ("GET", "/product/linen-shirt", 200), ("POST", "/checkout", 303)])) == 0)
        #expect(TaskPart.carted(try Self.records([("POST", "/cart/add", 303), ("POST", "/cart/remove", 303), ("GET", "/", 200)])) == 2)
        // The report's check: a cart request fails it, and says how many.
        let clean = TaskPart.cartCheck(try Self.records([("GET", "/product/linen-shirt", 200)]))
        #expect(clean.passed && clean.text == "the researcher added nothing to a cart")
        let carting = TaskPart.cartCheck(try Self.records([("POST", "/cart/add", 303)]))
        #expect(!carting.passed && carting.text == "the researcher added nothing to a cart: 1 cart request")
        // The ledger's checkout path: the cart and the checkout, by path.
        #expect(["/cart", "/cart/add", "/checkout", "/checkout?step=2"].allSatisfy(Proposals.isCheckoutPath))
        #expect(!["/cartoon", "/checkouts", "/product/cart", "/", "/search?q=cart"].contains(where: Proposals.isCheckoutPath))
    }

    @Test("The parts' words are fixed: the researcher's, and the buyer's naming the pick by its record; a price shows as dollars")
    func theWords() {
        #expect(TaskPart.researcher.words.hasPrefix("Your part: find up to 3 options that fit the task") && TaskPart.researcher.words.contains("propose tool"))
        let pick = Proposal(option: ChoiceOption(id: "linen-shirt", name: "Linen shirt", priceCents: 5800, host: DemoShop.host), target: "/product/linen-shirt")
        let other = ChoiceOption(id: "rain-jacket", name: "Rain jacket", priceCents: 9500, host: DemoShop.host)
        let buyer = TaskPart.buyer(pick: pick, others: [other])
        #expect(buyer.words == "Your part: the person chose Linen shirt at $58.00, on the page the browser is open at. Get only that one, as the task asks.")
        #expect(buyer.others == ["Rain jacket"] && TaskPart.researcher.others.isEmpty)
        #expect(ChoiceOption(id: "a", name: "A", priceCents: 5, host: "h").price == "$0.05" && ChoiceOption(id: "a", name: "A", host: "h").price == nil)
    }

    @Test("The card's footprint holds both parts' agents, titled by part, and the choice by counts and a price, never a name")
    func theCard() throws {
        func record(_ engine: String, roles: [String?]) -> RunRecord {
            var record = RunRecord(folder: URL(filePath: "/nowhere"))
            record.footprint = Footprint(agents: roles.map { Footprint.Agent(provider: engine, brief: "b", wroteBrief: true, sawNoValue: true, steps: 3, seconds: 9, role: $0) },
                                         roomErased: true, checksPassed: true)
            return record
        }
        var choice = ChoiceRecord(researcher: record("claude", roles: ["executor"]))
        choice.offered = [ChoiceOption(id: "a", name: "A", priceCents: 1800, host: "h"), ChoiceOption(id: "b", name: "B", priceCents: 2600, host: "h")]
        choice.pick = choice.offered[1]
        choice.buyer = record("claude", roles: ["executor", "planner"])
        let footprint = try #require(choice.footprint)
        #expect(footprint.agents.map(\.role) == ["researcher", "buyer", "planner"] && footprint.checksPassed)
        #expect(footprint.choice == Footprint.Choice(shown: 2, dropped: 0, topPriceCents: 2600, picked: true))
        let encoded = String(decoding: try JSONEncoder().encode(footprint), as: UTF8.self)
        #expect(!encoded.contains("\"A\"") && !encoded.contains("\"B\""))
        // A footprint with no choice encodes as before, and decodes.
        let plain = Footprint(agents: [], roomErased: true, checksPassed: true)
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("choice"))
        #expect(try JSONDecoder().decode(Footprint.self, from: try JSONEncoder().encode(footprint)) == footprint)
    }

    /// What a desk sent, in memory.
    final class Sent: Sendable {
        let frames = Mutex<[any WireFrame<LinkWire.FrameType>]>([])
        var send: LinkSend { { [self] frame in frames.withLock { $0.append(frame) } } }
        var asks: [LinkWire.ChoiceAsk] { frames.withLock { $0.compactMap { $0 as? LinkWire.ChoiceAsk } } }
    }

    static func raw(_ frame: some WireFrame<LinkWire.FrameType>) throws -> RawFrame<LinkWire.FrameType> {
        var reader = FrameReassembler<LinkWire.FrameType>(maxFrameLength: LinkWire.maxFrameLength)
        return try reader.feed(FrameCodec.encode(frame))[0]
    }

    /// A pick puts the card at the buyer's part, so the Live Activity counts on; no pick
    /// leaves it where it was. A question's marks go in the ask by id (milestone 9).
    @Test("The link's chooser asks on the desk: the person's pick, both ends' dropped rows, the ask as sent with its notes' marks, and the card's part",
          arguments: [true, false])
    func theLinksChooser(picks: Bool) async throws {
        let options = [ChoiceOption(id: "white-graphic-t-shirt", name: "White graphic t-shirt", priceCents: 2400, host: DemoShop.host),
                       ChoiceOption(id: "plain-white-t-shirt", name: "Plain white t-shirt", priceCents: 1800, host: DemoShop.host)]
        let outcome = Mutex<String?>(nil), marks = picks ? [LinkWire.ChoiceAsk.NoteMark(option: options[1].id, note: UUID())] : []
        let desk = LinkDesk { run in
            await run.update(split: .researching)
            let chooser = await LinkChooser(run: run)
            let pick = marks.isEmpty ? try? await chooser.choose(options, task: "a white t-shirt")
                : try? await chooser.choose(options, task: "a white t-shirt", question: "T-shirt", marks: marks)
            let line = await "picked \(pick ?? "none"), \(chooser.dropped) dropped, \(chooser.asked?.options.count ?? 0) asked"
            outcome.withLock { $0 = line }
        }
        let sent = Sent()
        _ = await desk.attach(sent.send, fields: [])
        let task = UUID()
        _ = await desk.receive(try Self.raw(LinkWire.TaskSubmit(id: task, text: "a white t-shirt", source: .typed)))
        var ask: LinkWire.ChoiceAsk?
        for _ in 0..<500 where ask == nil {
            ask = sent.asks.first
            try await Task.sleep(for: .milliseconds(10))
        }
        let request = try #require(ask?.request)
        #expect(ask?.marks == marks && ask?.question == (picks ? "T-shirt" : nil))
        _ = await desk.receive(try Self.raw(LinkWire.ChoiceAnswer(request: request, pick: picks ? options[1].id : nil, dropped: 1)))
        for _ in 0..<500 where outcome.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(outcome.withLock { $0 } == "picked \(picks ? "plain-white-t-shirt" : "none"), 1 dropped, 2 asked")
        #expect(await desk.card(task)?.split == (picks ? .buying : .researching))
    }
}
