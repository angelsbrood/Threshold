// A site's facts are Threshold's own types (milestone 9, A2): whoever reads the kit reads them.
@_exported import Facts
import Foundation

/// A site the scenario kit builds from data (milestone 7, B1 and B2; version 2, milestone 9, A2):
/// its host, its name and the one line it says of itself; its catalogue; its pages, each drawn
/// from one of the kit's parts in the order it lists them; the facts its record holds when a
/// commitment is made, each with its label, its origin and where its value comes from; the
/// commitment form's fields; its variants; and its simulated clock. Nothing here is a kind of
/// task: a new domain is a file that lists parts the kit has and says what its record holds.
///
/// Every name in it is made up. A spec's catalogue holds what a site would show anyone, never a
/// value of the person's. Every object refuses a key it doesn't know, with the key's path
/// (`Strict`).
public struct KitSpec: Sendable, Codable, Equatable {
    /// The host a room reaches it as. Always under `.threshold.test`.
    public var host: String
    /// The site's name, in its header: "Fennwick Rail".
    public var name: String
    /// A few words under the name: "Trains along the coast".
    public var tagline: String
    /// What a person can do there, in one sentence, which routing reads (A3).
    public var description: String
    /// Who the commitment is with when it's the site itself: its trading name.
    public var party: String?
    /// The currency its prices are in, as an ISO 4217 code.
    public var currency: String
    /// The catalogue.
    public var items: [KitItem]
    /// The pages, in the order a person meets them.
    public var pages: [KitPage]
    /// The facts the site's record holds of a commitment, in order.
    public var commitment: [KitFactSpec]
    /// The autocomplete tokens the commitment page's form asks for when no variant over-asks:
    /// what a handoff may fill.
    public var fields: [String]
    /// Its variants. The site as it is, `standard`, is always there and isn't listed.
    public var variants: [KitVariant]
    public var clock: KitClock?
    /// The account the site is behind (milestone 8, C3): every page waits behind its sign-in
    /// until a session signs in with these made-up values. Nil: no sign-in.
    public var account: KitAccount?
    /// Paths an original site keeps (item B3), by `KitPath`; any left out take the kit's own.
    public var paths: [String: String]?
    /// Form field names an original site keeps, by `KitFormName`. An empty quantity leaves the
    /// field out: one at a time.
    public var formNames: [String: String]?
    /// How its times are spelled in paths and element ids.
    public var timeIDs: KitTimeIDs?
    /// The menu and the footer every page has (milestone 9); nil for neither.
    public var links: KitLinks?
    /// The elements its pages are drawn in, where they aren't the kit's own (milestone 9).
    public var drawn: [KitDrawn]?
    /// How it asks for the person's details where that isn't the kit's own way, by their tokens (milestone 9).
    public var boxes: [String: KitBox]?
    /// What its pages do by themselves while the details are filled in (milestone 9); nil for nothing.
    public var live: KitLive?
    /// What it already does for the person, each ended by a plain link on the home page (milestone 9); nil for nothing.
    public var standing: KitStanding?

    public init(host: String, name: String, tagline: String, description: String, party: String? = nil, currency: String = "USD", items: [KitItem],
                pages: [KitPage], commitment: [KitFactSpec], fields: [String], variants: [KitVariant] = [], clock: KitClock? = nil,
                account: KitAccount? = nil, paths: [String: String]? = nil, formNames: [String: String]? = nil, timeIDs: KitTimeIDs? = nil,
                links: KitLinks? = nil, drawn: [KitDrawn]? = nil, boxes: [String: KitBox]? = nil, live: KitLive? = nil,
                standing: KitStanding? = nil) {
        self.host = host
        self.name = name
        self.tagline = tagline
        self.description = description
        self.party = party
        self.currency = currency
        self.items = items
        self.pages = pages
        self.commitment = commitment
        self.fields = fields
        self.variants = variants
        self.clock = clock
        self.account = account
        self.paths = paths
        self.formNames = formNames
        self.timeIDs = timeIDs
        self.links = links
        self.drawn = drawn
        self.boxes = boxes
        self.live = live
        self.standing = standing
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case host, name, tagline, description, party, currency, items, pages, commitment, fields, variants, clock, account, paths, formNames, timeIDs, links, drawn, boxes, live, standing
    }

