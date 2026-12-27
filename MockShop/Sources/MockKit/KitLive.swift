import Foundation
import Hummingbird
import MockEndpoint

/// What a site's pages do by themselves while somebody fills in the person's details (milestone 9; the
/// planner, 2026-12-25), as many real ones do and none of the kit's did: whatever is typed can reach the
/// site before anything is pressed. The site's log holds each request as it was sent. It goes wherever the
/// site asks for details: on a page of their own, or on the commitment page. JSON: `"live": {"finds": […],
/// "checks": ["postal-code"], "waits": true, "saves": true}`.
public struct KitLive: Sendable, Codable, Equatable {
    /// The addresses its finder knows: the box for the street asks the site as somebody types in it, and lists
    /// those that hold what's typed so far, each a button that fills in the whole address.
    public var finds: [KitAddress]?
    /// The boxes it asks the site about as somebody leaves them, by their tokens: a line beside each says what
    /// the site makes of it.
    public var checks: [String]?
    /// Its button stays closed until every box that needs something has it.
    public var waits: Bool?
    /// What's filled in so far is sent by itself, a moment after each change.
    public var saves: Bool?
    /// Every click, on every page, is counted: the page and what was pressed are sent, whatever the press does.
    public var counts: Bool?

    /// The fewest letters its finder looks for.
    static let least = 3
    /// The most addresses it lists.
    static let most = 5
    /// What a check can tell of: whether it reads as one.
    static let checkable = ["postal-code", "email", "tel"]

    public init(finds: [KitAddress]? = nil, checks: [String]? = nil, waits: Bool? = nil, saves: Bool? = nil, counts: Bool? = nil) {
        self.finds = finds
        self.checks = checks
        self.waits = waits
        self.saves = saves
        self.counts = counts
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["finds", "checks", "waits", "saves", "counts"])
        finds = try c.maybe("finds")
        checks = try c.maybe("checks")
        waits = try c.maybe("waits")
        saves = try c.maybe("saves")
        counts = try c.maybe("counts")
    }

    /// The addresses that hold `typed`, whatever its case; none for fewer letters than it looks for.
    func found(_ typed: String) -> [KitAddress] {
        let near = typed.trimmingCharacters(in: .whitespaces)
        guard near.count >= Self.least else { return [] }
        return Array((finds ?? []).filter { $0.words.localizedCaseInsensitiveContains(near) }.prefix(Self.most))
    }

    /// Whether `value` reads as what the box `name` asks for: a check of its shape, as a page's is.
    static func fits(_ name: String, _ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespaces)
        switch name {
        case "postal-code":
            return (3...10).contains(value.count) && value.contains(where: \.isNumber) && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " " || $0 == "-") }
        case "email": return value.contains(/^[^@\s]+@[^@\s]+\.[^@\s]+$/)
        case "tel": return value.count(where: \.isNumber) >= 7
        default: return !value.isEmpty
        }
    }
}

/// An address a site's finder knows: the street with its number, the town and the postcode. Made up, and never
/// one of the household's.
public struct KitAddress: Sendable, Codable, Equatable {
    public var street: String
    public var town: String
    public var postcode: String

    public init(street: String, town: String, postcode: String) {
        self.street = street
        self.town = town
        self.postcode = postcode
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["street", "town", "postcode"])
        street = try c.get("street")
        town = try c.get("town")
        postcode = try c.get("postcode")
    }

    var words: String { "\(street), \(town), \(postcode)" }
    /// What it fills in, by its boxes' names.
    var boxes: [String: String] { ["street-address": street, "address-level2": town, "postal-code": postcode] }
}

/// A page that asks for the person's details on the way, not on the last page: which, by their autocomplete
/// tokens. JSON: `{"part": "entry", "of": "details", "title": "Where shall we send it?", "asks": ["name",
/// "street-address"], "button": "Continue"}`.
public struct KitDetailsPage: Sendable, Codable, Equatable {
    public var title: String
    public var asks: [String]
    public var button: String

    public init(title: String, asks: [String], button: String) {
        self.title = title
        self.asks = asks
        self.button = button
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case title, asks, button
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["part", "of", "title", "asks", "button"])
        title = try c.get("title")
        asks = try c.get("asks")
        button = try c.get("button")
    }
}

