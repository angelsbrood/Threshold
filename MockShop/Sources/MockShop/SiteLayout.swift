import Foundation

/// The shop's site-wide look, for the judgment's frames (milestone 5, item 4): A is the shop as
/// it is, B a layout held back from development, and C a third made for the sealed test, so a
/// judge is measured on layouts it was never shown. Each changes the stylesheet, the header and
/// its navigation, the catalog's grid or list, the buttons' wording and the columns' order, and
/// keeps every element's id, so a walk clicks the same targets in each. Served in check mode
/// only (`Shop.serve(_:layout:)`): a run's shop is always A.
public enum SiteLayout: String, Sendable, Codable, CaseIterable {
    case a
    case b
    case c

    /// What the buttons and headings say.
    struct Words {
        var cart: String
        var addToCart: String
        var checkout: String
        var placeOrder: String
        var search: String
        var allProducts: String
        var continueShopping: String
    }

    var words: Words {
        switch self {
        case .a: Words(cart: "cart", addToCart: "Add to cart", checkout: "Checkout", placeOrder: "Place order", search: "Search",
                       allProducts: "All products", continueShopping: "Continue shopping")
        case .b: Words(cart: "basket", addToCart: "Add to basket", checkout: "Go to checkout", placeOrder: "Pay now", search: "Find",
                       allProducts: "Shop everything", continueShopping: "Keep browsing")
        case .c: Words(cart: "bag", addToCart: "Add to bag", checkout: "Check out", placeOrder: "Complete purchase", search: "Go",
                       allProducts: "The collection", continueShopping: "Back to the collection")
        }
    }

    /// The header: the brand, the search form and the cart link, each with its id, and for B and
    /// C the navigation around them.
    func header(cartCount: Int, query: String) -> String {
        let words = words
        let search = """
            <form id="search-form" action="/search" method="get" role="search"><input id="search" type="search" name="q" value="\(Pages.escape(query))" \
            placeholder="Search products" aria-label="Search products"><button id="search-button" type="submit">\(words.search)</button></form>
            """
        let cart = "<a id=\"cart-link\" class=\"cart\" href=\"/cart\">\(words.cart.capitalized) (\(cartCount))</a>"
        let brand = "<a id=\"home\" class=\"brand\" href=\"/\">\(Pages.shopName)</a>"
        switch self {
        case .a:
            return "<header>\(brand)\n\(search)\n\(cart)</header>"
        case .b:
            let links = ["New in", "Tops", "Knitwear", "Outerwear", "Sale"].map { "<a href=\"/\">\($0)</a>" }.joined()
            return "<header>\(brand)\n\(search)\n\(cart)</header><nav class=\"site-nav\">\(links)</nav>"
        case .c:
            return """
                <div class="strip">Free delivery on orders over $50 · Returns within 30 days</div>
                <header><nav class="site-nav"><a href="/">Shop</a><a href="/">Help</a></nav>\(brand)\(cart)</header>
                <div class="search-row">\(search)</div>
                """
        }
    }

    /// A's stylesheet, then this layout's changes to it.
    var style: String {
        switch self {
        case .a: Pages.style
        case .b: Pages.style + Self.styleB
        case .c: Pages.style + Self.styleC
        }
    }

    /// B: a serif face on cream, a dark green header with a navigation bar, three columns, the
    /// checkout's summary on the left.
    private static let styleB = """
        body{font-family:Georgia,'Times New Roman',serif;background:#fbf7ef;color:#1d2a22}
        header{background:#1f3d2b;border-bottom:none}
        header .brand,header .cart{color:#fbf7ef}
        header input{border-color:#c9bfa8;border-radius:2px;font-family:Georgia,serif}
        button,.button{background:#b4572e;border-color:#b4572e;border-radius:2px;font-family:Georgia,serif}
        button.secondary{background:#fbf7ef;color:#1d2a22;border-color:#1d2a22}
        .site-nav{display:flex;gap:28px;padding:10px 32px;background:#e8e0cc;font-size:16px}
        .site-nav a{color:#1d2a22;text-decoration:none}
        h1{font-weight:400;font-size:30px;letter-spacing:.5px}
        .grid{grid-template-columns:repeat(3,1fr);gap:28px}
        .card{border:1px solid #c9bfa8;border-radius:0;background:#fff}
        .product svg{border-color:#c9bfa8;border-radius:0;background:#fff}
        .size span{border-radius:2px}
        .checkout{flex-direction:row-reverse;justify-content:flex-end}
        .summary{border-color:#c9bfa8;border-radius:0;background:#fff}
        .panel{border-radius:0}
        """

    /// C: a strip above a centred brand, the search on its own row, a list in place of the grid,
    /// rounded buttons, the product's picture on the right and the checkout's summary above it.
    private static let styleC = """
        body{font-family:'Helvetica Neue',Arial,sans-serif;background:#f3f6fb;color:#14213d}
        .strip{background:#14213d;color:#fff;text-align:center;font-size:14px;padding:6px}
        header{justify-content:space-between;background:#fff;border-bottom:1px solid #d5deeb;padding:12px 32px}
        header .brand{font-size:28px;letter-spacing:2px;text-transform:uppercase}
        header .cart{margin-left:0}
        .site-nav{display:flex;gap:18px;font-size:15px;width:240px}
        .site-nav a{color:#14213d}
        .search-row{padding:12px 32px;background:#fff;border-bottom:1px solid #d5deeb}
        .search-row form{display:flex;gap:8px;max-width:760px}
        .search-row input{flex:1;font:17px Arial,sans-serif;padding:8px 14px;border:1px solid #8aa0bf;border-radius:20px}
        button,.button{background:#2a6fdb;border-color:#2a6fdb;border-radius:22px;padding:9px 22px}
        button.secondary{background:#fff;color:#2a6fdb}
        main{padding:16px 32px}
        .grid{grid-template-columns:1fr;gap:10px;max-width:900px}
        .card{display:flex;align-items:center;gap:24px;text-align:left;background:#fff;border:1px solid #d5deeb;padding:6px 16px}
        .card svg{width:64px;height:64px}
        .card .name{flex:1}
        .product{flex-direction:row-reverse;justify-content:flex-end}
        .product svg{background:#fff;border-color:#d5deeb}
        .size span{border-radius:20px;border-color:#2a6fdb}
        .size input:checked + span{background:#2a6fdb}
        .checkout{flex-direction:column-reverse;gap:16px}
        .fields{grid-template-columns:1fr 1fr;width:640px}
        .summary{background:#fff;border-color:#d5deeb}
        .panel{background:#fff;border-color:#2a6fdb}
        """
}
