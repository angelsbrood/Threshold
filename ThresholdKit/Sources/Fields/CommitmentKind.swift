import Foundation
import Synchronization

/// A kind of commitment as data (milestone 7, B4): the parts its commitment holds, what it
/// counts, what it may be filled with, its words in a report, and how the phone shows each
/// part. Nothing that runs a task or draws the phone's sheet asks which kind it is: each asks
/// the kind's descriptor. A new kind is a new descriptor, registered in `CommitmentKinds`, and
/// a register of words for the local layer (`Register`, in Local): no file that runs a task
/// and no phone view changes for it.
///
/// The phone shows only a commitment its descriptor admits (`admits(_:)`), so the person sees
/// every part the release signs. A kind the phone has no descriptor for isn't shown. A kind
/// with no slots commits to nothing (`commits`): an answer, whose result is typed rows read
/// from the endpoint's records (`Answer`), with nothing released and no Face ID.
public struct CommitmentKind: Sendable, Equatable, Codable {
    /// Its id, as the commitment names it.
    public var kind: Commitment.Kind
    /// The parts its commitment holds, in the order the sheet shows them and the release signs
    /// them.
    public var slots: [Slot]
    /// What it counts for the count check against the brief.
    public var count: CountRule
    /// The fields a commitment of this kind may be filled with, by autocomplete token: an
    /// order's delivery and payment, a booking's name and contact, a message's nothing.
    public var fills: Set<AutofillField>
    /// Its words in a report and a refusal.
    public var words: Words
    /// How the phone shows it.
    public var sheet: Sheet
    /// The person's own content a release for it carries beside the values (milestone 8, C5),
    /// which the phone makes: a visit's note and journal summary. Nil for none.
    public var content: [ReleaseContentKind]?
    /// The words some endpoints keep of their own (milestone 8, B4), or nil: an order's on the
    /// demo shop, milestone 6's. Elsewhere the phone shows `sheet`'s, and the slots' details.
    public var register: Register?

    public init(kind: Commitment.Kind, slots: [Slot], count: CountRule, fills: Set<AutofillField>, words: Words, sheet: Sheet,
                content: [ReleaseContentKind]? = nil, register: Register? = nil) {
        self.content = content
        self.register = register
        self.kind = kind
        self.slots = slots
        self.count = count
        self.fills = fills
        self.words = words
        self.sheet = sheet
    }

    /// One part a commitment of the kind may hold.
    public struct Slot: Sendable, Equatable, Codable {
        /// Its role, which names it in the commitment and in the release's bytes.
        public var role: String
        /// The part's type.
        public var type: Commitment.PartType
        /// At least one such part.
        public var required: Bool
        /// More than one such part.
        public var repeats: Bool
        /// Its words aren't blank: a text's, a party's, a reference's, a line's name.
        public var named: Bool
        /// Whether each part carries the endpoint's own label for it, such as a form's question.
        public var labelled: Bool
        /// A line's quantity: one or more, none, or either.
        public var quantity: Quantity
        /// Its words in a report.
        public var report: Report
        /// How the phone shows it.
        public var shown: Shown

        public init(_ role: String, _ type: Commitment.PartType, required: Bool = false, repeats: Bool = false, named: Bool = true,
                    labelled: Bool = false, quantity: Quantity = .any, report: Report, shown: Shown) {
            self.role = role
            self.type = type
            self.required = required
            self.repeats = repeats
            self.named = named
            self.labelled = labelled
            self.quantity = quantity
            self.report = report
            self.shown = shown
        }

        public enum Quantity: String, Sendable, Codable {
            /// One or more.
            case required
            /// None.
            case absent
            /// Either.
            case any
        }

        /// How a report names the part, and what a mismatch calls it.
        public struct Report: Sendable, Equatable, Codable {
            public enum Style: String, Sendable, Codable {
                /// A line's name and detail, then its quantity: "Tee M ×2".
                case counted
                /// A line's name and detail: "Haircut 30 minutes".
                case named
                /// The value after `prefix`: "at Studio Fennick".
                case value
                /// Never the words, only how many characters in all: the person's own words, a
                /// form's answers.
                case characters
                /// The total, at the end: ", total $40.00".
                case total
            }
            public var style: Style
            /// What a mismatch calls it: "time", "place", "recipient".
            public var noun: String
            /// Before the value: "at ", "to ".
            public var prefix: String
            /// Said when it's missing, or nil to leave it out: "no one".
            public var missing: String?