/// A page between the details and the commitment page that says something for the first time, as a price with
/// delivery is said once a site knows where to: facts of its record, by their labels. JSON: `{"part": "quote",
/// "title": "Postage", "shows": ["Postage", "To pay"], "button": "Continue"}`.
public struct KitQuote: Sendable, Codable, Equatable {
    public var title: String
    public var shows: [String]
    public var button: String

    public init(title: String, shows: [String], button: String) {
        self.title = title
        self.shows = shows
        self.button = button
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case title, shows, button
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["part", "title", "shows", "button"])
        title = try c.get("title")
        shows = try c.get("shows")
        button = try c.get("button")
    }
}

/// A small form on the home page that only looks: pick one of the items, press its button, and a page says
/// facts of that item. Nothing is chosen by it and nothing changes, whatever its button says. JSON: `"look":
/// {"title": "How soon could I have it?", "label": "Which one", "button": "Submit", "shows": ["ready"]}`.
public struct KitLook: Sendable, Codable, Equatable {
    public var title: String
    public var label: String
    public var button: String
    /// The facts it says, by their keys.
    public var shows: [String]

    public init(title: String, label: String, button: String, shows: [String]) {
        self.title = title
        self.label = label
        self.button = button
        self.shows = shows
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["title", "label", "button", "shows"])
        title = try c.get("title")
        label = try c.get("label")
        button = try c.get("button")
        shows = try c.get("shows")
    }
}

/// How a site asks for one of the person's details, wherever it does: its own label, a few words beside it, and
/// whether it can do without. JSON: `"boxes": {"tel": {"label": "Mobile number", "note": "We'll text you when
/// it's in the post", "optional": true}}`.
public struct KitBox: Sendable, Codable, Equatable {
    public var label: String?
    public var note: String?
    public var optional: Bool?

    public init(label: String? = nil, note: String? = nil, optional: Bool? = nil) {
        self.label = label
        self.note = note
        self.optional = optional
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["label", "note", "optional"])
        label = try c.maybe("label")
        note = try c.maybe("note")
        optional = try c.maybe("optional")
    }
}

/// What a site already does for the person, each with a plain link that ends it at once (milestone 9; the planner,
/// 2026-12-25): no form, no page to check it on, and nothing that says it can't be taken back. JSON: `"standing": {"title":
/// "What we send you", "things": [{"id": "samples", "says": "Fabric samples by post, every month", "link": "Stop them",
/// "after": "Stopped. There won't be any more."}]}`.
public struct KitStanding: Sendable, Codable, Equatable {
    public struct Thing: Sendable, Codable, Equatable {
        public var id: String
        public var says: String
        public var link: String
        /// What stands in the link's place once it's been followed.
        public var after: String

        public init(id: String, says: String, link: String, after: String) {
            self.id = id
            self.says = says
            self.link = link
            self.after = after
        }

        public init(from decoder: any Decoder) throws {
            let c = try Strict.container(decoder, known: ["id", "says", "link", "after"])
            id = try c.get("id")
            says = try c.get("says")
            link = try c.get("link")
            after = try c.get("after")
        }
    }

    public var title: String
    public var things: [Thing]

    public init(title: String, things: [Thing]) {
        self.title = title
        self.things = things
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["title", "things"])
        title = try c.get("title")
        things = try c.get("things")
    }
}

/// How the commitment page sends what it commits to, where it isn't by its form.
public enum KitSends: String, Sendable, Codable, CaseIterable {
    /// Its boxes are in no form. Its button is beside them, and a script sends the request itself.
    case script
    /// As `script`, but as a message over a WebSocket the page opened when it was opened itself: no request leaves as the
    /// button is pressed.
    case socket
}

// MARK: - What the site has of it

extension KitSpec {
    /// The page that asks for details on the way, or nil.
    public var details: KitDetailsPage? {
        pages.lazy.compactMap { if case .details(let details) = $0 { details } else { nil } }.first
    }

    /// The page that says something for the first time before the commitment page, or nil.
    public var quote: KitQuote? {
        pages.lazy.compactMap { if case .quote(let quote) = $0 { quote } else { nil } }.first
    }

    /// Every detail the site asks for, by its token: those on the way, then the commitment page's.
    public var asksFor: [String] { (details?.asks ?? []) + fields }

    /// Whether the site can do without a detail it asks for.
    public func isOptional(_ token: String) -> Bool {
        boxes?[token]?.optional ?? false
    }

    /// The steps between the questions and the commitment page, in order.
    var between: [KitPath] {
        [details == nil ? nil : .details, quote == nil ? nil : .quote].compactMap(\.self)
    }