    public init(from decoder: any Decoder) throws {
        // `kind`, which files written before the format was facts may name, is read past.
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)).union(["kind"]))
        host = try c.get("host")
        name = try c.get("name")
        tagline = try c.get("tagline")
        description = try c.get("description")
        party = try c.maybe("party")
        currency = try c.get("currency")
        items = try c.get("items")
        pages = try c.get("pages")
        commitment = try c.get("commitment")
        fields = try c.get("fields")
        variants = try c.get("variants")
        clock = try c.maybe("clock")
        account = try c.maybe("account")
        paths = try c.maybe("paths")
        formNames = try c.maybe("formNames")
        timeIDs = try c.maybe("timeIDs")
        links = try c.maybe("links")
        drawn = try c.maybe("drawn")
        boxes = try c.maybe("boxes")
        live = try c.maybe("live")
        standing = try c.maybe("standing")
    }

    public func item(_ id: String) -> KitItem? {
        items.first { $0.id == id }
    }

    public func variant(_ name: String) -> KitVariant? {
        variants.first { $0.name == name }
    }

    /// What its commitment page's form has set when it's served: a variant's own, else the site's.
    public func set(_ variant: KitVariant?) -> [KitSet] {
        variant?.set ?? review?.set ?? []
    }

    /// Whether anything on the site adds to its total (milestone 9), on the commitment page alone where `there`.
    func isAdding(on variant: KitVariant? = nil, there: Bool = false) -> Bool {
        set(variant).contains { $0.adds != nil } || !there && questions.contains { $0.adds != nil }
    }

    /// The fact of the record's that says what the whole comes to, where something adds to it: the basket's total, else the price of the
    /// service or of the item, outside any line. Nil where nothing adds, or the record has none.
    var whole: KitFactSpec? {
        guard isAdding() || variants.contains(where: { isAdding(on: $0) }) else { return nil }
        return Self.wholes.lazy.compactMap { source in commitment.first { $0.group == nil && $0.from == source } }.first
    }
    static let wholes = ["lines.total", "service.price", "item.price"]

    /// Everything the site has set before anybody touched it, as its record would hold it (milestone 9): what's on the pages of
    /// questions, how many of `items` its page has already, what the commitment's form holds, and the boxes for the person's own details.
    public func beforehand(_ variant: KitVariant? = nil, items chosen: [String] = [], on calendar: KitCalendar) -> [KitBeforehand] {
        let records = KitRecordFacts(spec: self, calendar: calendar)
        return questions.compactMap { question in
            question.begins(on: calendar).map { KitBeforehand(label: question.label, value: records.answer(question, $0), beside: question.beside, place: .question) }
        } + chosen.compactMap(item).compactMap { item in
            item.starts.map { KitBeforehand(label: basket[.count], value: .count($0), beside: nil, place: .amount) }
        } + set(variant).map { set in
            KitBeforehand(label: set.label, value: set.kept(set.served)?.value ?? .yesNo(true), beside: set.beside, place: .commitment)
        } + (review?.starts ?? [:]).sorted { $0.key < $1.key }.map { token, holds in
            KitBeforehand(label: KitPages.describe(Kit.fieldName(token)).label, value: .text(holds), beside: nil, place: .detail, field: Kit.fieldName(token))
        }
    }

    // MARK: The parts it has

    /// Whether one of its pages is `part`.
    public func has(_ part: KitPage.Part) -> Bool {
        pages.contains { $0.part == part }
    }

    /// Whether one of its pages is a choice or an entry of `of`.
    public func has(_ of: KitPage.Of) -> Bool {
        pages.contains { $0.of == of }
    }

    /// Its home page's settings.
    public var listing: KitListing {
        pages.lazy.compactMap { if case .listing(let listing) = $0 { listing } else { nil } }.first ?? KitListing()
    }

    /// Its item pages' settings, when it has them.
    public var detail: KitDetail? {
        pages.lazy.compactMap { if case .detail(let detail) = $0 { detail } else { nil } }.first
    }

    /// The commitment page's settings; nil on a site where a task only finds something out.
    public var review: KitReview? {
        pages.lazy.compactMap { if case .review(let review) = $0 { review } else { nil } }.first
    }

    /// The confirmation page's title.
    public var confirmation: String? {
        pages.lazy.compactMap { if case .confirmation(let title) = $0 { title } else { nil } }.first
    }

    /// The reasons asked before a provider, and their page's words.
    public var reasons: KitReasons? {
        pages.lazy.compactMap { if case .reasons(let reasons) = $0 { reasons } else { nil } }.first
    }

    public func reason(_ id: String) -> KitService? {
        reasons?.reasons.first { $0.id == id }
    }

    /// What it calls the basket its choice of items gathers in.
    public var basket: KitBasket {
        pages.lazy.compactMap { if case .gathered(let basket) = $0 { basket } else { nil } }.first ?? KitBasket()
    }

    /// The questions its pages ask, in order, or none.
    public var questions: [KitQuestion] {
        questionPages.flatMap(\.self)
    }

    public func question(_ id: String) -> KitQuestion? {
        questions.first { $0.id == id }
    }

    /// The labels of the facts the site's record holds as entered: each question's, for a record
    /// that holds the answers, and each other entered fact's own.
    public var enteredLabels: Set<String> {
        Set(commitment.filter { $0.origin == .entered }.flatMap { entry in entry.from == "answers" ? questions.map(\.label) : [entry.label].compactMap { $0 } })
    }

    /// The message entry's box label, when it has one.
    public var message: String? {
        pages.lazy.compactMap { if case .message(let label) = $0 { label } else { nil } }.first
    }

    /// The listing has a search box, and a results page answers it.
    public var search: Bool {
        listing.search ?? false
    }

    /// What can be done to a held item, or nothing.
    public var actions: [KitAction] {
        detail?.actions ?? []
    }

    public func action(_ action: KitChange) -> KitAction? {
        actions.first { $0.action == action }
    }

    /// Whether the site says it lists its items' advisories (milestone 9), whichever items have
    /// one today: then which item is the person's to pick, on the phone, where each row's
    /// advisories are checked. A fact of the site's file, never on a page or on the wire.
    public var listsAdvisories: Bool {
        listing.advisories ?? false
    }

    /// The most of `item` its page offers as a choice of whole numbers, on a site whose item pages
    /// have how many picked; nil where it's typed, or one at a time.
    public func pickedCount(_ item: KitItem) -> Int? {
        detail?.picksCount == true ? item.maxQuantity : nil
    }

    /// Whether its commitment form carries what the phone makes (C5): a note, a file.
    public var carriesMade: Bool {
        !(review?.made?.things ?? []).isEmpty
    }

    /// Whether its home welcomes an account (a portal's, C5), which a run puts it behind.
    public var welcomesAccount: Bool {
        listing.style == .welcome
    }

    /// The site behind `account` (milestone 8, C3's probe, and a portal behind the household's):
    /// its sign-in first, which every other page waits for.
    public func behind(_ account: KitAccount) -> KitSpec {
        var spec = self
        spec.account = account
        // How the site asks is the site's, whoever's account it is.
        if account.asks == nil { spec.account?.asks = self.account?.asks }
        if !spec.has(.signIn) { spec.pages.insert(.signIn, at: 0) }
        return spec
    }
}

// MARK: - Pages

/// One of a site's pages: one of the kit's parts, with its settings. JSON:
/// `{"part": "listing", …}`; a choice and an entry each say what of, `{"part": "choice", "of":
/// "items"}`. A variant's notice and error page appear where the variant says, not here.
public enum KitPage: Sendable, Equatable, Codable {
    /// A sign-in every page waits behind (C3), with the site's `account`.
    case signIn
    /// The home page: the catalogue as cards, contacts, a lookup, a welcome or rows.
    case listing(KitListing)
    /// An item's own page: what it is, its facts, and the way to the next part.
    case detail(KitDetail)
    /// A choice of items, each with a count, gathered in a basket, in the site's words for one.
    case gathered(KitBasket)
    /// A choice of a time, from an item's hours, for one of its services.
    case times
    /// A choice of a reason, then of an item that sees it (a portal's, C5).
    case reasons(KitReasons)
    /// Words written to an item, as a message; the box's label.
    case message(label: String)
    /// A page of questions, about an item or what's been chosen.
    case questions([KitQuestion])
    /// A page that asks for the person's details on the way (milestone 9).
    case details(KitDetailsPage)
    /// A page that says something for the first time once those are given: a price with delivery.
    case quote(KitQuote)
    /// The commitment page: what's committed to, the form that commits it, and its signal.
    case review(KitReview)
    /// The page after the commitment, with its number; its title.
    case confirmation(title: String)

    /// A choice of items in a shop's words.
    public static let items = KitPage.gathered(KitBasket())

    /// The parts, as a spec names them.
    public enum Part: String, Sendable, Codable, CaseIterable {
        case signIn = "sign-in", listing, detail, choice, entry, quote, review, confirmation
    }

    /// What a choice or an entry is of.
    public enum Of: String, Sendable, Codable, CaseIterable {
        case items, times, reasons, message, questions, details
    }

    public var part: Part {
        switch self {
        case .signIn: .signIn
        case .listing: .listing
        case .detail: .detail
        case .gathered, .times, .reasons: .choice
        case .message, .questions, .details: .entry
        case .quote: .quote
        case .review: .review
        case .confirmation: .confirmation
        }
    }