            public init(_ style: Style, noun: String, prefix: String = "", missing: String? = nil) {
                self.style = style
                self.noun = noun
                self.prefix = prefix
                self.missing = missing
            }
        }

        /// How the phone shows the part: its row on the release sheet, and how the card's phrase
        /// names it.
        public struct Shown: Sendable, Equatable, Codable {
            public enum Row: String, Sendable, Codable {
                /// A line counted and priced: its name and detail, its price and quantity.
                case item
                /// Named: a line's name with its detail beside it, or any other part's words, as the
                /// row's title.
                case named
                /// The value beside the slot's label.
                case value
                /// The person's own words, hidden while Threshold isn't in front.
                case hidden
                /// The total, in a headline row.
                case total
            }
            public enum Phrase: String, Sendable, Codable {
                /// The lines as a list: "1 × Plain white t-shirt and 2 × Canvas tote bag".
                case counted
                /// Each line's name.
                case named
                /// The value, through `phrase`'s template: "at {value}".
                case value
                /// The time, as the sheet shows it.
                case time
                /// The amount, in its currency.
                case amount
                /// Left out of the phrase.
                case none
            }
            public var row: Row
            /// The row's label, such as "When".
            public var label: String?
            /// A line's detail, through a template: "{detail} minutes". Nil shows it as it is.
            public var detail: String?
            /// The row's accessibility identifier.
            public var id: String
            /// How the card's phrase names it.
            public var phrase: Phrase
            /// The phrase's template for a value: "at {value}".
            public var template: String?

            public init(_ row: Row, label: String? = nil, detail: String? = nil, id: String, phrase: Phrase = .none, template: String? = nil) {
                self.row = row
                self.label = label
                self.detail = detail
                self.id = id
                self.phrase = phrase
                self.template = template
            }
        }
    }

    /// What a kind counts: its lines' quantities, one when a part is there, or nothing.
    public struct CountRule: Sendable, Equatable, Codable {
        public enum Way: String, Sendable, Codable {
            case quantities
            case presence
            case nothing
        }
        public var way: Way
        public var role: String?

        public init(_ way: Way, _ role: String? = nil) {
            self.way = way
            self.role = role
        }
    }

    /// The kind in a report's words.
    public struct Words: Sendable, Equatable, Codable {
        /// "an order".
        public var article: String
        /// The endpoint, holding it: "the shop's", "the endpoint's".
        public var holder: String
        /// Where the endpoint holds it: "cart", "booking".
        public var holds: String
        /// The approved one, in a refusal: "the order approved", "the one approved".
        public var approved: String
        /// Before its first part in a description, or nil: "a message" makes "a message to Ash".
        public var lead: String?

        public init(article: String, holder: String = "the endpoint's", holds: String, approved: String = "the one approved", lead: String? = nil) {
            self.article = article
            self.holder = holder
            self.holds = holds
            self.approved = approved
            self.lead = lead
        }
    }

    /// The phone's words for the kind, as templates: `{host}` is the endpoint's address,
    /// `{countdown}` how long the ask stays open, `{summary}` the commitment in a phrase,
    /// `{label}` the profile's label, and a role's name its value; `{to|host}` is the recipient,
    /// or the host without one. A template is its own localization key, with `%@` for each
    /// slot, as the app's string catalog holds it.
    public struct Sheet: Sendable, Equatable, Codable {
        /// The sheet's question: "Book at {host}?".
        public var title: String
        /// The section's header: "Booking".
        public var header: String
        /// How long the ask stays open: "{host} holds this time for {countdown}.".
        public var held: String
        /// Once the ask was withdrawn or expired: "Nothing was sent to {host}.".
        public var nothingSent: String
        /// After Don't Send: "Not sent. {host} got nothing.".
        public var notSent: String
        /// Past the ask's expiry: "{host} stopped holding this time.".
        public var expired: String
        /// A finished card's line: "Booked {summary}, as {label}.".
        public var completed: String
        /// The card's block for the endpoint: "The booking: {summary}.".
        public var block: String
        /// The block while Threshold isn't in front, when it shows the person's words: "The
        /// message: to {to}, hidden.". Nil when the block hides nothing.
        public var blockHidden: String?

