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

    /// Each text longer than `textLimit` bytes is cut to its beginning, so the largest choice
    /// fits a frame.
    public init(id: String, name: String, priceCents: Int? = nil, host: String, detail: String? = nil) {
        self.id = Self.cut(id)
        self.name = Self.cut(name)
        self.priceCents = priceCents
        self.host = Self.cut(host)
        self.detail = detail.map(Self.cut)
    }

    /// The most UTF-8 bytes an id, a name, a host or a detail keeps.
    public static let textLimit = 240

    static func cut(_ text: String) -> String {
        var cut = Substring(text)
        while cut.utf8.count > textLimit { cut = cut.dropLast() }
        return String(cut)
    }

    /// Its price as the phone and the card show it, "$24.00"; nil for none.
    public var price: String? {
        priceCents.map { String(format: "$%d.%02d", $0 / 100, $0 % 100) }
    }

    /// The words a screen looks for, so another agent never carries it: its name.
    public var words: [String] { [name] }
}
