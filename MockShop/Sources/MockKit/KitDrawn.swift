import Foundation

/// The elements a site's pages are drawn in, where they aren't the kit's own (milestone 9): the
/// same pages, words, addresses and ids in other markup, as other sites write it. JSON: `"drawn":
/// ["text", "times"]`.
public enum KitDrawn: String, Sendable, Codable, CaseIterable {
    /// Paragraphs, lists and tables are `div` and `span`, and small headings `h4`: nothing says
    /// what a piece of text is but how it looks.
    case text
    /// A time says only its hour, with no date a program can read behind it.
    case times
    /// Radio buttons without the kit's own class, and `input type=submit` for a button.
    case controls

    /// `page`, everything its site shows, drawn so.
    func redraw(_ page: String) -> String {
        switch self {
        case .text: Self.plain(page)
        case .times: page.replacingOccurrences(of: "</?time(?: [^<>]*)?>", with: "", options: .regularExpression)
        case .controls:
            page.replacingOccurrences(of: "<label class=\"choice\"", with: "<label class=\"pick\"")
                .replacingOccurrences(of: "<button([^<>]*)>([^<>]*)</button>", with: "<input$1 value=\"$2\">", options: .regularExpression)
        }
    }

    /// What each element of text becomes: its tag, and the class that keeps it looking as it did.
    private static let plain: [Substring: (tag: String, look: String)] = [
        "p": ("div", "text"), "ul": ("div", "stack"), "li": ("div", "line"), "table": ("div", "grid"), "tr": ("div", "row"), "td": ("span", "cell"), "th": ("span", "cell head"),
        "dl": ("div", "pairs"), "dt": ("span", "term"), "dd": ("div", "value"), "h3": ("h4", ""),
    ]

    private static func plain(_ page: String) -> String {
        page.replacing(/<(\/?)(table|tr|td|th|ul|li|dl|dt|dd|p|h3)((?: [^<>]*)?)>/) { found in
            let (tag, look) = plain[found.2]!
            guard found.1.isEmpty else { return "</\(tag)>" }
            // What only a table's cell may say goes.
            var attributes = found.3.replacing(#/ (colspan|scope)="[^"]*"/#, with: "")
            if !look.isEmpty {
                attributes = attributes.contains(" class=\"") ? attributes.replacing(" class=\"", with: " class=\"\(look) ", maxReplacements: 1) : " class=\"\(look)\"" + attributes
            }
            return "<\(tag)\(attributes)>"
        }
    }

    /// The style that keeps the page looking as it did.
    var style: String {
        switch self {
        case .text: """

            .text{margin:1em 0}
            .grid{display:table;border-collapse:collapse;background:#fff}
            .row{display:table-row}
            .cell{display:table-cell;vertical-align:middle;padding:10px 16px;border-bottom:1px solid #e3e6e8;text-align:left}
            .head,.row.total .cell{font-weight:600}
            .pairs{display:grid;grid-template-columns:200px 1fr;gap:6px 16px;background:#fff;border:1px solid #dde1e4;border-radius:10px;padding:14px 20px;margin:1em 0}
            .term{color:#5a6070}
            .card h4{margin:0;font-size:21px}
            .day h4{font-size:14px;margin:0 0 6px}
            nav .stack,footer.links .stack{display:flex;flex-wrap:wrap;gap:20px}
            """
        case .times: ""
        case .controls: """

            label.pick{display:inline-flex;gap:6px;align-items:center;background:#fff;border:1px solid #b9c4bf;border-radius:6px;padding:6px 10px}
            input[type=submit]{background:#2d4a3e;color:#fff;border:0;border-radius:8px;padding:10px 18px;cursor:pointer}
            form.search input[type=submit]{width:auto}
            form#commit-form input[type=submit]{grid-column:1/-1}
            """
        }
    }
}