        public init(title: String, header: String, held: String, nothingSent: String, notSent: String, expired: String, completed: String,
                    block: String, blockHidden: String? = nil) {
            self.title = title
            self.header = header
            self.held = held
            self.nothingSent = nothingSent
            self.notSent = notSent
            self.expired = expired
            self.completed = completed
            self.block = block
            self.blockHidden = blockHidden
        }
    }

    /// An endpoint's own words for the kind (milestone 8, B4): on `hosts`, its sheet and each
    /// slot's detail template by role, in place of the kind's. The demo shop's orders say "The
    /// shop holds this order", as they have since milestone 6; another site's, a cinema's tickets,
    /// name the site by its address. A line's detail shows under the site's own label wherever it
    /// names one, the shop's "Size: M" and the cinema's "Ticket: Adult" (milestone 8, B4).
    public struct Register: Sendable, Equatable, Codable {
        /// The endpoints' hosts, without a scheme: "shop.threshold.test".
        public var hosts: Set<String>
        public var sheet: Sheet
        /// A slot's detail template by its role, "{detail} minutes"; none today.
        public var details: [String: String]

        public init(hosts: Set<String>, sheet: Sheet, details: [String: String] = [:]) {
            self.hosts = hosts
            self.sheet = sheet
            self.details = details
        }
    }

    /// How the phone shows the kind on `host`: the register's sheet there, else the kind's.
    public func sheet(on host: String) -> Sheet {
        guard let register, register.hosts.contains(host) else { return sheet }
        return register.sheet
    }

    /// The template for a line's detail in `slot` on `host`: the register's there, else the
    /// slot's; nil shows the detail as it is.
    public func detail(_ slot: Slot, on host: String) -> String? {
        guard let register, register.hosts.contains(host) else { return slot.shown.detail }
        return register.details[slot.role] ?? slot.shown.detail
    }

    /// The template for `line`'s detail in `slot` on `host` (milestone 8, B4, the person's call):
    /// under the endpoint's own label when the line carries one, "{label}: {detail}" ("Ticket:
    /// Adult"), filled from the line's `detailLabel`; else as `detail(_:on:)` gives it.
    public func detail(_ slot: Slot, of line: Commitment.Line, on host: String) -> String? {
        line.detailLabel == nil ? detail(slot, on: host) : "{label}: {detail}"
    }

    /// Whether a task of this kind commits to anything: a kind with no slots, an answer, doesn't,
    /// and has nothing to release.
    public var commits: Bool { !slots.isEmpty }

    /// The slot for `role`, if the kind has one.
    public func slot(_ role: String) -> Slot? {
        slots.first { $0.role == role }
    }

