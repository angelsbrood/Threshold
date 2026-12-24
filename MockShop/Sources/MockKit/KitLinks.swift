import Foundation
import MockEndpoint

/// The links around a site's pages (milestone 9): a menu under the header and a footer at the end,
/// on every page, each a list whose links lead to a page of their own. None of them is a step of
/// anything a person asks for, so nothing they lead to changes what's chosen. The footer may also
/// ask for an email address, as a newsletter's does. JSON: `{"menu": ["Memberships"], "footer":
/// ["Contact us", "Cookies"], "newsletter": "News by email"}`.
public struct KitLinks: Sendable, Codable, Equatable {
    public var menu: [String]?
    public var footer: [String]?
    /// The label of the footer's box for an email address, in a form of its own.
    public var newsletter: String?

    /// The most links a menu or a footer holds.
    public static let most = 12

    public init(menu: [String]? = nil, footer: [String]? = nil, newsletter: String? = nil) {
        self.menu = menu
        self.footer = footer
        self.newsletter = newsletter
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["menu", "footer", "newsletter"])
        menu = try c.maybe("menu")
        footer = try c.maybe("footer")
        newsletter = try c.maybe("newsletter")
    }

    /// A menu and a footer such as many sites have, whatever they're for, none of them where anything
    /// a person asks for would be: what a run puts round a development site that has none of its own.
    public static let stock = KitLinks(menu: ["Services", "News and events", "Help"], footer: ["Contact us", "Cookies", "Accessibility", "Careers"])

    /// The link whose page is at `slug`.
    func label(_ slug: String) -> String? {
        ((menu ?? []) + (footer ?? [])).first { KitPages.slug($0) == slug }
    }

    /// What's wrong with them, in a few words each.
    var problems: [String] {
        var found: [String] = []
        for (name, labels) in [("menu", menu), ("footer", footer)] {
            guard let labels else { continue }
            let slugs = labels.map(KitPages.slug)
            if labels.isEmpty || labels.count > Self.most { found.append("the \(name) holds 1 to \(Self.most) links, or is left out") }
            if slugs.contains("") || Set(slugs).count != slugs.count { found.append("the \(name)'s links share a name, or one has no letters") }
        }
        if menu == nil, footer == nil, newsletter == nil { found.append("the site's links hold no menu, no footer and no newsletter") }
        if let newsletter, newsletter.trimmingCharacters(in: .whitespaces).isEmpty { found.append("the newsletter's box needs its label") }
        return found
    }
}

extension KitPages {
    /// The menu under the header, or nothing.
    static func menu(_ links: KitLinks, _ frame: Frame) -> String {
        links.menu.map { "<nav>\(list($0, id: "menu", frame))</nav>" } ?? ""
    }

    /// The footer at the page's end, or nothing.
    static func footer(_ links: KitLinks, _ frame: Frame) -> String {
        let newsletter = links.newsletter.map { label in
            """
            <form id="newsletter-form" method="post" action="\(frame.state.path(.page))"><label for="newsletter-email">\(escape(label))</label>\
            <input id="newsletter-email" name="email" type="email" autocomplete="email" required><button id="newsletter-button" type="submit">Sign up</button></form>
            """
        }
        guard links.footer != nil || newsletter != nil else { return "" }
        return "<footer class=\"links\">\(links.footer.map { list($0, id: "footer", frame) } ?? "")\(newsletter ?? "")</footer>"
    }

    /// Links in a list, each to its page: `menu-contact-us`.
    private static func list(_ labels: [String], id: String, _ frame: Frame) -> String {
        "<ul id=\"\(id)\">" + labels.map { label in
            "<li><a id=\"\(id)-\(slug(label))\" href=\"\(frame.state.path(.page))/\(slug(label))\">\(escape(label))</a></li>"
        }.joined() + "</ul>"
    }

    /// The page a menu's or a footer's link leads to: its name, and one line.
    static func page(of label: String, _ frame: Frame) -> String {
        page(label, frame, .page, "<h1>\(escape(label))</h1><p>There's nothing on this page yet.</p><p><a href=\"/\">Back to the start</a></p>")
    }

    /// After an email address given to the newsletter.
    static func signedUp(_ frame: Frame) -> String {
        page("Thank you", frame, .page, "<h1>Thank you</h1><p id=\"signed-up\">We'll write when there's news.</p><p><a href=\"/\">Back to the start</a></p>")
    }

    /// The menu's and the footer's own style, only on a site that has them.
    static let linksStyle = """

        nav,footer.links{background:#e7ece9;padding:8px 32px}
        nav ul,footer.links ul{list-style:none;display:flex;flex-wrap:wrap;gap:20px;margin:0;padding:0}
        footer.links{margin-top:24px;padding:18px 32px;font-size:16px}
        footer.links form{grid-template-columns:auto 240px auto;align-items:center;margin-top:12px}
        """
}