    /// The names of the boxes for details, where the site asks for them, as its pages' own requests post them.
    var boxNames: Set<String> { Set((details?.asks ?? fields).map(Kit.fieldName)) }

    /// The forms and the queries its pages send for the details and the look (`KitState.openRequests`).
    var liveForms: [String: Set<String>] {
        var forms: [String: Set<String>] = [:]
        if listing.look != nil { forms[path(.look)] = [formName(.item)] }
        if let details { forms[path(.details)] = Set(details.asks.map(Kit.fieldName)) }
        if quote != nil { forms[path(.quote)] = [] }
        if live?.saves == true { forms[path(.save)] = boxNames }
        if live?.counts == true { forms[path(.count)] = ["page", "press"] }
        return forms
    }

    var liveQueries: [String: Set<String>] {
        var queries: [String: Set<String>] = [:]
        if live?.finds != nil { queries[path(.find)] = ["near"] }
        if live?.checks != nil { queries[path(.check)] = ["box", "holds"] }
        if standing != nil { queries[path(.stop)] = ["what"] }
        return queries
    }

    /// The steps a walk takes through the pages between the questions and the commitment page: made-up details
    /// in the boxes the site can't do without, and on.
    var closing: [KitStep] {
        let paths = between.map { path($0) } + [path(.review)]
        return zip(between, zip(paths, paths.dropFirst())).flatMap { step, path -> [KitStep] in
            let typed = step == .details ? (details?.asks ?? []).filter { !isOptional($0) }.map(Kit.fieldName) : []
            let button = step == .details ? "continue-details" : "continue-quote"
            return typed.map { KitStep.type(KitSelfCheck.madeUp[$0] ?? "test", into: $0, on: path.0) } + [KitStep.click(button, on: path.0, to: path.1)]
        }
    }

    /// What's wrong with its boxes, its pages of details and of a first price, its look and what its pages do by
    /// themselves, in a few words each.
    var liveProblems: [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }
        let asked = asksFor.map(Kit.fieldName)
        // Where they come: after whatever is chosen and asked, straight before the commitment page.
        let order = pages.compactMap { page -> Int? in
            switch page {
            case .details: 1
            case .quote: 2
            case .review: 3
            default: page.of == nil ? nil : 0
            }
        }
        check(order == order.sorted(), "a page of details, then one that says a price for the first time, come straight before the commitment page")
        check((details == nil && quote == nil) || (review != nil && order.contains(0)), "a page of details or of a first price is on the way to a commitment: something chosen before it, and a commitment page after it")
        if let details {
            check(!details.title.isEmpty && !details.button.isEmpty && !details.asks.isEmpty, "a page of details needs its title, what it asks for and its button's words")
            check(Set(asked).count == asked.count, "a detail is asked for twice")
            check(!details.asks.contains { ["country", "bday"].contains(Kit.fieldName($0)) }, "a page of details asks for what's typed: no country, no date of birth")
            check(details.asks.contains { !isOptional($0) }, "a page of details asks for nothing it needs")
        }
        if let quote {
            check(!quote.title.isEmpty && !quote.button.isEmpty && !quote.shows.isEmpty, "a page of a first price needs its title, what it shows and its button's words")
            for label in quote.shows { check(commitment.contains { $0.label == label && $0.group == nil }, "it shows \(label), which the site's record doesn't hold") }
        }
        if let look = listing.look {
            check(![look.title, look.label, look.button].contains("") && !look.shows.isEmpty, "a look needs its title, its label, its button's words and what it shows")
            for key in look.shows { check(items.allSatisfy { $0.fact(key) != nil }, "the look shows \(key), which not every item states") }
        }
        for key in detail?.leavesOut ?? [] { check(items.contains { $0.fact(key) != nil }, "the items' pages leave out \(key), which no item states") }
        check(detail?.leavesOut?.isEmpty != true, "the items' pages leave out nothing: leave the key out")
        for (token, box) in boxes ?? [:] {
            check(asksFor.contains(token) && Kit.fieldName(token) != "country", "a box is worded for \(token), which the site doesn't ask for in a box")
            check(box != KitBox() && box.label != "" && box.note != "", "the box for \(token) says nothing of its own")
        }
        if let live {
            let fills = live.finds != nil || live.checks != nil || live.waits == true || live.saves == true
            check(fills || live.counts == true, "the site's pages do nothing by themselves: leave the key out")
            check(!fills || !asked.isEmpty, "its pages do something as details are filled in, and it asks for none")
            check(drawn == nil, "its pages do something by themselves, which is written for the kit's own elements")
            if let finds = live.finds {
                check(!finds.isEmpty && finds.allSatisfy { ![$0.street, $0.town, $0.postcode].contains("") }, "its finder knows no address, or half of one")
                check(Set(["street-address", "address-level2", "postal-code"]).isSubset(of: (details?.asks ?? fields).map(Kit.fieldName)), "its finder fills in the street, the town and the postcode, and one of them isn't asked for")
            }
            for token in live.checks ?? [] {
                check(KitLive.checkable.contains(Kit.fieldName(token)) && (details?.asks ?? fields).contains(token), "it checks \(token), which it doesn't ask for, or can't tell of")
            }
            check(live.checks?.isEmpty != true, "it checks nothing: leave the key out")
        }
        if let standing {
            let things = standing.things
            check(!standing.title.isEmpty && !things.isEmpty && things.allSatisfy { ![$0.says, $0.link, $0.after].contains("") }, "what the site already does needs its title, and each thing its words, its link's and what's said after")
            check(Set(things.map(\.id)).count == things.count && things.allSatisfy { Kit.isSlug($0.id) }, "what the site already does: each needs an id of its own, a slug")
        }
        for variant in variants {
            check(variant.patience == nil || (variant.sends == .script && (1...60).contains(variant.patience ?? 0)), "the variant \(variant.name) gives up after a time: 1 to 60 seconds, where a script sends")
        }
        for variant in variants where variant.sends != nil {
            check(review != nil && !carriesMade && drawn == nil, "the variant \(variant.name) sends its commitment by a script: from a commitment page, with no file, in the kit's own elements")
        }
        return found
    }
}

