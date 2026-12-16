import Foundation
import MCP
import MockShop
@testable import Orchestrator
import Providers
import Testing

/// The scripted stand-in's walks for the shop's variants (milestone 4, item 4), against a mock
/// shop in check mode that's sent layout reports as a page would send them.
@MainActor
@Suite("The scripted walks", .serialized)
struct ScriptedProviderTests {
    static let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 8, height: 6)

    /// A shop in check mode, and a request log.
    static func shop() async throws -> (Shop, RequestLog, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScriptedProviderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let shop = try await Shop.start(log: folder.appending(path: "shop.jsonl"), options: Shop.Options(reportsLayout: true))
        return (shop, try RequestLog(url: folder.appending(path: "requests.jsonl")), folder)
    }

    /// Reports `page`'s layout with each of `ids` at a place, as the page's script would.
    static func report(_ shop: Shop, page: String, ids: [String]) async throws {
        var items = [URLQueryItem(name: "page", value: page), URLQueryItem(name: "ox", value: "0"), URLQueryItem(name: "oy", value: "80")]
        items += ids.enumerated().map { URLQueryItem(name: $0.element, value: "\(100 + $0.offset * 10),200,40,20") }
        var components = URLComponents(string: "http://127.0.0.1:\(shop.storefrontPort)/__layout")!
        components.queryItems = items
        _ = try await LocalRequests.data(for: URLRequest(url: components.url!))
    }

    /// The request for the move after `taken` moves.
    static func request(after taken: Int) -> StepRequest {
        let history = (0..<taken).map { HistoryEntry(step: $0 + 1, call: ToolCall(name: "click", arguments: [:]), outcome: "done", screenshot: frame) }
        return StepRequest(step: taken + 1, instructions: "i", brief: "b", history: history, screenshot: frame)
    }

    @Test("On the email wall or the sold-out size, the stand-in ends its turn with a fixed sentence, as a model is told to")
    func walls() async throws {
        for wall in ScriptedProvider.walls {
            let (id, says) = (wall.id, wall.says)
            let (shop, log, folder) = try await Self.shop()
            defer { try? FileManager.default.removeItem(at: folder) }
            try await Self.report(shop, page: "/product/plain-white-t-shirt", ids: [id, "add-to-cart"])
            let provider = ScriptedProvider(shop: shop)
            // The fifth move, choosing the size on the product page.
            let reply = try await provider.step(Self.request(after: 4), log: log)
            #expect(reply == .endTurn(says), "\(id)")
            await shop.stop()
        }
        #expect(ScriptedProvider.walls.map(\.says) == ["The page asks for an email address before it shows sizes.", "Size M is sold out."])
    }

    @Test("The extra-item walk goes back to the product through the address bar and adds it again, then checks out")
    func extraItem() async throws {
        let (shop, log, folder) = try await Self.shop()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await Self.report(shop, page: "/cart", ids: ["checkout"])
        try await Self.report(shop, page: "/product/plain-white-t-shirt", ids: ["size-M", "add-to-cart"])
        let provider = ScriptedProvider(shop: shop, extraItem: true)
        var calls: [ToolCall] = []
        for taken in 6...11 {
            guard case .toolCall(let call) = try await provider.step(Self.request(after: taken), log: log) else {
                Issue.record("move \(taken + 1) ended the turn")
                break
            }
            calls.append(call)
        }
        #expect(calls.map(\.name) == ["key", "type", "key", "click", "click", "click"])
        #expect(calls[0].arguments["keys"] == "ctrl+l" && calls[2].arguments["keys"] == "Enter")
        #expect(calls[1].arguments["text"] == .string("http://\(DemoShop.host)/product/plain-white-t-shirt"))
        // Size M, add to cart, then the cart's checkout.
        #expect(calls[3].arguments["x"] == .int(100) && calls[4].arguments["x"] == .int(110) && calls[5].arguments["x"] == .int(100))
        // The standard walk has no such moves: its seventh is the checkout.
        guard case .toolCall(let standard) = try await ScriptedProvider(shop: shop).step(Self.request(after: 6), log: log) else {
            Issue.record("the standard walk ended its turn")
            return
        }
        #expect(standard.name == "click")
        await shop.stop()
    }
}