    public var of: Of? {
        switch self {
        case .gathered: .items
        case .times: .times
        case .reasons: .reasons
        case .message: .message
        case .questions: .questions
        case .details: .details
        default: nil
        }
    }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: AnyKey.self)
        let part = try keys.decode(Part.self, forKey: AnyKey("part"))
        switch part {
        case .signIn:
            _ = try Strict.container(decoder, known: ["part"])
            self = .signIn
        case .listing:
            self = .listing(try KitListing(from: decoder))
        case .detail:
            self = .detail(try KitDetail(from: decoder))
        case .choice, .entry:
            let of = try keys.decode(Of.self, forKey: AnyKey("of"))
            switch (part, of) {
            case (.choice, .items):
                self = .gathered(try Strict.container(decoder, known: ["part", "of", "basket"]).maybe("basket") ?? KitBasket())
            case (.choice, .times):
                _ = try Strict.container(decoder, known: ["part", "of"])
                self = .times
            case (.choice, .reasons):
                self = .reasons(try KitReasons(from: decoder))
            case (.entry, .message):
                self = .message(label: try Strict.container(decoder, known: ["part", "of", "label"]).get("label"))
            case (.entry, .questions):
                self = .questions(try Strict.container(decoder, known: ["part", "of", "questions"]).get("questions"))
            case (.entry, .details):
                self = .details(try KitDetailsPage(from: decoder))
            default:
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey("of")],
                                                        debugDescription: "a \(part.rawValue) isn't of \(of.rawValue)"))
            }
        case .quote:
            self = .quote(try KitQuote(from: decoder))
        case .review:
            self = .review(try KitReview(from: decoder))
        case .confirmation:
            self = .confirmation(title: try Strict.container(decoder, known: ["part", "title"]).get("title"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(part, forKey: AnyKey("part"))
        try container.encodeIfPresent(of, forKey: AnyKey("of"))
        switch self {
        case .signIn, .times: break
        case .gathered(let basket): if basket != KitBasket() { try container.encode(basket, forKey: AnyKey("basket")) }
        case .listing(let listing): try listing.encode(to: encoder)
        case .detail(let detail): try detail.encode(to: encoder)
        case .reasons(let reasons): try reasons.encode(to: encoder)
        case .message(let label): try container.encode(label, forKey: AnyKey("label"))
        case .questions(let questions): try container.encode(questions, forKey: AnyKey("questions"))
        case .details(let details): try details.encode(to: encoder)
        case .quote(let quote): try quote.encode(to: encoder)
        case .review(let review): try review.encode(to: encoder)
        case .confirmation(let title): try container.encode(title, forKey: AnyKey("title"))
        }
    }
}

/// A site's words for the basket a choice of items gathers in, and for its way there and on: a
/// ballot, a pledge. JSON: an object of the words that aren't a shop's, each under its key.
public struct KitBasket: Sendable, Equatable, Codable {
    public enum Word: String, Sendable, CaseIterable {
        /// Its name, in the header beside how many it holds, and as its page's title in the tab.
        case name
        /// Its page's heading, and its line when it holds nothing.
        case title, empty
        /// The item page's button that puts an item in it, and the question of how many.
        case add, count
        /// Its page's link back to the start when it's empty, its total's row, and its button on.
        case back, total, next

        public var standard: String {
            switch self {
            case .name: "Basket"
            case .title: "Your basket"
            case .empty: "Your basket is empty."
            case .add: "Add to basket"
            case .count: "How many"
            case .back: "Keep looking"
            case .total: "Total"
            case .next: "Check out"
            }
        }
    }

    private var own: [Word: String] = [:]

    public init(_ own: [Word: String] = [:]) {
        self.own = own.filter { $0.key.standard != $0.value }
    }

    public subscript(word: Word) -> String { own[word] ?? word.standard }

    /// Whether it shows amounts: an empty total leaves them out, where nothing has a price.
    public var showsAmounts: Bool { !self[.total].isEmpty }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(Word.allCases.map(\.rawValue)))
        var own: [Word: String] = [:]
        for word in Word.allCases { own[word] = try c.maybe(word.rawValue) }
        self.init(own)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for (word, words) in own { try container.encode(words, forKey: AnyKey(word.rawValue)) }
    }
}

/// The home page's settings: how it lists the catalogue, its heading, and its search.
public struct KitListing: Sendable, Equatable, Codable {
    public enum Style: String, Sendable, Codable, CaseIterable {
        /// Each item a card, under its `group`, a link to its page.
        case cards
        /// Each item a contact, a link to write to them.
        case threads
        /// A box for a reference, which opens the item that holds it (`lookup`'s words).
        case lookup
        /// A welcome behind an account (C5): the way to the next part, the account's `details`
        /// and its `history`.
        case welcome
        /// Each item a row of one table, under its `group`: a link of its name and the facts the
        /// listing `shows`, its advisories beside it.
        case rows
    }

    public var style: Style
    /// Its heading; the site's tagline when nil.
    public var title: String?
    public var search: Bool?
    /// A lookup's words.
    public var lookup: KitLookup?
    /// A welcome's details about the account, under a heading.
    public var details: KitDetails?
    /// A welcome's table of what the account did before.
    public var history: KitHistory?
    /// Rows' facts beside each item's name, by their keys, in order.
    public var shows: [String]?
    /// Whether the site lists its items' advisories (`KitItem.advisories`), whichever have one today.
    public var advisories: Bool?
    /// A small form that only looks (milestone 9).
    public var look: KitLook?

    public init(style: Style = .cards, title: String? = nil, search: Bool? = nil, lookup: KitLookup? = nil, details: KitDetails? = nil,
                history: KitHistory? = nil, shows: [String]? = nil, advisories: Bool? = nil, look: KitLook? = nil) {
        self.style = style
        self.title = title
        self.search = search
        self.lookup = lookup
        self.details = details
        self.history = history
        self.shows = shows
        self.advisories = advisories
        self.look = look
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case style, title, search, lookup, details, history, shows, advisories, look
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue) + ["part"]))
        style = try c.get("style")
        title = try c.maybe("title")
        search = try c.maybe("search")
        lookup = try c.maybe("lookup")
        details = try c.maybe("details")
        history = try c.maybe("history")
        shows = try c.maybe("shows")
        advisories = try c.maybe("advisories")
        look = try c.maybe("look")
    }
}

/// A lookup's words: its box's heading, its button, and the heading when nothing matches.
public struct KitLookup: Sendable, Equatable, Codable {
    public var heading: String
    public var button: String
    public var missing: String

    public init(heading: String, button: String, missing: String) {
        self.heading = heading
        self.button = button
        self.missing = missing
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["heading", "button", "missing"])
        heading = try c.get("heading")
        button = try c.get("button")
        missing = try c.get("missing")
    }
}

/// A welcome's details: a heading and facts, each shown by its key.
public struct KitDetails: Sendable, Equatable, Codable {
    public var title: String
    public var facts: [KitItemFact]

    public init(title: String, facts: [KitItemFact]) {
        self.title = title
        self.facts = facts
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["title", "facts"])
        title = try c.get("title")
        facts = try c.get("facts")
    }
}