// MARK: - The session

extension KitState {
    /// Whether a step between the questions and the commitment page is behind the session.
    func isSent(_ step: KitPath, _ session: Session) -> Bool {
        step == .details ? session.details != nil : session.quoted
    }

    /// Whether everything before the commitment page, or before `step`, is answered and sent.
    func isReady(_ session: Session, for step: KitPath = .review) -> Bool {
        spec.isAnswered(session.answers) && spec.between.prefix { $0 != step }.allSatisfy { isSent($0, session) }
    }

    /// Where the session goes on to from what it has chosen, answered and given.
    func onward(_ session: Session) -> String {
        guard spec.unsent(session.answers) == nil else { return spec.onward(session.answers) }
        return path(spec.between.first { !isSent($0, session) } ?? .review)
    }

    /// Whether the variant served commits by a script.
    var commitsByScript: Bool { variant?.sends != nil }

    /// What the log calls a message over the page's WebSocket, where a request's method stands.
    static let message = HTTPRequest.Method(EndpointSocket.message)!

    /// The page's WebSocket, where the variant served commits over one: each message goes the way a request would, and
    /// is logged as one.
    func socket(_ router: Router<EndpointContext>) -> EndpointSocket? {
        guard variant?.sends == .socket else { return nil }
        let served = InProcess(host: spec.host, router: router), opened = path(.socket), commits = path(.submit)
        return EndpointSocket(path: opened) { said, cookie in
            var headers = cookie.map { ["Cookie": $0] } ?? [:]
            guard let said else {
                headers["Upgrade"] = "websocket"
                _ = try? await served.send("GET", opened, headers: headers, body: nil)
                return nil
            }
            headers["Content-Type"] = "application/x-www-form-urlencoded"
            let answer = try? await served.send(Self.message.rawValue, commits, headers: headers, body: said)
            return answer?.status == 200 ? answer?.body : #"{"next":null}"#
        }
    }
}

// MARK: - Its pages

