import Foundation
import Mask

/// What Threshold enters itself and never tells: how to sign in at the errand's site, and what to pay with.
public struct Own: Sendable {
    public var username: String?
    public var password: String?
    /// By the page's own marks: "cc-name", "cc-number", "cc-exp", "cc-csc".
    public var card: [String: String]

    public init(username: String? = nil, password: String? = nil, card: [String: String] = [:]) {
        self.username = username
        self.password = password
        self.card = card
    }

    /// What's said of the card on the sheet: its last four digits.
    var cardEnds: String? { card["cc-number"].map { "card ending " + $0.filter(\.isNumber).suffix(4) } }

    /// `page` with what Threshold entered itself covered, should the site say it back: the password, the card and the codes; and the
    /// username, unless it's a detail the key has a made-up one for.
    func hidden(in page: Page, codes: [String], told: some Collection<String>) -> Page {
        let secrets = [password, card["cc-number"], username.flatMap { told.contains($0) ? nil : $0 }].compactMap(\.self) + codes
        let ways = secrets.map { $0.filter { !$0.isWhitespace && $0 != "-" } }.filter { $0.count >= 4 }.map { $0.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[\\s-]*") }
        guard !ways.isEmpty, let finder = try? Regex(ways.joined(separator: "|")).ignoresCase() else { return page }
        func hide(_ words: String) -> String { words.replacing(finder, with: covered) }
        var page = page
        page.title = hide(page.title)
        for index in page.lines.indices {
            page.lines[index].words = hide(page.lines[index].words)
            page.lines[index].question = page.lines[index].question.map(hide)
            page.lines[index].holds = page.lines[index].holds.map(hide)
        }
        return page
    }

    /// What to write in a card's box, by its mark. A month or a year of its own is taken from the whole date.
    func card(for box: Line) -> String? {
        guard let mark = box.asks.first(where: { $0.hasPrefix("cc-") }) else { return nil }
        let date = (card["cc-exp"] ?? "").split(separator: "/").map(String.init)
        return card[mark] ?? (date.count == 2 ? ["cc-exp-month": date[0], "cc-exp-year": box.kind == .choice && box.words.count == 4 ? "20" + date[1].suffix(2) : date[1]][mark] : nil)
    }
}

/// Which of a page's boxes are Threshold's, by the page's own marks and types alone.
enum OwnSteps {
    /// A step of signing in: what goes where, then what's pressed.
    enum SignIn: Equatable {
        case enter([Int: String], press: Int)
        case code(box: Int, press: Int)
        /// It asks for an account that isn't there, or for a new one.
        case cant
    }

    static func isPassword(_ line: Line) -> Bool { line.kind == .box && line.asks.contains { ["password", "current-password", "new-password"].contains($0) } }
    static func isCode(_ line: Line) -> Bool { line.kind == .box && line.asks.contains("one-time-code") }
    static func isCard(_ line: Line) -> Bool { [.box, .choice].contains(line.kind) && line.asks.contains { $0.hasPrefix("cc-") } }

    /// The step of signing in this page is at; nil when it isn't one. `entered` is what earlier steps have answered.
    static func signIn(on page: Page, with own: Own, but entered: Set<String> = []) -> SignIn? {
        let boxes = page.lines.indices.filter { page.lines[$0].kind == .box && !page.lines[$0].asks.contains("search") }
        func button(after index: Int) -> Int? { page.lines[index...].first { $0.kind == .button }?.place }
        if let index = boxes.first(where: { isCode(page.lines[$0]) }) { return button(after: index).map { .code(box: page.lines[index].place, press: $0) } ?? .cant }
        if let index = boxes.first(where: { isPassword(page.lines[$0]) }) {
            guard !page.lines[index].asks.contains("new-password"), let password = own.password, let press = button(after: index) else { return own.password == nil ? nil : .cant }
            var its = [page.lines[index].place: password]
            // Who signs in stands in the box before it, on the same page or, already answered, on the one before.
            if let name = boxes.last(where: { $0 < index }), let username = own.username, entered.contains(password) || !entered.contains(username) { its[page.lines[name].place] = username }
            return .enter(its, press: press)
        }
        if let username = own.username, own.password != nil, let index = boxes.first(where: { page.lines[$0].asks.contains("username") }), let press = button(after: index) { return .enter([page.lines[index].place: username], press: press) }
        return nil
    }

    /// The only box of a page that may ask who's signing in, without a mark for it, and what's pressed after it.
    static func only(on page: Page) -> (box: Line, press: Int)? {
        let boxes = page.lines.indices.filter { page.lines[$0].kind == .box && !page.lines[$0].asks.contains("search") }
        guard boxes.count == 1, let button = page.lines[boxes[0]...].first(where: { $0.kind == .button }) else { return nil }
        return (page.lines[boxes[0]], button.place)
    }

    static let ownPassword = "(A box Threshold answers itself. There's no account for it here.)"
    static let ownCard = "(Threshold fills in how it's paid when the person agrees. Nothing to do here.)"

    /// The page without the boxes that are Threshold's: one line in its own words stands for them.
    static func without(_ page: Page) -> Page {
        var result = page, hasCard = false
        result.lines = page.lines.compactMap { line in
            if isPassword(line) || isCode(line) { return Line(.text, ownPassword, place: line.place) }
            guard isCard(line) else { return line }
            defer { hasCard = true }
            return hasCard ? nil : Line(.text, ownCard, place: line.place)
        }
        return result
    }
}
