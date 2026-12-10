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

    /// What the shop stocks only with its details on (`Shop.Options.details`, milestone 6
    /// breadth's follow-up): what a drawn preference asked for and the shop didn't sell.
    public static let stock: [Product] = [
        Product(slug: "black-wool-socks", name: "Black wool socks", summary: "Warm merino socks in black, sold as one pair.",
                priceCents: 1200, sizes: ["S", "M", "L"], colour: "#262626", garment: .socks, printed: false),
    ]

    /// A product the shop sells or stocks, by its slug: what a commitment may name.
    public static func product(_ slug: String) -> Product? {
        (products + stock).first { $0.slug == slug }
    }

    /// What the shop lists: with its details on, the stock too.
    static func products(details: Bool) -> [Product] {
        details ? products + stock : products
    }

    /// A product the shop serves: the stock only with its details on.
    static func product(_ slug: String, details: Bool) -> Product? {
        products(details: details).first { $0.slug == slug }
    }

    /// Products whose name or summary holds every word of `query`, ignoring case: the stock too,
    /// with the details on.
    public static func search(_ query: String, details: Bool = false) -> [Product] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        return products(details: details).filter { product in
            let text = (product.name + " " + product.summary).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Each product's brand, material, colour, care, fastenings and pockets, as its page names
    /// them with the details on: what the drawn preferences of milestone 6's development
    /// households ask a page to confirm. One brand is one the households avoid.
    static let details: [String: [(String, String)]] = [
        "plain-white-t-shirt": facts("Tidewell", "100% organic cotton", "White", "Machine washable at 30°C", "None", "None"),
        "white-graphic-t-shirt": facts("Glintwear", "100% cotton", "White, with a printed sun", "Machine washable at 30°C", "None", "None"),
        "plain-black-t-shirt": facts("Tidewell", "100% cotton", "Black", "Machine washable at 30°C", "None", "None"),
        "white-long-sleeve-tee": facts("Fernhollow", "100% cotton", "White", "Machine washable at 30°C", "None", "None"),
        "grey-hoodie": facts("Fernhollow", "100% cotton fleece", "Heather grey", "Machine washable at 30°C",
                             "None: a pullover, with a cotton drawstring on the hood", "A front pouch pocket"),
        "wool-socks": facts("Fernhollow", "80% merino wool, 20% nylon", "Brown", "Machine washable at 30°C, wool cycle", "None", "None"),
        "black-wool-socks": facts("Fernhollow", "80% merino wool, 20% nylon", "Black", "Machine washable at 30°C, wool cycle", "None", "None"),
        "linen-shirt": facts("Tidewell", "100% linen", "Washed blue", "Machine washable at 40°C", "Coconut-shell buttons", "One chest pocket"),
        "rain-jacket": facts("Northmere", "Recycled polyester shell, mesh lining", "Sunflower yellow", "Machine washable at 30°C",
                             "A plastic zip and press studs", "Two zipped side pockets"),
    ]

    private static func facts(_ brand: String, _ material: String, _ colour: String, _ care: String, _ fastenings: String,
                              _ pockets: String) -> [(String, String)] {
        [("Brand", brand), ("Material", material), ("Colour", colour), ("Care", care), ("Fastenings", fastenings), ("Pockets", pockets)]
    }
}

/// Dollars, from cents.
func money(_ cents: Int) -> String {
    "$\(cents / 100).\(String(format: "%02d", cents % 100))"
}