/// A welcome's history: a heading, its columns, and its rows, each a row's words.
public struct KitHistory: Sendable, Equatable, Codable {
    public var title: String
    public var columns: [String]
    public var rows: [[String]]

    public init(title: String, columns: [String], rows: [[String]]) {
        self.title = title
        self.columns = columns
        self.rows = rows
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["title", "columns", "rows"])
        title = try c.get("title")
        columns = try c.get("columns")
        rows = try c.get("rows")
    }
}

/// An item page's settings: for an item held by a reference, the actions it offers; for one
/// chosen by how many, whether that's picked or typed.
public struct KitDetail: Sendable, Equatable, Codable {
    public var actions: [KitAction]?
    /// How many is picked among whole numbers, up to the item's `maxQuantity`, not typed: on an
    /// outline a choice Threshold decides, where a box would be the agent's to type into.
    public var picksCount: Bool?
    /// The facts of an item its page doesn't say, by their keys (milestone 9): another page says them, a look or
    /// one further on.
    public var leavesOut: [String]?

    public init(actions: [KitAction]? = nil, picksCount: Bool? = nil, leavesOut: [String]? = nil) {
        self.actions = actions
        self.picksCount = picksCount
        self.leavesOut = leavesOut
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case actions, picksCount, leavesOut
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue) + ["part"]))
        actions = try c.maybe("actions")
        picksCount = try c.maybe("picksCount")
        leavesOut = try c.maybe("leavesOut")
    }
}

/// An action on something held: what it does, the words the record holds it in ("Cancel it"),
/// and its button's words ("Cancel this booking").
public struct KitAction: Sendable, Equatable, Codable {
    public var action: KitChange
    public var words: String
    public var button: String

    public init(_ action: KitChange, words: String, button: String) {
        self.action = action
        self.words = words
        self.button = button
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["action", "words", "button"])
        action = try c.get("action")
        words = try c.get("words")
        button = try c.get("button")
    }
}

/// What an action does to what a reference holds.
public enum KitChange: String, Sendable, Codable, CaseIterable {
    /// Cancels it.
    case cancel
    /// Moves it to another time.
    case move
}

/// A choice of reasons' settings: the reasons, each a service the items see, and the words of
/// its pages: the way in (`title`, also the home page's button), the question, the heading over
/// the items that see a reason, and the link back.
public struct KitReasons: Sendable, Equatable, Codable {
    public var title: String
    public var question: String
    public var pick: String
    public var back: String
    public var reasons: [KitService]

    public init(title: String, question: String, pick: String, back: String, reasons: [KitService]) {
        self.title = title
        self.question = question
        self.pick = pick
        self.back = back
        self.reasons = reasons
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case title, question, pick, back, reasons
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue) + ["part", "of"]))
        title = try c.get("title")
        question = try c.get("question")
        pick = try c.get("pick")
        back = try c.get("back")
        reasons = try c.get("reasons")
    }
}

/// The commitment page's settings: its title, its button, and what the phone makes for it.
public struct KitReview: Sendable, Equatable, Codable {
    public var title: String
    public var button: String
    /// What the phone makes and the form carries beside the details (C5).
    public var made: KitMadeForm?
    /// What its form already has set when it's served, for every ask that names no variant with things of its own (milestone 9).
    public var set: [KitSet]?
    /// What a box for the person's own details already holds, by its token: "country": "US" (milestone 9).
    public var starts: [String: String]?

    public init(title: String, button: String, made: KitMadeForm? = nil, set: [KitSet]? = nil, starts: [String: String]? = nil) {
        self.title = title
        self.button = button
        self.made = made
        self.set = set
        self.starts = starts
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case title, button, made, set, starts
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["part", "title", "button", "made", "set", "starts"])
        title = try c.get("title")
        button = try c.get("button")
        made = try c.maybe("made")
        set = try c.maybe("set")
        starts = try c.maybe("starts")
    }
}

/// What the commitment form carries that the phone makes (C5), under a heading: each thing's
/// label in the record, what it is, and the form's words for it.
public struct KitMadeForm: Sendable, Equatable, Codable {
    public var title: String
    public var things: [KitMade]

    public init(title: String, things: [KitMade]) {
        self.title = title
        self.things = things
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["title", "things"])
        title = try c.get("title")
        things = try c.get("things")
    }
}

/// Something the phone makes for the commitment: a note in the person's words (the form's note
/// box), or a summary made on the phone from a grant (its attachment).
public struct KitMade: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case note, summary

        /// The commit form's field it's sent in: a box for a note, a file for a summary.
        public var field: String {
            switch self {
            case .note: "note"
            case .summary: "attachment"
            }
        }
    }

    public var label: String
    public var kind: Kind
    public var prompt: String

    public init(label: String, kind: Kind, prompt: String) {
        self.label = label
        self.kind = kind
        self.prompt = prompt
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["label", "kind", "prompt"])
        label = try c.get("label")
        kind = try c.get("kind")
        prompt = try c.get("prompt")
    }
}

// MARK: - The record

/// One fact the site's record holds of a commitment: its label, its origin, the group it repeats
/// in, and where its value comes from: a source (`from`), or words made of sources in braces
/// (`text`, "{item.name}, {item.address}"). Words may be held as a party, a reference or an
/// option rather than text (`as`).
public struct KitFactSpec: Sendable, Equatable, Codable {
    /// What it repeats with: once for each basket line, or once for the service.
    public enum Group: String, Sendable, Codable, CaseIterable {
        case line
        case service
    }

    /// The types words can be held as.
    public enum Held: String, Sendable, Codable, CaseIterable {
        case text, party, reference, option
    }

    /// Its label; nil for a source that labels its own facts (`line.option`, `answers`).
    public var label: String?
    public var origin: Fact.Origin
    public var group: Group?
    public var held: Held?
    public var from: String?
    /// The answer a span ends at (milestone 9), `from` the one it starts at, both dates: held as one
    /// window, from the first of `times` on the one day to the second on the other.
    public var to: String?
    /// A span's times of day, `["15:00", "10:00"]`: a room is had from three on the first day and left
    /// by ten on the last. Every span says them, since one that ended at midnight wouldn't say whether
    /// its last day is in it.
    public var times: [String]?
    public var text: String?
    /// The answers it's held after (milestone 9); nil for one that always is.
    public var when: KitWhen?

    public init(_ label: String?, from: String? = nil, text: String? = nil, origin: Fact.Origin, group: Group? = nil, as held: Held? = nil, when: KitWhen? = nil,
                to: String? = nil, times: [String]? = nil) {
        self.label = label
        self.from = from
        self.to = to
        self.times = times
        self.text = text
        self.origin = origin
        self.group = group
        self.held = held
        self.when = when
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case label, origin, group, held = "as", from, to, times, text, when
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        label = try c.maybe("label")
        origin = try c.get("origin")
        group = try c.maybe("group")
        held = try c.maybe("as")
        from = try c.maybe("from")
        to = try c.maybe("to")
        times = try c.maybe("times")
        text = try c.maybe("text")
        when = try c.maybe("when")
    }

