import Fields
import Foundation
import Outline

/// The handlers (DESIGN-Outline, section 6; milestone 8, C3): after every step, before the
/// outline is rebuilt, each one looks for its structure on the real page in Threshold's room. None
/// is triggered by a model, and none by the page's words alone. They make the outline useful; its
/// safety doesn't depend on them, but for failing closed: a required field the agent can't read
/// that no handler fills, a password field anywhere but the sign-in's own page, or a decision
/// declined, ends the run.
@MainActor
public final class OutlineHandlers {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case signIn, choice, dateAndTime, count, note, attachment, details
    }

    /// Who decided a handler's firing.
    public enum Decider: String, Sendable, Codable {
        /// Code, from structure and the grants' answers.
        case code
        case localLayer
        case person
        /// Nothing is decided on the outline: the handoff fills it after the release's Face ID.
        case handoff
        /// Nothing decided it, and the page keeps what the site set, or leaves an optional control
        /// as it is (milestone 9, C3): no one's pick, and the rule checks the site's value.
        case site
        /// In evaluation only: the scripted stand-in's pick, never the product's (milestone 9,
        /// C3), counted apart.
        case standIn = "stand-in"
    }

    /// What the site learns of a firing, and when (section 6.1).
    public enum Disclosure: String, Sendable, Codable {
        /// The account's sign-in, after the sign-in's Face ID.
        case signIn
        /// A choice the site holds as a draft until the person books: a line of the commitment.
        case draft
        /// The person's own content, after the release's Face ID, in the handoff.
        case afterRelease
    }

    /// A handler's structure found on a page: its elements, by their index in the read.
    public struct Found: Sendable, Equatable {
        public var kind: Kind
        public var elements: [Int]
        /// For a choice, a date and time or a count: its options, by index in the read; empty
        /// for a field.
        public var options: [Int]
        /// A group of options the agent can read, found only for the offered options' check
        /// (milestone 9, C3): marked when exactly one holds what was decided, else the agent's.
        public var readable = false
        /// A lone link, in no group of two or more, found only for the offered options' check
        /// (milestone 9, C3; the planner's (i), 2026-12-17): a group of one, marked only on a code
        /// proof, else left as it was.
        public var lone = false
    }

    /// One firing, as the outline's log keeps it: counts and kinds, never a string.
    public struct Firing: Sendable, Equatable, Codable {
        public var kind: Kind
        public var elements: Int
        public var decidedBy: Decider
        public var disclosure: Disclosure
        /// How code decided it, when code did (milestone 9, C3).
        public var rule: Pick.Rule? = nil

        /// Who decided it, and by code how: "code: earliest that holds".
        public var source: String { decidedBy == .code ? "code" + (rule.map { ": \($0.rawValue)" } ?? "") : decidedBy.rawValue }
    }

    /// A date or time as a page states it, typed by the facts' own parsers (`CalendarDay`,
    /// `ClockTime`): "2026-12-18", "18:00", "2026-12-18T18:00". Two are the same value when their
    /// types are, whatever their text: "18:00:00" is "18:00" (milestone 9, C3).
    public struct Stated: Sendable, Hashable {
        public enum Shape: String, Sendable, Codable {
            case date, time, dateAndTime
        }

        public let day: CalendarDay?
        public let clock: ClockTime?

        public var shape: Shape { day == nil ? .time : clock == nil ? .date : .dateAndTime }

        public init?(_ text: String) {
            let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "T", omittingEmptySubsequences: false).map(String.init)
            switch parts.count {
            case 1:
                if let day = CalendarDay(parts[0]) { (self.day, clock) = (day, nil) }
                else if let clock = Self.clock(parts[0]) { (day, self.clock) = (nil, clock) }
                else { return nil }
            case 2:
                guard let day = CalendarDay(parts[0]), let clock = Self.clock(parts[1]) else { return nil }
                (self.day, self.clock) = (day, clock)
            default:
                return nil
            }
        }

        /// "HH:mm", or "HH:mm:00": a time of day holds minutes.
        static func clock(_ text: String) -> ClockTime? {
            if let clock = ClockTime(text) { return clock }
            guard text.count == 8, text.hasSuffix(":00") else { return nil }
            return ClockTime(String(text.dropLast(3)))
        }

        /// An element's stated value: a machine-readable one (a `datetime`, a stated `value`),
        /// else its visible text, whole.
        static func of(_ element: PageElement) -> Stated? {
            element.structure.when.flatMap(Stated.init) ?? Stated(element.text)
        }
    }

    /// A restatement Threshold chipped (milestone 9, C3): the shape of the value it restates and
    /// the page's number among those the handlers ran on, the first 1. Never a string: a page's
    /// path can hold the value.
    public struct Restatement: Sendable, Equatable, Codable {
        public var value: Stated.Shape
        public var page: Int

        public init(value: Stated.Shape, page: Int) {
            self.value = value
            self.page = page
        }
    }

    /// Ends the run: nothing is disclosed beyond what the log shows.
    public struct Stop: Error, CustomStringConvertible, Equatable {
        public var description: String

        public init(description: String) {
            self.description = description
        }
    }

    /// What a choice's decider is shown: its options' words, on Threshold's side.
    public struct Choice: Sendable, Equatable {
        public var kind: Kind
        public var options: [String]
        /// Each option's date or time as the page states it, or nil.
        public var whens: [String?]
        /// The heading above it, for the local layer's and the phone's question.
        public var heading: String
        /// Each option's link address as the page writes it, or nil (C6): what the run matches to
        /// the endpoint's own records, so the phone's rows are typed, never the page's text.
        public var targets: [String?]
        /// The options code didn't rule out when the check settled nothing more (milestone 9, C3,
        /// the planner's condition): the chooser's to pick among, by a source it names, or the
        /// person's, never code's.
        public var narrowed: Bool
        /// The option the site set, by place, or nil (milestone 9, C3): with nothing decided it
        /// stays, so no one is asked.
        public var preset: Int?
        /// Whether the page requires a pick: an optional control nothing decided is left as it is.
        public var required: Bool
        /// The page's other groups of options, as the page writes them (the planner, 2026-12-22):
        /// in view when the check pairs what was decided with this one, so an answer to another of
        /// the page's questions is never read as about it. The pick never sees them.
        public var beside: [Choice]
        /// Whether only the person may pick (milestone 9, B3): the site doesn't take a limit's own
        /// number, and no other was given.
        public var forPerson: Bool

        public init(kind: Kind, options: [String], whens: [String?], heading: String, targets: [String?]? = nil, narrowed: Bool = false,
                    preset: Int? = nil, required: Bool = true, beside: [Choice] = [], forPerson: Bool = false) {
            self.kind = kind
            self.options = options
            self.whens = whens
            self.heading = heading
            self.targets = targets ?? options.map { _ in nil }
            self.narrowed = narrowed
            self.preset = preset
            self.required = required
            self.beside = beside
            self.forPerson = forPerson
        }

        /// Whether nothing decided leaves it as the page has it: an option the site set, or no
        /// pick required. The person isn't asked.
        public var keepsThePage: Bool { preset != nil || !required }
    }

    public struct Pick: Sendable, Equatable {
        public var index: Int
        public var by: Decider
        /// How code picked it, when code did: a choice Threshold makes for the person, not one
        /// they made, so the run's record says which (milestone 9, C3; the planner, 2026-12-17).
        public var rule: Rule?
        /// What the local layer's pick follows from (milestone 9, C3): the ask, or a decided
        /// fact by its label. A pick with no source is none.
        public var source: Source?

        public init(index: Int, by: Decider, rule: Rule? = nil, source: Source? = nil) {
            self.index = index
            self.by = by
            self.rule = rule
            self.source = source
        }

        public enum Source: Sendable, Equatable {
            /// The person's ask, in its own words.
            case ask
            /// A fact the brief decided, by its label in the person's terms.
            case decided(String)
        }

        public enum Rule: String, Sendable, Codable {
            /// The one option the page offers that holds what the person decided.
            case holds = "the one that holds"
            /// The earliest of the times that hold what the person decided.
            case earliestHolding = "earliest that holds"
            /// The earliest time that fits the grants, with nothing decided to check it against.
            case earliest
        }
    }

    /// What the site's records make of a group, in a run whose ask keeps the pick for the person.
    public enum Listing: Sendable, Equatable {
        /// The site's items, each once, and the person has picked none yet.
        case items
        /// The site's items once the person has picked one: its place here, or nil when it isn't here.
        case picked(Int?)
        /// Anything else the records type: a form's answers, times, services.
        case typed
    }

    /// What Threshold's check of a page's offered options against the person's decided facts
    /// found (milestone 9, C3; the planner, 2026-12-17), on its side of the outline, where the
    /// page's real values are: the options its records type, each checked with the rule.
    public enum Offered: Sendable, Equatable {
        /// Nothing decided compares with these options, or the site's records don't type them.
        case unchecked
        /// Exactly one holds: Threshold marks it chosen.
        case one(Int)
        /// Several hold, by place: C3's choice path decides among them.
        case several([Int])
        /// None holds every decided fact, and code ruled out the rest; these, by place, were
        /// ruled out by nothing code decided (the judgment of meaning, or a value code can't
        /// compare): C3's choice path decides among them, unchecked, as it would among all.
        case narrowed([Int])
        /// None holds: the run stops, naming the decided fact by its label and relation, never
        /// a value.
        case none(String)
    }

    /// A free field's value as its decider gives it (milestone 9, C3): the words to fill, or a
    /// bounded count's options, which go down the choice path as a page's own options would.
    public enum FreeValue: Sendable, Equatable {
        case fill(String)
        case choose([String])
        /// A limit, "at most" or "at least" one number (milestone 9, B3; the planner, 2026-12-23): its
        /// own number is filled, as nobody gave any other; where the field doesn't take it, the
        /// counts the field does take within it are the person's to pick from.
        case limit(Limit)
    }

    /// "At most" or "at least" one number, in a number field or a group of counts.
    public struct Limit: Sendable, Equatable {
        /// The most numbers the person is offered: what one ask to the phone holds.
        public static let offered = 12
        public var number: Decimal
        /// At most the number; at least it when false.
        public var atMost: Bool
        /// The digits after the point a field takes it with: an amount's, none for a count.
        public var digits: Int
        /// The decided fact's label and relation, for a stop's words.
        public var named: String

        public init(number: Decimal, atMost: Bool, digits: Int = 0, named: String) {
            self.number = number
            self.atMost = atMost
            self.digits = digits
            self.named = named
        }

        /// A number as the field takes it, with no symbol: "4", "60.00".
        public func written(_ number: Decimal) -> String {
            let format = NumberFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.numberStyle = .decimal
            format.usesGroupingSeparator = false
            format.minimumFractionDigits = digits
            format.maximumFractionDigits = max(digits, -number.exponent)
            return format.string(from: number as NSDecimalNumber) ?? "\(number)"
        }

        public func holds(_ other: Decimal) -> Bool { atMost ? other <= number : other >= number }

        /// Of `numbers`, those within the limit, the nearest it when there are more than one ask
        /// holds, in order.
        public func nearest(_ numbers: [Decimal]) -> [Decimal] {
            let within = numbers.filter { $0 > 0 && holds($0) }.sorted()
            return Array(atMost ? within.suffix(Self.offered) : within.prefix(Self.offered))
        }

        /// The numbers within the limit a field taking `taken` takes, the nearest it, in order.
        public func others(_ taken: NumbersTaken) -> [Decimal] {
            let step = taken.step ?? 1
            let end = atMost ? min(number, taken.most ?? number) : max(number, taken.least ?? number)
            var steps = (end - taken.base) / step
            var first = Decimal()
            NSDecimalRound(&first, &steps, 0, atMost ? .down : .up)
            let start = taken.base + first * step
            let inward = atMost ? -step : step
            return nearest((0..<Self.offered).map { start + Decimal($0) * inward }.filter { taken.contains($0) })
        }
    }

    /// The account's sign-in for the site's own page, released by the sign-in's Face ID: the
    /// values of the fields asked for, which the handler puts into the room's page and nowhere else.
    public struct Credential: Sendable {
        public var values: [AutofillField: String]

        public init(_ values: [AutofillField: String]) {
            self.values = values
        }

        public init(username: String, password: String, code: String? = nil) {
            values = [.username: username, .currentPassword: password]
            if let code { values[.oneTimeCode] = code }
        }
    }

    /// Who decides each firing, set by the run: nil, a handler with no decider stops the run
    /// when its structure appears.
    public struct Deciders {
        /// The site's sign-in for the fields its page asks for, after Face ID; nil: declined.
        public var credential: (@MainActor (_ origin: String, _ fields: Set<AutofillField>) async throws -> Credential?)?
        /// A choice's, a time's or a count's option; nil: no pick.
        public var pick: (@MainActor (Choice) async throws -> Pick?)?
        /// A free date, time, count or amount field's value, given its label as the page writes
        /// it, on Threshold's side; nil: none.
        public var value: (@MainActor (Kind, OutlineFieldKind, String) async throws -> FreeValue?)?
        /// Set where the person decided a limit (milestone 9, B3; the planner, 2026-12-23): the limit
        /// for a number field the agent can read, or for a group of counts, by its label. One it
        /// gives none for is as in any run; without it the agent, or the local layer, would give a
        /// number nobody did. A field the agent can't read has its limit from `value`.
        public var limit: (@MainActor (Kind, OutlineFieldKind, String) async throws -> Limit?)?
        /// Told once of each limit's own number filled in a field or chosen in a group, as the page
        /// has it: only here is it known that the page takes it. A pick of the person's is `pick`'s.
        public var limited: (@MainActor (Kind, String) -> Void)?
        /// The check of a group's offered options against the person's decided facts, before
        /// any pick (milestone 9, C3); nil: none, as before.
        public var offered: (@MainActor (Choice) async throws -> Offered)?
        /// Set in a run whose ask keeps the pick for the person (milestone 9, C3; the planner,
        /// 2026-12-22): what the site's records make of a group. Then the site's items are one
        /// choice, however the page lays them out, and `pick` asks the person about every group
        /// left open. Set too on a site that lists advisories, whose items are the person's to pick
        /// (`asksTheRest` false). Nil in every other run, which finds and decides what it did before.
        public var listing: (@MainActor (Choice) -> Listing?)?
        /// With `listing`: whether the person is asked about the other groups left open too (their
        /// ask keeps the pick), or about the site's items alone (milestone 9).
        public var asksTheRest = true
        /// Told once of each field the handoff fills after the release's Face ID: a note, an
        /// attachment, or a detail with its autocomplete token (milestone 8, C6). Its kind alone:
        /// nothing is decided on the outline.
        public var handedOff: (@MainActor (Kind, AutofillField?) -> Void)?

        public init(credential: (@MainActor (String, Set<AutofillField>) async throws -> Credential?)? = nil, pick: (@MainActor (Choice) async throws -> Pick?)? = nil,
                    value: (@MainActor (Kind, OutlineFieldKind, String) async throws -> FreeValue?)? = nil, offered: (@MainActor (Choice) async throws -> Offered)? = nil,
                    listing: (@MainActor (Choice) -> Listing?)? = nil,
                    handedOff: (@MainActor (Kind, AutofillField?) -> Void)? = nil) {
            self.credential = credential
            self.pick = pick
            self.value = value
            self.offered = offered
            self.listing = listing
            self.handedOff = handedOff
        }
    }

    public let list: WordList
    /// The origin of the site's entry in the vault's sign-ins compartment, or nil: no sign-in.
    public let signInOrigin: String?
    public var deciders: Deciders
    public private(set) var fired: [Firing] = []
    /// Each restatement chipped, once an element of a page.
    public private(set) var restated: [Restatement] = []
    /// The values Threshold chose and checked against what the person decided, earlier in the
    /// run: an element outside every handler that states one of them, typed, is chipped as chosen.
    private var checkedValues: Set<Stated> = []
    private var restatedKeys: Set<String> = []
    private var pages = 0
    private var lastPath: String?
    /// The paths of the pages the run has been on: a lone link to one is never marked.
    private var visited: Set<String> = []
    /// What's been decided, by page, kind and first element, so a page read again isn't asked
    /// again: an option's index, or a field filled.
    private var decided: [String: Pick] = [:]
    /// The groups the agent can read that the offered options' check left to it, by the same
    /// key, so a page read again isn't checked again.
    private var leftToAgent: Set<String> = []
    /// The menus left to the agent where the person keeps the pick, once a page: several links in
    /// one group, each of listed words alone, that no record of the site's names. The report counts
    /// them and gives those words, so a choice that only looks like a menu shows.
    public private(set) var menusLeft: [[String]] = []

    public init(list: WordList, signInOrigin: String?, deciders: Deciders) {
        self.list = list
        self.signInOrigin = signInOrigin
        self.deciders = deciders
    }

    // MARK: - Finding

    /// The tokens of the personal details the filler fills in the handoff: the fill sets'
    /// fields, never a sign-in's.
    static let signInFields: Set<AutofillField> = [.username, .currentPassword, .newPassword, .oneTimeCode]

    static func field(_ structure: PageStructure) -> AutofillField? {
        structure.autocomplete.last.flatMap(AutofillField.init(rawValue:))
    }

    /// Which of the sign-in's values a sign-in field takes: its own token, or by its control.
    static func signInField(_ structure: PageStructure) -> AutofillField {
        switch field(structure) {
        case .oneTimeCode?: .oneTimeCode
        case .currentPassword?: .currentPassword
        default: structure.control == "password" ? .currentPassword : .username
        }
    }

    /// Whether the agent can read it: a label of listed words only.
    func readable(_ text: String) -> Bool {
        let tokens = list.tokens(text)
        return !tokens.isEmpty && !tokens.contains(.unlisted)
    }

    /// Each handler's structure on the page, each element in one at most, or the stop that ends
    /// the run. Pure: the tests drive it with pages and mutations of them.
    public func find(_ page: PageRead) throws -> [Found] {
        let elements = page.elements
        var found: [Found] = []
        var taken = Set<Int>()
        func take(_ kind: Kind, _ indices: [Int], options: [Int] = [], readable: Bool = false) {
            found.append(Found(kind: kind, elements: indices, options: options, readable: readable))
            taken.formUnion(indices)
            taken.formUnion(options)
        }
        let fields = elements.indices.filter { if case .field = elements[$0].kind { true } else { false } }

        // The sign-in: a password field with a username field and nothing else, in one form, on
        // the sign-in's own origin; or a lone one-time code there.
        for index in fields where elements[index].structure.control == "password" {
            let structure = elements[index].structure
            if structure.autocomplete.contains(AutofillField.newPassword.rawValue) { throw Stop(description: "a new-password field") }
            guard let signInOrigin, page.origin == signInOrigin else { throw Stop(description: "a password field off the sign-in's own page") }
            let others = fields.filter { $0 != index && elements[$0].structure.form == structure.form }
            let usernames = others.filter { [.username, .email].contains(Self.field(elements[$0].structure)) }
            guard structure.form != nil, usernames.count == 1, others.count == 1 else { throw Stop(description: "a password field beside other fields") }
            take(.signIn, usernames + [index])
        }
        if let signInOrigin, page.origin == signInOrigin {
            for index in fields where !taken.contains(index) && Self.field(elements[index].structure) == .oneTimeCode {
                let form = elements[index].structure.form
                if form != nil, fields.filter({ $0 != index && elements[$0].structure.form == form }).isEmpty { take(.signIn, [index]) }
            }
        }

        // Words the site needs from the person, an attachment and their details: decided in the
        // handoff, after the release's Face ID.
        for index in fields where !taken.contains(index) {
            let structure = elements[index].structure
            if structure.control == "textarea" { take(.note, [index]) }
            else if structure.control == "file" || elements[index].kind == .field(.file) { take(.attachment, [index]) }
            else if let field = Self.field(structure), !Self.signInFields.contains(field) {
                // A menu of the person's details takes its options with it: the handoff fills it
                // from the release, so they're no one's choice (milestone 9, C3: a country menu's
                // options, none of their words on the list, read as a choice no one could make
                // and stopped three sites' runs).
                let options = structure.control == "select" && structure.group != nil
                    ? elements.indices.filter { $0 != index && elements[$0].structure.group == structure.group } : []
                take(.details, [index], options: options)
            }
        }

        // A date or time field, then the choices: a select, a radio group or a list of links or
        // buttons. A group whose options all state a date or time is a time's; one whose options
        // are all whole numbers is a count's; one with an option the agent can't read is a
        // choice's. A group the agent can read is the agent's.
        for index in fields where !taken.contains(index) {
            switch elements[index].kind {
            case .field(.date), .field(.time): take(.dateAndTime, [index])
            default:
                if [.date, .time, .dateAndTime].contains(elements[index].hint) { take(.dateAndTime, [index]) }
            }
        }
        // The person keeps the pick: the links the site's records name as its items are one choice,
        // however the page lays them out, each item once. One alone is the way back to it, and the
        // agent's, when it's the one the person picked, or when the page offers times: they're
        // that item's.
        if let listing = deciders.listing {
            func made(_ index: Int) -> Listing? { listing(Self.choice(Found(kind: .choice, elements: [], options: [index]), on: page)) }
            func isItem(_ index: Int) -> Bool {
                switch made(index) {
                case .items?, .picked?: true
                case .typed?, nil: false
                }
            }
            func isWayBack(_ index: Int) -> Bool {
                made(index) == .picked(0) || elements.contains { $0.structure.when != nil }
            }
            let links = elements.indices.filter {
                !taken.contains($0) && elements[$0].kind == .link && elements[$0].structure.target != nil && elements[$0].structure.group == nil && isItem($0)
            }
            var seen = Set<String>()
            let items = links.filter { seen.insert(elements[$0].structure.target!).inserted }
            if items.count > 1 || items.contains(where: { !isWayBack($0) }) { take(.choice, links.filter { !items.contains($0) }, options: items) }
        }
        let groups = Dictionary(grouping: elements.indices.filter { !taken.contains($0) && elements[$0].structure.group != nil }) { elements[$0].structure.group! }
        for group in groups.keys.sorted() {
            let members = groups[group]!
            let options = members.filter { elements[$0].kind == .option || elements[$0].kind == .link || elements[$0].kind == .button }
            let holder = members.filter { !options.contains($0) }
            guard options.count >= 2 else { continue }
            if options.allSatisfy({ elements[$0].structure.when != nil }) {
                take(.dateAndTime, holder, options: options)
            } else if options.allSatisfy({ Int(elements[$0].text.trimmingCharacters(in: .whitespaces)) != nil }) {
                take(.count, holder, options: options)
            } else if !options.allSatisfy({ readable(elements[$0].text) }) {
                take(.choice, holder, options: options)
            } else if deciders.offered != nil || deciders.listing != nil {
                // The agent can read them, and the check may still tell the one the person
                // decided (milestone 9, C3: a provider by its name), or the person keeps the pick,
                // whether or not the run decided any facts to check.
                take(.choice, holder, options: options, readable: true)
            }
        }
        // A lone link, in no group or alone in its own (milestone 9, C3; the planner's (i),
        // 2026-12-17): the check may prove it as a group of one, so it's found only with the check.
        if deciders.offered != nil {
            for index in elements.indices where !taken.contains(index) && elements[index].kind == .link && elements[index].structure.target != nil {
                found.append(Found(kind: .choice, elements: [], options: [index], readable: true, lone: true))
                taken.insert(index)
            }
        }
        // A number field the agent can't read is a count's; one it can read is looked at only
        // where a limit was decided (`Deciders.limit`).
        for index in fields where !taken.contains(index) && elements[index].kind == .field(.number) {
            let read = readable(elements[index].text)
            if !read || deciders.limit != nil { take(.count, [index], readable: read) }
        }

        // Fail closed: a required field the agent can't read, that no handler fills.
        let unfilled = fields.filter { !taken.contains($0) && elements[$0].structure.required && !readable(elements[$0].text) }
        if !unfilled.isEmpty {
            throw Stop(description: "outlineUnfilled: \(unfilled.count) required field\(unfilled.count == 1 ? "" : "s") the agent can't read and no handler fills")
        }
        return found
    }

    // MARK: - Running

    /// The pick among `places` alone, by `pick`, as a place in the whole choice (milestone 9,
    /// C3: the options that hold what was decided, when several do); the whole choice when every
    /// option is among them.
    public static func pick(among places: [Int], of choice: Choice, narrowed byChooser: Bool = false,
                     by pick: (@MainActor (Choice) async throws -> Pick?)?) async throws -> Pick? {
        guard let pick else { return nil }
        guard places.count < choice.options.count else {
            var all = choice
            all.narrowed = byChooser
            all.beside = []
            return try await pick(all)
        }
        let narrowed = Choice(kind: choice.kind, options: places.map { choice.options[$0] }, whens: places.map { choice.whens[$0] }, heading: choice.heading,
                              targets: places.map { choice.targets[$0] }, narrowed: byChooser, preset: choice.preset.flatMap { places.firstIndex(of: $0) },
                              required: choice.required)
        guard let made = try await pick(narrowed), places.indices.contains(made.index) else { return nil }
        return Pick(index: places[made.index], by: made.by, rule: made.rule, source: made.source)
    }

    /// A group of options as the page writes it, its question the choice's own when the page
    /// writes one (a legend: "How many"), else the heading above it.
    static func choice(_ item: Found, on page: PageRead) -> Choice {
        Choice(kind: item.kind, options: item.options.map { page.elements[$0].text }, whens: item.options.map { page.elements[$0].structure.when },
               heading: page.elements[item.options[0]].structure.legend ?? heading(above: item.options[0], in: page),
               targets: item.options.map { page.elements[$0].structure.target })
    }

    /// Finds each handler's structure on the page, has it decided and applied on the real page,
    /// and returns the page read again with the handlers' marks, for the builder.
    public func run(on page: PageRead, site: any OutlineSite) async throws -> PageRead {
        if page.path != lastPath { (pages, lastPath) = (pages + 1, page.path) }
        visited.insert(page.path)
        let found = try find(page)
        guard !found.isEmpty || !checkedValues.isEmpty else { return page }
        var changed = false
        var signedIn = false
        var marks: [Int: PageElement.Handling] = [:]
        var lone: [(key: String, item: Found)] = []
        for item in found {
            let key = "\(page.path)#\(item.kind.rawValue)#\((item.elements + item.options).min() ?? 0)"
            if item.lone {
                lone.append((key, item))
                continue
            }
            switch item.kind {
            case .note, .attachment, .details:
                for index in item.elements + item.options { marks[index] = .filledByThreshold }
                if decided[key] == nil {
                    log(item, by: .handoff, .afterRelease)
                    decided[key] = Pick(index: 0, by: .handoff)
                    deciders.handedOff?(item.kind, item.kind == .details ? item.elements.first.flatMap { Self.field(page.elements[$0].structure) } : nil)
                }
            case .signIn:
                for index in item.elements { marks[index] = .filledByThreshold }
                guard decided[key] == nil else { continue }
                let asked = item.elements.map { Self.signInField(page.elements[$0].structure) }
                guard let credential = try await deciders.credential?(page.origin, Set(asked)) else { throw Stop(description: "the sign-in was declined") }
                for (index, field) in zip(item.elements, asked) {
                    guard let value = credential.values[field] else { throw Stop(description: "the sign-in released no \(field.rawValue)") }
                    try await site.focus(index)
                    try await site.insert(value)
                }
                // Threshold signs in itself, before the agent's first step (DESIGN-Outline 8.1):
                // Return in the last field filled submits the form, and no agent is asked to.
                try await site.press(.returnKey)
                signedIn = true
                decided[key] = Pick(index: 0, by: .person)
                log(item, by: .person, .signIn)
            case .choice, .dateAndTime, .count:
                if item.options.isEmpty {
                    // A free field: a value of its kind.
                    guard let index = item.elements.first, case .field(let field) = page.elements[index].kind, !leftToAgent.contains(key) else { continue }
                    marks[index] = decided[key]?.by == .site ? .handledElsewhere : .filledByThreshold
                    guard decided[key] == nil else { continue }
                    // The field's label as the page writes it, on Threshold's side (milestone 9,
                    // C3): what its value is decided against.
                    let label = page.elements[index].text
                    let words: String
                    let by: Decider
                    let value: FreeValue?
                    if item.readable {
                        value = try await deciders.limit?(item.kind, field, label).map(FreeValue.limit)
                    } else {
                        value = try await deciders.value?(item.kind, field, label)
                    }
                    if item.readable, value == nil {
                        leftToAgent.insert(key)
                        marks[index] = nil
                        continue
                    }
                    switch value {
                    case .fill(let made)?:
                        (words, by) = (made, .localLayer)
                    case .choose(let options)?:
                        // A bounded count: its options down the choice path, as a page's own would.
                        guard let made = try await deciders.pick?(Choice(kind: .count, options: options, whens: options.map { _ in nil }, heading: label)),
                              options.indices.contains(made.index) else {
                            throw Stop(description: "nothing picked a count the agent can't fill")
                        }
                        (words, by) = (options[made.index], made.by)
                    case .limit(let limit)?:
                        // The limit's own number, the only one given; where the page says its field
                        // doesn't take it, another is the person's to pick, never the local layer's.
                        if let taken = page.elements[index].structure.takes, !taken.contains(limit.number) {
                            (words, by) = (limit.written(try await other(limit.others(taken), than: limit, heading: label)), .person)
                        } else {
                            (words, by) = (limit.written(limit.number), .localLayer)
                            deciders.limited?(item.kind, words)
                        }
                    case nil:
                        // Nothing decided pairs with it (milestone 9, C3): a value the site set
                        // stays, and an optional field is left empty; a required empty one stops.
                        var set = false
                        if case .text(let words) = page.elements[index].value { set = !words.trimmingCharacters(in: .whitespaces).isEmpty }
                        guard set || !page.elements[index].structure.required else {
                            throw Stop(description: "nothing decided a \(item.kind == .count ? "count" : "date or time") the agent can't fill")
                        }
                        marks[index] = .handledElsewhere
                        decided[key] = Pick(index: 0, by: .site)
                        log(item, by: .site, .draft)
                        continue
                    }
                    try await site.focus(index)
                    try await site.insert(words)
                    changed = true
                    decided[key] = Pick(index: 0, by: by)
                    log(item, by: by, .draft)
                    continue
                }
                let pick: Pick
                if let earlier = decided[key] {
                    pick = earlier
                } else if leftToAgent.contains(key) {
                    continue
                } else {
                    var choice = Self.choice(item, on: page)
                    choice.beside = found.filter { $0 != item && !$0.lone && !$0.options.isEmpty && [.choice, .dateAndTime, .count].contains($0.kind) }
                        .map { Self.choice($0, on: page) }
                    // Threshold's check of the offered options against what the person decided
                    // (milestone 9, C3): one that holds is chosen; several go to the pick alone;
                    // none stops. A group the agent can read stays the agent's unless one holds.
                    // Where the person keeps the pick, the site's items are theirs even when one
                    // is left, and they're asked once: the item they picked is chosen wherever the
                    // site lists its items again, and no other.
                    let listing = deciders.listing?(choice)
                    if case .picked(let place)? = listing {
                        decided[key] = Pick(index: place ?? -1, by: .person)
                        log(item, by: .person, .draft)
                        for (at, index) in item.options.enumerated() { marks[index] = at == place ? .chosenByYou : .handledElsewhere }
                        for index in item.elements { marks[index] = .handledElsewhere }
                        continue
                    }
                    var places = Array(choice.options.indices)
                    var checked: Pick?
                    var held = false
                    var byChooser = false
                    switch try await deciders.offered?(choice) ?? .unchecked {
                    case .one(let place) where choice.options.indices.contains(place):
                        if listing == .items { (places, held) = ([place], true) } else { checked = Pick(index: place, by: .code, rule: .holds) }
                    case .several(let holding):
                        places = holding.filter { choice.options.indices.contains($0) }
                        held = true
                    case .narrowed(let left):
                        places = left.filter { choice.options.indices.contains($0) }
                        byChooser = true
                    case .none(let fact):
                        throw Stop(description: "no option the page offers holds what the person decided: \(fact)")
                    case .one:
                        break
                    case .unchecked:
                        // Nothing decided pairs with it (milestone 9, C3): a form's control keeps
                        // what the site set, or an optional one is left as it is, once nothing
                        // picks it from the ask; links and buttons need a pick to go on.
                        if item.options.allSatisfy({ page.elements[$0].kind == .option }) {
                            choice.preset = item.options.firstIndex { page.elements[$0].value == .selected(true) }
                            choice.required = (item.elements + item.options).contains { page.elements[$0].structure.required }
                        }
                    }
                    // A limit's own number (milestone 9, B3), where a group of counts has it, else
                    // the person's pick of those within it. Where they keep the pick, they're asked
                    // about the whole group.
                    if checked == nil, item.kind == .count, deciders.listing == nil || !deciders.asksTheRest,
                       let limit = try await deciders.limit?(.count, .number, choice.heading) {
                        let numbers = choice.options.map { Decimal(string: $0.trimmingCharacters(in: .whitespaces), locale: Locale(identifier: "en_US_POSIX")) }
                        if let place = numbers.firstIndex(of: limit.number) {
                            checked = Pick(index: place, by: .localLayer)
                            deciders.limited?(item.kind, choice.options[place])
                        } else {
                            let within = limit.nearest(numbers.compactMap(\.self))
                            let made = try await other(within, than: limit, heading: choice.heading)
                            checked = numbers.firstIndex(of: made).map { Pick(index: $0, by: .person) }
                        }
                    }
                    // A group the agent can read is the person's too where they keep the pick: a
                    // control's options, or links the site's records type, never a menu's.
                    // Where only the items are theirs, any other group is as in every run.
                    let asksTheRest = deciders.listing != nil && deciders.asksTheRest
                    let asksThem = listing == .items || (asksTheRest && (listing != nil || item.options.allSatisfy { page.elements[$0].kind == .option }))
                    if item.readable, checked == nil, !asksThem {
                        leftToAgent.insert(key)
                        if asksTheRest { menusLeft.append(choice.options.map { $0.trimmingCharacters(in: .whitespaces) }) }
                        continue
                    }
                    if checked == nil, places.isEmpty {
                        throw Stop(description: "no option the page offers holds what the person decided")
                    }
                    var found = checked
                    if found == nil {
                        found = try await Self.pick(among: places, of: choice, narrowed: byChooser, by: deciders.pick)
                        // The earliest of those that hold, when several do.
                        if held, found?.rule == .earliest { found?.rule = .earliestHolding }
                    }
                    if found == nil, choice.keepsThePage {
                        // Nothing decided it and nothing picked it: the site's option stays, or
                        // an optional control is left, with nothing clicked.
                        let kept = Pick(index: choice.preset ?? -1, by: .site)
                        decided[key] = kept
                        log(item, by: .site, .draft)
                        for (place, index) in item.options.enumerated() { marks[index] = place == kept.index ? .chosenByThreshold : .handledElsewhere }
                        for index in item.elements { marks[index] = .handledElsewhere }
                        continue
                    }
                    guard let made = found, item.options.indices.contains(made.index) else {
                        throw Stop(description: "nothing picked a \(item.kind == .choice ? "choice" : item.kind == .count ? "count" : "time") the agent can't read")
                    }
                    pick = made
                    decided[key] = made
                    log(item, by: made.by, rule: made.rule, .draft)
                    // Chosen and checked: the check found it holds what the person decided.
                    if checked != nil || held, let value = choice.whens[made.index].flatMap(Stated.init) { checkedValues.insert(value) }
                    // A select's option or a radio is chosen here; a link or button is the
                    // agent's to follow, marked.
                    let chosen = item.options[made.index]
                    if page.elements[chosen].kind == .option {
                        try await site.click(chosen)
                        changed = true
                    }
                }
                for (place, index) in item.options.enumerated() {
                    marks[index] = place == pick.index ? (pick.by == .person ? .chosenByYou : .chosenByThreshold) : .handledElsewhere
                }
                for index in item.elements { marks[index] = .handledElsewhere }
            }
        }
        try await markLone(lone, on: page, marks: &marks)
        // Signed in, the site goes on to its next page: its handlers run there, and it's what
        // the agent first sees. The same page back (a refused sign-in) isn't asked again.
        if signedIn {
            _ = try await site.settle()
            return try await run(on: try await site.read(), site: site)
        }
        // A restatement (milestone 9, C3): an element outside every handler, not a control, whose
        // stated value is one Threshold chose and checked, typed, gets the same chip. A time's own
        // page restating the time chosen on the list before it is chosen there too. Nothing else:
        // no word, no kind, no near match.
        let handled = Set(found.flatMap { $0.elements + $0.options })
        for (index, element) in page.elements.enumerated() where !handled.contains(index) && marks[index] == nil && !Self.isControl(element.kind) {
            guard let value = Stated.of(element), checkedValues.contains(value) else { continue }
            marks[index] = .chosenByThreshold
            if restatedKeys.insert("\(page.path)#\(index)").inserted { restated.append(Restatement(value: value.shape, page: pages)) }
        }
        var marked = page
        if changed {
            _ = try await site.settle()
            let again = try await site.read()
            // The page must be the same one, with its elements where they were, for the marks.
            guard again.origin == page.origin, again.path == page.path, again.elements.count == page.elements.count else {
                throw Stop(description: "the page changed under a handler")
            }
            marked = again
        }
        for (index, mark) in marks where marked.elements.indices.contains(index) { marked.elements[index].handled = mark }
        return marked
    }

    /// The person's pick of `numbers`, those a site takes within a limit whose own number it doesn't
    /// (milestone 9, B3). Theirs alone: with none to offer, or none picked, the run stops.
    private func other(_ numbers: [Decimal], than limit: Limit, heading: String) async throws -> Decimal {
        guard !numbers.isEmpty else { throw Stop(description: "the site doesn't take the number of the decided \(limit.named), nor any within it") }
        let options = numbers.map { limit.written($0) }
        guard let made = try await deciders.pick?(Choice(kind: .count, options: options, whens: options.map { _ in nil }, heading: heading, forPerson: true)),
              made.by == .person, numbers.indices.contains(made.index) else {
            throw Stop(description: "the site doesn't take the number of the decided \(limit.named), and the person picked no other")
        }
        return numbers[made.index]
    }

    /// Lone links (milestone 9, C3; the planner's (i), 2026-12-17): each a group of one for the
    /// offered options' check, when it leads to a page the run hasn't been on, so never back the
    /// way it came (a list's link back to its item, a time's link to other times). Marked chosen
    /// only when code proves it, it's the page's only one proven, and nothing else on the page is
    /// chosen to go on. Anything else leaves it as it was, the agent's: never a stop, never the
    /// chooser, and no other link marked.
    private func markLone(_ lone: [(key: String, item: Found)], on page: PageRead, marks: inout [Int: PageElement.Handling]) async throws {
        guard !lone.isEmpty else { return }
        let goingOn = marks.contains { index, mark in
            Self.isChosen(mark) && (page.elements[index].kind == .link || page.elements[index].kind == .button)
        }
        guard !goingOn else { return }
        var proven: [(key: String, item: Found)] = []
        for (key, item) in lone where decided[key] == nil && !leftToAgent.contains(key) {
            let index = item.options[0]
            let element = page.elements[index]
            guard let target = element.structure.target, !visited.contains(Self.path(target, on: page)) else { continue }
            let choice = Choice(kind: .choice, options: [element.text], whens: [element.structure.when], heading: Self.heading(above: index, in: page), targets: [target])
            if case .one(0)? = try await deciders.offered?(choice) { proven.append((key, item)) } else { leftToAgent.insert(key) }
        }
        if proven.count == 1 {
            decided[proven[0].key] = Pick(index: 0, by: .code, rule: .holds)
            log(proven[0].item, by: .code, rule: .holds, .draft)
        } else {
            for (key, _) in proven { leftToAgent.insert(key) }
        }
        for (key, item) in lone where decided[key] != nil { marks[item.options[0]] = .chosenByThreshold }
    }

    static func isChosen(_ mark: PageElement.Handling) -> Bool {
        mark == .chosenByThreshold || mark == .chosenByYou
    }

    /// A link's target as a path on the page's own site: what tells a page the run has been on.
    static func path(_ target: String, on page: PageRead) -> String {
        guard let base = URL(string: page.origin + page.path), let url = URL(string: target, relativeTo: base) else { return target }
        return url.path.isEmpty ? "/" : url.path
    }

    private func log(_ item: Found, by: Decider, rule: Pick.Rule? = nil, _ disclosure: Disclosure) {
        fired.append(Firing(kind: item.kind, elements: item.elements.count + item.options.count, decidedBy: by, disclosure: disclosure, rule: rule))
    }

    /// A control the agent acts on: a restatement's chip never lands on one, so it never names a
    /// link or button to follow.
    static func isControl(_ kind: OutlineKind) -> Bool {
        switch kind {
        case .button, .link, .field, .checkbox, .option: true
        case .heading, .text, .listItem, .row, .cell, .padding: false
        }
    }

    /// The nearest heading before the element: the choice's question, on Threshold's side.
    static func heading(above index: Int, in page: PageRead) -> String {
        page.elements[..<index].last { if case .heading = $0.kind { true } else { false } }?.text ?? ""
    }
}
