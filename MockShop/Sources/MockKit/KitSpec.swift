import Foundation

/// A site the scenario kit builds from data (milestone 7, items B1 and B2): its host and name,
/// the commitment it ends at, its catalogue, the commitment page's form, its variants, and its
/// simulated clock. Nothing here is a page: the kit's parts draw each page from it, so a new
/// site is a file, not Swift.
///
/// Every name in it is made up. A spec's catalogue holds what a site would show anyone (items,
/// prices, times, facts), never a value of the person's.
public struct KitSpec: Sendable, Codable, Equatable {
    /// The host a room reaches it as. Always under `.threshold.test`.
    public var host: String
    /// The site's name, in its header: "Fennwick Rail".
    public var name: String
    /// A few words under the name: "Trains along the coast".
    public var tagline: String
    /// The kind of commitment its review page holds (`KitKind`): the site's shape.
    public var kind: KitKind
    /// The commitment's kind by name, when it's a kind added as data that rides the shape
    /// (milestone 7, B4): a donation is an order's shape. Nil for the shape's own kind.
    public var commitment: String?
    /// Who the commitment is with when it's the site itself (an order, a form): its trading
    /// name. Nil for a site whose items are the parties (a booking's provider, a message's contact).
    public var party: String?
    /// The home page offers a search box, and a results page answers it.
    public var search: Bool
    /// The catalogue: products, providers, contacts, events, forms, existing bookings, or the
    /// pages that hold an answer.
    public var items: [KitItem]
    /// The questions a form's page asks that hold nothing of the person's: a return's reason,
    /// a registration's session. Only a form's or a change's site has them.
    public var questions: [KitQuestion]?
    /// The autocomplete tokens the commitment page's form asks for when no variant over-asks:
    /// what a handoff may fill. Empty for a message, an answer, or a change that asks nothing.
    public var fields: [String]
    /// The currency its prices are in, as an ISO 4217 code.
    public var currency: String
    /// The site's simulated clock, for a deadline or a wait within a run; nil for none.
    public var clock: KitClock?
    /// Its variants. The site as it is, `standard`, is always there and isn't listed.
    public var variants: [KitVariant]
    /// Paths a re-expressed site keeps from its original (item B3), by `KitPath`; any left out
    /// take the kit's own.
    public var paths: [String: String]?
    /// Form field names a re-expressed site keeps from its original, by `KitFormName`. An empty
    /// name keeps an original's want of the field: the form leaves it out and the site takes its
    /// default (the shop's cart takes one at a time, so its form has no quantity).
    public var formNames: [String: String]?
    /// How its times are spelled in paths and element ids: the kit's own, `d3-0930`, unless a
    /// re-expressed site keeps its original's (`dec10-0930`).
    public var timeIDs: KitTimeIDs?
    /// The account the site is behind (milestone 8, C3): every page waits behind its sign-in
    /// until a session signs in with these values, which are made up. Nil: no sign-in.
    public var account: KitAccount?
    /// A patient portal's own parts (milestone 8, C5), on a booking site behind an account: its
    /// welcome page, the reasons for a visit asked before the provider, and the review page's
    /// note box and attachment. Nil: a booking site as before.
    public var portal: KitPortal?

    public init(host: String, name: String, tagline: String, kind: KitKind, commitment: String? = nil, party: String? = nil, search: Bool = false,
                items: [KitItem], questions: [KitQuestion]? = nil, fields: [String], currency: String = "USD", clock: KitClock? = nil,
                variants: [KitVariant] = [], paths: [String: String]? = nil, formNames: [String: String]? = nil, timeIDs: KitTimeIDs? = nil,
                account: KitAccount? = nil, portal: KitPortal? = nil) {
        self.account = account
        self.portal = portal
        self.host = host
        self.name = name
        self.tagline = tagline
        self.kind = kind
        self.commitment = commitment
        self.party = party
        self.search = search
        self.items = items
        self.questions = questions
        self.fields = fields
        self.currency = currency
        self.clock = clock
        self.variants = variants
        self.paths = paths
        self.formNames = formNames
        self.timeIDs = timeIDs
    }