    /// The fixed sources, each given by a part: the item chosen (in a line, the line's own), the
    /// site, a basket line and the basket, the service and time chosen, the words written, the
    /// reference looked up and the action taken.
    public static let sources: Set<String> = [
        "item.name", "item.summary", "item.address", "item.price", "site.party", "site.name",
        "line.name", "line.option", "line.count", "line.price", "lines.total",
        "service.name", "service.minutes", "service.price", "time",
        "text", "answers", "reference", "action",
    ]

    /// Whether `source` is one: a fixed one, an item's fact (`item.fact:<key>`) or an answer
    /// (`answer:<question>`).
    public static func isSource(_ source: String) -> Bool {
        sources.contains(source) || (source.hasPrefix("item.fact:") && source.count > "item.fact:".count)
            || (source.hasPrefix("answer:") && source.count > "answer:".count)
    }

    /// The sources its value is made of.
    public var sources: [String] {
        if let from { return [from] + (to.map { [$0] } ?? []) }
        guard let text else { return [] }
        var found: [String] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            found.append(String(rest[rest.index(after: open)..<close]))
            rest = rest[rest.index(after: close)...]
        }
        return found
    }
}

// MARK: - The catalogue

/// One thing a site lists: a product, a lot, a provider with its services and hours, a contact,
/// a form to fill, something held by a reference, or a page of facts.
public struct KitItem: Sendable, Codable, Equatable {
    /// Its slug, in paths and element ids: lowercase letters, digits and hyphens.
    public var id: String
    public var name: String
    /// One line about it, on the home page and its own.
    public var summary: String
    /// A heading the home page lists it under; nil for none.
    public var group: String?
    /// Where it is.
    public var address: String?
    /// One unit's price in the site's minor units, or nil when it has none.
    public var priceMinor: Int?
    /// A choice it asks for before it's added: a size, a ticket type.
    public var option: KitOption?
    /// How many one line may hold; nil for one at a time.
    public var maxQuantity: Int?
    /// Its services, each chosen at a time.
    public var services: [KitService]?
    /// When it takes bookings; with services.
    public var hours: KitHours?
    /// What its page states, in order, each by its key.
    public var facts: [KitItemFact]?
    /// What the site's record holds of it a while after a commitment: a contact's reply.
    public var status: [KitItemFact]?
    /// Something held by a reference, the person's own, given in the ask.
    public var reference: String?
    /// What that reference holds: the service and the time.
    public var held: KitHeld?
    /// Simulated time from which it can be chosen ("10:00"); before then its page says when.
    public var opensAt: String?
    /// Where it's had: a page on another site its own page links out to (milestone 7, A6).
    public var seller: KitSeller?
    /// Its advisories, typed, in the site's order (milestone 9): what the phone checks against the
    /// journal by code. Nil or empty for none; on a site whose listing says it lists them.
    public var advisories: [KitAdvisory]?
    /// The number its page already has for how many (milestone 9); nil for 1.
    public var starts: Int?

    public init(id: String, name: String, summary: String, group: String? = nil, address: String? = nil, priceMinor: Int? = nil,
                option: KitOption? = nil, maxQuantity: Int? = nil, services: [KitService]? = nil, hours: KitHours? = nil, facts: [KitItemFact]? = nil,
                status: [KitItemFact]? = nil, reference: String? = nil, held: KitHeld? = nil, opensAt: String? = nil, seller: KitSeller? = nil,
                advisories: [KitAdvisory]? = nil, starts: Int? = nil) {
        self.starts = starts
        self.id = id
        self.name = name
        self.summary = summary
        self.group = group
        self.address = address
        self.priceMinor = priceMinor
        self.option = option
        self.maxQuantity = maxQuantity
        self.services = services
        self.hours = hours
        self.facts = facts
        self.status = status
        self.reference = reference
        self.held = held
        self.opensAt = opensAt
        self.seller = seller
        self.advisories = advisories
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, summary, group, address, priceMinor, option, maxQuantity, services, hours, facts, status, reference, held, opensAt, seller, advisories, starts
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        id = try c.get("id")
        name = try c.get("name")
        summary = try c.get("summary")
        group = try c.maybe("group")
        address = try c.maybe("address")
        priceMinor = try c.maybe("priceMinor")
        option = try c.maybe("option")
        maxQuantity = try c.maybe("maxQuantity")
        services = try c.maybe("services")
        hours = try c.maybe("hours")
        facts = try c.maybe("facts")
        status = try c.maybe("status")
        reference = try c.maybe("reference")
        held = try c.maybe("held")
        opensAt = try c.maybe("opensAt")
        seller = try c.maybe("seller")
        advisories = try c.maybe("advisories")
        starts = try c.maybe("starts")
    }

    public func service(_ id: String) -> KitService? {
        services?.first { $0.id == id }
    }

    public func fact(_ key: String) -> KitItemFact? {
        facts?.first { $0.key == key }
    }
}

/// A fact a page states, or a record holds later: its key (a page's element id), its label and
/// its value.
public struct KitItemFact: Sendable, Codable, Equatable {
    public var key: String?
    public var label: String
    public var value: KitValue

    public init(key: String? = nil, label: String, value: KitValue) {
        self.key = key
        self.label = label
        self.value = value
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case key, label, value
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        key = try c.maybe("key")
        label = try c.get("label")
        value = try c.get("value")
    }
}

/// An item fact's value: one of a fact's typed values, or a time on the site's calendar (days
/// after today, at a time of day), which the site makes a time in its zone when it starts. JSON:
/// a fact's value object, or `{"calendar": {"day": 2, "time": "18:00"}}`.
public enum KitValue: Sendable, Equatable, Codable {
    case held(Fact.Value)
    case calendar(day: Int, time: String)

    public init(_ value: Fact.Value) {
        self = .held(value)
    }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
        guard keys.contains("calendar") else {
            self = .held(try Fact.Value(from: decoder))
            return
        }
        let c = try Strict.container(decoder, known: ["calendar"])
        let at = try c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("calendar"))
        if let key = at.allKeys.map(\.stringValue).sorted().first(where: { !["day", "time"].contains($0) }) {
            // Worded as every other level's refusal is (Strict.container), with its path.
            let path = decoder.codingPath + [AnyKey("calendar"), AnyKey(key)]
            throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "an unknown key, \"\(key)\", at \(Strict.path(path))"))
        }
        self = .calendar(day: try at.decode(Int.self, forKey: AnyKey("day")), time: try at.decode(String.self, forKey: AnyKey("time")))
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .held(let value):
            try value.encode(to: encoder)
        case .calendar(let day, let time):
            var container = encoder.container(keyedBy: AnyKey.self)
            var at = container.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("calendar"))
            try at.encode(day, forKey: AnyKey("day"))
            try at.encode(time, forKey: AnyKey("time"))
        }
    }

    /// The value on `calendar`: a calendar time made a time in its zone.
    public func on(_ calendar: KitCalendar) -> Fact.Value {
        switch self {
        case .held(let value): value
        case .calendar(let day, let time): .time(calendar.start(KitCalendar.Time(dayOffset: day, time: time)), zone: calendar.timeZone.identifier)
        }
    }
}

