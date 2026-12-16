import Foundation
import Grants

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
    /// A showing's typed facts, from the cinema's own records (milestone 8, C6). Nil for any
    /// other option.
    public var showing: ChoiceShowing?

    /// Each text longer than `textLimit` bytes is cut to its beginning, so the largest choice
    /// fits a frame.
    public init(id: String, name: String, priceCents: Int? = nil, host: String, detail: String? = nil, showing: ChoiceShowing? = nil) {
        self.id = Self.cut(id)
        self.name = Self.cut(name)
        self.priceCents = priceCents
        self.host = Self.cut(host)
        self.detail = detail.map { Self.cut($0) }
        self.showing = showing.map { $0.cut(to: Self.textLimit) }
    }

    /// The most UTF-8 bytes an id, a name, a host or a detail keeps.
    public static let textLimit = 240

    static func cut(_ text: String, to limit: Int = textLimit) -> String {
        var cut = Substring(text)
        while cut.utf8.count > limit { cut = cut.dropLast() }
        return String(cut)
    }

    /// The option with each text it shows cut to `limit` bytes; its id kept, so a pick still
    /// names it.
    func cut(to limit: Int) -> ChoiceOption {
        var cut = self
        cut.name = Self.cut(name, to: limit)
        cut.host = Self.cut(host, to: limit)
        cut.detail = detail.map { Self.cut($0, to: limit) }
        cut.showing = showing.map { $0.cut(to: limit) }
        return cut
    }

    /// Its price as the phone and the card show it, "$24.00"; nil for none.
    public var price: String? {
        priceCents.map { String(format: "$%d.%02d", $0 / 100, $0 % 100) }
    }

    /// The words a screen looks for, so another agent never carries it: its name.
    public var words: [String] { [name] }
}

/// A showing as the cinema's own records give it (milestone 8, C6): which of its sites, when,
/// its format and genre, and its typed advisories. The phone groups the rows by site and checks
/// the advisories against the journal; nothing of the person's is in it.
public struct ChoiceShowing: Sendable, Codable, Equatable, Hashable {
    public var site: String
    public var startsAt: Date
    public var format: String
    public var genre: String
    public var advisories: [ShowingAdvisory]

    public init(site: String, startsAt: Date, format: String, genre: String, advisories: [ShowingAdvisory] = []) {
        self.site = site
        self.startsAt = startsAt
        self.format = format
        self.genre = genre
        self.advisories = advisories
    }

    func cut(to limit: Int) -> ChoiceShowing {
        var cut = self
        cut.site = ChoiceOption.cut(site, to: limit)
        cut.format = ChoiceOption.cut(format, to: limit)
        cut.genre = ChoiceOption.cut(genre, to: limit)
        return cut
    }
}