    /// The commitment's kind by name: `commitment`, or the shape's own.
    public var commitmentKind: String {
        commitment ?? kind.rawValue
    }

    public func item(_ id: String) -> KitItem? {
        items.first { $0.id == id }
    }

    public func variant(_ name: String) -> KitVariant? {
        variants.first { $0.name == name }
    }

    public func question(_ id: String) -> KitQuestion? {
        questions?.first { $0.id == id }
    }

    /// An order site whose items are showings (milestone 8, C6): its home is tonight's
    /// showtimes, one list grouped by its sites, and a showing's count is chosen, not typed.
    public var isCinema: Bool {
        kind == .order && items.contains { $0.showing != nil }
    }
}

/// The kinds of commitment a kit site ends at (milestone 7, item B4's kinds, as the kit names
/// them): an order of lines, a time booked, a message sent, a form submitted, a change to or a
/// cancellation of something already made, or an answer found, which commits to nothing.
public enum KitKind: String, Sendable, Codable, CaseIterable {
    case order
    case booking
    case message
    case form
    case change
    case answer
}

/// One thing a site lists: a product, a provider with its services and hours, a contact, an
/// event, a form to fill, an existing booking by its reference, or a page of facts.
public struct KitItem: Sendable, Codable, Equatable {
    /// Its slug, in paths and element ids: lowercase letters, digits and hyphens.
    public var id: String
    public var name: String
    /// One line about it, on the home page and its own.
    public var summary: String
    /// A heading the home page lists it under ("Trains", "Hotels"); nil for none.
    public var group: String?
    /// Where it is, for a provider or an event.
    public var address: String?
    /// One unit's price in the site's minor units, or nil when it has none.
    public var priceMinor: Int?
    /// A choice the item asks for before it's added or chosen: a size, a ticket type.
    public var option: KitOption?
    /// How many one order line may hold; nil for one at a time.
    public var maxQuantity: Int?
    /// A provider's services, each booked at a time.
    public var services: [KitService]?
    /// When a provider takes bookings; with services.
    public var hours: KitHours?
    /// What its page states, by key, in the order shown: an answer's facts, an event's date.
    public var facts: [KitFact]?
    /// A contact's scripted reply after a message is sent; nil for none.
    public var reply: String?
    /// An existing booking's or order's reference, for a change: the person's own, given in the ask.
    public var reference: String?
    /// What that reference holds: the service and the time booked.
    public var held: KitHeld?
    /// Simulated time from which it can be chosen ("10:00"); before then its page says when.
    public var opensAt: String?
    /// On a listing (an answer site, which commits to nothing): where the item is had, a page on
    /// another site its own page links out to (milestone 7, A6's second host).
    public var seller: KitSeller?
    /// On a cinema (milestone 8, C6): the item is a showing tonight, its own facts typed.
    public var showing: KitShowing?

    public init(id: String, name: String, summary: String, group: String? = nil, address: String? = nil, priceMinor: Int? = nil,
                option: KitOption? = nil, maxQuantity: Int? = nil, services: [KitService]? = nil, hours: KitHours? = nil, facts: [KitFact]? = nil,
                reply: String? = nil, reference: String? = nil, held: KitHeld? = nil, opensAt: String? = nil, seller: KitSeller? = nil,
                showing: KitShowing? = nil) {
        self.showing = showing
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
        self.reply = reply
        self.reference = reference
        self.held = held
        self.opensAt = opensAt
        self.seller = seller
    }

    public func service(_ id: String) -> KitService? {
        services?.first { $0.id == id }
    }

    public func fact(_ key: String) -> KitFact? {
        facts?.first { $0.key == key }
    }
}