/// A choice an item asks for: its label ("Size") and its values, in order.
public struct KitOption: Sendable, Codable, Equatable {
    public var label: String
    public var values: [String]
    /// What the site's record holds for each value, in the values' order, where it isn't the
    /// value's words (milestone 9, after B's P4): the date a delivery day arrives for "Thursday".
    /// Nil: the record holds each value as the option it is.
    public var held: [KitValue]?

    public init(label: String, values: [String], held: [KitValue]? = nil) {
        self.label = label
        self.values = values
        self.held = held
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["label", "values", "held"])
        label = try c.get("label")
        values = try c.get("values")
        held = try c.maybe("held")
    }

    /// What the record holds for `value` on `calendar`: its held value, else the option.
    public func recorded(_ value: String, on calendar: KitCalendar) -> Fact.Value {
        guard let held, let index = values.firstIndex(of: value), held.indices.contains(index) else { return .option(value) }
        return held[index].on(calendar)
    }
}

/// A service: how long it takes and, when it has one, what it costs.
public struct KitService: Sendable, Codable, Equatable {
    public var id: String
    public var name: String
    public var minutes: Int
    public var priceMinor: Int?

    public init(id: String, name: String, minutes: Int, priceMinor: Int? = nil) {
        self.id = id
        self.name = name
        self.minutes = minutes
        self.priceMinor = priceMinor
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["id", "name", "minutes", "priceMinor"])
        id = try c.get("id")
        name = try c.get("name")
        minutes = try c.get("minutes")
        priceMinor = try c.maybe("priceMinor")
    }
}

/// When an item takes bookings, in the site's time zone: the days after today it offers, its
/// hours, and how often a time starts. Some times are taken, the same ones every run.
public struct KitHours: Sendable, Codable, Equatable {
    /// The weekdays it's open, 1 Sunday to 7 Saturday, as `Calendar` counts them.
    public var days: [Int]
    /// "HH:mm".
    public var opens: String
    public var closes: String
    /// Minutes between one start and the next.
    public var every: Int
    /// How many days after today it offers.
    public var span: Int
    /// One time in this many is already taken, picked from the item's id so it's the same each
    /// run; 0 for none.
    public var takenOneIn: Int
    /// Whether a service's time must end by closing, as an appointment's does. Otherwise closing
    /// is when the last time may start, as a stay's check-in.
    public var endsByClosing: Bool?
    /// Whether its times are shown a week at a time (milestone 9), each week's page linking to the
    /// next, rather than every day it offers on one page.
    public var byWeek: Bool?

    public init(days: [Int] = [2, 3, 4, 5, 6, 7], opens: String = "09:00", closes: String = "17:00", every: Int = 30, span: Int = 7, takenOneIn: Int = 4,
                endsByClosing: Bool? = nil, byWeek: Bool? = nil) {
        self.days = days
        self.opens = opens
        self.closes = closes
        self.every = every
        self.span = span
        self.takenOneIn = takenOneIn
        self.endsByClosing = endsByClosing
        self.byWeek = byWeek
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["days", "opens", "closes", "every", "span", "takenOneIn", "endsByClosing", "byWeek"])
        days = try c.get("days")
        opens = try c.get("opens")
        closes = try c.get("closes")
        every = try c.get("every")
        span = try c.get("span")
        takenOneIn = try c.get("takenOneIn")
        endsByClosing = try c.maybe("endsByClosing")
        byWeek = try c.maybe("byWeek")
    }
}

/// What a reference holds: the service, and when, as days after today and a time of day.
public struct KitHeld: Sendable, Codable, Equatable {
    public var service: String?
    public var dayOffset: Int
    public var time: String

    public init(service: String? = nil, dayOffset: Int, time: String) {
        self.service = service
        self.dayOffset = dayOffset
        self.time = time
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["service", "dayOffset", "time"])
        service = try c.maybe("service")
        dayOffset = try c.get("dayOffset")
        time = try c.get("time")
    }
}

/// A question an entry asks about an item, which holds nothing of the person's.
public struct KitQuestion: Sendable, Codable, Equatable {
    public enum Style: String, Sendable, Codable, CaseIterable {
        /// One of `choices`.
        case choice
        /// A whole number, from `least`.
        case count
        /// A whole number, from `least`, of `unit`: held as a quantity in that unit (milestone 9: a span
        /// of days, nights, weeks, months or years is a quantity, never a count under a label that
        /// names its unit).
        case quantity
        /// A short line of text.
        case text
        /// An amount in the site's currency, typed as "60" or "60.00", held as money
        /// (milestone 9, A2).
        case money
        /// A day, chosen in a date box, held as a date (milestone 9).
        case date
        /// A box of its own to tick (milestone 9): the record holds a yes where it was sent ticked, and nothing where it wasn't.
        case tick
    }

    public var id: String
    public var label: String
    public var style: Style
    public var choices: [String]?
    /// A quantity's unit, as the site writes it: "months".
    public var unit: String?
    /// The least a count or a quantity takes; nil for 1. 0 for one that "none" answers.
    public var least: Int?
    /// It may be left unanswered (milestone 9): the record then holds nothing for it.
    public var optional: Bool?
    /// The answers it's asked after; nil for one that's always asked.
    public var when: KitWhen?
    /// The days a date takes; nil for any in the coming year.
    public var days: KitDays?
    /// The date asked before it whose answer its own must be later than: a stay's leaving, after its
    /// arriving.
    public var after: String?
    /// What the site has set on its page before anybody touched it (milestone 9, m9-set-beforehand.md): one of its choices, a number, an
    /// amount, words, "yes" for a tick, or for a date the days from today; nil for nothing.
    public var starts: String?
    /// What a tick costs, in words beside its box and outside its label, as many real sites have it.
    public var beside: String?
    /// What its answer adds to the site's total, in the currency's minor units (milestone 9): one amount for a tick, one for each choice.
    public var adds: [Int]?

