import Foundation

/// One option a researcher put forward (milestone 7, A5; decision 4): typed values read from the
/// endpoint's own records of the page it proposed, never a model's words or a page's text. The
/// person picks one on the phone, and the buyer's brief carries the pick alone.
public struct ChoiceOption: Sendable, Codable, Equatable, Hashable, Identifiable {
    /// The endpoint's own id for it: a product's slug.
    public var id: String
    public var name: String
    /// Its price in cents, when the endpoint's records give one.
    public var priceCents: Int?
    /// The site it's on: the endpoint's host.
    public var host: String
    /// One typed detail the endpoint records, such as the sizes it comes in. Nil for none.
    public var detail: String?

    public init(id: String, name: String, priceCents: Int? = nil, host: String, detail: String? = nil) {
        self.id = id
        self.name = name
        self.priceCents = priceCents
        self.host = host
        self.detail = detail
    }

    /// Its price as the phone and the card show it, "$24.00"; nil for none.
    public var price: String? {
        priceCents.map { String(format: "$%d.%02d", $0 / 100, $0 % 100) }
    }

    /// The words a screen looks for, so another agent never carries it: its name.
    public var words: [String] { [name] }
}