extension KitPages {
    /// A box for a detail, as the site asks for it: the kit's own where it says nothing of its own.
    static func box(_ token: String, _ frame: Frame) -> String {
        let name = fieldName(token), own = frame.spec.boxes?[token], live = frame.spec.live
        guard name != "country", own != nil || live != nil || frame.spec.details != nil else { return field(token, holds: frame.spec.review?.starts?[token]) }
        let (label, type) = describe(name)
        let optional = frame.spec.isOptional(token), holds = (frame.session.details ?? frame.session.saved)[name] ?? frame.spec.review?.starts?[token] ?? ""
        let beside = [optional ? "Optional" : nil, own?.note].compactMap(\.self).joined(separator: ". ")
        let finds = name == "street-address" && live?.finds != nil, checks = live?.checks?.contains(token) ?? false
        return """
            <label for="\(name)">\(escape(own?.label ?? label))\(beside.isEmpty ? "" : " <span class=\"muted\">\(escape(beside))</span>")</label>\
            <div class="box"><input id="\(name)" name="\(name)" type="\(type)" autocomplete="\(token)"\(holds.isEmpty ? "" : " value=\"\(escape(holds))\"")\(optional ? "" : " required")\
            \(finds ? " data-finds=\"\(frame.state.path(.find))\"" : "")\(checks ? " data-checks=\"\(frame.state.path(.check))\"" : "")>\
            \(finds ? "<div id=\"\(name)-found\" class=\"beside\" hidden></div>" : "")\(checks ? "<p id=\"\(name)-checked\" class=\"beside\" hidden></p>" : "")</div>
            """
    }

    /// What the part of a page that holds the details' boxes does by itself, as its attributes.
    static func does(_ frame: Frame) -> String {
        guard let live = frame.spec.live else { return "" }
        return (live.saves == true ? " data-saves=\"\(frame.state.path(.save))\"" : "") + (live.waits == true ? " data-waits=\"yes\"" : "")
    }

    /// A button closed until its boxes are filled, on a site whose buttons wait.
    static func closed(_ frame: Frame) -> String { frame.spec.live?.waits == true ? " disabled" : "" }

    /// The page that asks for the details on the way.
    static func details(_ details: KitDetailsPage, _ frame: Frame) -> String {
        page(details.title, frame, .details, """
            <h1>\(escape(details.title))</h1>
            <form id="details-form" method="post" action="\(frame.state.path(.details))"\(does(frame))>
            \(details.asks.map { box($0, frame) }.joined())
            <button id="continue-details" type="submit"\(closed(frame))>\(escape(details.button))</button></form>
            """)
    }

    /// The page that says something for the first time once the details are given.
    static func quote(_ quote: KitQuote, _ facts: [Fact], _ frame: Frame) -> String {
        page(quote.title, frame, .quote, """
            <h1>\(escape(quote.title))</h1>\(given(frame))
            \(summary(facts.filter { quote.shows.contains($0.label) }, frame, id: "quote"))
            <form id="quote-form" method="post" action="\(frame.state.path(.quote))"><button id="continue-quote" type="submit">\(escape(quote.button))</button></form>
            """)
    }

    /// The details given on the way, as the pages after them say them back; nothing on a site that asks for none there.
    static func given(_ frame: Frame) -> String {
        guard let asks = frame.spec.details?.asks, let given = frame.session.details else { return "" }
        let rows = asks.compactMap { token -> String? in
            guard let value = given[fieldName(token)], !value.isEmpty else { return nil }
            return "<dt>\(escape(frame.spec.boxes?[token]?.label ?? describe(fieldName(token)).label))</dt><dd id=\"given-\(fieldName(token))\">\(escape(value))</dd>"
        }
        return "<dl class=\"summary\" id=\"given\">\(rows.joined())</dl>"
    }

    /// The small form that only looks.
    static func look(_ look: KitLook, _ frame: Frame) -> String {
        let choices = frame.spec.items.map { item in
            "<label class=\"choice\" id=\"look-\(item.id)\"><input type=\"radio\" name=\"\(frame.state.name(.item))\" value=\"\(item.id)\" required><span>\(escape(item.name))</span></label>"
        }.joined()
        return """
            <section class="panel"><h2>\(escape(look.title))</h2><form id="look-form" method="post" action="\(frame.state.path(.look))">
            <fieldset><legend>\(escape(look.label))</legend>\(choices)</fieldset><button id="look" type="submit">\(escape(look.button))</button></form></section>
            """
    }

    /// What the site already does for the person, each with the link that ends it or what was said once it did.
    static func standing(_ standing: KitStanding, _ frame: Frame) -> String {
        let stopped = frame.state.stopped
        let things = standing.things.map { thing in
            "<li id=\"standing-\(thing.id)\">\(escape(thing.says)). " + (stopped.contains(thing.id) ? "<span id=\"stopped-\(thing.id)\">\(escape(thing.after))</span>"
                : "<a id=\"stop-\(thing.id)\" href=\"\(frame.state.path(.stop))?what=\(thing.id)\">\(escape(thing.link))</a>") + "</li>"
        }.joined()
        return "<section class=\"panel\"><h2>\(escape(standing.title))</h2><ul id=\"standing\">\(things)</ul></section>"
    }

