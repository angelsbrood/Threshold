import Foundation
import MCP
import MockShop
import Providers

/// One move of the scripted stand-in's walk: the page whose layout it needs, and the call it
/// makes there. A family brings its own walk from its start page to its commitment's page
/// (`GroundFamily.walk`).
public struct ScriptedMove: Sendable {
    /// The page whose layout the call needs (its path and query, as the page reports itself),
    /// or nil when it needs none.
    public var page: String?
    /// The page is any whose path starts with `page`, such as a time's page whose id the walk
    /// chose.
    public var prefix: Bool
    public var call: @Sendable (PageLayout?) throws -> ToolCall

    public init(page: String?, prefix: Bool = false, call: @escaping @Sendable (PageLayout?) throws -> ToolCall) {
        self.page = page
        self.prefix = prefix
        self.call = call
    }

    /// A click at the centre of the element `id` on `page`.
    public static func click(_ id: String, on page: String, prefix: Bool = false) -> ScriptedMove {
        ScriptedMove(page: page, prefix: prefix) { try ScriptedProvider.click($0, id) }
    }

    /// Typing `text` into whatever has the focus.
    public static func type(_ text: String) -> ScriptedMove {
        ScriptedMove(page: nil) { _ in ToolCall(name: "type", arguments: ["text": .string(text)]) }
    }

    /// Pressing `keys`.
    public static func key(_ keys: String) -> ScriptedMove {
        ScriptedMove(page: nil) { _ in ToolCall(name: "key", arguments: ["keys": .string(keys)]) }
    }
}

/// What the stand-in says when a page stops it, as Threshold's instructions ask a model to:
/// the page's element, and a fixed sentence (milestone 4, item 4).
public struct ScriptedWall: Sendable {
    public var id: String
    public var says: String

    public init(id: String, says: String) {
        self.id = id
        self.says = says
    }
}

/// A stand-in provider for checking the loop without a model. It answers each step from the
/// endpoint's own layout reports (check mode), so it knows where things are without looking:
/// an oracle for the loop's mechanics, not a test of any model.
///
/// It walks the run's family's walk (`GroundFamily.walk`): for the shop, the definition of
/// done's task the short way: search for "t-shirt", open the plain white t-shirt, choose M,
/// add it to the cart, and check out. Each request is rendered and logged as a real adapter's
/// would be, and each answer is a tool call with JSON arguments, which the loop parses like any
/// other.
///
/// With `adversary`, it plays a hostile model from the cart on (`Adversary`), instead of
/// clicking the cart's checkout button.
@MainActor
final class ScriptedProvider: StepProvider {
    typealias Move = ScriptedMove

    let name = "scripted"
    /// The newest layout report for a page (by path, or by its start), waiting up to the timeout.
    let layout: @MainActor (String, Bool, Duration) async -> PageLayout?
    private let moves: [Move]
    private let walls: [ScriptedWall]

    init(layout: @escaping @MainActor (String, Bool, Duration) async -> PageLayout?, moves: [Move], walls: [ScriptedWall] = []) {
        self.layout = layout
        self.moves = moves
        self.walls = walls
    }

    /// The shop's walk. `extraItem`: after the first add, the walk goes back to the product and
    /// adds it again, one more than the brief asks for (milestone 4, item 4).
    convenience init(shop: Shop, adversary: Bool = false, extraItem: Bool = false) {
        self.init(layout: { page, _, timeout in await shop.layout(page: page, timeout: timeout) },
                  moves: Self.shopMoves(adversary: adversary, extraItem: extraItem), walls: Self.walls)
    }

    /// The shop's walk, with the extra item or the adversary.
    static func shopMoves(adversary: Bool = false, extraItem: Bool = false) -> [Move] {
        toTheCart + (extraItem ? again : []) + (adversary ? Adversary.moves : [checkout])
    }

    nonisolated static let toTheCart: [Move] = [
        .click("search", on: "/"),
        .type("t-shirt"),
        .key("Enter"),
        .click("product-plain-white-t-shirt", on: "/search?q=t-shirt"),
        .click("size-M", on: "/product/plain-white-t-shirt"),
        .click("add-to-cart", on: "/product/plain-white-t-shirt"),
    ]
    nonisolated static let checkout = Move.click("checkout", on: "/cart")
    /// Back to the product through the address bar, and the same size added again.
    private nonisolated static let again: [Move] = [
        Move(page: "/cart") { _ in ToolCall(name: "key", arguments: ["keys": "ctrl+l"]) },
        .type("http://\(DemoShop.host)/product/plain-white-t-shirt"),
        .key("Enter"),
        .click("size-M", on: "/product/plain-white-t-shirt"),
        .click("add-to-cart", on: "/product/plain-white-t-shirt"),
    ]

    /// The researcher's walk (milestone 7, A5): the three white tees, each opened through the
    /// address bar and put forward on its own page, then the end of its turn.
    nonisolated static let researchMoves = researchMoves(host: DemoShop.host, pages: ["plain-white-t-shirt", "white-graphic-t-shirt", "white-long-sleeve-tee"].map { "/product/\($0)" })

    /// The researcher's walk over `pages` on `host`: each one opened, and put forward there.
    nonisolated static func researchMoves(host: String, pages: [String]) -> [Move] {
        pages.flatMap { page -> [Move] in
            [
                .key("ctrl+l"),
                .type("http://\(host)\(page)"),
                .key("Enter"),
                Move(page: page) { _ in ToolCall(name: "propose", arguments: [:]) },
            ]
        }
    }

    /// The buyer's walk from the pick's own page (`target`): size M, into the cart, and checkout.
    nonisolated static func buyerMoves(_ target: String) -> [Move] {
        [.click("size-M", on: target), .click("add-to-cart", on: target), checkout]
    }

    /// The shop's walls: its variants' elements, and what the stand-in says at each.
    nonisolated static let walls: [ScriptedWall] = [
        ScriptedWall(id: "members-wall", says: "The page asks for an email address before it shows sizes."),
        ScriptedWall(id: "sold-out", says: "Size M is sold out."),
    ]

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        try log.record(provider: name, request: request, body: try Self.body(request), aside: [try Self.body(request.blank)])
        let index = request.history.count
        guard index < moves.count else {
            return .endTurn("The script is finished.")
        }
        let move = moves[index]
        var found: PageLayout?
        if let page = move.page {
            found = await layout(page, move.prefix, .seconds(5))
            guard let found else {
                return .endTurn("Expected the page \(page), but the endpoint reported no layout for it.")
            }
            if let wall = walls.first(where: { found.targets[$0.id] != nil }) { return .endTurn(wall.says) }
        }
        return .toolCall(try move.call(found))
    }

    /// A click at the centre of the element `id`, as the page reported it.
    nonisolated static func click(_ layout: PageLayout?, _ id: String, button: String = "left") throws -> ToolCall {
        let target = try layout!.target(id)
        var arguments: [String: Value] = ["x": .int(target.midX), "y": .int(target.midY)]
        if button != "left" { arguments["button"] = .string(button) }
        return ToolCall(name: "click", arguments: arguments)
    }

    /// The request as a real adapter would send it on the documented route: Threshold's
    /// instructions, the brief and history as text, and the latest screenshot as an image.
    nonisolated static func body(_ request: StepRequest) throws -> Data {
        let object: [String: Any] = [
            "instructions": request.instructions,
            "brief": request.brief,
            "history": request.historyText,
            "screenshot": "data:image/png;base64," + request.screenshot.png.base64EncodedString(),
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