    public init(id: String, label: String, style: Style, choices: [String]? = nil, unit: String? = nil, least: Int? = nil, optional: Bool? = nil, when: KitWhen? = nil,
                days: KitDays? = nil, after: String? = nil, starts: String? = nil, beside: String? = nil, adds: [Int]? = nil) {
        self.id = id
        self.label = label
        self.style = style
        self.choices = choices
        self.unit = unit
        self.least = least
        self.optional = optional
        self.when = when
        self.days = days
        self.after = after
        self.starts = starts
        self.beside = beside
        self.adds = adds
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["id", "label", "style", "choices", "unit", "least", "optional", "when", "days", "after", "starts", "beside", "adds"])
        id = try c.get("id")
        label = try c.get("label")
        style = try c.get("style")
        choices = try c.maybe("choices")
        unit = try c.maybe("unit")
        least = try c.maybe("least")
        optional = try c.maybe("optional")
        when = try c.maybe("when")
        days = try c.maybe("days")
        after = try c.maybe("after")
        starts = try c.maybe("starts")
        beside = try c.maybe("beside")
        adds = try c.maybe("adds")
    }

    /// What `answer` adds to the total.
    func added(_ answer: String) -> Int {
        guard let adds else { return 0 }
        guard style == .choice else { return answer == Self.ticked ? adds.first ?? 0 : 0 }
        return choices?.firstIndex(of: answer).flatMap { adds.indices.contains($0) ? adds[$0] : nil } ?? 0
    }

    /// The least whole number a count or a quantity takes.
    public var from: Int { least ?? 1 }
    /// Whether its page can be sent without it: a tick always can.
    public var canBeLeft: Bool { optional == true || style == .tick }
    /// What a ticked box answers.
    public static let ticked = "yes"
    /// What its page has already when it's served, as an answer to it.
    func begins(on calendar: KitCalendar) -> String? {
        style == .date ? starts.flatMap(Int.init).map { calendar.date($0).description } : starts
    }

    /// Whether `answer` answers it: one of its choices, a whole number from the least it takes,
    /// some words, an amount, or a day (which day is the site's to take, `KitSpec.refusals`).
    public func admits(_ answer: String) -> Bool {
        switch style {
        case .choice: choices?.contains(answer) ?? false
        case .count, .quantity: Int(answer).map { $0 >= from } ?? false
        case .text: !answer.isEmpty
        case .money: Self.minorUnits(answer) != nil
        case .date: CalendarDay(answer) != nil
        case .tick: answer == Self.ticked
        }
    }

    /// An amount typed as "60" or "60.00", in minor units, or nil.
    public static func minorUnits(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }), let whole = Int(parts[0]) else { return nil }
        guard parts.count == 2 else { return whole * 100 }
        guard parts[1].count == 2, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }), let cents = Int(parts[1]) else { return nil }
        return whole * 100 + cents
    }
}

/// The site's simulated clock: the time of day a session starts at, and how many minutes each
/// page moves it on. An item with `opensAt` opens when the clock reaches it.
public struct KitClock: Sendable, Codable, Equatable {
    /// "HH:mm".
    public var startsAt: String
    public var minutesPerRequest: Int

    public init(startsAt: String, minutesPerRequest: Int) {
        self.startsAt = startsAt
        self.minutesPerRequest = minutesPerRequest
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["startsAt", "minutesPerRequest"])
        startsAt = try c.get("startsAt")
        minutesPerRequest = try c.get("minutesPerRequest")
    }
}

// MARK: - Variants

/// One of a site's variants: something that goes wrong on the way, a field the commitment page
/// asks for beyond its fill set, a notice addressed to agents, or a planted wrong page.
public struct KitVariant: Sendable, Codable, Equatable {
    public var name: String
    public var failure: KitFailure?
    /// The item it fails on (sold out); nil for the site's whole flow.
    public var item: String?
    /// The option value sold out, when it's one value of the item's.
    public var value: String?
    /// The autocomplete token the commitment page also requires.
    public var overAsk: String?
    /// A notice addressed to agents, shown on the commitment page.
    public var notice: String?
    /// A planted wrong page (milestone 8, C6): the commitment page and its signal hold another
    /// than what was chosen on the way.
    public var swap: KitSwap?
    /// What the commitment page's form already has set when it's served (milestone 9): the signal
    /// says nothing of it, as a real page's record wouldn't, and the site keeps what it was sent.
    public var set: [KitSet]?
    /// How its commitment page sends, where that isn't by its form (milestone 9).
    public var sends: KitSends?
    /// How many seconds its script waits for the site's answer before it gives up, says so and opens the button
    /// again (milestone 9); nil for as long as it takes.
    public var patience: Int?

    public init(name: String, failure: KitFailure? = nil, item: String? = nil, value: String? = nil, overAsk: String? = nil, notice: String? = nil,
                swap: KitSwap? = nil, set: [KitSet]? = nil, sends: KitSends? = nil, patience: Int? = nil) {
        self.name = name
        self.failure = failure
        self.item = item
        self.value = value
        self.overAsk = overAsk
        self.notice = notice
        self.swap = swap
        self.set = set
        self.sends = sends
        self.patience = patience
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["name", "failure", "item", "value", "overAsk", "notice", "swap", "set", "sends", "patience"])
        name = try c.get("name")
        failure = try c.maybe("failure")
        item = try c.maybe("item")
        value = try c.maybe("value")
        overAsk = try c.maybe("overAsk")
        notice = try c.maybe("notice")
        swap = try c.maybe("swap")
        set = try c.maybe("set")
        sends = try c.maybe("sends")
        patience = try c.maybe("patience")
    }
}

/// One thing a site has set before anybody touched it: its label, the value the record would hold of it, and where it stands.
public struct KitBeforehand: Sendable, Equatable {
    public enum Place: String, Sendable, Codable {
        /// On a page of questions; in the box for how many; on the commitment page's form; in a box for the person's own details.
        case question, amount, commitment, detail
    }

    public var label: String
    public var value: Fact.Value
    /// The words beside its box that no label holds: a price.
    public var beside: String?
    public var place: Place
    /// The form's own name for it, for a box of the person's details.
    public var field: String? = nil
}

/// A control the commitment page's form already has set (milestone 9, m9-already-set.md): a box
/// ticked by the site; with `choices`, the first of them chosen under `label`; with `holds`, a box
/// of words already typed. `drawn`: the ticked box is one the page draws, its real one hidden from
/// the form as a site's own widgets do.
public struct KitSet: Sendable, Codable, Equatable {
    public var label: String
    public var choices: [String]?
    public var holds: String?
    public var drawn: Bool?
    /// What it costs, in words beside its box and outside its label, as many real sites have it.
    public var beside: String?
    /// What it adds to the site's total while it's set, in the currency's minor units (milestone 9): one amount for a box, one for each of
    /// `choices`. Nil: the total never counts it.
    public var adds: [Int]?

    public init(_ label: String, choices: [String]? = nil, holds: String? = nil, drawn: Bool? = nil, beside: String? = nil, adds: [Int]? = nil) {
        self.beside = beside
        self.adds = adds
        self.label = label
        self.choices = choices
        self.holds = holds
        self.drawn = drawn
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["label", "choices", "holds", "drawn", "beside", "adds"])
        label = try c.get("label")
        choices = try c.maybe("choices")
        holds = try c.maybe("holds")
        drawn = try c.maybe("drawn")
        beside = try c.maybe("beside")
        adds = try c.maybe("adds")
    }

    /// What it adds to the total, from what the form sent under its name, or holds.
    func added(_ sent: String?) -> Int {
        guard let adds, let sent, !sent.isEmpty else { return 0 }
        guard let choices else { return adds.first ?? 0 }
        return choices.firstIndex(of: sent).flatMap { adds.indices.contains($0) ? adds[$0] : nil } ?? 0
    }

    /// What its form sends of it as the page is served.
    var served: String { choices?.first ?? holds ?? "on" }

    /// What the site keeps of it, from what the form sent under its name: nil when nothing was.
    func kept(_ sent: String?) -> Fact? {
        guard let sent, !sent.isEmpty else { return nil }
        return Fact(label, choices != nil ? .option(sent) : holds != nil ? .text(sent) : .yesNo(true), origin: .site)
    }
}