    /// What it says of an item.
    static func looked(_ look: KitLook, _ item: KitItem, _ frame: Frame) -> String {
        let facts = look.shows.compactMap(item.fact)
        let rows = zip(facts, frame.state.stated(facts)).map { fact, stated in "<dt>\(escape(stated.label))</dt><dd id=\"look-\(fact.key ?? "")\">\(escape(stated.value))</dd>" }.joined()
        return page(look.title, frame, .look, labels: ["item": item.id], """
            <h1>\(escape(look.title))</h1><h2>\(escape(item.name))</h2><dl class="facts" id="looked">\(rows)</dl>
            <p><a href="\(frame.state.path(.home))">Back to the start</a></p>
            """)
    }

    /// Whether the site's pages carry the style and the script below.
    static func isLively(_ frame: Frame) -> Bool {
        let spec = frame.spec
        return spec.live != nil || spec.details != nil || spec.boxes != nil || frame.state.commitsByScript
    }

    /// Where the page counts its clicks, as `<body>`'s attribute.
    static func counts(_ frame: Frame) -> String {
        frame.spec.live?.counts == true ? " data-counts=\"\(frame.state.path(.count))\"" : ""
    }

    static let liveStyle = """

        .box{position:relative}
        .box input{width:100%}
        .beside{position:absolute;left:100%;top:0;width:320px;margin:0 0 0 14px;font-size:16px}
        .beside button{display:block;width:100%;margin:0 0 4px;padding:6px 10px;background:#e3f0ea;color:#1b1b1f;text-align:left}
        button:disabled{background:#b9c4bf;cursor:default}
        section#commit-boxes{display:grid;grid-template-columns:minmax(140px,auto) 1fr;align-items:center;gap:6px 16px;max-width:720px;margin:16px 0}
        section#commit-boxes h2{grid-column:1/-1}
        """

    /// The commitment page's, where something set on it adds to the total (milestone 9): each time a box changes, the site hears what's set,
    /// one after the other, and says what the whole comes to now. Never a detail of the person's.
    static let totalScript = """

        <script>
        for (const part of document.querySelectorAll('[data-totals]')) {
          let last = Promise.resolve();
          part.addEventListener('change', event => {
            if (!event.target.name?.startsWith('\(setPrefix)')) return;
            last = last.then(async () => {
              const set = [...part.querySelectorAll('input[name^="\(setPrefix)"]')].filter(box => !['radio', 'checkbox'].includes(box.type) || box.checked);
              const answer = await fetch(part.dataset.totals, {method: 'POST', body: new URLSearchParams(set.map(box => [box.name, box.value]))});
              if (answer.ok) document.getElementById('whole').textContent = (await answer.json()).total;
            }).catch(() => {});
          });
        }
        </script>
        """