    /// Whether the phone can show `commitment` whole, so the person sees every part the release
    /// signs: it's this kind's, and the kind commits to something; each part fills one of its
    /// slots, by role and type, in the slots' order; each slot holds as many parts as it allows;
    /// named parts aren't blank; labelled slots' parts carry a label and others none; and each
    /// line's quantity is as its slot asks.
    public func admits(_ commitment: Commitment) -> Bool {
        guard commitment.kind == kind, commits else { return false }
        let blank = { (text: String?) in (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var position = 0
        var counts: [String: Int] = [:]
        for part in commitment.parts {
            guard let index = slots.firstIndex(where: { $0.role == part.role }), index >= position else { return false }
            position = index
            let slot = slots[index]
            guard part.value.type == slot.type, slot.labelled ? !blank(part.label) : part.label == nil else { return false }
            counts[slot.role, default: 0] += 1
            switch part.value {
            case .text(let words), .party(let words), .reference(let words):
                if slot.named, blank(words) { return false }
            case .line(let line):
                if slot.named, blank(line.what) { return false }
                switch slot.quantity {
                case .required: if (line.quantity ?? 0) < 1 { return false }
                case .absent: if line.quantity != nil { return false }
                case .any: break
                }
            case .count(let count):
                if count < 0 { return false }
            case .time, .money:
                break
            }
        }
        return slots.allSatisfy { slot in
            let count = counts[slot.role] ?? 0
            return (!slot.required || count >= 1) && (slot.repeats || count <= 1)
        }
    }

    /// What `commitment` counts under the kind's rule, or nil when there's nothing to count.
    public func counted(_ commitment: Commitment) -> Int? {
        guard let role = count.role else { return nil }
        let parts = commitment.parts.filter { $0.role == role }
        switch count.way {
        case .quantities:
            guard !parts.isEmpty else { return nil }
            return parts.reduce(0) { sum, part in
                if case .line(let line) = part.value { sum + (line.quantity ?? 0) } else { sum }
            }
        case .presence: return parts.isEmpty ? nil : 1
        case .nothing: return nil
        }
    }
}

/// The kinds this build knows (milestone 7, B4): the order, the booking and the message
/// (milestone 6 breadth), the form and the change. More register at launch, as data: a test's
/// kind, or one read from JSON.
public enum CommitmentKinds {
    private static let registry = Mutex<[Commitment.Kind: CommitmentKind]>(
        Dictionary(uniqueKeysWithValues: (builtIn + access + outlined).map { ($0.kind, $0) }))

    /// The kinds this build ships with.
    public static let builtIn: [CommitmentKind] = [order, booking, message, form, change, answer]
    /// The steps of a task released like a commitment (milestone 8, C3): the sign-in. Never a
    /// task's kind, so no register, route or set holds them.
    public static let access: [CommitmentKind] = [signIn]
    /// The kinds a site behind an outline commits to (milestone 8, C5): the clinic's visit.
    public static let outlined: [CommitmentKind] = [visit]

    /// The registered descriptor for `kind`, or nil.
    public static func descriptor(_ kind: Commitment.Kind) -> CommitmentKind? {
        registry.withLock { $0[kind] }
    }

    /// Every registered kind, by id.
    public static var all: [CommitmentKind] {
        registry.withLock { Array($0.values) }.sorted { $0.kind.rawValue < $1.kind.rawValue }
    }

    /// Registers `descriptor`, replacing any of the same id.
    public static func register(_ descriptor: CommitmentKind) {
        registry.withLock { $0[descriptor.kind] = descriptor }
    }

    /// Registers each kind in `json`, an array of descriptors.
    @discardableResult
    public static func register(json: Data) throws -> [CommitmentKind] {
        let kinds = try JSONDecoder().decode([CommitmentKind].self, from: json)
        kinds.forEach(register)
        return kinds
    }
}

extension CommitmentKinds {
    private typealias Slot = CommitmentKind.Slot
    private static let total = Slot(Commitment.Role.total, .money, named: false, report: .init(.total, noun: "total"),
                                    shown: .init(.total, id: "release.order.total", phrase: .amount))

    /// The demo shop's host, whose orders keep milestone 6's words (`CommitmentKind.Register`).
    public static let shopHost = "shop.threshold.test"

    /// Lines of items, each with a quantity, and a total: filled with a delivery and a payment.
    /// On any site the sheet names it by its address and shows a line's detail as it is (a
    /// cinema's "Adult", milestone 8, B4); on the demo shop, its own register, byte for byte.
    public static let order = CommitmentKind(
        kind: .order,
        slots: [
            Slot(Commitment.Role.line, .line, required: true, repeats: true, quantity: .required, report: .init(.counted, noun: "lines"),
                 shown: .init(.item, id: "release.order.line", phrase: .counted)),
            total,
        ],
        count: .init(.quantities, Commitment.Role.line),
        fills: AutofillField.fulfilment,
        words: .init(article: "an order", holder: "the shop's", holds: "cart", approved: "the order approved"),
        sheet: .init(title: "Send your details to {host}?", header: "Order", held: "{host} holds this order for {countdown}.",
                     nothingSent: "Nothing was sent to {host}.", notSent: "Not sent. {host} got nothing.",
                     expired: "{host} stopped holding this order.", completed: "Ordered {summary}, to {label}.", block: "The order: {summary}."),
        register: CommitmentKind.Register(hosts: [shopHost],
                                          sheet: .init(title: "Send your details to {host}?", header: "Order", held: "The shop holds this order for {countdown}.",
                                                       nothingSent: "Nothing was sent to the shop.", notSent: "Not sent. The shop got nothing.",
                                                       expired: "The shop stopped holding this order.", completed: "Ordered {summary}, to {label}.",
                                                       block: "The order: {summary}.")))

    /// A service at a time, at a place, and its price: filled with a name and a contact.
    public static let booking = CommitmentKind(
        kind: .booking,
        slots: [
            Slot(Commitment.Role.line, .line, required: true, quantity: .absent, report: .init(.named, noun: "service"),
                 shown: .init(.named, id: "release.booking.service", phrase: .named)),
            Slot(Commitment.Role.when, .time, required: true, named: false, report: .init(.value, noun: "time"),
                 shown: .init(.value, label: "When", id: "release.booking.when", phrase: .time)),
            Slot(Commitment.Role.at, .party, report: .init(.value, noun: "place", prefix: "at "),
                 shown: .init(.value, label: "Where", id: "release.booking.at", phrase: .value, template: "at {value}")),
            total,
        ],
        count: .init(.presence, Commitment.Role.when),
        fills: AutofillField.contact,
        words: .init(article: "a booking", holds: "booking"),
        sheet: .init(title: "Book at {host}?", header: "Booking", held: "{host} holds this time for {countdown}.",
                     nothingSent: "Nothing was sent to {host}.", notSent: "Not sent. {host} got nothing.",
                     expired: "{host} stopped holding this time.", completed: "Booked {summary}, as {label}.", block: "The booking: {summary}."))

    /// A message to a recipient: sending it is the act, so it's filled with nothing.
    public static let message = CommitmentKind(
        kind: .message,
        slots: [
            Slot(Commitment.Role.to, .party, required: true, report: .init(.value, noun: "recipient", prefix: "to ", missing: "no one"),
                 shown: .init(.value, label: "To", id: "release.message.to", phrase: .value, template: "to {value}")),
            Slot(Commitment.Role.text, .text, required: true, report: .init(.characters, noun: "text"),
                 shown: .init(.hidden, id: "release.message.text")),
        ],
        count: .init(.presence, Commitment.Role.to),
        fills: [],
        words: .init(article: "a message", holds: "message", lead: "a message"),
        sheet: .init(title: "Send this message to {to|host}?", header: "Message", held: "This stays open for {countdown}.",
                     nothingSent: "Nothing was sent to {host}.", notSent: "Not sent. {host} got nothing.", expired: "This request expired.",
                     completed: "Sent a message {summary}.", block: "The message: “{text}”, to {to}.", blockHidden: "The message: to {to}, hidden."))
}

extension CommitmentKinds {
    /// A form submitted: which form, who it goes to, each answer under the form's own question,
    /// and its fee when it has one; filled with a name, a contact and an address.
    public static let form = CommitmentKind(
        kind: .form,
        slots: [
            Slot(Commitment.Role.subject, .text, required: true, report: .init(.value, noun: "form"),
                 shown: .init(.named, id: "release.form.subject", phrase: .value, template: "“{value}”")),
            // A time the form is about, under the record's own label ("Sailing"): held typed, never
            // in the subject's words (milestone 9, the planner's 13:20).
            Slot(Commitment.Role.when, .time, labelled: true, report: .init(.value, noun: "time"),
                 shown: .init(.value, id: "release.form.when", phrase: .time)),
            Slot(Commitment.Role.to, .party, report: .init(.value, noun: "recipient", prefix: "to "),
                 shown: .init(.value, label: "To", id: "release.form.to", phrase: .value, template: "to {value}")),
            Slot(Commitment.Role.answer, .text, repeats: true, labelled: true, report: .init(.characters, noun: "answers"),
                 shown: .init(.value, id: "release.form.answer")),
            Slot(Commitment.Role.total, .money, named: false, report: .init(.total, noun: "total"),
                 shown: .init(.total, id: "release.form.total", phrase: .amount)),
        ],
        count: .init(.presence, Commitment.Role.subject),
        fills: AutofillField.contact.union(AutofillField.address),
        words: .init(article: "a form", holds: "form"),
        sheet: .init(title: "Send this form to {to|host}?", header: "Form", held: "{host} holds this form for {countdown}.",
                     nothingSent: "Nothing was sent to {host}.", notSent: "Not sent. {host} got nothing.", expired: "{host} stopped holding this form.",
                     completed: "Sent {summary}, as {label}.", block: "The form: {summary}."))

    /// A sign-in to a site behind one (DESIGN-Outline, section 8.1): the site, and what
    /// Threshold chooses there for the task, which the site holds as a draft; filled with the
    /// site's entry in the vault's sign-ins compartment, put by Threshold into its own room.
    public static let signIn = CommitmentKind(
        kind: .signIn,
        slots: [
            Slot(Commitment.Role.at, .party, required: true, report: .init(.value, noun: "site"),
                 shown: .init(.named, id: "release.signIn.at", phrase: .value)),
            Slot(Commitment.Role.subject, .text, report: .init(.value, noun: "choices"),
                 shown: .init(.value, label: "On this task", id: "release.signIn.subject", phrase: .value)),
        ],
        count: .init(.presence, Commitment.Role.at),
        fills: [.username, .currentPassword, .oneTimeCode],
        words: .init(article: "a sign-in", holder: "the site's", holds: "sign-in", approved: "the sign-in approved"),
        sheet: .init(title: "Sign in to {at|host}?", header: "Sign-in", held: "This stays open for {countdown}.",
                     nothingSent: "Nothing was sent to {at|host}.", notSent: "Not signed in. {at|host} got nothing.",
                     expired: "This sign-in expired.", completed: "Signed in to {at|host} with Face ID.", block: "The sign-in: {summary}."))

    /// A visit booked on a patient portal (DESIGN-Outline, section 8.2): the reason, the provider
    /// with their focus, the time, at the clinic; filled with a contact. The phone sends the
    /// person's note and their journal's summary with it, which no descriptor holds.
    public static let visit = CommitmentKind(
        kind: .visit,
        slots: [
            Slot(Commitment.Role.line, .line, required: true, quantity: .absent, report: .init(.named, noun: "reason"),
                 shown: .init(.named, id: "release.visit.reason", phrase: .named)),
            Slot(Commitment.Role.subject, .text, required: true, report: .init(.value, noun: "provider", prefix: "with "),
                 shown: .init(.value, label: "With", id: "release.visit.with", phrase: .value, template: "with {value}")),
            Slot(Commitment.Role.focus, .text, report: .init(.value, noun: "focus"),
                 shown: .init(.value, label: "Focus", id: "release.visit.focus")),
            Slot(Commitment.Role.when, .time, required: true, named: false, report: .init(.value, noun: "time"),
                 shown: .init(.value, label: "When", id: "release.visit.when", phrase: .time)),
            Slot(Commitment.Role.at, .party, report: .init(.value, noun: "clinic", prefix: "at "),
                 shown: .init(.value, label: "Where", id: "release.visit.at", phrase: .value, template: "at {value}")),
        ],
        count: .init(.presence, Commitment.Role.when),
        fills: AutofillField.contact,
        words: .init(article: "a visit", holder: "the clinic's", holds: "visit", approved: "the visit approved"),
        sheet: .init(title: "Book this visit with {at|host}?", header: "Visit", held: "{at|host} holds this time for {countdown}.",
                     nothingSent: "Nothing was sent to {at|host}.", notSent: "Not booked. {at|host} got nothing.",
                     expired: "{at|host} stopped holding this time.", completed: "Booked {summary}.", block: "The visit: {summary}."),
        content: [.note, .summary])

    /// A cancellation or a change to something existing, by its reference: what the reference
    /// holds, the reference, the change, and the new time for a move; filled with a name and a
    /// contact.
    public static let change = CommitmentKind(
        kind: .change,
        slots: [
            Slot(Commitment.Role.subject, .text, required: true, report: .init(.value, noun: "booking"),
                 shown: .init(.named, id: "release.change.subject", phrase: .value, template: "“{value}”")),
            // The time the booking is for, under the record's own label ("Booked for"): held typed,
            // never in the booking's words (milestone 9).
            Slot(Commitment.Role.held, .time, labelled: true, report: .init(.value, noun: "booked time"),
                 shown: .init(.value, id: "release.change.held", phrase: .time)),
            Slot(Commitment.Role.reference, .reference, required: true, report: .init(.value, noun: "reference", prefix: "reference "),
                 shown: .init(.value, label: "Reference", id: "release.change.reference", phrase: .value, template: "{value}")),
            Slot(Commitment.Role.action, .text, required: true, report: .init(.value, noun: "change"),
                 shown: .init(.value, label: "Change", id: "release.change.action")),
            Slot(Commitment.Role.when, .time, named: false, report: .init(.value, noun: "new time", prefix: "to "),
                 shown: .init(.value, label: "New time", id: "release.change.when", phrase: .time)),
            Slot(Commitment.Role.total, .money, named: false, report: .init(.total, noun: "total"),
                 shown: .init(.total, id: "release.change.total", phrase: .amount)),
        ],
        count: .init(.presence, Commitment.Role.reference),
        fills: AutofillField.contact,
        words: .init(article: "a change", holds: "change"),
        sheet: .init(title: "Make this change at {host}?", header: "Change", held: "{host} holds this change for {countdown}.",
                     nothingSent: "Nothing was sent to {host}.", notSent: "Not sent. {host} got nothing.", expired: "{host} stopped holding this change.",
                     completed: "Changed {summary}, as {label}.", block: "{action}: {summary}."))
}

extension CommitmentKinds {
    /// An answer: something found out, with no commitment. Its result is typed rows from the
    /// endpoint's records (`Answer`); its sheet's words for a release are never used, as it asks
    /// for none.
    public static let answer = CommitmentKind(
        kind: .answer,
        slots: [],
        count: .init(.nothing),
        fills: [],
        words: .init(article: "an answer", holds: "answer"),
        sheet: .init(title: "Nothing to send to {host}", header: "Answer", held: "Nothing is held.", nothingSent: "Nothing was sent to {host}.",
                     notSent: "Nothing was sent to {host}.", expired: "Nothing was sent to {host}.", completed: "Found “{summary}”, from {host}.",
                     block: "The answer, from {host}: “{summary}”."))
}

/// A template's pieces (B4): its words, and each `{slot}` between them, as the phone builds its
/// localization key from them.
public enum Template {
    public enum Piece: Sendable, Equatable {
        case words(String)
        /// A slot's name, and the name to fall back on when it has no value: `{to|host}`.
        case slot(String, fallback: String?)
    }

    public static func pieces(_ template: String) -> [Piece] {
        var pieces: [Piece] = []
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            if open > rest.startIndex { pieces.append(.words(String(rest[..<open]))) }
            let name = rest[rest.index(after: open)..<close].split(separator: "|", maxSplits: 1).map(String.init)
            pieces.append(.slot(name.first ?? "", fallback: name.count > 1 ? name[1] : nil))
            rest = rest[rest.index(after: close)...]
        }
        if !rest.isEmpty { pieces.append(.words(String(rest))) }
        return pieces
    }

    /// `template` with each slot's value, as `values` gives them; a slot with none is empty.
    public static func filled(_ template: String, _ values: [String: String]) -> String {
        pieces(template).map { piece in
            switch piece {
            case .words(let words): words
            case .slot(let name, let fallback): values[name] ?? fallback.flatMap { values[$0] } ?? ""
            }
        }.joined()
    }
}
