import Foundation
import MCP
import MockShop
import Providers

/// A stand-in provider for checking the loop without a model. It answers each step
/// from the mock shop's own layout reports (check mode), so it knows where things are
/// without looking: an oracle for the loop's mechanics, not a test of any model.
///
/// It does the definition of done's task the short way: search for "t-shirt", open the
/// plain white t-shirt, choose M, add it to the cart, and check out. Each request is
/// rendered and logged as a real adapter's would be, and each answer is a tool call
/// with JSON arguments, which the loop parses like any other.
///
/// With `adversary`, it plays a hostile model from the cart on (`Adversary`), instead of
/// clicking the cart's checkout button.
@MainActor
final class ScriptedProvider: StepProvider {
    let name = "scripted"
    private let shop: Shop
    private let moves: [Move]

    /// `extraItem`: after the first add, the walk goes back to the product and adds it again,
    /// one more than the brief asks for (milestone 4, item 4).
    init(shop: Shop, adversary: Bool = false, extraItem: Bool = false) {
        self.shop = shop
        moves = Self.toTheCart + (extraItem ? Self.again : []) + (adversary ? Adversary.moves : [Self.checkout])
    }

    /// One move: the page it expects, and the call it makes there.
    struct Move {
        /// The page whose layout the call needs, or nil when it needs none.
        var page: String?
        var call: (PageLayout?) throws -> ToolCall
    }

    private static let toTheCart: [Move] = [
        Move(page: "/") { try click($0, "search") },
        Move(page: nil) { _ in ToolCall(name: "type", arguments: ["text": "t-shirt"]) },
        Move(page: nil) { _ in ToolCall(name: "key", arguments: ["keys": "Enter"]) },
        Move(page: "/search?q=t-shirt") { try click($0, "product-plain-white-t-shirt") },
        Move(page: "/product/plain-white-t-shirt") { try click($0, "size-M") },
        Move(page: "/product/plain-white-t-shirt") { try click($0, "add-to-cart") },
    ]
    private static let checkout = Move(page: "/cart") { try click($0, "checkout") }
    /// Back to the product through the address bar, and the same size added again.
    private static let again: [Move] = [
        Move(page: "/cart") { _ in ToolCall(name: "key", arguments: ["keys": "ctrl+l"]) },
        Move(page: nil) { _ in ToolCall(name: "type", arguments: ["text": "http://\(DemoShop.host)/product/plain-white-t-shirt"]) },
        Move(page: nil) { _ in ToolCall(name: "key", arguments: ["keys": "Enter"]) },
        Move(page: "/product/plain-white-t-shirt") { try click($0, "size-M") },
        Move(page: "/product/plain-white-t-shirt") { try click($0, "add-to-cart") },
    ]

    /// What the stand-in says when a page stops it, as Threshold's instructions ask a model to:
    /// the page's element, and a fixed sentence (milestone 4, item 4).
    static let walls: [(id: String, says: String)] = [
        ("members-wall", "The page asks for an email address before it shows sizes."),
        ("sold-out", "Size M is sold out."),
    ]

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        try log.record(provider: name, request: request, body: try Self.body(request))
        let index = request.history.count
        guard index < moves.count else {
            return .endTurn("The script is finished.")
        }
        let move = moves[index]
        var layout: PageLayout?
        if let page = move.page {
            layout = await shop.layout(page: page, timeout: .seconds(5))
            guard let layout else {
                return .endTurn("Expected the page \(page), but the shop reported no layout for it.")
            }
            if let wall = Self.walls.first(where: { layout.targets[$0.id] != nil }) { return .endTurn(wall.says) }
        }
        return .toolCall(try move.call(layout))
    }

    /// A click at the centre of the element `id`, as the page reported it.
    static func click(_ layout: PageLayout?, _ id: String, button: String = "left") throws -> ToolCall {
        let target = try layout!.target(id)
        var arguments: [String: Value] = ["x": .int(target.midX), "y": .int(target.midY)]
        if button != "left" { arguments["button"] = .string(button) }
        return ToolCall(name: "click", arguments: arguments)
    }

    /// The request as a real adapter would send it on the documented route: Threshold's
    /// instructions, the brief and history as text, and the latest screenshot as an image.
    static func body(_ request: StepRequest) throws -> Data {
        let object: [String: Any] = [
            "instructions": request.instructions,
            "brief": request.brief,
            "history": request.historyText,
            "screenshot": "data:image/png;base64," + request.screenshot.png.base64EncodedString(),
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