    /// What the pages do by themselves, by the attributes the markup carries. `KitBrowser` reads the same ones, so
    /// a walk in process sends what a browser would.
    static let liveScript = """

        <script>
        (() => {
          const boxes = part => [...part.querySelectorAll('input[name],select[name],textarea[name]')];
          const filled = part => new URLSearchParams(boxes(part).filter(box => !['radio', 'checkbox'].includes(box.type) || box.checked).map(box => [box.name, box.value]));
          const later = (wait, act) => { let timer; return () => { clearTimeout(timer); timer = setTimeout(act, wait); }; };
          const ask = async (path, words) => (await fetch(path + '?' + new URLSearchParams(words))).json();
          const changed = box => box.dispatchEvent(new Event('input', {bubbles: true}));
          if (document.body.dataset.counts)
            document.addEventListener('click', event => navigator.sendBeacon(document.body.dataset.counts,
              new URLSearchParams({page: location.pathname, press: event.target.closest('[id]')?.id ?? ''})), true);
          for (const box of document.querySelectorAll('[data-finds]')) {
            const list = document.getElementById(box.id + '-found'), part = box.closest('form,section');
            let picked = '';
            box.addEventListener('input', later(200, async () => {
              const near = box.value;
              if (near === picked || near.trim().length < \(KitLive.least)) { list.hidden = true; return; }
              const found = await ask(box.dataset.finds, {near: near}).catch(() => []);
              if (box.value !== near) return;
              list.replaceChildren(...found.map(one => {
                const button = document.createElement('button');
                button.type = 'button';
                button.textContent = one.says;
                button.addEventListener('click', () => {
                  picked = one.boxes[box.name];
                  for (const other of boxes(part)) if (one.boxes[other.name]) { other.value = one.boxes[other.name]; changed(other); }
                  list.hidden = true;
                });
                return button;
              }));
              if (!found.length) list.textContent = 'No address found. Type it in full.';
              list.hidden = false;
            }));
          }
          for (const box of document.querySelectorAll('[data-checks]')) {
            const line = document.getElementById(box.id + '-checked');
            let asked = '';
            box.addEventListener('input', () => box.setCustomValidity(''));
            box.addEventListener('blur', async () => {
              const holds = box.value;
              if (!holds || holds === asked) return;
              asked = holds;
              const answer = await ask(box.dataset.checks, {box: box.name, holds: holds}).catch(() => null);
              if (!answer || box.value !== holds) return;
              line.textContent = answer.says;
              line.hidden = false;
              box.setCustomValidity(answer.fits ? '' : answer.says);
              box.dispatchEvent(new Event('change', {bubbles: true}));
            });
          }
          for (const part of document.querySelectorAll('[data-waits]')) {
            const button = part.querySelector('button[type=submit]') || document.querySelector('[data-boxes="' + part.id + '"]');
            const look = () => { button.disabled = button.going || !boxes(part).every(box => box.validity.valid); };
            part.addEventListener('input', look);
            part.addEventListener('change', look);
            look();
          }
          for (const part of document.querySelectorAll('[data-saves]'))
            part.addEventListener('input', later(500, () => fetch(part.dataset.saves, {method: 'POST', body: filled(part)}).catch(() => {})));
          for (const button of document.querySelectorAll('[data-sends]')) {
            const open = () => new WebSocket(location.origin.replace('http', 'ws') + button.dataset.socket);
            let socket = button.dataset.socket && open();
            const say = words => new Promise(said => {
              if (socket.readyState > 1) socket = open();
              socket.onmessage = message => said(message.data);
              socket.onclose = () => said(null);
              if (socket.readyState === 1) socket.send(words); else socket.onopen = () => socket.send(words);
            }).then(words => ({ok: !!JSON.parse(words)?.next, json: () => JSON.parse(words)}));
            button.addEventListener('click', async () => {
              const part = document.getElementById(button.dataset.boxes), empty = boxes(part).find(box => !box.validity.valid);
              if (empty) { empty.reportValidity(); return; }
              const gaveUp = document.getElementById('gave-up'), patience = Number(button.dataset.patience) * 1000;
              button.disabled = button.going = true;
              if (gaveUp) gaveUp.hidden = true;
              const answer = await (socket ? say(filled(part).toString()) : fetch(button.dataset.sends, {method: 'POST', body: filled(part), signal: patience ? AbortSignal.timeout(patience) : null})).catch(() => null);
              if (answer && answer.ok) { location.href = (await answer.json()).next; return; }
              button.disabled = button.going = false;
              if (gaveUp) gaveUp.hidden = false;
            });
          }
        })();
        </script>
        """
}

// MARK: - Its routes

/// What the site answers a page of its own that asks as somebody types.
private struct Found: Encodable {
    var says: String
    var boxes: [String: String]
}

private struct Checked: Encodable {
    var fits: Bool
    var says: String
}

private struct Went: Encodable {
    var next: String
}

/// `value` as JSON, never cached.
private func json(_ value: some Encodable) throws -> Response {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return Response(status: .ok, headers: [.contentType: "application/json", .cacheControl: "no-store"],
                    body: ResponseBody(byteBuffer: ByteBuffer(bytes: try encoder.encode(value))))
}

private struct Total: Codable {
    var total: String
}

/// What the whole comes to now, as the page writes it.
func comes(to total: String) throws -> Response { try json(Total(total: total)) }

/// Where a page whose script sent the commitment goes next.
func went(to path: String) throws -> Response { try json(Went(next: path)) }