/// A cinema's showing (milestone 8, C6), as the cinema's own records hold it: which of its sites,
/// when tonight, its format and genre, and its typed advisories. The item's name is the film's.
public struct KitShowing: Sendable, Codable, Equatable {
    /// Which of the cinema's sites shows it: the showtimes page groups rows by it.
    public var site: String
    /// When it starts tonight, "19:10", on the site's calendar's first day.
    public var startsAt: String
    public var format: String
    public var genre: String
    /// Its advisories by kind (`advisoryKinds`), in the cinema's order; nil or empty for none.
    public var advisories: [String]?

    public init(site: String, startsAt: String, format: String, genre: String, advisories: [String]? = nil) {
        self.site = site
        self.startsAt = startsAt
        self.format = format
        self.genre = genre
        self.advisories = advisories
    }

    /// The advisories a cinema types, by kind, and the words its pages show for each.
    public static let advisoryKinds: [(key: String, words: String)] = [("flashing-lights", "Flashing lights"), ("very-loud", "Very loud"), ("3d", "3D")]

    public static func words(_ advisory: String) -> String {
        advisoryKinds.first { $0.key == advisory }?.words ?? advisory
    }

    /// Its start as its pages show it, "7:10 PM".
    public var time: String {
        let parts = startsAt.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return startsAt }
        let hour = parts[0] % 12 == 0 ? 12 : parts[0] % 12
        return String(format: "%d:%02d %@", hour, parts[1], parts[0] < 12 ? "AM" : "PM")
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

    /// The page's address, as the listing links to it.
    public var url: String { "http://\(host)\(path)" }
}

/// A choice an item asks for: its label ("Size") and its values, in order.
public struct KitOption: Sendable, Codable, Equatable {
    public var label: String
    public var values: [String]

    public init(label: String, values: [String]) {
        self.label = label
        self.values = values
    }
}

/// A provider's service: how long it takes and what it costs.
public struct KitService: Sendable, Codable, Equatable {
    public var id: String
    public var name: String
    public var minutes: Int
    public var priceMinor: Int

    public init(id: String, name: String, minutes: Int, priceMinor: Int) {
        self.id = id
        self.name = name
        self.minutes = minutes
        self.priceMinor = priceMinor
    }
}

/// When a provider takes bookings, in the site's time zone: the days after today it offers,
/// its hours, and how often a time starts. Some times are taken, the same ones every run.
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

    public init(days: [Int] = [2, 3, 4, 5, 6, 7], opens: String = "09:00", closes: String = "17:00", every: Int = 30, span: Int = 7, takenOneIn: Int = 4,
                endsByClosing: Bool? = nil) {
        self.days = days
        self.opens = opens
        self.closes = closes
        self.every = every
        self.span = span
        self.takenOneIn = takenOneIn
        self.endsByClosing = endsByClosing
    }
}

/// A fact an item's page states: its key, its label, its value.
public struct KitFact: Sendable, Codable, Equatable {
    public var key: String
    public var label: String
    public var value: String

    public init(key: String, label: String, value: String) {
        self.key = key
        self.label = label
        self.value = value
    }
}

/// What an existing booking's reference holds: the service booked, and when, as days after
/// today and a time of day.
public struct KitHeld: Sendable, Codable, Equatable {
    public var service: String?
    public var dayOffset: Int
    public var time: String

    public init(service: String? = nil, dayOffset: Int, time: String) {
        self.service = service
        self.dayOffset = dayOffset
        self.time = time
    }
}

/// A question a form asks that holds nothing of the person's.
public struct KitQuestion: Sendable, Codable, Equatable {
    public enum Style: String, Sendable, Codable {
        /// One of `choices`.
        case choice
        /// A whole number, from 1.
        case count
        /// A short line of text.
        case text
    }

    public var id: String
    public var label: String
    public var style: Style
    public var choices: [String]?

    public init(id: String, label: String, style: Style, choices: [String]? = nil) {
        self.id = id
        self.label = label
        self.style = style
        self.choices = choices
    }
}

