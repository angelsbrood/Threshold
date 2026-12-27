import Fields
import Foundation
import Outline

/// The handlers (DESIGN-Outline, section 6; milestone 8, C3): after every step, before the
/// outline is rebuilt, each one looks for its structure on the real page in Threshold's room. None
/// is triggered by a model, and none by the page's words alone. They make the outline useful; its
/// safety doesn't depend on them, but for failing closed: a required field the agent can't read
/// that no handler fills, a password field anywhere but the sign-in's own page, a sign-in form that
/// isn't certain to be posted, or a decision declined, ends the run.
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

    /// One thing Threshold's own hand entered on a page, for row 18 (milestone 9, the mask; the planner,
    /// 2026-12-25): where it goes when it's sent, what's sent, who decided it, and when. In memory alone: it can't be
    /// written to a file, and a report says how many and the site's labels.
    public struct Entry: Sendable, Equatable {
        public enum Place: Sendable, Hashable {
            /// A field, by its form's address and its own name.
            case field(form: String, name: String)
            /// The same, of a form that asks by its address.
            case query(form: String, name: String)
            /// A link marked for the agent to follow: its value is the address, path and query.
            case link
        }

        public var place: Place
        public var value: String
        /// The words the page showed for it, where a site sends a code for an option or leads by one.
        public var shown: String
        public var by: Decider
        public var at: Date
        /// What let it in, where it went in a form that was held (milestone 9, stepping in); nil on an outline.
        public var way: String?

        public init(place: Place, value: String, shown: String? = nil, by: Decider, at: Date, way: String? = nil) {
            self.place = place
            self.value = value
            self.shown = shown ?? value
            self.by = by
            self.at = at
            self.way = way
        }
    }

    /// What a page calls an option whose form sends something else for it, such as "2" for "Layout", by its field's own name
    /// (milestone 9, the mask): so row 18 reads the words of one the agent picks. In memory alone, as an entry is.
    public struct Code: Sendable, Hashable {
        public var field: String
        public var value: String
        public var words: String

        public init(field: String, value: String, words: String) {
            (self.field, self.value, self.words) = (field, value, words)
        }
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
        /// What the page requires and nothing decided gives: a number (`count`), or a date or a time
        /// (`dateAndTime`), so the card can say which (the planner, 2026-12-23). Nil otherwise.
        public var missing: Kind?
        /// Whether every option the page offers was ruled out by what the person decided.
        public var nothingFits: Bool

        public init(description: String, missing: Kind? = nil, nothingFits: Bool = false) {
            self.description = description
            self.missing = missing
            self.nothingFits = nothingFits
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
        /// The options Threshold's check found to fit what the person decided, by place, by code or by
        /// meaning, where it settled on none (the planner, 2026-12-23): of more options than one ask
        /// holds, they come first. No pick reads it.
        public var fits: [Int] = []
        /// The choice these are some of, and which of its options they are, where code left the others out: for whoever judges a pick
        /// among them (`SecondYes`, which no option left out passes). No pick reads it. None or one.
        public var whole: [Whole] = []

        public struct Whole: Sendable, Equatable {
            public var choice: Choice
            public var places: [Int]
        }

        public init(kind: Kind, options: [String], whens: [String?], heading: String, targets: [String?]? = nil, narrowed: Bool = false,
                    preset: Int? = nil, required: Bool = true, beside: [Choice] = []) {
            self.kind = kind
            self.options = options
            self.whens = whens
            self.heading = heading
            self.targets = targets ?? options.map { _ in nil }
            self.narrowed = narrowed
            self.preset = preset
            self.required = required
            self.beside = beside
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
            /// The first of the site's times the person's iPhone found them free for (milestone 9).
            case firstFree = "first free"
        }
    }

    /// What the person's iPhone made of a page's times, in a run whose person asked for one they're
    /// free for (milestone 9; the person, 2026-12-24), each by its place.
    public enum Free: Sendable, Equatable {
        /// The first they're free for, which is chosen.
        case first(Int)
        /// These weren't ruled out, and which of them is the person's to pick: they keep the pick, or
        /// the iPhone can't be asked, or not again. Empty: all were, and they pick among them all.
        case among([Int])
        /// None of them: the site's other times come next, and once there are none the person picks
        /// among `orElse`, or among them all when it's empty.
        case none(orElse: [Int])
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
        /// `fits` are those of them that hold every decided fact, by code or by meaning.
        case narrowed([Int], fits: [Int] = [])
        /// None holds: the run stops, or goes on to the site's other times, naming the decided fact
        /// by its label and relation, never a value.
        case none(String)
    }

    /// A free field's value as its decider gives it (milestone 9, C3): the words to fill, or a
    /// bounded count's options, which go down the choice path as a page's own options would.
    public enum FreeValue: Sendable, Equatable {
        case fill(String)
        case choose([String])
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
    /// A question of a page's that what an agent's brief says doesn't settle (`Deciders.beyond`), for the run's record: how the page
    /// asks it, never a word of it.
    public struct Unsettled: Codable, Sendable, Equatable {
        public var kind: Kind
        /// Whether the page needs an answer, and whether the site had set one.
        public var required: Bool
        public var preset: Bool
        /// Whether the agent could have read every option.
        public var readable: Bool
        /// Whether it's which of the site's items, where the person picks.
        public var items = false

        /// "choice, required, preset", for a report.
        public var said: String { ([kind.rawValue] + [(required, "required"), (preset, "preset"), (readable, "readable"), (items, "items")].filter(\.0).map(\.1)).joined(separator: ", ") }
    }

    /// A question of a page's that was handed on alone (`Deciders.settles`), as it was answered.
    public struct Answered: Sendable, Equatable {
        /// The question with its options; a box's one option is what goes in it.
        public var choice: Choice
        public var pick: Pick
        /// Whether it says something in a form, where the rest is which of the site's own things to open.
        public var isInAForm: Bool

        public init(choice: Choice, pick: Pick, isInAForm: Bool) { (self.choice, self.pick, self.isInAForm) = (choice, pick, isInAForm) }
    }

    public struct Deciders {
        /// The site's sign-in for the fields its page asks for, after Face ID; nil: declined.
        public var credential: (@MainActor (_ origin: String, _ fields: Set<AutofillField>) async throws -> Credential?)?
        /// Told when the page a sign-in led to is anything but one box for the password, and whenever
        /// the handlers are done with a page or stop: what was released with the name waits for that
        /// box alone (milestone 9).
        public var asksNoPassword: (@MainActor () -> Void)?
        /// A choice's, a time's or a count's option; nil: no pick.
        public var pick: (@MainActor (Choice) async throws -> Pick?)?
        /// Asks the person which of all the site has there, where code left one option alone and nothing picked it (`second-yes`): one
        /// is no question. Nil: such a choice stays open, as before.
        public var asksAll: (@MainActor (Choice) async throws -> Pick?)?
        /// A free date, time, count or amount field's value, given its label as the page writes
        /// it, on Threshold's side; nil: none.
        public var value: (@MainActor (Kind, OutlineFieldKind, String) async throws -> FreeValue?)?
        /// The check of a group's offered options against the person's decided facts, before
        /// any pick (milestone 9, C3); nil: none, as before.
        public var offered: (@MainActor (Choice) async throws -> Offered)?
        /// The scripted stand-in's place of `offered`, where a run has none (milestone 9): the times
        /// outside what was asked, by place. A calendar's few free times and the hours to avoid rule
        /// nothing out: with none of a page's times in them, the person is asked, as before.
        public var outside: (@MainActor (Choice) -> Set<Int>)?
        /// Set in a run whose person asked for a time they're free for (milestone 9): which of the
        /// times at `places` that is. Asked once the check has ruled out what it can, before any
        /// pick, which is the person's in such a run.
        public var free: (@MainActor (_ choice: Choice, _ places: [Int]) async throws -> Free)?
        /// Set in a run whose ask keeps the pick for the person (milestone 9, C3; the planner,
        /// 2026-12-22): what the site's records make of a group. Then the site's items are one
        /// choice, however the page lays them out, and `pick` asks the person about every group
        /// left open. Set too on a site that lists advisories, whose items are the person's to pick
        /// (`asksTheRest` false). Nil in every other run, which finds and decides what it did before.
        public var listing: (@MainActor (Choice) -> Listing?)?
        /// Whether a record of the site's names what a link at this address leads to (milestone 9;
        /// review 5, finding 3): what tells a menu from a choice of the site's own. Nil: nothing is
        /// known of the site's records, and a group of links with a word the agent can't read needs
        /// a pick, as before.
        public var names: (@MainActor (String) -> Bool)?
        /// Which of the site's things a record of its names at this address (`PickedEntries`). Nil: nothing is known of the site's records,
        /// and the addresses its pages write say it alone.
        public var thing: (@MainActor (String) -> PickedEntries.Thing?)?
        /// With `listing`: whether the person is asked about the other groups left open too (their
        /// ask keeps the pick), or about the site's items alone (milestone 9).
        public var asksTheRest = true
        /// The label of the site's own box of words, as its data writes it, in a run outlined only
        /// because its ask keeps the pick (milestone 9, C3; the planner, 2026-12-23): what goes in
        /// it is the agent's to write, before the commitment, as on that site without an outline.
        /// Where the agent can't read the label, the outline calls the box by a name of
        /// Threshold's (`ownBoxName`). Nil in every other run, where a box of words is
        /// Threshold's to fill.
        public var ownBox: String?
        /// Whether a box the site requires, which nothing settles, is left empty and the run goes on
        /// (milestone 9, stepping in): for a run whose forms are held, since that's where it's answered
        /// or asked about. Asked each time: never once the person has said no. Nil: it ends the run, as before.
        public var leavesOpen: (@MainActor () -> Bool)?
        /// Told once of each field the handoff fills after the release's Face ID: a note, an
        /// attachment, or a detail with its autocomplete token (milestone 8, C6). Its kind alone:
        /// nothing is decided on the outline.
        public var handedOff: (@MainActor (Kind, AutofillField?) -> Void)?
        /// Set while an agent that may not learn what's at home reads the pages (milestone 9, the mask's part 4; the planner,
        /// 2026-12-25): then these know what its brief says and no more, and the first question of a page's they don't settle
        /// goes to those this gives, for good, with every one after it. Whoever sets it sees to it that no such agent is shown a page again.
        public var beyond: (@MainActor (Unsettled) -> Deciders)?
        /// Set by those `beyond` gives where such an agent may be told what the person chose (milestone 9, handing back; the planner,
        /// 2026-12-26): then they decide that one question and no other, and this is told how, before any of it is on the page: nil when
        /// nobody answered it, or something else would have to be decided first. The deciders it gives go on from there. With none, these do, for good.
        public var settles: (@MainActor (Answered?) async throws -> Deciders?)?
        /// With `beyond`: where such a question is which of a list's pages to go on to, the agent may first be shown one of them, drawn
        /// from so many (milestone 9, handing back; the planner, 2026-12-26). Asked before anybody hears of the question, so nothing
        /// of it says whether home has an answer. Nil: never.
        public var looks: (@MainActor (_ addresses: [String]) -> Look?)?

        /// The one drawn, by its place, and who decides on its pages: those that know what the brief says and nothing else.
        public struct Look {
            public var place: Int
            public var deciders: Deciders
            /// Told each page read there.
            public var onRead: (@MainActor (PageRead) -> Void)?

            public init(place: Int, deciders: Deciders, onRead: (@MainActor (PageRead) -> Void)? = nil) {
                (self.place, self.deciders, self.onRead) = (place, deciders, onRead)
            }
        }

        public init(credential: (@MainActor (String, Set<AutofillField>) async throws -> Credential?)? = nil, pick: (@MainActor (Choice) async throws -> Pick?)? = nil,
                    value: (@MainActor (Kind, OutlineFieldKind, String) async throws -> FreeValue?)? = nil, offered: (@MainActor (Choice) async throws -> Offered)? = nil,
                    listing: (@MainActor (Choice) -> Listing?)? = nil, ownBox: String? = nil,
                    handedOff: (@MainActor (Kind, AutofillField?) -> Void)? = nil) {
            self.credential = credential
            self.pick = pick
            self.value = value
            self.offered = offered
            self.listing = listing
            self.ownBox = ownBox
            self.handedOff = handedOff
        }
    }

    /// What a form on the page won't go without and nothing decided gives, to be answered as a held form's: by home's reader of its boxes, and what
    /// that doesn't have by the person, all on one card (milestone 9, stepping in; the planner, 2026-12-26).
    public struct OpenBoxes: Sendable, Equatable {
        public struct Box: Sendable, Equatable {
            public var question: String
            /// The site's own answers; none for a box that takes a number.
            public var options: [String]
            public init(_ question: String, options: [String] = []) { (self.question, self.options) = (question, options) }
        }
        /// One of the box's options by its place, or what goes in it.
        public enum Answer: Sendable, Equatable { case option(Int), words(String) }
        public var boxes: [Box]
        /// Every question the form asks, as the page writes them, one for each box and each list: one that reads like another isn't clear by itself.
        public var questions: [String]
        /// Whether the form has a box for a code that was sent to the person, or for a card's details.
        public var asksForACode: Bool

        /// `boxes`, of the form `form` on `page`.
        public init(_ boxes: [Box], of form: Int?, on page: PageRead) {
            let its = page.elements.filter { $0.structure.form == form }
            // A list's options each have its question.
            let fields = its.filter { if case .field(let kind) = $0.kind { kind != .choice } else { false } }.map(\.text)
            let lists = Dictionary(its.compactMap { one in one.structure.legend.map { (one.structure.group, $0) } }, uniquingKeysWith: { first, _ in first })
            self.boxes = boxes
            questions = fields + lists.values
            asksForACode = its.contains { $0.structure.autocomplete.contains { $0 == "one-time-code" || $0.hasPrefix("cc-") } }
        }
    }
    /// The answers to them in order, and whose each is; nil: the run stops there, as without this.
    public var answersOpen: (@MainActor (_ open: OpenBoxes, _ page: PageRead) async throws -> [(answer: OpenBoxes.Answer, by: Decider)]?)?

    public let list: WordList
    /// The origin of the site's entry in the vault's sign-ins compartment, or nil: no sign-in.
    public let signInOrigin: String?
    public var deciders: Deciders
    public private(set) var fired: [Firing] = []
    /// What Threshold's own hand entered, in order (`Entry`).
    public private(set) var entered: [Entry] = []
    /// The codes for options on the pages read (`Code`).
    public private(set) var codes: Set<Code> = []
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
    /// What the run has signed in with so far, and the pages it did it on: a password asked for on
    /// any other page, once it's signed in, isn't the sign-in's (milestone 9; review 5, finding 5).
    private var signedIn: Set<AutofillField> = []
    /// The fields the sign-in handler put into each page it filled, in order, each as it went in,
    /// for row 8 and the run's record.
    public private(set) var signIns: [Set<AutofillField>] = []
    private var signInPaths: Set<String> = []
    /// Where each of them went, by its field, with no name for a box that has none: a form that's heard as it goes has the box (milestone 9).
    public private(set) var signInPlaces: [Entry.Place] = []
    /// Whether the site went on to a page behind its sign-in (milestone 9): the page after a password
    /// or a code of Threshold's had no box for either, nor for the name. One that refuses them asks
    /// again.
    public private(set) var isSignedIn = false
    /// The page the site showed when it was opened, where that's another than the one it was opened
    /// at: what a site that wants the person signed in before anything else does (milestone 9).
    private var gate: String?
    /// Whether the last sign-in put the name in a box the site doesn't mark.
    private var namedUnmarked = false
    /// What's been decided, by page, kind and question (`keyed`), so a page read again isn't asked
    /// again: an option's index, or a field filled.
    private var decided: [String: Pick] = [:]
    /// Each choice or value decided, as the page asked for it, by the same key: what tells the same
    /// question from another at its place, and what Threshold put on the page itself.
    private var made: [String: Made] = [:]
    /// How many times a page the agent came back to had lost a choice or a value, and Threshold
    /// put it back.
    public private(set) var madeAgain = 0
    /// How many times a page whose form had gone came back empty, so Threshold put nothing back and
    /// let its form go no further time.
    public var sentAlready: Int { spentPages.count }
    private var spentPages: Set<Int> = []
    /// What was picked from the site's lists, and what stood beside it.
    private(set) var pickedEntries = PickedEntries()

    /// A form the agent sent, by the page it was on and its place there; nil: no form of its own.
    public struct Sent: Sendable, Equatable {
        public var path: String
        public var form: Int?

        public init(path: String, form: Int?) {
            self.path = path
            self.form = form
        }
    }

    /// A decision as the page asked for it, on Threshold's side.
    private struct Made {
        /// The question and its options as the page wrote them when it was decided and since, each
        /// with the picked option's place there. A free field's has its label and no options.
        var seen: [(asked: Choice, place: Int)]
        /// The words put in a free field.
        var words: String?
        /// Whether Threshold has clicked it or typed it on the page, once at least.
        var isPut = false
        /// What the page showed once Threshold had chosen or filled it; nil: Threshold put nothing
        /// there, or the page doesn't show what it holds.
        var shown: PageElement.Value?
        /// The page it's on and its form there, and whether that form went since.
        var path: String
        var form: Int?
        var sent = false
        /// Decided for an agent that knew less than those who decide now (`Deciders.beyond`): it stands as it is on the
        /// page until its question is met again, and then is decided again.
        var isOpen = false
    }
    /// The groups the agent can read that the offered options' check left to it, by the same
    /// key, each with its question and options as the page wrote them, so a page read again isn't
    /// checked again and another question at the same place is (review 3, finding 4: a form whose
    /// steps share one address).
    private var leftToAgent: [String: Choice] = [:]
    /// The page to show the agent in place of the one a list's question will be settled with, till `goesOn` (`Deciders.looks`).
    struct LooksAt {
        var address: String
        /// How many it was drawn from.
        var of: Int
        var look: Deciders.Look
        /// The question it stands before, and its place among those decided.
        fileprivate var question: Unsettled
        fileprivate var key: String?
    }
    private(set) var looksAt: LooksAt?
    /// Those of them left to an agent that picks by what its brief says (`Deciders.beyond`).
    private var leftByItsBrief: Set<String> = []
    /// Pages whose one item was put to the person: there it stays their choice once they've picked
    /// it, and isn't the way back to it.
    private var askedAlone: Set<String> = []
    /// The times all ruled out, by group, as they were asked about.
    private var ruledOut: [String: Choice] = [:]
    /// The times the person is free for none of, by group, as they were asked about, with those they'd
    /// pick among; and whether they're to, the site having no others (milestone 9).
    private var notFree: [String: (asked: Choice, orElse: [Int])] = [:]
    private var theirs: Set<String> = []
    /// The pages that pages with no fitting time link to, by address: where times may be still. And
    /// the pages the run has been on, the same way.
    private var ahead: Set<String> = []
    private var seen: Set<String> = []
    /// How the run ends if it ends now (milestone 9): the last page of times had none that fits.
    public private(set) var noneFits: Stop?
    /// The pages of times the run went on from, as none on them fits, by address.
    public private(set) var timesPassed: Set<String> = []
    /// The boxes left open, by the same key, as they were asked for and with how the run ends if
    /// nothing answers them (milestone 9, stepping in).
    private var open: [String: (asked: Choice, stop: Stop)] = [:]
    /// How the run ends if it ends now: the first box still open on the page it's on, its groups before its free boxes.
    public private(set) var notSettled: Stop?
    /// The kinds of the boxes left open, each once, for the report.
    public private(set) var leftOpen: [Kind] = []
    /// The menus left to the agent, once a page: several links in one group that no record of the
    /// site's names. The report counts them and gives their listed words, any other as "▢", so a
    /// choice that only looks like a menu shows.
    public private(set) var menusLeft: [[String]] = []
    /// Whether the site's own box of words was shown under Threshold's name for it.
    public private(set) var namedOwnBox = false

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
        structure.autocomplete.last { $0 != "webauthn" }.flatMap(AutofillField.init(rawValue:))
    }

    /// A one-line box of words or a number that the page doesn't mark as anything: beside a password
    /// alone in its form, before the run has signed in, it can only be the name to sign in with.
    /// Once signed in it can be anything (a new address, a sum to confirm), and the run stops.
    private func isUnmarked(_ element: PageElement) -> Bool {
        let structure = element.structure
        guard element.kind == .field(.text) || element.kind == .field(.number), ["text", "email", "tel", "number"].contains(structure.control) else { return false }
        return structure.autocomplete.allSatisfy { ["on", "off"].contains($0) }
    }

    /// The first of two steps where the site doesn't mark its box (the planner, 2026-12-23): the one
    /// box on the page the site showed in place of the one it was opened at, before the run has
    /// signed in, in a form certain to be posted. Only a box that would end the run: one the page
    /// requires under a label the agent can't read. Nothing else is asked or offered there, but for a
    /// link that stands alone, and the site must then ask for the password (`run`). A box of any other
    /// page could be for anything, a search or a newsletter among them, so it's never the name's.
    private func unmarkedName(on page: PageRead, _ fields: [Int]) -> Int? {
        guard fields.count == 1, let only = fields.first, gate == page.path,
              signedIn.isEmpty || (signedIn == [.username] && signInPaths.contains(page.path)) else { return nil }
        let box = page.elements[only]
        // A box for a number alone is a count's, not a name's.
        guard isUnmarked(box), box.structure.control != "number", box.structure.required, !readable(box.text), !box.text.trimmingCharacters(in: .whitespaces).isEmpty,
              box.structure.posts, !box.structure.landmark, !box.structure.apart, let form = box.structure.form else { return nil }
        let offers = page.elements.contains { element in
            !element.structure.landmark && (element.structure.group != nil || element.kind == .option || element.kind == .checkbox
                || (element.kind == .button && element.structure.form != form))
        }
        return offers ? nil : only
    }

    /// Whether the box found again after an answer is the one that was asked about: marked as it was,
    /// or, where the page doesn't mark it, under the same words.
    private func isSame(_ box: PageElement, as asked: PageElement) -> Bool {
        isUnmarked(box) == isUnmarked(asked) && (!isUnmarked(box) || box.text == asked.text)
    }

    /// Whether a box is one a page asks somebody to sign in with: any marked as one, and an unmarked
    /// one at an address the run signed in at.
    private func isOfSignIn(_ element: PageElement, on page: PageRead) -> Bool {
        element.structure.control == "password" || Self.field(element.structure).map(Self.signInFields.contains) ?? false
            || (signInPaths.contains(page.path) && isUnmarked(element))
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

    /// What the outline calls the site's own box of words when its label holds a word the agent
    /// can't be shown (milestone 9, C3; the planner, 2026-12-23): a word of Threshold's own list,
    /// the same whatever the site, so a new site needs no code here.
    static let ownBoxName = "Message"

    /// The site's own box of words (`Deciders.ownBox`), if the page has it: the page's only box of
    /// words, under the label the site's data writes, and not one that asks for a personal detail
    /// or a code by its token.
    func ownBox(in elements: [PageElement]) -> Int? {
        guard let label = deciders.ownBox else { return nil }
        let boxes = elements.indices.filter { elements[$0].structure.control == "textarea" }
        guard boxes.count == 1, elements[boxes[0]].text == label, Self.field(elements[boxes[0]].structure) == nil else { return nil }
        return boxes[0]
    }

    /// The page to outline: the site's own box of words under Threshold's name for it, where the
    /// agent can't read its label. The label itself stays on Threshold's side, as the page's words do.
    private func naming(_ page: PageRead) -> PageRead {
        guard let index = ownBox(in: page.elements), !readable(page.elements[index].text) else { return page }
        var named = page
        named.elements[index].text = Self.ownBoxName
        namedOwnBox = true
        return named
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
            guard structure.form != nil else { throw Stop(description: "a password field in no form") }
            let others = fields.filter { $0 != index && elements[$0].structure.form == structure.form }
            guard others.count <= 1 else { throw Stop(description: "a password field beside other fields") }
            // The one box beside it is the name to sign in with, marked so or not marked at all;
            // or the name went on the page before, and the password is asked for alone.
            guard let other = others.first else {
                guard signInPaths.contains(page.path) || signedIn == [.username] else { throw Stop(description: "a password field with no name to sign in with") }
                guard fields.count(where: { elements[$0].structure.control == "password" }) == 1 else { throw Stop(description: "more than one password field") }
                take(.signIn, [index])
                continue
            }
            guard [.username, .email].contains(Self.field(elements[other].structure)) || (isUnmarked(elements[other]) && (signInPaths.contains(page.path) || signedIn.isEmpty)) else {
                throw Stop(description: "a password field beside other fields")
            }
            take(.signIn, [other, index])
        }
        if let signInOrigin, page.origin == signInOrigin {
            // The first of two steps: a form that asks for the name to sign in with and nothing else.
            let names = fields.filter { index in
                let form = elements[index].structure.form
                return !taken.contains(index) && form != nil && Self.field(elements[index].structure) == .username && !fields.contains { $0 != index && elements[$0].structure.form == form }
            }
            if names.count == 1, signInPaths.contains(page.path) || signedIn.isEmpty { take(.signIn, names) }
            if names.isEmpty, let name = unmarkedName(on: page, fields) { take(.signIn, [name]) }
            for index in fields where !taken.contains(index) && Self.field(elements[index].structure) == .oneTimeCode {
                let form = elements[index].structure.form
                if form != nil, fields.filter({ $0 != index && elements[$0].structure.form == form }).isEmpty { take(.signIn, [index]) }
            }
        }
        // Whichever step it is, what's typed goes with its form, so the form must be certain to be
        // posted (milestone 9): sent by GET, a password would be in the page's address. By every
        // button, since a site that doesn't let the person in leaves it in the box.
        if found.contains(where: { !elements[$0.elements[0]].structure.posts }) { throw Stop(description: "a sign-in form that isn't certain to be posted") }

        // Words the site needs from the person, an attachment and their details: decided in the
        // handoff, after the release's Face ID. The site's own box of words is left to the agent
        // where the run says so (`ownBox`).
        let agents = ownBox(in: elements)
        for index in fields where !taken.contains(index) && index != agents {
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
                made(index) == .picked(0) && !askedAlone.contains(page.path) || elements.contains { $0.structure.when != nil }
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
            let all = members.filter { elements[$0].kind == .option || elements[$0].kind == .link || elements[$0].kind == .button }
            guard all.count >= 2 else { continue }
            // One the site has closed is no option (review 3: a time already taken, a size sold out):
            // it's part of the group, never offered, and never chosen.
            var options = all.filter { !elements[$0].structure.disabled }
            let holder = members.filter { !options.contains($0) }
            // A link that states a day, beside times, is the way to that day's and no time itself (a
            // week's link, which states the day it begins).
            if options.contains(where: { Self.isTime(elements[$0]) }) {
                let days = options.filter { elements[$0].kind == .link && elements[$0].structure.when != nil && !Self.isTime(elements[$0]) }
                options.removeAll(where: days.contains)
            }
            guard !options.isEmpty else {
                guard !members.contains(where: { elements[$0].structure.required }) else {
                    throw Stop(description: "every option of a choice the page requires is closed")
                }
                continue
            }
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
        // Times in no group, one by itself too, are asked about as a group of them is, where the person
        // asked for one they're free for (milestone 9): those that lead where the run hasn't been, while
        // it has none yet, or when it chose among these.
        if deciders.free != nil {
            let alone = elements.indices.filter { index in
                guard !taken.contains(index), elements[index].kind == .link, Self.isTime(elements[index]), let target = elements[index].structure.target else { return false }
                return !visited.contains(Self.path(target, on: page))
            }
            let asked = Self.asked(Found(kind: .dateAndTime, elements: [], options: alone), on: page)
            if !alone.isEmpty, !hasTime || made.values.contains(where: { known in known.path == page.path && known.seen.contains { $0.asked == asked } }) {
                take(.dateAndTime, [], options: alone)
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
        // A number field the agent can't read is a count's.
        for index in fields where !taken.contains(index) && elements[index].kind == .field(.number) && !readable(elements[index].text) {
            take(.count, [index])
        }

        // Fail closed: a required field the agent can't read, that no handler fills.
        let unfilled = fields.filter { !taken.contains($0) && $0 != agents && elements[$0].structure.required && !readable(elements[$0].text) }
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
        var narrowed = Choice(kind: choice.kind, options: places.map { choice.options[$0] }, whens: places.map { choice.whens[$0] }, heading: choice.heading,
                              targets: places.map { choice.targets[$0] }, narrowed: byChooser, preset: choice.preset.flatMap { places.firstIndex(of: $0) },
                              required: choice.required)
        narrowed.fits = choice.fits.compactMap { places.firstIndex(of: $0) }
        var whole = choice.whole.first?.choice ?? choice
        whole.beside = []
        narrowed.whole = [Choice.Whole(choice: whole, places: choice.whole.first.map { outer in places.map { outer.places[$0] } } ?? places)]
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

    /// What was decided for `item` earlier, if the page still asks for the same thing: the same
    /// question with the same options, or with exactly one option the same as the one picked, by
    /// its words, its time and its address together. Anything else at that place is another
    /// question, or an option that's gone: it's decided afresh, and never by its place alone.
    private func earlier(_ key: String, _ item: Found, on page: PageRead) -> Pick? {
        guard var pick = decided[key], let known = made[key], !known.isOpen else { return nil }
        guard let place = place(of: key, item, on: page) else {
            decided[key] = nil
            made[key] = nil
            return nil
        }
        pick.index = place
        return pick
    }

    /// Where `item` has what was decided under `key`, by its place among the options, or nil.
    private func place(of key: String, _ item: Found, on page: PageRead) -> Int? {
        guard let known = made[key] else { return nil }
        let now = Self.asked(item, on: page)
        if let same = known.seen.last(where: { $0.asked == now }) { return same.place }
        func option(_ choice: Choice, _ place: Int) -> [String?]? {
            choice.options.indices.contains(place) ? [choice.options[place], choice.whens[place], choice.targets[place]] : nil
        }
        let picked = known.seen.filter { $0.asked.kind == now.kind && $0.asked.heading == now.heading }.compactMap { option($0.asked, $0.place) }
        let places = now.options.indices.filter { place in option(now, place).map(picked.contains) ?? false }
        guard places.count == 1 else { return nil }
        made[key]?.seen.append((now, places[0]))
        return places[0]
    }

    /// Each item found, with the key what's decided for it is kept under: its page, its kind and its
    /// question, and its place among the items there that ask the same. Never its place on the page,
    /// which a question that comes or goes above it moves (review 3, finding 2).
    private static func keyed(_ found: [Found], on page: PageRead) -> [(key: String, item: Found)] {
        var alike: [String: Int] = [:]
        return found.map { item in
            // A sign-in is known by what it asks for: its second step can share the first's address.
            let asks = item.kind == .signIn ? item.elements.map { signInField(page.elements[$0].structure).rawValue }.joined(separator: "+") : asked(item, on: page).heading
            let question = "\(page.path)#\(item.kind.rawValue)#\(asks)"
            defer { alike[question, default: 0] += 1 }
            return ("\(question)#\(alike[question, default: 0])", item)
        }
    }

    /// The question an item asks, as the page writes it: a group with its options, or a free field
    /// by its label.
    private static func asked(_ item: Found, on page: PageRead) -> Choice {
        guard item.options.isEmpty else { return choice(item, on: page) }
        return Choice(kind: item.kind, options: [], whens: [], heading: item.elements.first.map { page.elements[$0].text } ?? "")
    }

    /// Keeps a decision with the question it answers.
    private func decide(_ key: String, _ item: Found, _ pick: Pick, words: String? = nil, on page: PageRead) {
        // Decided again, and the same: it's on the page as it was put there.
        let before = made[key].flatMap { known in known.isOpen && known.words == words && place(of: key, item, on: page) == pick.index ? known : nil }
        decided[key] = pick
        if let its = handedOn, its.key == key { handedOn?.answer = Self.answered(item, pick, words: words, items: its.items, on: page) }
        made[key] = Made(seen: [(Self.asked(item, on: page), pick.index)], words: words, isPut: before?.isPut ?? false, shown: before?.shown, path: page.path,
                         form: (item.elements + item.options).first.flatMap { page.elements[$0].structure.form })
        if item.kind == .choice, pick.by != .site, pick.by != .handoff { keep(key, item.options, picked: item.options.indices.contains(pick.index) ? [item.options[pick.index]] : [], on: page) }
        // A link or a button is marked, and the agent presses it: it's entered here. An option is, once it's chosen (`put`).
        if pick.by != .site, item.options.indices.contains(pick.index), page.elements[item.options[pick.index]].kind != .option {
            enter(page.elements[item.options[pick.index]], by: pick.by, on: page)
        }
    }

    /// Keeps which of a list's links and buttons were picked, and the rest of them.
    private func keep(_ key: String, _ options: [Int], picked: [Int], on page: PageRead) {
        func ways(_ indices: [Int]) -> [String] { indices.compactMap { Self.ways(page.elements[$0], on: page).first } }
        let (its, others) = (ways(picked), ways(options.filter { !picked.contains($0) }))
        guard !its.isEmpty || !others.isEmpty else { return }
        pickedEntries.keep(key, picked: its, others: others)
    }

    /// Where pressing `element` leads, as the page writes it: a link's address, or a button's form with what it sends of its own, then the form alone.
    static func ways(_ element: PageElement, on page: PageRead) -> [String] {
        let its = element.structure
        switch element.kind {
        case .link: return its.target.flatMap { address($0, on: page) }.map { [$0] } ?? []
        case .button:
            guard let form = its.action else { return [] }
            guard let name = its.name, let value = its.sends, !value.isEmpty else { return [form] }
            return [form + (form.contains("?") ? "&" : "?") + name + "=" + value, form]
        default: return []
        }
    }

    /// What a press on `element` leads to, for an agent that's held to what was picked (`PickedEntries`); nil: nothing against it. A link home
    /// can't read is one back to where the run has been, or it's no way for an agent that can't tell what it is.
    func leads(_ element: PageElement, on page: PageRead) -> PickedEntries.Leads? {
        let ways = Self.ways(element, on: page), found = ways.lazy.compactMap { self.pickedEntries.leads($0) { self.deciders.thing?($0) } }.first
        if let found { return found }
        guard element.kind == .link, !readable(element.text), !ways.contains(where: seen.contains) else { return nil }
        return .unread
    }

    /// Whether `page` is the page of what was picked.
    func isPicked(_ page: PageRead) -> Bool { pickedEntries.leads(page.address) { self.deciders.thing?($0) } == .picked }

    /// Records what `page` calls each option whose form sends something else for it.
    private func note(codesOn page: PageRead) {
        for element in page.elements {
            guard let field = element.structure.name, let value = element.structure.sends, !value.isEmpty, value != element.text else { continue }
            codes.insert(Code(field: field, value: value, words: element.text))
        }
    }

    /// Records what goes to the site with `element`: what's typed in it, what choosing it sends, or where it leads.
    /// One the page gives no name or no form has none, and then nothing lets it off.
    func enter(_ element: PageElement, _ words: String? = nil, by: Decider, on page: PageRead) {
        let its = element.structure
        if let target = its.target {
            guard let address = Self.address(target, on: page) else { return }
            entered.append(Entry(place: .link, value: address, shown: element.text, by: by, at: Date()))
        } else if let form = its.action, let name = its.name, let value = words ?? its.sends {
            entered.append(Entry(place: .field(form: form, name: name), value: value, shown: words ?? element.text, by: by, at: Date()))
        }
    }

    /// Whether the page showed what Threshold put there once and doesn't now. A page that never
    /// showed it can't say, so nothing is put there twice.
    private func isLost(_ key: String, _ element: PageElement) -> Bool {
        made[key]?.shown != nil && !holds(key, element)
    }

    /// Whether the page holds what Threshold put there: as it showed it then, or written another way.
    private func holds(_ key: String, _ element: PageElement) -> Bool {
        guard let known = made[key], let shown = known.shown else { return false }
        if element.value == shown { return true }
        guard let words = known.words, case .text(let now) = element.value else { return false }
        return Self.reads(now, as: words, in: element.kind)
    }

    /// Whether a box that reads `now` holds `words`: the same number written the page's own way
    /// (review 3: an amount's box that adds its commas once it's left), or the same day or time.
    private static func reads(_ now: String, as words: String, in kind: OutlineKind) -> Bool {
        if now == words { return true }
        return kind == .field(.number) ? isNumber(words, written: now) : Stated(now).map { $0 == Stated(words) } ?? false
    }

    /// Whether `written` is the number `typed`, however a page groups its digits, marks its decimals
    /// or puts a sign or a unit beside it. One separator with three digits after it groups them.
    static func isNumber(_ typed: String, written: String) -> Bool {
        let posix = Locale(identifier: "en_US_POSIX"), minus: Set<Character> = ["-", "\u{2212}"]
        guard let number = Decimal(string: typed, locale: posix) else { return false }
        let parts = written.filter { "0123456789.,".contains($0) }.split(whereSeparator: { ".,".contains($0) }).map(String.init)
        guard let last = parts.last else { return false }
        let marks = Set(written.filter { ".,".contains($0) })
        let grouped = parts.count == 1 || (marks.count == 1 && last.count == 3)
        let digits = grouped ? parts.joined() : parts.dropLast().joined() + "." + last
        return Decimal(string: (written.contains(where: minus.contains) ? "-" : "") + digits, locale: posix) == number
    }

    /// Whether what was decided under `key` has yet to be put on the page, or the page has lost it.
    private func needsPutting(_ key: String, _ element: PageElement) -> Bool {
        made[key].map { !$0.isPut || isLost(key, element) } ?? false
    }

    /// How often each decision was made and put on the page in one run of the handlers, so a page
    /// that never settles stops the run.
    private struct Tries {
        var decided: [String: Int] = [:]
        var put: [String: Int] = [:]
        static let most = 2
        /// The questions left open till the page's others are settled, each with what the run stops for where nobody answers it.
        var open: [String: Stop] = [:]
        /// Of a page's times where the person's iPhone is asked: each of its three asks may come back
        /// to a time that has gone meanwhile, and then the person picks (milestone 9).
        static let mostTimes = 4
    }

    /// The page read again, after a click, a typed value or an answer from the phone. It must still
    /// be the same page.
    private func same(_ page: PageRead, _ site: any OutlineSite) async throws -> PageRead {
        let again = try await site.read()
        guard again.origin == page.origin, again.path == page.path else { throw Stop(description: "the page changed under a handler") }
        return again
    }

    private static func notTaken(_ kind: Kind, back: Bool) -> Stop {
        let what = kind == .choice ? "a choice" : kind == .count ? "a count" : "a date or time"
        return Stop(description: back ? "the page didn't take back \(what) made on it earlier" : "the page didn't take \(what) made on it")
    }

    /// Clicks or types what was decided under `key` on the page as it was just read, and reads the
    /// page back.
    private func put(_ key: String, _ kind: Kind, _ element: Int, on page: PageRead, site: any OutlineSite, _ tries: inout Tries) async throws -> PageRead {
        let back = made[key]?.shown != nil
        tries.put[key, default: 0] += 1
        guard tries.put[key, default: 0] <= Tries.most else { throw Self.notTaken(kind, back: back) }
        // Before it's touched: a page may send an answer the moment it has it.
        let place = entered.count
        enter(page.elements[element], made[key]?.words, by: decided[key]?.by ?? .site, on: page)
        if let words = made[key]?.words, kind == .dateAndTime {
            // A browser's date box takes no typed text: it's set, as its own calendar sets it.
            guard try await site.set(words, in: element) else { throw Self.notTaken(kind, back: back) }
        } else if let words = made[key]?.words {
            try await site.focus(element)
            try await site.insert(words)
        } else {
            try await site.click(element)
        }
        made[key]?.isPut = true
        _ = try await site.settle()
        let again = try await same(page, site)
        try confirm(key, kind, element, back: back, from: page, on: again)
        // What was typed as the page writes it now, which is what it sends.
        if entered.indices.contains(place), made[key]?.words != nil, case .text(let now)? = made[key]?.shown { entered[place].value = now }
        return again
    }

    /// Reads back what Threshold put on the page: the outline never calls a choice made that the
    /// page doesn't hold. A page that says it doesn't hold it stops the run. One that no longer asks
    /// the question can't say, and nothing on it is called chosen.
    private func confirm(_ key: String, _ kind: Kind, _ element: Int, back: Bool, from page: PageRead, on again: PageRead) throws {
        let items = Self.keyed(try find(again), on: again)
        var at: Int?, keys = [key]
        if let item = items.first(where: { $0.key == key })?.item, let place = place(of: key, item, on: again) {
            at = item.options.isEmpty ? item.elements.first : item.options[place]
        } else if again.elements.count == page.elements.count, again.elements[element].kind == .option, again.elements[element].value == .selected(true),
                  let (now, item) = items.first(where: { $0.item.options.contains(element) }), let place = item.options.firstIndex(of: element) {
            // Choosing made the page write the question or its options another way: what was
            // clicked, where it was clicked, is chosen.
            made[key]?.seen.append((Self.asked(item, on: again), place))
            (decided[now], made[now]) = (decided[key], made[key])
            decided[now]?.index = place
            keys.append(now)
            at = element
        }
        guard let at else {
            // A day or a time that was set is read back even so, wherever its box is now.
            if let words = made[key]?.words, kind == .dateAndTime, !again.elements.contains(where: {
                if $0.kind == page.elements[element].kind, case .text(let now) = $0.value { Self.reads(now, as: words, in: $0.kind) } else { false }
            }) { throw Self.notTaken(kind, back: back) }
            return
        }
        let value = again.elements[at].value
        switch value {
        case .selected(false): throw Self.notTaken(kind, back: back)
        case .text(let now):
            guard let words = made[key]?.words, Self.reads(now, as: words, in: again.elements[at].kind) else { throw Self.notTaken(kind, back: back) }
        case .none, .checked: return
        case .selected(true): break
        }
        if back { madeAgain += 1 }
        for key in keys { made[key]?.shown = value }
    }

    /// The control that had the keyboard's focus when the agent last acted, as the page writes it.
    private struct Held {
        var kind: OutlineKind
        var text: String
        var place: Int

        init?(on page: PageRead) {
            guard let index = page.elements.firstIndex(where: \.focused), OutlineHandlers.isControl(page.elements[index].kind), page.elements[index].kind != .option else { return nil }
            (kind, text) = (page.elements[index].kind, page.elements[index].text)
            place = Self.alike(kind, text, on: page).firstIndex(of: index) ?? 0
        }
        func index(on page: PageRead) -> Int? {
            let alike = Self.alike(kind, text, on: page)
            return alike.indices.contains(place) ? alike[place] : nil
        }
        private static func alike(_ kind: OutlineKind, _ text: String, on page: PageRead) -> [Int] {
            page.elements.indices.filter { page.elements[$0].kind == kind && page.elements[$0].text == text }
        }
    }

    /// What one look at the page came to.
    private enum Pass {
        /// Everything on it is decided and there: its marks.
        case done([Int: PageElement.Handling])
        /// Something was decided, or `put` on the page: the page as it is since.
        case again(PageRead, put: Bool)
        case signedIn
        /// Another page is to be shown in its place first (`looksAt`).
        case looks
    }

    /// The most looks one run of the handlers takes at a page: two for each choice and one more, on a
    /// page of 32 choices.
    static let mostPasses = 65

    /// Finds each handler's structure on the page, has it decided and applied on the real page,
    /// and returns the page read again with the handlers' marks, for the builder. `sent`: the form
    /// the agent's last action sent, when it went on to another page. `opened`: the path the site was
    /// opened at, on the first page it showed.
    ///
    /// One thing at a time (review 3, finding 2): after each click, each value typed and each answer
    /// from the phone the page is read again, what was decided is found there by its own words, and
    /// what's new is handled too. A page may change what it asks once it has an answer, or while the
    /// person is deciding.
    public func run(on page: PageRead, site: any OutlineSite, sent: Sent? = nil, opened: String? = nil) async throws -> PageRead {
        // However this ends, nothing released waits past it: the page a password waits for is read here.
        defer { deciders.asksNoPassword?() }
        return try await handled(page, site: site, sent: sent, opened: opened)
    }

    private func handled(_ page: PageRead, site: any OutlineSite, sent: Sent?, opened: String?) async throws -> PageRead {
        // A page under the one it was opened at is a step of the same thing, not one in its place.
        if let opened, Self.trimmed(opened) != Self.trimmed(page.path), Self.trimmed(opened).isEmpty || !page.path.hasPrefix(Self.trimmed(opened) + "/") { gate = page.path }
        // Once the run has been on another page, that one is a page like any other.
        if page.path != gate { gate = nil }
        if let sent {
            for (key, known) in made where known.path == sent.path && known.form == sent.form && known.shown != nil { made[key]?.sent = true }
        }
        if page.path != lastPath { (pages, lastPath) = (pages + 1, page.path) }
        visited.insert(page.path)
        seen.insert(page.address)
        let held = Held(on: page)
        var now = page, moved = false, tries = Tries()
        for _ in 0..<Self.mostPasses {
            note(codesOn: now)
            switch try await pass(on: now, site: site, &tries) {
            case .done(let marks):
                // The keyboard's focus goes back to where the agent had it, so what it types next
                // lands in its own box. One that can't have it any more is left: the agent clicks again.
                if moved, let held, let index = held.index(on: now), !now.elements[index].focused {
                    moved = false
                    try? await site.focus(index)
                    _ = try await site.settle()
                    now = try await same(now, site)
                    continue
                }
                for (index, mark) in marks { now.elements[index].handled = mark }
                return naming(now)
            case .again(let next, let put):
                now = next
                moved = moved || put
            case .looks:
                return now
            case .signedIn:
                // Signed in, the site goes on to its next page: its handlers run there, and it's what
                // the agent first sees. The same page back (a refused sign-in) isn't asked again.
                _ = try await site.settle()
                let next = try await site.read()
                let asks = try find(next).filter { $0.kind == .signIn }
                if AutofillField.isSignIn(signedIn), next.origin == now.origin, !next.elements.contains(where: { isOfSignIn($0, on: next) }) { isSignedIn = true }
                if asks.map({ $0.elements.map { Self.signInField(next.elements[$0].structure) } }) != [[.currentPassword]] { deciders.asksNoPassword?() }
                // A name in a box the site doesn't mark was a sign-in's only if the site goes on to
                // ask for the rest of it, or asks for the name again.
                if namedUnmarked, asks.isEmpty { throw Stop(description: "the site asked for no password after the name") }
                return try await handled(next, site: site, sent: nil, opened: nil)
            }
        }
        throw Stop(description: "the page kept changing under the handlers")
    }

    /// Where the deciders are an outside agent's, those that know more take their place, for a question theirs don't settle: the page is
    /// looked at again, and decided as in any run. Nil where there are none such, and the question is settled as ever.
    /// `key`: its place among those decided; nil for a list whose things are links of their own, which home marks one by one and nobody is asked. `places`: the options its brief doesn't rule out; nil: all of them.
    private func beyond(_ key: String?, _ item: Found, on page: PageRead, items: Bool = false, among places: [Int]? = nil, _ tries: inout Tries) -> Pass? {
        guard deciders.beyond != nil else { return nil }
        let asked = item.elements + item.options
        let preset = asked.contains { index in
            switch page.elements[index].value {
            case .selected(let isOn): isOn
            case .text(let words): words.contains { !$0.isWhitespace }
            default: false
            }
        }
        let question = Unsettled(kind: item.kind, required: asked.contains { page.elements[$0].structure.required }, preset: preset, readable: item.readable, items: items)
        if item.kind == .choice, let looks = deciders.looks {
            let leads = (places ?? Array(item.options.indices)).compactMap { LookedAt.leads(page.elements[item.options[$0]], on: page) }
            // Each to a page of its own, or it's no list to draw from.
            if leads.count > 1, leads.count == (places ?? item.options).count, Set(leads).count == leads.count, let look = looks(leads), leads.indices.contains(look.place) {
                looksAt = LooksAt(address: leads[look.place], of: leads.count, look: look, question: question, key: key)
                return .looks
            }
        }
        goesOn(from: question, key)
        tries = Tries()
        return .again(page, put: false)
    }

    private func goesOn(from question: Unsettled, _ key: String?) {
        guard let beyond = deciders.beyond else { return reopen() }
        deciders = beyond(question)
        // Where the agent may go on after it, nothing else on the page is decided again, or by anybody who knows more.
        if deciders.settles == nil { reopen() } else { handedOn = HandedOn(key: key, items: question.items) }
    }

    /// The look at another page is over, or there could be none: those that know more take over at the question it stood before.
    func goesOn() {
        guard let looksAt else { return }
        self.looksAt = nil
        goesOn(from: looksAt.question, looksAt.key)
    }

    /// The question handed on alone, and its answer once there is one.
    private struct HandedOn {
        var key: String?
        /// Whether it's which of the site's items, however the page lays them out.
        var items: Bool
        var answer: Answered?
    }
    private var handedOn: HandedOn?

    /// `item` as it was answered with `pick`, or with `words` in its box.
    private static func answered(_ item: Found, _ pick: Pick, words: String?, items: Bool, on page: PageRead) -> Answered {
        var asked = asked(item, on: page)
        guard !item.options.isEmpty else {
            if let words { (asked.options, asked.whens, asked.targets) = ([words], [nil], [nil]) }
            return Answered(choice: asked, pick: pick, isInAForm: true)
        }
        return Answered(choice: asked, pick: pick, isInAForm: !items && !item.options.allSatisfy { page.elements[$0].kind == .link })
    }

    /// Whether anything is left to decide about `item`: what's kept open or left alone counts as decided.
    private func isSettled(_ key: String, _ item: Found, on page: PageRead) -> Bool {
        let asked = Self.asked(item, on: page)
        return switch item.kind {
        case .note, .attachment, .details: true
        case .signIn: decided[key] != nil
        case .choice, .dateAndTime, .count: open[key]?.asked == asked || leftToAgent[key] == asked || ruledOut[key] == asked || earlier(key, item, on: page) != nil
        }
    }

    /// The question handed on alone has its answer, or gets none before something else has to be decided: whoever asked goes on with it from
    /// here, or those it was handed to do, and then all of it is theirs, as with any question handed on, but for this one: it isn't asked twice.
    private func settle(on page: PageRead, _ site: any OutlineSite, _ tries: inout Tries) async throws -> Pass {
        let known = handedOn, back = try await deciders.settles?(known?.answer)
        handedOn = nil
        if let back {
            deciders = back
        } else {
            deciders.settles = nil
            reopen(but: known?.answer == nil ? nil : known?.key)
        }
        tries = Tries()
        return .again(try await same(page, site), put: false)
    }

    /// Whoever takes over may know better what was decided for an agent that knew less, or picked by it (the planner, 2026-12-26): each
    /// such question is decided again where a page asks it again, this one now. Till then all of it stays as it is on the site's
    /// pages, and one decided the same isn't put there twice. What the person decided stays decided, and so does what's
    /// on a form that has gone.
    private func reopen(but kept: String? = nil) {
        for (key, pick) in decided where key != kept && pick.by != .person && made[key]?.sent == false { made[key]?.isOpen = true }
        for key in leftByItsBrief { leftToAgent[key] = nil }
        leftByItsBrief = []
    }

    /// One look at the page: the first thing on it to decide, or to put there, else its marks.
    private func pass(on page: PageRead, site: any OutlineSite, _ tries: inout Tries) async throws -> Pass {
        notSettled = nil
        // Before anything of it is on the page, and before the page is drawn for anybody.
        if handedOn?.answer != nil { return try await settle(on: page, site, &tries) }
        let found = try find(page)
        guard !found.isEmpty || !checkedValues.isEmpty || handedOn != nil else { return .done([:]) }
        note(found, shownOn: page)
        var marks: [Int: PageElement.Handling] = [:]
        var lone: [(key: String, item: Found)] = []
        // The forms that went with what Threshold put in them, on a page that came back empty.
        var spent: Set<Int?> = []
        // What nothing decided answers, once the page's other questions are settled.
        var asking: [(key: String, item: Found, stop: Stop)] = []
        func leave(_ key: String, _ item: Found, orThrow stop: Stop) throws {
            guard answersOpen != nil, Self.isUnanswered(item, on: page) else { return try leaveOpen(key, item, stop, on: page, &marks) }
            tries.open[key] = stop
            asking.append((key, item, stop))
        }
        try meetsAgain(Self.keyed(found, on: page), on: page)
        for (key, item) in Self.keyed(found, on: page) {
            if item.lone {
                lone.append((key, item))
                continue
            }
            // A form that goes a second time gets nothing that isn't on record, from anybody.
            if goingBack?.again.contains(page.path) == true, [.choice, .dateAndTime, .count].contains(item.kind), Self.isPosted(item, on: page), earlier(key, item, on: page) == nil,
               try chosenBefore(item, key, on: page) == nil {
                for index in item.elements + item.options { marks[index] = .handledElsewhere }
                continue
            }
            if let handedOn, handedOn.key != key, !isSettled(key, item, on: page) {
                // What nothing decided is answered below first: it's the question handed on, or it stands before it.
                guard asking.isEmpty else { break }
                return try await settle(on: page, site, &tries)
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
                for (place, field) in asked.enumerated() {
                    guard let value = credential.values[field] else { throw Stop(description: "the sign-in released no \(field.rawValue)") }
                    // The page may have changed since, while the person was deciding or as the name
                    // went in: the sign-in is found on it again, its form with it, before each value,
                    // and in the box that was asked about.
                    let now = try await same(page, site)
                    guard let its = Self.keyed(try find(now), on: now).first(where: { $0.key == key })?.item,
                          isSame(now.elements[its.elements[place]], as: page.elements[item.elements[place]]) else {
                        throw Stop(description: "the page changed under the sign-in")
                    }
                    try await site.focus(its.elements[place])
                    // Counted before it goes in: one that failed halfway may be on the page.
                    if place == 0 { signIns.append([field]) } else { signIns[signIns.count - 1].insert(field) }
                    if let form = now.elements[its.elements[place]].structure.action { signInPlaces.append(.field(form: form, name: now.elements[its.elements[place]].structure.name ?? "")) }
                    try await site.insert(value)
                    // Read back in memory, and nothing goes on from a box that holds anything else: the
                    // page may have moved the keyboard's focus or changed what went in. Its form is
                    // found again with it.
                    let after = try await same(page, site)
                    guard let there = Self.keyed(try find(after), on: after).first(where: { $0.key == key })?.item,
                          isSame(after.elements[there.elements[place]], as: page.elements[item.elements[place]]),
                          after.elements[there.elements[place]].value == .text(value) else {
                        throw Stop(description: "a sign-in's box doesn't hold what Threshold put in it")
                    }
                }
                signedIn.formUnion(asked)
                signInPaths.insert(page.path)
                namedUnmarked = asked == [.username] && isUnmarked(page.elements[item.elements[0]])
                // Threshold signs in itself, before the agent's first step (DESIGN-Outline 8.1):
                // Return in the last field filled submits the form, and no agent is asked to.
                try await site.press(.returnKey)
                decided[key] = Pick(index: 0, by: .person)
                log(item, by: .person, .signIn)
                return .signedIn
            case .choice, .dateAndTime, .count:
                // Left open on an earlier look: still empty, it stays so; what's in it now isn't the
                // agent's, and stands as anything the page holds does.
                if let known = open[key], known.asked == Self.asked(item, on: page) {
                    if Self.isWaiting(item, on: page) {
                        mark(open: item, known.stop, &marks)
                        continue
                    }
                    open[key] = nil
                }
                if let stop = tries.open[key], Self.isUnanswered(item, on: page) {
                    asking.append((key, item, stop))
                    continue
                }
                if item.options.isEmpty {
                    // A free field: a value of its kind.
                    guard let index = item.elements.first, case .field(let field) = page.elements[index].kind else { continue }
                    if let earlier = earlier(key, item, on: page) {
                        marks[index] = earlier.by == .site ? .handledElsewhere : .filledByThreshold
                        // Decided and not there yet, or the page was opened again and lost it: the
                        // same words go in, unless its form has gone with them.
                        if made[key]?.words != nil, needsPutting(key, page.elements[index]) {
                            guard made[key]?.sent == false else {
                                marks[index] = .sentAlready
                                spent.insert(made[key]?.form)
                                continue
                            }
                            return .again(try await put(key, item.kind, index, on: page, site: site, &tries), put: true)
                        }
                        continue
                    }
                    if let known = try chosenBefore(item, key, on: page), let words = known.words {
                        decide(key, item, known.pick, words: words, on: page)
                        log(item, by: known.pick.by, rule: known.pick.rule, .draft)
                        return .again(try await same(page, site), put: false)
                    }
                    try decidable(key, &tries)
                    // The field's label as the page writes it, on Threshold's side (milestone 9,
                    // C3): what its value is decided against.
                    let label = page.elements[index].text
                    let words: String
                    let by: Decider
                    switch try await deciders.value?(item.kind, field, label) {
                    case .fill(let made)?:
                        (words, by) = (made, .localLayer)
                    case .choose(let options)?:
                        // A bounded count: its options down the choice path, as a page's own would.
                        guard let made = try await deciders.pick?(Choice(kind: .count, options: options, whens: options.map { _ in nil }, heading: label)),
                              options.indices.contains(made.index) else {
                            if let further = beyond(key, item, on: page, &tries) { return further }
                            try leave(key, item, orThrow: Stop(description: "nothing picked a count the agent can't fill"))
                            continue
                        }
                        (words, by) = (options[made.index], made.by)
                    case nil:
                        if let further = beyond(key, item, on: page, &tries) { return further }
                        // Nothing decided pairs with it (milestone 9, C3): a value the site set
                        // stays, and an optional field is left empty; a required empty one stops.
                        var set = false
                        if case .text(let words) = page.elements[index].value { set = !words.trimmingCharacters(in: .whitespaces).isEmpty }
                        guard set || !page.elements[index].structure.required else {
                            try leave(key, item, orThrow: Stop(description: "nothing decided a \(item.kind == .count ? "count" : "date or time") the agent can't fill",
                                                               missing: item.kind == .count ? .count : .dateAndTime))
                            continue
                        }
                        marks[index] = .handledElsewhere
                        decide(key, item, Pick(index: 0, by: .site), on: page)
                        log(item, by: .site, .draft)
                        continue
                    }
                    // One day decided, and two of the page's boxes would hold it: nothing says which is
                    // its own (an arrival's or a departure's), so the other's is asked for.
                    if item.kind == .dateAndTime, Self.keyed(found, on: page).contains(where: { $0.key != key && $0.item.kind == .dateAndTime && self.made[$0.key]?.words == words }) {
                        throw Stop(description: "one date or time was decided, and two boxes ask for one", missing: .dateAndTime)
                    }
                    if item.kind == .dateAndTime { noneFits = nil }
                    decide(key, item, Pick(index: 0, by: by), words: words, on: page)
                    log(item, by: by, .draft)
                    return .again(try await same(page, site), put: false)
                }
                let pick: Pick
                if let earlier = earlier(key, item, on: page) {
                    pick = earlier
                    // Decided and not chosen on the page yet; or the page was opened again and lost it (milestone 9; the planner, 2026-12-23,
                    // after thimble-and-skein-a2): the same option is chosen again before the
                    // outline calls it chosen, whoever picked it. Not once its form has gone with
                    // it: an empty page then takes a new entry (review 3).
                    if pick.by != .site, item.options.indices.contains(pick.index) {
                        let chosen = item.options[pick.index]
                        if page.elements[chosen].kind == .option, needsPutting(key, page.elements[chosen]) {
                            guard made[key]?.sent == false else {
                                for index in item.elements + item.options { marks[index] = .sentAlready }
                                spent.insert(made[key]?.form)
                                continue
                            }
                            return .again(try await put(key, item.kind, chosen, on: page, site: site, &tries), put: true)
                        }
                    }
                } else if leftToAgent[key] == Self.asked(item, on: page) {
                    continue
                } else if ruledOut[key] == Self.asked(item, on: page) {
                    ruleOut(key, item, on: page, marks: &marks)
                    continue
                } else {
                    let menu = isMenu(item, on: page)
                    // The page's own navigation or footer is never a choice, whoever keeps the pick.
                    if menu, item.options.allSatisfy({ page.elements[$0].structure.landmark }) {
                        leaveMenu(key, item, on: page)
                        continue
                    }
                    if let known = try chosenBefore(item, key, on: page) {
                        decide(key, item, known.pick, on: page)
                        log(item, by: known.pick.by, rule: known.pick.rule, .draft)
                        return .again(try await same(page, site), put: false)
                    }
                    // Times, in a run whose person asked for one they're free for (milestone 9).
                    let free = item.kind == .dateAndTime && item.options.allSatisfy { Self.isTime(page.elements[$0]) } ? deciders.free : nil
                    try decidable(key, &tries, most: free == nil ? Tries.most : Tries.mostTimes)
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
                    // The person's to answer, by their pick or their calendar.
                    if listing == .items || free != nil, let further = beyond(key, item, on: page, items: listing == .items, &tries) { return further }
                    if listing == .items, item.options.count == 1 { askedAlone.insert(page.path) }
                    if case .picked(let place)? = listing {
                        decide(key, item, Pick(index: place ?? -1, by: .person), on: page)
                        log(item, by: .person, .draft)
                        // Marked on the next look, once it's chosen on the page too where it's a
                        // form's option and not a link.
                        return .again(page, put: false)
                    }
                    var places = Array(choice.options.indices)
                    var checked: Pick?
                    var held = false
                    var byChooser = false
                    var unmet = ""
                    switch try await deciders.offered?(choice) ?? .unchecked {
                    case .one(let place) where choice.options.indices.contains(place):
                        if listing == .items { (places, held) = ([place], true) } else { checked = Pick(index: place, by: .code, rule: .holds) }
                    case .several(let holding):
                        places = holding.filter { choice.options.indices.contains($0) }
                        held = true
                    case .narrowed(let left, let fits):
                        places = left.filter { choice.options.indices.contains($0) }
                        choice.fits = fits.filter(places.contains)
                        byChooser = true
                    case .none(let fact):
                        (places, unmet) = ([], ": \(fact)")
                    case .one:
                        break
                    case .unchecked:
                        // Nothing decided pairs with it (milestone 9, C3): a form's control keeps
                        // what the site set, or an optional one is left as it is, once nothing
                        // picks it from the ask; links and buttons need a pick to go on.
                        // Links no record of the site's names, which nothing decided is about, are
                        // the way around it, not a choice: the agent's (review 5, finding 3). A
                        // person who keeps the pick is still asked.
                        if menu, deciders.offered != nil, deciders.listing == nil || !deciders.asksTheRest {
                            leaveMenu(key, item, on: page)
                            continue
                        }
                        if item.options.allSatisfy({ page.elements[$0].kind == .option }) {
                            choice.preset = item.options.firstIndex { page.elements[$0].value == .selected(true) }
                            choice.required = (item.elements + item.options).contains { page.elements[$0].structure.required }
                            // One that only asks for a choice is no answer, where one can be had.
                            if answersOpen != nil, choice.required, Self.isUnanswered(item, on: page) { choice.preset = nil }
                        }
                    }
                    // Links to times, and so in no form that could go with one.
                    let links = item.kind == .dateAndTime && item.options.allSatisfy { page.elements[$0].kind == .link }
                    if links, deciders.offered == nil, let outside = deciders.outside?(choice) { places.removeAll(where: outside.contains) }
                    if checked == nil, places.isEmpty {
                        let none = Self.nothingFits(unmet)
                        // None of the page's times fits, but the site may have others (the planner,
                        // 2026-12-23): they're left alone and the run goes on, if the page has a way
                        // (`leadsOn`), or if it has its time already and these are others.
                        guard links else {
                            if let further = beyond(key, item, on: page, among: places, &tries) { return further }
                            throw none
                        }
                        ruledOut[key] = Self.asked(item, on: page)
                        if !hasTime { noneFits = none }
                        ruleOut(key, item, on: page, marks: &marks)
                        continue
                    }
                    // The person asked for a time they're free for: their iPhone says which of these
                    // that is, by code, or they pick; never the site's own, nor the earliest.
                    let proven = checked != nil || held
                    if let free {
                        (choice.preset, choice.required, choice.narrowed) = (nil, true, byChooser)
                        let open = checked.map { [$0.index] } ?? places, asked = Self.asked(item, on: page)
                        let answer = if theirs.contains(key), let known = notFree[key], known.asked == asked { Free.among(known.orElse) } else { try await free(choice, open) }
                        switch answer {
                        case .first(let place) where open.contains(place):
                            checked = Pick(index: place, by: .code, rule: .firstFree)
                        // The one time that holds what they decided, which nothing says they're busy at.
                        case .among(let left) where checked != nil && left == open:
                            break
                        case .none(let left) where links:
                            ruledOut[key] = asked
                            notFree[key] = (asked, left)
                            theirs.remove(key)
                            if !hasTime { noneFits = Self.noneFree }
                            ruleOut(key, item, on: page, marks: &marks)
                            continue
                        case .among(let left), .none(let left):
                            checked = nil
                            places = left.contains(where: open.contains) ? left.filter(open.contains) : open
                        case .first:
                            (checked, places) = (nil, open)
                        }
                    }
                    // A group the agent can read is the person's too where they keep the pick: a
                    // control's options, or links the site's records type, never a menu's.
                    // Where only the items are theirs, any other group is as in every run.
                    let asksTheRest = deciders.listing != nil && deciders.asksTheRest
                    let asksThem = listing == .items || (asksTheRest && (listing != nil || item.options.allSatisfy { page.elements[$0].kind == .option }))
                    if item.readable, checked == nil, !asksThem {
                        // An outside agent picks what its brief answers.
                        if deciders.beyond != nil, try await Self.pick(among: places, of: choice, narrowed: byChooser, by: deciders.pick) == nil,
                           let further = beyond(key, item, on: page, among: places, &tries) { return further }
                        if deciders.beyond != nil { leftByItsBrief.insert(key) }
                        leftToAgent[key] = Self.asked(item, on: page)
                        if asksTheRest { menusLeft.append(choice.options.map(asListed)) }
                        continue
                    }
                    var found = checked
                    if found == nil {
                        found = try await Self.pick(among: places, of: choice, narrowed: byChooser, by: deciders.pick)
                        // The earliest of those that hold, when several do.
                        if held, found?.rule == .earliest { found?.rule = .earliestHolding }
                    }
                    if found == nil, let further = beyond(key, item, on: page, among: places, &tries) { return further }
                    if found == nil, places.count == 1, choice.options.count > 1, choice.kind == .choice, !choice.keepsThePage, let asksAll = deciders.asksAll {
                        var all = choice
                        (all.narrowed, all.beside) = (false, [])
                        found = try await asksAll(all)
                    }
                    // Whoever took over knows no better than what was chosen before: it stays.
                    if found == nil, self.made[key]?.isOpen == true, var before = decided[key], let place = place(of: key, item, on: page), places.contains(place) {
                        before.index = place
                        found = before
                    }
                    if found == nil, choice.keepsThePage {
                        // Nothing decided it and nothing picked it: the site's option stays, or
                        // an optional control is left, with nothing clicked.
                        let kept = Pick(index: choice.preset ?? -1, by: .site)
                        decide(key, item, kept, on: page)
                        log(item, by: .site, .draft)
                        for (place, index) in item.options.enumerated() { marks[index] = place == kept.index ? .chosenByThreshold : .handledElsewhere }
                        for index in item.elements { marks[index] = .handledElsewhere }
                        continue
                    }
                    guard let made = found, item.options.indices.contains(made.index) else {
                        let stop = Stop(description: "nothing picked a \(item.kind == .choice ? "choice" : item.kind == .count ? "count" : "time") the agent can't read")
                        // Not asked again where the person was asked for this pick already, and gave none.
                        if found == nil, !asksThem, free == nil { try leave(key, item, orThrow: stop) } else { try leaveOpen(key, item, stop, on: page, &marks) }
                        continue
                    }
                    decide(key, item, made, on: page)
                    log(item, by: made.by, rule: made.rule, .draft)
                    // Chosen and checked: the check found it holds what the person decided.
                    if proven, let value = choice.whens[made.index].flatMap(Stated.init) { checkedValues.insert(value) }
                    // A select's option or a radio is chosen on the page as it reads now; a link or
                    // button is the agent's to follow, marked.
                    return .again(try await same(page, site), put: false)
                }
                for (place, index) in item.options.enumerated() {
                    marks[index] = place == pick.index ? (pick.by == .person ? .chosenByYou : .chosenByThreshold) : .handledElsewhere
                }
                for index in item.elements { marks[index] = .handledElsewhere }
            }
        }
        if !asking.isEmpty {
            let answered = try await answered(asking, on: page, site)
            for one in asking where decided[one.key] != nil { tries.open[one.key] = nil }
            return .again(answered, put: false)
        }
        if handedOn != nil { return try await settle(on: page, site, &tries) }
        if !spent.isEmpty {
            spentPages.insert(pages)
            for (index, element) in page.elements.enumerated() where element.kind == .button && marks[index] == nil && spent.contains(element.structure.form) {
                marks[index] = .sentAlready
            }
        }
        if let further = try await markLone(lone, on: page, marks: &marks, &tries) { return further }
        closeSameWays(on: page, marks: &marks)
        if page.elements.indices.contains(where: { index in
            Self.isTime(page.elements[index]) && Self.isWay(page.elements[index]) && (marks[index].map(Self.isChosen) ?? true)
        }) {
            noneFits = nil
        } else if let noneFits, marks.contains(where: { $0.value == .ruledOut && page.elements[$0.key].structure.when != nil }) {
            closeTheRest(on: page, marks: &marks)
            guard leadsOn(page, marks) else {
                // The person is free for none of the site's times (milestone 9): they pick among the
                // last page's, and the run doesn't end for it.
                let last = Self.keyed(found, on: page).filter { key, item in ruledOut[key] == Self.asked(item, on: page) && notFree[key]?.asked == ruledOut[key] }
                guard !last.isEmpty else { throw noneFits }
                for (key, _) in last {
                    ruledOut[key] = nil
                    theirs.insert(key)
                }
                self.noneFits = nil
                return .again(page, put: false)
            }
            timesPassed.insert(page.address)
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
        return .done(marks)
    }

    /// Whether a form's box is the site's to insist on and still empty: left like that, it can't be
    /// sent unanswered. Never links or buttons, which need a pick to go on, nor a box the site or
    /// anyone has set, which would go as it is.
    private static func isWaiting(_ item: Found, on page: PageRead) -> Bool {
        let boxes = (item.elements + item.options).map { page.elements[$0] }
        return boxes.contains(where: \.structure.required) && item.options.allSatisfy { page.elements[$0].kind == .option } && boxes.allSatisfy { box in
            switch box.value {
            case .none, .checked(false), .selected(false): true
            case .text(let words): words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .checked(true), .selected(true): false
            }
        }
    }

    /// Leaves a box that nothing settled empty, where the run may; else ends it with `stop`.
    private func leaveOpen(_ key: String, _ item: Found, _ stop: Stop, on page: PageRead, _ marks: inout [Int: PageElement.Handling]) throws {
        guard deciders.leavesOpen?() == true, Self.isWaiting(item, on: page) else { throw stop }
        open[key] = (Self.asked(item, on: page), stop)
        leftOpen.append(item.kind)
        mark(open: item, stop, &marks)
    }

    private func mark(open item: Found, _ stop: Stop, _ marks: inout [Int: PageElement.Handling]) {
        for index in item.elements + item.options { marks[index] = .handledElsewhere }
        if notSettled == nil { notSettled = stop }
    }

    /// Whether `item` is a box for a number or a list of a form's own that the page won't do without and that nothing stands in.
    private static func isUnanswered(_ item: Found, on page: PageRead) -> Bool {
        guard item.options.isEmpty else {
            let its = answers(item, on: page)
            return !its.isEmpty && (item.elements + item.options).contains { page.elements[$0].structure.required } && item.options.allSatisfy { page.elements[$0].kind == .option } && !its.contains { page.elements[item.options[$0]].value == .selected(true) }
        }
        return item.elements.first.map { page.elements[$0].kind } == .field(.number) && isWaiting(item, on: page)
    }

    /// The options of a list that answer it, by their place: one that sends nothing only asks for a choice.
    private static func answers(_ item: Found, on page: PageRead) -> [Int] { item.options.indices.filter { page.elements[item.options[$0]].structure.sends != "" } }

    /// Has the open questions of one form, that of the first, answered all at once, and decides each by that. What the page asks has to be the same
    /// once the person has answered.
    private func answered(_ open: [(key: String, item: Found, stop: Stop)], on page: PageRead, _ site: any OutlineSite) async throws -> PageRead {
        func form(_ item: Found) -> Int? { (item.elements + item.options).first.flatMap { page.elements[$0].structure.form } }
        func place(_ item: Found) -> Int { (item.elements + item.options).min() ?? 0 }
        // In the order they stand on the page, as on a held form.
        let its = form(open[0].item), mine = open.filter { form($0.item) == its }.sorted { place($0.item) < place($1.item) }
        let boxes = mine.map { one in
            let first = page.elements[(one.item.options + one.item.elements)[0]]
            return OpenBoxes.Box(one.item.options.isEmpty ? first.text : first.structure.legend ?? "", options: Self.answers(one.item, on: page).map { page.elements[one.item.options[$0]].text })
        }
        guard let answers = try await answersOpen?(OpenBoxes(boxes, of: its, on: page), page), answers.count == mine.count else { throw open[0].stop }
        let now = try await same(page, site), there = Self.keyed(try find(now), on: now)
        for (one, answer) in zip(mine, answers) {
            guard let item = there.first(where: { $0.key == one.key })?.item, Self.isUnanswered(item, on: now), Self.asked(item, on: now) == Self.asked(one.item, on: page) else {
                throw Stop(description: "the site's page moved on while the person was asked")
            }
            let places = Self.answers(item, on: now)
            switch answer.answer {
            case .option(let place) where places.indices.contains(place): decide(one.key, item, Pick(index: places[place], by: answer.by), on: now)
            case .words(let words) where item.options.isEmpty: decide(one.key, item, Pick(index: 0, by: answer.by), words: words, on: now)
            case .option, .words: throw one.stop
            }
            log(item, by: answer.by, .draft)
        }
        return now
    }

    /// Every time of a page's is one the person isn't free for, or can't be: past, or in the hours to
    /// avoid.
    static let noneFree = Stop(description: "none of the page's times is one the person is free for", nothingFits: true)

    static func nothingFits(_ unmet: String = "") -> Stop {
        Stop(description: "no option the page offers holds what the person decided\(unmet)", nothingFits: true)
    }

    private func ruleOut(_ key: String, _ item: Found, on page: PageRead, marks: inout [Int: PageElement.Handling]) {
        for index in item.options { marks[index] = .ruledOut }
        for index in item.elements { marks[index] = .handledElsewhere }
    }

    /// Whether the run has chosen one of the site's times.
    private var hasTime: Bool {
        made.values.contains { known in
            known.seen.contains { $0.asked.whens.indices.contains($0.place) && $0.asked.whens[$0.place].map(Self.isTime) ?? false }
        }
    }

    /// Whether a page's machine-readable date or time is a time, and not a day alone.
    static func isTime(_ when: String) -> Bool { Stated(when)?.clock != nil }

    private static func isTime(_ element: PageElement) -> Bool { element.structure.when.map(isTime) ?? false }

    private static func isWay(_ element: PageElement) -> Bool { [.link, .button, .option].contains(element.kind) && !element.structure.disabled }

    /// Any other link to where a ruled-out time leads is ruled out with it (a "Book" beside the
    /// time), whatever it's called and whatever else its query says, but never one that's chosen. One
    /// to the page itself says nothing of where it leads.
    private func closeSameWays(on page: PageRead, marks: inout [Int: PageElement.Handling]) {
        func way(_ index: Int) -> String? {
            page.elements[index].kind == .link ? page.elements[index].structure.target.flatMap { Self.address($0, on: page) } : nil
        }
        let closed = Set(marks.filter { $0.value == .ruledOut }.compactMap { way($0.key) }).subtracting([page.path, page.address])
        guard !closed.isEmpty else { return }
        for index in page.elements.indices where marks[index].map({ !Self.isChosen($0) }) ?? true {
            if let way = way(index), closed.contains(where: { Self.leads(way, to: $0) }) { marks[index] = .ruledOut }
        }
    }

    /// Whether `address` is `other`, or the same page with more in its query.
    nonisolated static func leads(_ address: String, to other: String) -> Bool {
        func parts(_ address: String) -> (path: Substring, query: Set<Substring>) {
            let halves = address.split(separator: "?", maxSplits: 1)
            return (halves.first ?? "", halves.count > 1 ? Set(halves[1].split(separator: "&")) : [])
        }
        let (one, two) = (parts(address), parts(other))
        return one.path == two.path && one.query.isSuperset(of: two.query)
    }

    /// On a page the run goes on from, only a link to another of the site's pages stays the agent's:
    /// anything else it could press or fill (a "Book" button in a form of its own beside the time, a
    /// link a script answers) might take one of the page's times, none of which fits.
    private func closeTheRest(on page: PageRead, marks: inout [Int: PageElement.Handling]) {
        for (index, element) in page.elements.enumerated() where marks[index] == nil && Self.isControl(element.kind) {
            if element.kind == .link, let to = element.structure.target.flatMap({ Self.address($0, on: page) }), to != page.address { continue }
            marks[index] = .ruledOut
        }
    }

    /// Whether a page none of whose times fits has a way on (the planner, 2026-12-23): a link chosen
    /// on it to go on by, or one the agent may follow, while a page linked from a page like it is
    /// still to be seen. The site's own navigation and footer are no way on, but for a link beside
    /// the page's own address (a pager written as navigation), nor is another site.
    private func leadsOn(_ page: PageRead, _ marks: [Int: PageElement.Handling]) -> Bool {
        let links = page.elements.indices.filter { page.elements[$0].kind == .link }
        if links.contains(where: { marks[$0].map(Self.isChosen) ?? false }) { return true }
        let open = links.filter { marks[$0] == nil && !page.elements[$0].structure.disabled }.compactMap { index -> String? in
            guard let to = page.elements[index].structure.target.flatMap({ Self.address($0, on: page) }) else { return nil }
            return page.elements[index].structure.landmark && !Self.isBeside(to, page) ? nil : to
        }
        ahead.formUnion(open)
        return !open.isEmpty && !ahead.isSubset(of: seen)
    }

    /// Whether an address is the page's own with another query, under it, or in its folder.
    static func isBeside(_ address: String, _ page: PageRead) -> Bool {
        let path = String(address.prefix { $0 != "?" }), own = trimmed(page.path)
        if trimmed(path) == own { return address.contains("?") }
        guard let last = own.lastIndex(of: "/") else { return false }
        return path.hasPrefix(own + "/") || (last != own.startIndex && path.hasPrefix(own[...last]))
    }

    /// A path without the slash it may end with: the same page either way.
    nonisolated static func trimmed(_ path: String) -> Substring { path.hasSuffix("/") ? path.dropLast() : path[...] }

    /// Where a link on the page's own site leads: its path as the browser writes it, with its query
    /// where it has one. Nil for anywhere else.
    static func address(_ target: String, on page: PageRead) -> String? {
        guard let base = URL(string: page.origin + page.address), let url = URL(string: target, relativeTo: base)?.absoluteURL,
              url.scheme == base.scheme, url.host() == base.host(), url.port == base.port else { return nil }
        let path = url.path(percentEncoded: true)
        return (path.isEmpty ? "/" : path) + (url.query(percentEncoded: true).map { "?" + $0 } ?? "")
    }

    /// Whether a group is links alone, to addresses that no record of the site's names.
    private func isMenu(_ item: Found, on page: PageRead) -> Bool {
        guard item.kind == .choice, !item.lone, let names = deciders.names else { return false }
        return item.options.allSatisfy { page.elements[$0].kind == .link && page.elements[$0].structure.target.map { !names(Self.path($0, on: page)) } ?? false }
    }

    /// Leaves a menu to the agent, unmarked, and counts it once a page.
    private func leaveMenu(_ key: String, _ item: Found, on page: PageRead) {
        leftToAgent[key] = Self.asked(item, on: page)
        menusLeft.append(item.options.map { asListed(page.elements[$0].text) })
    }

    /// An option's words as a report may give them: listed ones, or "▢".
    private func asListed(_ words: String) -> String {
        let words = words.trimmingCharacters(in: .whitespaces)
        return readable(words) ? words : "▢"
    }

    /// Counts one more decision for `key`: a page whose question changes each time it's answered
    /// stops the run, so nobody is asked it over and over.
    private func decidable(_ key: String, _ tries: inout Tries, most: Int = Tries.most) throws {
        tries.decided[key, default: 0] += 1
        guard tries.decided[key, default: 0] <= most else { throw Stop(description: "the page kept changing under the handlers") }
        tries.put[key] = nil
    }

    /// The things of one list, among the links a page has each by itself (milestone 9; track C, 2026-12-25): those in a row of like parts,
    /// two of them or more, each to a page a record of the site's names, where they're known, and never those beside one such thing on its
    /// own page. `things` has each once, `links` every link to one of them; nil: there's no such list.
    func things(_ lone: [(key: String, item: Found)], on page: PageRead) -> (things: [(key: String, item: Found)], links: [(key: String, item: Found)])? {
        guard deciders.names?(page.path) != true else { return nil }
        var things: [(key: String, item: Found)] = [], links = things, targets = Set<String>()
        for one in lone {
            let its = page.elements[one.item.options[0]].structure
            guard its.beside != nil, its.when == nil, let target = its.target, deciders.names?(Self.path(target, on: page)) ?? true else { continue }
            links.append(one)
            if targets.insert(target).inserted { things.append(one) }
        }
        guard things.count > 1 else { return nil }
        return (things, links)
    }

    /// Lone links (milestone 9, C3; the planner's (i), 2026-12-17): each a group of one for the
    /// offered options' check, when it leads to a page the run hasn't been on, so never back the
    /// way it came (a list's link back to its item, a time's link to other times). Marked chosen
    /// only when code proves it, it's the page's only one proven, and nothing else on the page is
    /// chosen to go on. Anything else leaves it as it was, the agent's: never a stop, never the
    /// chooser, and no other link marked. But once the run has gone on from a page of times none of
    /// which fits, a time by itself that doesn't either is ruled out as those were.
    /// But a list whose things are links of their own is a list, and where an agent may be shown another of one, it is here as at any other.
    private func markLone(_ lone: [(key: String, item: Found)], on page: PageRead, marks: inout [Int: PageElement.Handling], _ tries: inout Tries) async throws -> Pass? {
        guard !lone.isEmpty else { return nil }
        for (key, item) in lone where ruledOut[key] == Self.asked(item, on: page) { marks[item.options[0]] = .ruledOut }
        let goingOn = marks.contains { index, mark in
            Self.isChosen(mark) && (page.elements[index].kind == .link || page.elements[index].kind == .button)
        }
        if !goingOn {
            for (key, item) in lone where earlier(key, item, on: page) == nil {
                guard let known = try chosenBefore(item, key, on: page) else { continue }
                decide(key, item, known.pick, on: page)
                log(item, by: known.pick.by, rule: known.pick.rule, .draft)
                for (key, item) in lone where decided[key] != nil { marks[item.options[0]] = known.pick.by == .person ? .chosenByYou : .chosenByThreshold }
                return nil
            }
        }
        let passing = noneFits != nil || !timesPassed.isEmpty
        var proven: [(key: String, item: Found)] = []
        for (key, item) in lone where earlier(key, item, on: page) == nil && leftToAgent[key] != Self.asked(item, on: page) && ruledOut[key] != Self.asked(item, on: page) {
            let index = item.options[0]
            let element = page.elements[index], isTime = passing && Self.isTime(element)
            guard let target = element.structure.target else { continue }
            let mayGoOn = !goingOn && !visited.contains(Self.path(target, on: page))
            guard mayGoOn || isTime else { continue }
            let choice = Choice(kind: .choice, options: [element.text], whens: [element.structure.when], heading: Self.heading(above: index, in: page), targets: [target])
            let verdict = try await deciders.offered?(choice) ?? .unchecked
            if case .none = verdict, isTime {
                (ruledOut[key], marks[index]) = (Self.asked(item, on: page), .ruledOut)
                if !hasTime { noneFits = Self.nothingFits() }
                continue
            }
            if case .one(0) = verdict, mayGoOn { proven.append((key, item)) } else { leftToAgent[key] = Self.asked(item, on: page) }
        }
        guard !goingOn else { return nil }
        if !proven.isEmpty {
            // Each that holds what was decided may be one of several the errand is for; the rest of their list are others.
            let all = things(lone, on: page)?.things.map { $0.item.options[0] } ?? []
            keep("\(page.address)#lone", all, picked: proven.map { $0.item.options[0] }, on: page)
        }
        if proven.count == 1 {
            decide(proven[0].key, proven[0].item, Pick(index: 0, by: .code, rule: .holds), on: page)
            log(proven[0].item, by: .code, rule: .holds, .draft)
        } else {
            for (key, item) in proven { leftToAgent[key] = Self.asked(item, on: page) }
            if let further = try await looksBeyond(lone, on: page, &tries) { return further }
        }
        for (key, item) in lone where decided[key] != nil { marks[item.options[0]] = .chosenByThreshold }
        return nil
    }

    /// Where an agent may be shown another page of a list its brief leaves open (`Deciders.looks`), the same for a list whose things are links
    /// of their own (`things`; the planner, 2026-12-26). Those that know more decide each of them afresh after it; what they can't stays
    /// the next agent's, never a question to the person. Nil: there's no such list, it's settled, or nobody is shown another.
    private func looksBeyond(_ lone: [(key: String, item: Found)], on page: PageRead, _ tries: inout Tries) async throws -> Pass? {
        guard deciders.looks != nil, !lone.contains(where: { decided[$0.key] != nil }), let its = things(lone, on: page) else { return nil }
        let options = its.things.map { $0.item.options[0] }
        let item = Found(kind: .choice, elements: [], options: options, readable: options.allSatisfy { readable(page.elements[$0].text) })
        guard try await Self.pick(among: Array(options.indices), of: Self.choice(item, on: page), by: deciders.pick) == nil else { return nil }
        leftByItsBrief.formUnion(lone.map(\.key))
        return beyond(nil, item, on: page, &tries)
    }

    // MARK: Going back once from the last page (milestone 9; the planner, 2026-12-27)

    /// One of the site's questions with its options, as a page showed it: a group of a form's or of links, or a list whose things are links of
    /// their own.
    public struct Shown: Sendable, Equatable {
        /// The page's address, for going back to it.
        public var address: String
        public var asked: Choice
        /// Its place among those decided; nil for a list of links of their own, which have one each.
        fileprivate var key: String?

        init(address: String, asked: Choice, key: String? = nil) { (self.address, self.asked, self.key) = (address, asked, key) }
    }
    /// Each of them on the run's own pages, as it was last shown there, in the order they first came. On Threshold's side alone.
    public private(set) var shown: [Shown] = []

    /// The boxes each form had when a page last showed it, by the page's path and where the form goes.
    private var boxes: [[String]: Set<[String]>] = [:]
    private static func boxes(of form: Int, on page: PageRead) -> (place: [String], its: Set<[String]>) {
        let its = page.elements.filter { $0.structure.form == form && $0.kind != .button }
        return ([page.path, its.lazy.compactMap(\.structure.action).first ?? ""], Set(its.map { [$0.structure.name ?? $0.text, $0.structure.control] }))
    }

    private func note(_ found: [Found], shownOn page: PageRead) {
        if goingBack == nil {
            for form in Set(page.elements.compactMap(\.structure.form)) { let had = Self.boxes(of: form, on: page); boxes[had.place] = had.its }
        }
        let keyed = Self.keyed(found, on: page)
        var all = keyed.filter { !$0.item.lone && !$0.item.options.isEmpty && [.choice, .dateAndTime, .count].contains($0.item.kind) }
            .map { Shown(address: page.address, asked: Self.choice($0.item, on: page), key: $0.key) }
        if let list = things(keyed.filter(\.item.lone), on: page) {
            all.append(Shown(address: page.address, asked: Self.choice(Found(kind: .choice, elements: [], options: list.things.map { $0.item.options[0] }), on: page), key: nil))
        }
        for one in all where one.asked.options.count > 1 && !one.asked.options.allSatisfy(\.isEmpty) {
            if let place = shown.firstIndex(where: { $0.address == one.address && $0.key == one.key && $0.asked.heading == one.asked.heading }) { shown[place] = one } else { shown.append(one) }
        }
    }

    /// The one question to answer another way, and the place of that answer among its options.
    public struct PutRight: Sendable, Equatable {
        public var shown: Shown
        public var place: Int
        /// What Threshold's hand entered in the forms that went, all that anybody did, where the site's last page says all of it: one that comes
        /// back empty then goes once more, with that and this one question answered anew. Nil where it doesn't: such a form ends the run.
        public var record: [Entry]?

        public init(_ shown: Shown, place: Int, record: [Entry]? = nil) { (self.shown, self.place, self.record) = (shown, place, record) }
    }

    /// What was decided before home went back.
    private struct Known {
        var key: String
        var made: Made
        var pick: Pick
    }
    /// `isAnother`: the one put right is a thing of a list that leads to it, and it's been picked anew: what comes after is another thing's.
    /// `again`: the pages whose form went and came back empty. `since`: how much was on record of the hand's before home went back.
    private var goingBack: (right: PutRight, before: [Known], isAnother: Bool, again: Set<String>, since: Int)?

    /// Home goes back once from the site's last page, with one question to answer another way: each question of a page's that was decided
    /// before is answered the same again where the page still offers it, that one as `right` says, and any other as those that know most
    /// decide it. What's on record of the run so far stays. Nobody outside may see a page after this.
    public func goBack(putting right: PutRight) {
        if deciders.beyond != nil { goesOn(from: Unsettled(kind: right.shown.asked.kind, required: false, preset: false, readable: false), nil) }
        deciders.settles = nil
        goingBack = (right, decided.compactMap { key, pick in
            // What stood as the site had it was nobody's choice, and is looked at anew.
            guard pick.by != .site, pick.by != .handoff, let its = made[key] else { return nil }
            return Known(key: key, made: its, pick: pick)
        }, false, [], entered.count)
        // A sign-in that's done, and what the handoff fills, have nothing on a page to go over.
        for key in made.keys { decided[key] = nil }
        (made, leftToAgent, leftByItsBrief, askedAlone) = ([:], [:], [], [])
        (ruledOut, notFree, theirs, ahead, seen, visited, open) = ([:], [:], [], [], [], [], [:])
        checkedValues = []
        (lastPath, gate, looksAt, handedOn, noneFits, notSettled) = (nil, nil, nil, nil, nil, nil)
    }

    /// What `item` is answered with where home has gone back: the one question as it was put right, and any other as it was answered before,
    /// by the page's own question and the option's own words and time. Nil: neither, and it's decided as on any page.
    ///
    private func chosenBefore(_ item: Found, _ key: String, on page: PageRead) throws -> (pick: Pick, words: String?)? {
        guard let goingBack else { return nil }
        let asked = Self.asked(item, on: page), right = goingBack.right
        func only(_ place: Int, of other: Choice) -> Int? {
            guard other.options.indices.contains(place) else { return nil }
            let places = asked.options.indices.filter { asked.options[$0] == other.options[place] && asked.whens[$0] == other.whens[place] }
            // A list may link to one thing twice, by its picture and by its name.
            return places.count == 1 || Set(places.map { asked.targets[$0] ?? "\($0)" }).count == 1 ? places.first : nil
        }
        let same = goingBack.before.filter { $0.key == key }
        let known = same.isEmpty ? goingBack.before.filter { known in known.made.seen.last.map { $0.asked.kind == asked.kind && $0.asked.heading == asked.heading } == true } : same
        func answer(_ known: Known) -> Int? {
            guard let last = known.made.seen.last else { return nil }
            return item.options.isEmpty ? (known.made.words == nil ? nil : 0) : only(last.place, of: last.asked)
        }
        let isRight = item.lone ? right.shown.key == nil && right.shown.address == page.address : right.shown.key == key
        if isRight, let place = only(right.place, of: right.shown.asked) {
            // A list whose things are links leads to one of them; an answer on a form leads nowhere.
            if right.shown.asked.targets.allSatisfy({ $0 != nil }) { self.goingBack?.isAnother = true }
            // Whoever picked that very one before, it's still theirs.
            let its = known.first { answer($0) == place }?.pick
            return (Pick(index: place, by: its?.by ?? .localLayer, rule: its?.rule, source: its?.source), nil)
        }
        // An item's own list has one answer, and its other links none.
        guard !isRight, !(item.lone && right.shown.address == page.address) else { return nil }
        let found = known.compactMap { known in answer(known).map { (place: $0, known: known) } }
        guard let first = found.first, found.allSatisfy({ $0.place == first.place && $0.known.made.words == first.known.made.words }) else { return nil }
        var pick = first.known.pick
        pick.index = first.place
        return (pick, first.known.made.words)
    }

    /// Whether a form of this page's went already and comes back empty, as `found` has its questions. It may have gone for good, and ends the run
    /// unless the site's last page says all that was sent (`PutRight.record`; the planner, 2026-12-27). The same questions on another page, or
    /// once another item is picked, are of a form that never went.
    private func meetsAgain(_ found: [(key: String, item: Found)], on page: PageRead) throws {
        guard let goingBack, !goingBack.isAnother, !goingBack.again.contains(page.path) else { return }
        let isEmpty = found.contains { key, item in
            goingBack.before.contains { $0.key == key && $0.made.sent && $0.made.path == page.path } && Self.isEmpty(item, on: page) && Self.isPosted(item, on: page)
        }
        guard isEmpty else { return }
        guard goingBack.right.record != nil else { throw Stop(description: Self.notSaid) }
        self.goingBack?.again.insert(page.path)
    }
    private static func isPosted(_ item: Found, on page: PageRead) -> Bool { (item.elements + item.options).contains { page.elements[$0].structure.posts } }

    /// Before `button` sends a form that went already: it goes only with what it went with, but for the one question put right, whose answer
    /// alone may be another. Nobody can have entered more: what isn't on record there is no agent's to act on.
    func goesAgain(by button: PageElement, on page: PageRead) throws {
        guard let goingBack, goingBack.again.contains(page.path), button.kind == .button, let form = button.structure.form else { return }
        let its = page.elements.filter { $0.structure.form == form && $0.kind != .button }
        // One that asks nothing sends nothing that was entered.
        guard its.contains(where: \.structure.posts) else { return }
        guard let action = its.lazy.compactMap(\.structure.action).first else { throw Stop(description: Self.notAsItWas) }
        // One that asks something else now, or no longer asks something, isn't the form that went.
        let asks = Self.boxes(of: form, on: page)
        guard boxes[asks.place] == asks.its else { throw Stop(description: Self.notAsItWas) }
        func sent(_ entries: some Sequence<Entry>) -> Set<[String]> {
            Set(entries.compactMap { entry in if case .field(form: action, let name) = entry.place { [name, entry.value] } else { nil } })
        }
        let before = sent(goingBack.right.record ?? []), now = sent(entered.dropFirst(goingBack.since)), gone = before.subtracting(now), come = now.subtracting(before)
        let isRight = goingBack.right.shown.address == page.address && gone.count == 1 && come.count == 1 && gone.first?.first == come.first?.first
        guard gone.isEmpty && come.isEmpty || isRight else { throw Stop(description: Self.notAsItWas) }
    }
    nonisolated public static let notAsItWas = "a form that went already came back empty, and it can't be filled as it was"
    nonisolated public static let notSaid = "a form that went already came back empty, and the last page didn't say all that was sent"

    /// Whether nothing stands in a form's own boxes that `item` asks with. Links and buttons hold nothing, and are never empty.
    private static func isEmpty(_ item: Found, on page: PageRead) -> Bool {
        let boxes = (item.elements + item.options).map { page.elements[$0] }.filter { $0.kind != .link && $0.kind != .button }
        return !boxes.isEmpty && boxes.allSatisfy { box in
            switch box.value {
            case .none, .checked(false), .selected(false): true
            case .text(let words): !words.contains { !$0.isWhitespace }
            case .checked(true), .selected(true): false
            }
        }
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
    nonisolated static func isControl(_ kind: OutlineKind) -> Bool {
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