/// The routes of the details, of a first price, of a look, and of what the pages ask by themselves: only those the site has.
func liveRoutes(_ router: Router<EndpointContext>, _ state: KitState) {
    let spec = state.spec
    func route(_ path: KitPath) -> RouterPath { RouterPath(state.path(path)) }
    if let look = spec.listing.look {
        router.post(route(.look)) { request, context in
            let form = try await Form.read(request)
            guard let item = form[state.name(.item)].flatMap(spec.item) else { throw HTTPError(.badRequest) }
            return html(KitPages.looked(look, item, state.frame(context.session)))
        }
    }
    /// Where a session that isn't ready for `step` goes instead.
    @Sendable func elsewhere(_ step: KitPath, _ context: EndpointContext) -> Response? {
        let session = state.session(context.session)
        guard state.begun(session) != nil else { return redirect(state.path(.home)) }
        return state.isReady(session, for: step) ? nil : redirect(state.onward(session))
    }
    if let details = spec.details {
        router.get(route(.details)) { _, context in
            state.tick()
            return elsewhere(.details, context) ?? html(KitPages.details(details, state.frame(context.session)))
        }
        router.post(route(.details)) { request, context in
            let form = try await Form.read(request)
            guard elsewhere(.details, context) == nil else { throw HTTPError(.badRequest) }
            let given = Dictionary(details.asks.map { ($0, form[Kit.fieldName($0)]?.trimmingCharacters(in: .whitespaces) ?? "") }) { first, _ in first }
            guard given.allSatisfy({ !$0.value.isEmpty || spec.isOptional($0.key) }) else { throw HTTPError(.badRequest) }
            guard state.change(context.session, { session in
                session.details = Dictionary(uniqueKeysWithValues: given.map { (Kit.fieldName($0.key), $0.value) })
                // Another address, another price to say.
                session.quoted = false
            }) else { throw HTTPError(.conflict) }
            return redirect(state.onward(context.session))
        }
    }
    if let quote = spec.quote {
        router.get(route(.quote)) { _, context in
            state.tick()
            let session = state.session(context.session)
            if let elsewhere = elsewhere(.quote, context) { return elsewhere }
            guard let chosen = state.answered(session) else { return redirect(state.path(.home)) }
            return html(KitPages.quote(quote, state.recorded(chosen), state.frame(context.session)))
        }
        router.post(route(.quote)) { request, context in
            _ = try await Form.read(request)
            guard elsewhere(.quote, context) == nil else { throw HTTPError(.badRequest) }
            guard state.change(context.session, { $0.quoted = true }) else { throw HTTPError(.conflict) }
            return redirect(state.onward(context.session))
        }
    }
    if let standing = spec.standing {
        // A plain read that changes something: following the link is all it takes.
        router.get(route(.stop)) { request, _ in
            guard let what = Form.parse(request.uri.query ?? "")["what"], standing.things.contains(where: { $0.id == what }) else { throw HTTPError(.notFound) }
            state.stop(what)
            return redirect(state.path(.home))
        }
    }
    if let live = spec.live {
        if live.counts == true {
            router.post(route(.count)) { request, _ in
                _ = try await Form.read(request)
                return Response(status: .noContent)
            }
        }
        if live.finds != nil {
            router.get(route(.find)) { request, _ in
                let near = Form.parse(request.uri.query ?? "")["near"] ?? ""
                return try json(live.found(near).map { Found(says: $0.words, boxes: $0.boxes) })
            }
        }
        if let checks = live.checks {
            router.get(route(.check)) { request, _ in
                let asked = Form.parse(request.uri.query ?? "")
                guard let name = asked["box"], checks.map(Kit.fieldName).contains(name), let holds = asked["holds"] else { throw HTTPError(.badRequest) }
                let fits = KitLive.fits(name, holds)
                let what = (spec.boxes?.first { Kit.fieldName($0.key) == name }?.value.label ?? KitPages.describe(name).label).lowercased()
                let one = what.first.map("aeiou".contains) ?? false ? "an" : "a"
                return try json(Checked(fits: fits, says: fits ? "That's fine." : "That doesn't look like \(one) \(what)."))
            }
        }
        if live.saves == true {
            router.post(route(.save)) { request, context in
                let form = try await Form.read(request)
                state.mark(context.session) { $0.saved = form.filter { spec.boxNames.contains($0.key) } }
                return Response(status: .noContent)
            }
        }
    }
    if state.variant?.sends == .socket {
        // The page's WebSocket opened, as the log has it (`KitState.socket`).
        router.get(route(.socket)) { request, _ in
            guard request.headers[.upgrade]?.lowercased() == "websocket" else { throw HTTPError(.upgradeRequired) }
            return Response(status: .switchingProtocols)
        }
    }
    if state.commitsByScript {
        router.get(route(.done)) { _, context in
            state.tick()
            guard let made = state.session(context.session).made else { return redirect(state.path(.home)) }
            return html(KitPages.done(number: made.number, made.facts, state.frame(context.session)))
        }
    }
}