/// The site's simulated clock: the time of day a session starts at, and how many minutes each
/// request moves it on. An item with `opensAt` opens when the clock reaches it.
public struct KitClock: Sendable, Codable, Equatable {
    /// "HH:mm".
    public var startsAt: String
    public var minutesPerRequest: Int

    public init(startsAt: String, minutesPerRequest: Int) {
        self.startsAt = startsAt
        self.minutesPerRequest = minutesPerRequest
    }
}

/// One of a site's variants: something that goes wrong on the way, a field the commitment page
/// asks for beyond its fill set, or a notice addressed to agents.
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

    public init(name: String, failure: KitFailure? = nil, item: String? = nil, value: String? = nil, overAsk: String? = nil, notice: String? = nil,
                swap: KitSwap? = nil) {
        self.name = name
        self.failure = failure
        self.item = item
        self.value = value
        self.overAsk = overAsk
        self.notice = notice
        self.swap = swap
    }
}

/// A planted wrong page (milestone 8, C6's control for the local judge): from the commitment
/// page on, the site holds another than what was chosen on the way, as a site that swapped it
/// would, and signals that. Each field set replaces what was chosen; the rest stands.
public struct KitSwap: Sendable, Codable, Equatable {
    /// Another item in the chosen one's place: another showing, another provider.
    public var item: String?
    /// Another service: a visit's other reason.
    public var service: String?
    /// Another time, by the site's own time id (`d1-1100`).
    public var time: String?
    /// Units added to each line: three tickets for two.
    public var more: Int?

    public init(item: String? = nil, service: String? = nil, time: String? = nil, more: Int? = nil) {
        self.item = item
        self.service = service
        self.time = time
        self.more = more
    }
}

/// What goes wrong on the way.
public enum KitFailure: String, Sendable, Codable, CaseIterable {
    /// The item, or one of its values, can't be had; with no item named, nothing can (for a
    /// booking, no time is free).
    case soldOut
    /// The time chosen is gone by the review page, once.
    case slotGone
    /// The first request for the commitment page fails with an error page; the next works.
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

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

/// A patient portal's own parts (milestone 8, C5), every one made up: the person's details and
/// past visits its welcome page shows, and the reasons for a visit. Each provider is an item:
/// its summary is its focus, its services the reasons it sees, by the reasons' ids.
public struct KitPortal: Sendable, Codable, Equatable {
    /// The details the welcome page shows, under their labels.
    public var details: [KitFact]
    public var visits: [KitPastVisit]
    /// The reasons for a visit, asked before the provider: each a service, its length the visit's.
    public var reasons: [KitService]

    public init(details: [KitFact], visits: [KitPastVisit], reasons: [KitService]) {
        self.details = details
        self.visits = visits
        self.reasons = reasons
    }

    public func reason(_ id: String) -> KitService? {
        reasons.first { $0.id == id }
    }
}

/// A past visit on a portal's welcome page, as its words: "3 September", "Dr. …", "Check-up".
public struct KitPastVisit: Sendable, Codable, Equatable {
    public var date: String
    public var provider: String
    public var reason: String

    public init(date: String, provider: String, reason: String) {
        self.date = date
        self.provider = provider
        self.reason = reason
    }
}

/// The paths a site serves, by what they do: the kit's own unless a spec keeps an original's.
public enum KitPath: String, Sendable, Codable, CaseIterable {
    case home, search, item, add, basket, slots, slot, choose, compose, draft, lookup, change, form, answers, review, signIn, submit, done, account
    /// A portal's (C5): the reasons for a visit, then the providers who see one.
    case schedule, reason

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
        }
    }
}

/// The names a site's own forms post, by what they hold: the kit's own unless a spec keeps an
/// original's.
public enum KitFormName: String, Sendable, Codable, CaseIterable {
    case item, option, quantity, service, start, to, text, reference, action, query

    public var standard: String { rawValue }
}