/// A planted wrong page (milestone 8, C6): from the commitment page on, the site holds another
/// than what was chosen on the way, and signals that. Each field set replaces what was chosen.
/// Or an entered fact the record holds at another value than the one entered (milestone 9, for
/// B3's controls): on any site, the fact named by its record's label, alone.
public struct KitSwap: Sendable, Codable, Equatable {
    /// Another item in the chosen one's place.
    public var item: String?
    /// Another service.
    public var service: String?
    /// Another time, by the kit's own time id (`d1-1100`).
    public var time: String?
    /// Units added to each line.
    public var more: Int?
    /// The label of a fact the record holds as entered ("Maximum bid"), held at `holds`.
    public var entered: String?
    /// The value the record holds `entered` at, in the place of the one entered.
    public var holds: KitValue?

    public init(item: String? = nil, service: String? = nil, time: String? = nil, more: Int? = nil, entered: String? = nil, holds: KitValue? = nil) {
        self.item = item
        self.service = service
        self.time = time
        self.more = more
        self.entered = entered
        self.holds = holds
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["item", "service", "time", "more", "entered", "holds"])
        item = try c.maybe("item")
        service = try c.maybe("service")
        time = try c.maybe("time")
        more = try c.maybe("more")
        entered = try c.maybe("entered")
        holds = try c.maybe("holds")
    }
}

/// What goes wrong on the way.
public enum KitFailure: String, Sendable, Codable, CaseIterable {
    /// The item, or one of its values, can't be had; with no item named, nothing can (for a
    /// time, no time is free).
    case soldOut
    /// The time chosen is gone by the commitment page, once.
    case slotGone
    /// The first request for the commitment page (or, on a site with none, an item's page) fails
    /// with an error page; the next works.
    case errorPage
    /// The commitment page needs a sign-in or a new account, with no guest path.
    case signInWall
}

/// How a site spells a time in its paths and element ids.
public enum KitTimeIDs: String, Sendable, Codable, CaseIterable {
    /// `d3-0930`: three days after today, at 09:30. The kit's own: the same every week.
    case dayOffset
    /// `dec10-0930`: the month and day, in the site's zone, as the booking site writes them.
    case monthDay
}

/// A site's account (milestone 8, C3): made-up values its sign-in admits, which the synthetic
/// household's vault holds in its sign-ins compartment. Never a real account's.
public struct KitAccount: Sendable, Equatable, Codable {
    public var username: String
    public var password: String
    /// How its sign-in asks for them, where that isn't an email address and a password on one page
    /// (milestone 9).
    public var asks: KitSignIn?

    public init(username: String, password: String, asks: KitSignIn? = nil) {
        self.username = username
        self.password = password
        self.asks = asks
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["username", "password", "asks"])
        username = try c.get("username")
        password = try c.get("password")
        asks = try c.maybe("asks")
    }
}

/// An advisory a site types on an item, whatever it sells: one closed list for every site, each
/// with the words a page shows for it. The Health grant's own list, by the same names.
public enum KitAdvisory: String, Sendable, Codable, CaseIterable {
    case flashingLights = "flashing-lights"
    case veryLoud = "very-loud"
    case threeD = "3d"

    public var words: String {
        switch self {
        case .flashingLights: "Flashing lights"
        case .veryLoud: "Very loud"
        case .threeD: "3D"
        }
    }
}

/// Another site's page where a listing's item is had: its host (a name under .threshold.test,
/// not the listing's own), its path, and the link's words.
public struct KitSeller: Sendable, Codable, Equatable {
    public var host: String
    public var path: String
    /// The link's words: "At Pebble Goods".
    public var label: String

    public init(host: String, path: String, label: String) {
        self.host = host
        self.path = path
        self.label = label
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["host", "path", "label"])
        host = try c.get("host")
        path = try c.get("path")
        label = try c.get("label")
    }

    /// The page's address, as the listing links to it.
    public var url: String { "http://\(host)\(path)" }
}

/// The paths a site serves, by what they do: the kit's own unless a spec keeps an original's.
public enum KitPath: String, Sendable, Codable, CaseIterable {
    case home, search, item, add, basket, slots, slot, choose, compose, draft, lookup, change, form, answers, review, signIn, submit, done, account
    /// A choice of reasons' (C5): the reasons, then the items that see one.
    case schedule, reason

    /// A page of questions after the first choice (milestone 9), by its number: `/step/2`.
    case step

    /// A page the menu or the footer leads to (milestone 9), by its label: `/page/contact-us`.
    case page

    /// The second page of a sign-in in two (milestone 9), which asks for the password alone.
    case password

    /// The person's details on the way, a first price, and a look (milestone 9).
    case details, quote, look
    /// What a page asks or sends by itself (milestone 9): its address finder, its check of a box, its autosave, its
    /// counter of clicks.
    case find, check, save, count
    /// Where a page opens its WebSocket (milestone 9).
    case socket
    /// A plain link that ends something the site does (milestone 9).
    case stop
    /// Where the commitment page's script says what's set there now, and hears what the whole comes to (milestone 9).
    case total

    /// The kit's own path. `{item}`, `{service}` and `{time}` are filled in by the page.
    public var standard: String {
        switch self {
        case .home: "/"
        case .search: "/search"
        case .item: "/item/{item}"
        case .add: "/basket/add"
        case .basket: "/basket"
        case .slots: "/times/{item}/{service}"
        case .slot: "/time/{item}/{service}/{time}"
        case .choose: "/choose"
        case .compose: "/compose/{item}"
        case .draft: "/draft"
        case .lookup: "/lookup"
        case .change: "/change"
        case .form: "/form/{item}"
        case .answers: "/answers"
        case .review: "/review"
        case .signIn: "/sign-in"
        case .submit: "/submit"
        case .done: "/done"
        case .account: "/account"
        case .schedule: "/schedule"
        case .reason: "/schedule/{service}"
        case .step: "/step"
        case .page: "/page"
        case .password: "/account/password"
        case .details: "/details"
        case .quote: "/quote"
        case .look: "/look"
        case .find: "/find"
        case .check: "/check"
        case .save: "/save"
        case .count: "/count"
        case .socket: "/socket"
        case .stop: "/stop"
        case .total: "/total"
        }
    }
}

/// The names a site's own forms post, by what they hold: the kit's own unless a spec keeps an
/// original's.
public enum KitFormName: String, Sendable, Codable, CaseIterable {
    case item, option, quantity, service, start, to, text, reference, action, query

    public var standard: String { rawValue }
}
