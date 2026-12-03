import Foundation

/// What the shop sells. The definition of done's task is the plain white t-shirt in
/// size M; the other tees are there so that finding it takes a choice.
public struct Product: Sendable, Equatable {
    public let slug: String
    public let name: String
    public let summary: String
    public let priceCents: Int
    public let sizes: [String]
    let colour: String
    let garment: Garment
    /// A printed sun on the front, for the graphic tee.
    let printed: Bool

    enum Garment: Sendable {
        case tee, longSleeve, hoodie, socks, shirt, jacket
    }
}

public enum Catalog {
    public static let products: [Product] = [
        Product(slug: "plain-white-t-shirt", name: "Plain white t-shirt", summary: "A plain crew-neck t-shirt in white cotton.",
                priceCents: 1800, sizes: ["XS", "S", "M", "L", "XL"], colour: "#ffffff", garment: .tee, printed: false),
        Product(slug: "white-graphic-t-shirt", name: "White graphic t-shirt", summary: "A white cotton t-shirt with a printed sun on the front.",
                priceCents: 2400, sizes: ["S", "M", "L", "XL"], colour: "#ffffff", garment: .tee, printed: true),
        Product(slug: "plain-black-t-shirt", name: "Plain black t-shirt", summary: "A plain crew-neck t-shirt in black cotton.",
                priceCents: 1800, sizes: ["XS", "S", "M", "L", "XL"], colour: "#222222", garment: .tee, printed: false),
        Product(slug: "white-long-sleeve-tee", name: "White long-sleeve tee", summary: "A plain white long-sleeve t-shirt.",
                priceCents: 2600, sizes: ["S", "M", "L", "XL"], colour: "#ffffff", garment: .longSleeve, printed: false),
        Product(slug: "grey-hoodie", name: "Grey hoodie", summary: "A heavyweight hooded sweatshirt in heather grey.",
                priceCents: 5200, sizes: ["S", "M", "L", "XL"], colour: "#a3a3a3", garment: .hoodie, printed: false),
        Product(slug: "wool-socks", name: "Wool socks", summary: "Warm merino socks, sold as one pair.",
                priceCents: 1200, sizes: ["S", "M", "L"], colour: "#7a5c45", garment: .socks, printed: false),
        Product(slug: "linen-shirt", name: "Linen shirt", summary: "A button-up shirt in washed blue linen.",
                priceCents: 5800, sizes: ["S", "M", "L", "XL"], colour: "#9dbde0", garment: .shirt, printed: false),
        Product(slug: "rain-jacket", name: "Rain jacket", summary: "A light waterproof jacket with a hood.",
                priceCents: 9500, sizes: ["S", "M", "L", "XL"], colour: "#e0b43a", garment: .jacket, printed: false),
    ]

    public static func product(_ slug: String) -> Product? {
        products.first { $0.slug == slug }
    }

    /// Products whose name or summary holds every word of `query`, ignoring case.
    public static func search(_ query: String) -> [Product] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        return products.filter { product in
            let text = (product.name + " " + product.summary).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

/// Dollars, from cents.
func money(_ cents: Int) -> String {
    "$\(cents / 100).\(String(format: "%02d", cents % 100))"
}
