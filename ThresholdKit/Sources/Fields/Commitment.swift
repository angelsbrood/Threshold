import Foundation

/// What a task commits the person to (milestone 6 breadth), as the endpoint's threshold signal
/// named it: an order placed, a slot booked, a message sent, a form submitted, a booking
/// changed. Every task that commits ends at one, a page where something binding happens. The
/// phone shows it on the release sheet before Face ID, and the release key signs it
/// (`ReleaseProof`), so the Mac takes a release only for the commitment the phone showed. None
/// of it is a value of the person's.
///
/// Since milestone 9, A1, a commitment is the site's facts (`Fact`), each a label, a typed value
/// and an origin. Until A5 it also keeps the kind a kind path made it as (milestone 7, B4), and
/// its parts, each a role and a typed value, are its facts read through that kind's descriptor
/// (`CommitmentKind`, `CommitmentParts`); `lines`, `when`, `at`, `to`, `text` and `total` read and
/// write the parts of those roles, as the three first kinds hold them.
public struct Commitment: Sendable, Equatable, Codable, CustomStringConvertible {
    /// A kind of commitment, by its descriptor's id (B4): data, not a closed list. Any id
    /// decodes. Whether the phone can show a commitment is read from its facts, never its kind
    /// (`isShowable`, milestone 9, ahead of A5).
    public struct Kind: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible, ExpressibleByStringLiteral {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(stringLiteral value: String) {
            rawValue = value
        }

        public init(from decoder: Decoder) throws {
            rawValue = try decoder.singleValueContainer().decode(String.self)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        public var description: String { rawValue }

        /// Lines of items, each with a quantity, and a total.
        public static let order: Kind = "order"
        /// A service at a time, at a place, and its price.
        public static let booking: Kind = "booking"
        /// A message to a recipient: sending it is the act.
        public static let message: Kind = "message"
        /// A form submitted: a return, an application, a registration.
        public static let form: Kind = "form"
        /// A cancellation or a change to an existing booking or order, by its reference.
        public static let change: Kind = "change"
        /// Something found out: no commitment, and nothing released.
        public static let answer: Kind = "answer"
        /// A sign-in to a site behind one (milestone 8, C3): no task's kind but a step of one,
        /// released with Face ID like any release.
        public static let signIn: Kind = "signIn"
        /// A visit booked on a patient portal behind an outline (milestone 8, C5).
        public static let visit: Kind = "visit"
        /// No kind (milestone 9, A1, until A5 takes the kinds away): a commitment of facts alone,
        /// as a site's record holds it. It has no descriptor; it's showable by its facts
        /// (`isShowable`), which C2's sheet shows.
        public static let factsOnly: Kind = ""

        /// Its registered descriptor, or nil.
        public var descriptor: CommitmentKind? { CommitmentKinds.descriptor(self) }

        /// "an order", "a booking", "a message".
        public var article: String { descriptor?.words.article ?? "a \(rawValue)" }
    }

    /// The roles the first kinds' parts take, which `lines`, `when` and the rest read.
    public enum Role {
        public static let line = "line"
        public static let when = "when"
        public static let at = "at"
        public static let to = "to"
        public static let text = "text"
        public static let total = "total"
        public static let reference = "reference"
        public static let action = "action"
        public static let answer = "answer"
        /// What a form is, or what a change's reference holds: "Ask for a payment break". A
        /// visit's provider (C5).
        public static let subject = "subject"
        /// A visit's provider's focus (C5): "Headaches and migraine".
        public static let focus = "focus"
        /// A time the endpoint already holds, under the record's own label: the time a change's
        /// booking is for ("Booked for"), held typed, never in the booking's words (milestone 9).
        public static let held = "held"
        /// The order a part of each role takes when it's set and the kind has no descriptor.
        static let order = [line, subject, held, when, at, to, reference, action, answer, text, total]
    }

    /// One thing committed to. An order's lines map one to one onto its items: `what` is the
    /// item's name, `detail` its size. A booking's line is its service.
    public struct Line: Sendable, Equatable, Codable {
        /// The item's or the service's name, as the endpoint gives it.
        public var what: String
        /// Nil when it has none, such as an item with no size.
        public var detail: String?
        /// How many: an order's lines always have one; a booking's line has none.
        public var quantity: Int?
        /// One item's price in the total's minor units, or nil when the endpoint names none.
        public var unitMinor: Int?
        /// What the detail is, as the endpoint's own record names it: an option's label, "Ticket"
        /// for "Adult" (milestone 8, B4). Nil when it names none; then the JSON has no key for it.
        public var detailLabel: String?

        public init(what: String, detail: String? = nil, quantity: Int? = nil, unitMinor: Int? = nil, detailLabel: String? = nil) {
            self.what = what
            self.detail = detail
            self.quantity = quantity
            self.unitMinor = unitMinor
            self.detailLabel = detailLabel
        }
    }

    /// An amount in the currency's minor units (cents for USD), and the currency's ISO 4217 code.
    public struct Total: Sendable, Equatable, Codable {
        public var minorUnits: Int
        public var currency: String

        public init(minorUnits: Int, currency: String) {
            self.minorUnits = minorUnits
            self.currency = currency
        }

        /// The total as the sheet shows it, in `locale`'s currency format: "$38.00".
        public func shown(locale: Locale = .current) -> String {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.locale = locale
            formatter.currencyCode = currency
            let digits = formatter.maximumFractionDigits
            let amount = Decimal(minorUnits) / pow(Decimal(10), digits)
            return formatter.string(from: amount as NSDecimalNumber) ?? "\(currency) \(amount)"
        }
    }

    /// A part's type: what the release signs it as (`ReleaseProof`), by this byte.
    public enum PartType: UInt8, Sendable, Codable, CaseIterable {
        case text = 1
        case time = 2
        case money = 3
        case count = 4
        case party = 5
        case reference = 6
        case line = 7

        /// Its name, as JSON keys a part's value.
        public var name: String {
            switch self {
            case .text: "text"
            case .time: "time"
            case .money: "money"
            case .count: "count"
            case .party: "party"
            case .reference: "reference"
            case .line: "line"
            }
        }
    }

    /// A part's typed value. A time is in whole seconds, as the endpoint gives it, so it signs
    /// the same on both ends.
    public enum Value: Sendable, Equatable {
        case text(String)
        case time(DateInterval)
        case money(Total)
        case count(Int)
        /// Who or where: a recipient, a provider, a shop.
        case party(String)
        /// The endpoint's reference for something existing, such as a booking's.
        case reference(String)
        case line(Line)

        public var type: PartType {
            switch self {
            case .text: .text
            case .time: .time
            case .money: .money
            case .count: .count
            case .party: .party
            case .reference: .reference
            case .line: .line
            }
        }

        /// Its words, when it's words.
        public var words: String? {
            switch self {
            case .text(let words), .party(let words), .reference(let words): words
            default: nil
            }
        }
    }

    /// One part: its role in the kind, the endpoint's own label for it when the kind's slot
    /// takes one (a form's question), and its value.
    public struct Part: Sendable, Equatable, Codable {
        public var role: String
        public var label: String?
        public var value: Value

        public init(_ role: String, _ value: Value, label: String? = nil) {
            self.role = role
            self.label = label
            self.value = value
        }

        private enum CodingKeys: String, CodingKey {
            case role, label, text, time, money, count, party, reference, line
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            role = try container.decode(String.self, forKey: .role)
            label = try container.decodeIfPresent(String.self, forKey: .label)
            let present = PartType.allCases.filter { container.contains(CodingKeys(rawValue: $0.name)!) }
            guard present.count == 1, let type = present.first else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a part holds one typed value"))
            }
            let key = CodingKeys(rawValue: type.name)!
            switch type {
            case .text: value = .text(try container.decode(String.self, forKey: key))
            case .time: value = .time(try container.decode(DateInterval.self, forKey: key))
            case .money: value = .money(try container.decode(Total.self, forKey: key))
            case .count: value = .count(try container.decode(Int.self, forKey: key))
            case .party: value = .party(try container.decode(String.self, forKey: key))
            case .reference: value = .reference(try container.decode(String.self, forKey: key))
            case .line: value = .line(try container.decode(Line.self, forKey: key))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(role, forKey: .role)
            try container.encodeIfPresent(label, forKey: .label)
            let key = CodingKeys(rawValue: value.type.name)!
            switch value {
            case .text(let words), .party(let words), .reference(let words): try container.encode(words, forKey: key)
            case .time(let interval): try container.encode(interval, forKey: key)
            case .money(let total): try container.encode(total, forKey: key)
            case .count(let count): try container.encode(count, forKey: key)
            case .line(let line): try container.encode(line, forKey: key)
            }
        }
    }

    /// The kind a kind path made it as, or `factsOnly`. Transitional (milestone 9, A1 to A5): it
    /// says how the facts read as parts, and isn't signed.
    public var kind: Kind
    /// The site's name, as its record holds it: "Quillmoor Auctions". Nil when it names none.
    public var site: String?
    /// The site's own words for the act that commits, as its button says: "Place bid". Nil when
    /// it names none.
    public var action: String?
    /// The site's facts, in the site's order (milestone 9, A1): the one stored truth, which the
    /// sheet shows and the release signs.
    public var facts: [Fact]
    /// What the phone makes from a grant and puts into the site's form (milestone 8, C5's note
    /// and journal summary), each under the site's label for it: signed as what it is, its words
    /// never in the commitment. Empty for most.
    public var made: [Made]

    /// One thing the phone makes for the site's form: the site's label for it, and which of the
    /// things the phone can make it is (`ReleaseContentKind`, a closed set as the value types are).
    public struct Made: Sendable, Hashable, Codable {
        public var label: String
        public var made: ReleaseContentKind

        public init(_ label: String, _ made: ReleaseContentKind) {
            self.label = label
            self.made = made
        }

        private enum CodingKeys: String, CodingKey, CaseIterable { case label, made }

        public init(from decoder: any Decoder) throws {
            let container = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
            label = try container.decode(String.self, forKey: AnyKey("label"))
            made = try container.decode(ReleaseContentKind.self, forKey: AnyKey("made"))
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a made thing with no label"))
            }
        }
    }

    /// Its parts, in the order the endpoint gave them: the facts read through the kind
    /// (`CommitmentParts`, transitional); setting them rewrites the facts of the parts that
    /// changed, a time in the zone the facts already hold (a site's record's, milestone 9, A2),
    /// since a part's time has none, and keeps the facts of the parts that didn't.
    public var parts: [Part] {
        get { CommitmentParts.parts(facts, kind: kind) }
        set { facts = CommitmentParts.facts(newValue, kind: kind, zone: CommitmentParts.zone(of: facts), keeping: facts) }
    }

    /// A kind path's commitment: its parts kept as facts, a time in `zone`, the zone its site
    /// shows times in (UTC when it names none), and what its kind has the phone make.
    public init(kind: Kind, parts: [Part], zone: String? = nil) {
        self.kind = kind
        facts = CommitmentParts.facts(parts, kind: kind, zone: zone ?? CommitmentParts.zone)
        made = CommitmentParts.made(kind)
    }

    /// A kind path's commitment from a site's record of facts, which the site's spec makes as the
    /// kind's parts would (milestone 9, A2: the kit's), and what its kind has the phone make.
    /// Transitional, as the kind is.
    public init(kind: Kind, facts: [Fact]) {
        self.kind = kind
        self.facts = facts
        made = CommitmentParts.made(kind)
    }

    /// A commitment of facts alone, as a site's record holds them (milestone 9, A1): no kind.
    public init(site: String? = nil, action: String? = nil, facts: [Fact], made: [Made] = []) {
        kind = .factsOnly
        self.site = site
        self.action = action
        self.facts = facts
        self.made = made
    }

    /// The first kinds' commitment, its parts in their roles' order: lines, time, place,
    /// recipient, text, total.
    public init(kind: Kind, lines: [Line] = [], when: DateInterval? = nil, at: String? = nil, to: String? = nil, text: String? = nil,
                total: Total? = nil, zone: String? = nil) {
        var parts = lines.map { Part(Role.line, .line($0)) }
        if let when { parts.append(Part(Role.when, .time(when))) }
        if let at { parts.append(Part(Role.at, .party(at))) }
        if let to { parts.append(Part(Role.to, .party(to))) }
        if let text { parts.append(Part(Role.text, .text(text))) }
        if let total { parts.append(Part(Role.total, .money(total))) }
        self.init(kind: kind, parts: parts, zone: zone)
    }

    /// An order: its lines and its total.
    public static func order(_ lines: [Line], total: Total? = nil) -> Commitment {
        Commitment(kind: .order, lines: lines, total: total)
    }

    // MARK: - The first kinds' parts

    /// The lines, in order. A message has none.
    public var lines: [Line] {
        get { parts.compactMap { part in if part.role == Role.line, case .line(let line) = part.value { line } else { nil } } }
        set { replace(Role.line, with: newValue.map { Part(Role.line, .line($0)) }) }
    }

    /// A booking's time.
    public var when: DateInterval? {
        get { value(Role.when).flatMap { if case .time(let interval) = $0 { interval } else { nil } } }
        set { replace(Role.when, with: newValue.map { [Part(Role.when, .time($0))] } ?? []) }
    }

    /// A booking's place or provider.
    public var at: String? {
        get { value(Role.at)?.words }
        set { replace(Role.at, with: newValue.map { [Part(Role.at, .party($0))] } ?? []) }
    }

    /// A message's recipient.
    public var to: String? {
        get { value(Role.to)?.words }
        set { replace(Role.to, with: newValue.map { [Part(Role.to, .party($0))] } ?? []) }
    }

    /// A message's body.
    public var text: String? {
        get { value(Role.text)?.words }
        set { replace(Role.text, with: newValue.map { [Part(Role.text, .text($0))] } ?? []) }
    }

    /// Nil when the endpoint shows no total.
    public var total: Total? {
        get { value(Role.total).flatMap { if case .money(let total) = $0 { total } else { nil } } }
        set { replace(Role.total, with: newValue.map { [Part(Role.total, .money($0))] } ?? []) }
    }

    /// The parts of `role`, in order.
    public func parts(_ role: String) -> [Part] {
        parts.filter { $0.role == role }
    }

    /// The first part of `role`'s value.
    public func value(_ role: String) -> Value? {
        parts.first { $0.role == role }?.value
    }

    /// Puts `new` where `role`'s parts were, or, with none, where the kind's slots (or the
    /// first kinds' roles) place it.
    public mutating func replace(_ role: String, with new: [Part]) {
        if let first = parts.firstIndex(where: { $0.role == role }) {
            let before = parts[..<first].filter { $0.role != role }
            parts = before + new + parts[first...].filter { $0.role != role }
            return
        }
        let order = kind.descriptor?.slots.map(\.role) ?? Role.order
        let rank = { (role: String) in order.firstIndex(of: role) ?? order.count }
        let at = parts.firstIndex { rank($0.role) > rank(role) } ?? parts.count
        parts.insert(contentsOf: new, at: at)
    }

    // MARK: - Coding

    /// Dialects 3 and 4's keys, and before B4 the first kinds' fields: a card kept on the phone,
    /// a run's log.
    private enum LegacyKeys: String, CodingKey {
        case kind, parts
        case lines, when, at, to, text, total
    }

    /// Dialect 5's keys (milestone 9, A1).
    private static let keys: Set<String> = ["kind", "site", "action", "facts", "made"]

    /// Reads a commitment as dialect 5 writes it, its facts: any other key is refused with its
    /// path, and so is a released value, which only a site's record holds after the release. Or
    /// as earlier dialects wrote it, its kind and parts (milestone 7, B4) or its kind's fields
    /// (milestone 6 breadth), into facts through the kind. A decoder that reads what was kept
    /// (`CodingUserInfoKey.keptCommitments`) reads all three into facts alone, with no kind.
    public init(from decoder: Decoder) throws {
        let kept = decoder.userInfo[.keptCommitments] as? Bool == true
        if try decoder.container(keyedBy: AnyKey.self).contains(AnyKey("facts")) {
            let container = try Strict.container(decoder, known: Self.keys)
            let facts = try container.decode([Fact].self, forKey: AnyKey("facts"))
            if let index = facts.firstIndex(where: { $0.origin == .released }) {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey("facts")],
                                                        debugDescription: "facts[\(index)] was released: a commitment holds no released value"))
            }
            self.init(site: try container.decodeIfPresent(String.self, forKey: AnyKey("site")),
                      action: try container.decodeIfPresent(String.self, forKey: AnyKey("action")), facts: facts,
                      made: try container.decodeIfPresent([Made].self, forKey: AnyKey("made")) ?? [])
            kind = kept ? .factsOnly : try container.decodeIfPresent(Kind.self, forKey: AnyKey("kind")) ?? .factsOnly
            return
        }
        if kept {
            self.init(facts: try KeptCommitment.facts(from: decoder))
            return
        }
        let container = try decoder.container(keyedBy: LegacyKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        if let parts = try container.decodeIfPresent([Part].self, forKey: .parts) {
            self.init(kind: kind, parts: parts)
        } else {
            self.init(kind: kind, lines: try container.decodeIfPresent([Line].self, forKey: .lines) ?? [],
                      when: try container.decodeIfPresent(DateInterval.self, forKey: .when), at: try container.decodeIfPresent(String.self, forKey: .at),
                      to: try container.decodeIfPresent(String.self, forKey: .to), text: try container.decodeIfPresent(String.self, forKey: .text),
                      total: try container.decodeIfPresent(Total.self, forKey: .total))
        }
    }

    /// Dialect 5's form: the kind while it has one (until A5), the site and its action when they're
    /// named, the facts, and what's made when there is something.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        if kind != .factsOnly { try container.encode(kind, forKey: AnyKey("kind")) }
        try container.encodeIfPresent(site, forKey: AnyKey("site"))
        try container.encodeIfPresent(action, forKey: AnyKey("action"))
        try container.encode(facts, forKey: AnyKey("facts"))
        if !made.isEmpty { try container.encode(made, forKey: AnyKey("made")) }
    }

    /// Whether the phone can show it whole, so the person sees everything the proof signs, read
    /// from its facts alone, with no kind looked up (milestone 9: the planner took this piece of
    /// A5 ahead, since C2's sheet, which shows facts, waited on it). It holds a fact, and each is
    /// well formed (`Fact.problem`) and renders by its type in words that aren't blank
    /// (`Fact.Value.shown`, which has a form for every one of the 13 types). A commitment with no
    /// facts isn't showable, nor one holding a fact the person couldn't see, since the release
    /// signs them all. The Mac asks the phone only with such a commitment (`PhoneAuthorizer`,
    /// `FieldCheck`, `RunHandoff`), and the phone reviews nothing else (`PhoneLink`). A kind's
    /// shape is its descriptor's (`CommitmentKind.admits(_:)`), until A5.
    public var isShowable: Bool {
        !facts.isEmpty && facts.allSatisfy { fact in
            fact.problem == nil && !fact.value.shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: - Through the kind's descriptor

    /// What the commitment counts, for the count check against the brief's: an order's
    /// quantities, one slot for a booking, one message. Nil when there's nothing to count: an
    /// order with no lines, a booking with no time, a message with no recipient, a kind with no
    /// descriptor.
    public var count: Int? {
        kind.descriptor?.counted(self)
    }

    /// Why `held`, the commitment as the endpoint holds or took it, isn't this one, or nil when
    /// it is: the same kind, the same lines (names, details, quantities, unit prices and details'
    /// labels) in the same order, the same other parts, and the same total when this one has one;
    /// then every fact, by its label, group and value, so a fact on one side only is a difference
    /// (milestone 9, A1: the planner's review of the audit). The one rule for the handoff's stop
    /// and the report's check (2026-12-08). The person's own words (a message's text) are never
    /// quoted.
    public func mismatch(_ held: Commitment) -> String? {
        if kind == .factsOnly || held.kind == .factsOnly { return Self.mismatch(facts: facts, held: held.facts) }
        let descriptor = kind.descriptor
        let party = descriptor?.words.holder ?? "the endpoint's"
        guard held.kind == kind else { return "\(party) was \(held.kind.article), not \(kind.article)" }
        guard held.lines == lines else {
            // The same lines under another label (milestone 8, B4): the report names the line and
            // the label, since the commitment's words show no label and would read as the same.
            let unlabelled = { (lines: [Line]) in lines.map { Line(what: $0.what, detail: $0.detail, quantity: $0.quantity, unitMinor: $0.unitMinor) } }
            if unlabelled(held.lines) == unlabelled(lines), let line = zip(held.lines, lines).first(where: { $0.detailLabel != $1.detailLabel })?.0 {
                return "\(party) option for \(line.what) was \(line.detailLabel ?? "none")"
            }
            // The same lines at another price: the report names the line and its price, since
            // the commitment's words show no unit price.
            let unpriced = { (lines: [Line]) in lines.map { Line(what: $0.what, detail: $0.detail, quantity: $0.quantity, detailLabel: $0.detailLabel) } }
            if unpriced(held.lines) == unpriced(lines), let line = zip(held.lines, lines).first(where: { $0.unitMinor != $1.unitMinor })?.0 {
                let currency = total?.currency ?? held.total?.currency
                let price = line.unitMinor.map { minor in
                    currency.map { Total(minorUnits: minor, currency: $0).shown(locale: Locale(identifier: "en_US")) } ?? "\(minor) in minor units"
                }
                return "\(party) price for \(line.what) was \(price ?? "none")"
            }
            return "\(party) was \(Commitment(kind: kind, lines: held.lines).description)"
        }
        // The other parts, by role: the kind's slots' order, then any other role either holds.
        let slotted = (descriptor?.slots.map(\.role) ?? Role.order).filter { $0 != Role.line && $0 != Role.total }
        let others = (parts + held.parts).map(\.role).filter { !slotted.contains($0) && $0 != Role.line && $0 != Role.total }
        var seen = Set<String>()
        for role in (slotted + others) where seen.insert(role).inserted {
            let mine = parts(role), theirs = held.parts(role)
            guard mine != theirs else { continue }
            let report = descriptor?.slot(role)?.report
            let noun = report?.noun ?? role
            if report?.style == .characters {
                return "\(party) \(noun) was another, of \(Self.characters(theirs)) characters"
            }
            return "\(party) \(noun) was " + (theirs.isEmpty ? "none" : theirs.map(Self.shown).joined(separator: ", "))
        }
        if let total, held.total != total {
            return "\(party) total was " + (held.total.map { $0.shown(locale: Locale(identifier: "en_US")) } ?? "none")
        }
        return Self.mismatch(facts: facts, held: held.facts)
    }

    /// Why `held`'s facts aren't `facts` (milestone 9, A1), or nil when they are: the first fact
    /// either holds that the other doesn't, by its label, group and value (its origin is where it
    /// came from, not what it says), in the site's order; a text typed into the site by its
    /// length, never its words.
    static func mismatch(facts: [Fact], held: [Fact]) -> String? {
        struct Said: Equatable {
            var label: String
            var group: Int?
            var value: Fact.Value
        }
        let mine = facts.map { Said(label: $0.label, group: $0.group, value: $0.value) }
        let theirs = held.map { Said(label: $0.label, group: $0.group, value: $0.value) }
        guard mine != theirs else { return nil }
        if let index = theirs.firstIndex(where: { !mine.contains($0) }) {
            let fact = held[index]
            let value = fact.isQuotable ? fact.value.shown : "another, of \(fact.value.words?.count ?? 0) characters"
            return "the site's \(fact.label) was \(value)"
        }
        if let index = mine.firstIndex(where: { !theirs.contains($0) }) {
            return "the site's record has no \(facts[index].label)"
        }
        return "the site's facts were in another order"
    }

    /// The commitment in a report's words, never the person's own words:
    /// - "Plain white t-shirt M ×1, total $18.00";
    /// - "Haircut, 2026-12-10 09:00–09:30 UTC, at Studio Fennick, total $40.00";
    /// - "a message to Ash, 42 characters";
    /// - of facts alone (milestone 9, A1), each as "label: value", a typed text by its length:
    ///   "Lot: Walnut writing desk, Maximum bid: $60.00".
    public var description: String {
        kind == .factsOnly ? facts.map(\.description).joined(separator: ", ") : described(time: Self.shown)
    }

    /// The commitment as `description` gives it, with its times as a page shows them in
    /// `timeZone`, "Thursday 10 December 2026, 12:00–12:30" (milestone 8, A3: the judge's typed
    /// lines, read beside a page whose times are the site's own).
    public func described(in timeZone: TimeZone) -> String {
        kind == .factsOnly ? description : described { Self.shown($0, in: timeZone) }
    }

    private func described(time: (DateInterval) -> String) -> String {
        let descriptor = kind.descriptor
        let slots = descriptor?.slots ?? []
        var segments: [String] = []
        var described = Set<String>()
        for slot in slots where slot.report.style != .total {
            described.insert(slot.role)
            let held = parts(slot.role)
            switch slot.report.style {
            case .counted, .named:
                for part in held {
                    guard case .line(let line) = part.value else { continue }
                    let named = "\(line.what)\(line.detail.map { " \($0)" } ?? "")"
                    segments.append(slot.report.style == .counted ? "\(named) ×\(line.quantity ?? 0)" : named)
                }
            case .characters:
                segments.append("\(Self.characters(held)) characters")
            case .value:
                if held.isEmpty, let missing = slot.report.missing {
                    segments.append(slot.report.prefix + missing)
                }
                segments += held.map { slot.report.prefix + Self.shown($0, time: time) }
            case .total:
                break
            }
        }
        // A part no slot describes: a kind with no descriptor, or a part beyond its slots.
        segments += parts.filter { !described.contains($0.role) && $0.role != Role.total }.map { Self.shown($0, time: time) }
        if let lead = descriptor?.words.lead {
            segments = segments.isEmpty ? [lead] : ["\(lead) \(segments[0])"] + segments.dropFirst()
        }
        let total = total.map { ", total \($0.shown(locale: Locale(identifier: "en_US")))" } ?? ""
        return segments.joined(separator: ", ") + total
    }

    /// How many characters `parts`' words hold in all: what a report says of the person's own words.
    static func characters(_ parts: [Part]) -> Int {
        parts.reduce(0) { $0 + ($1.value.words?.count ?? 0) }
    }

    /// A part in a report's words: a line's name and detail, a time, an amount, a count, the
    /// words of the rest; a label before its value.
    static func shown(_ part: Part) -> String {
        shown(part, time: shown)
    }

    static func shown(_ part: Part, time: (DateInterval) -> String) -> String {
        let value: String = switch part.value {
        case .text(let words), .party(let words), .reference(let words): words
        case .time(let interval): time(interval)
        case .money(let total): total.shown(locale: Locale(identifier: "en_US"))
        case .count(let count): String(count)
        case .line(let line): "\(line.what)\(line.detail.map { " \($0)" } ?? "")\(line.quantity.map { " ×\($0)" } ?? "")"
        }
        return part.label.map { "\($0): \(value)" } ?? value
    }

    /// A time in a report's words: "2026-12-10 09:00–09:30 UTC".
    static func shown(_ interval: DateInterval) -> String {
        let day = DateFormatter(), time = DateFormatter()
        for formatter in [day, time] {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
        }
        day.dateFormat = "yyyy-MM-dd HH:mm"
        time.dateFormat = "HH:mm"
        return "\(day.string(from: interval.start))–\(time.string(from: interval.end)) UTC"
    }

    /// A time as a page shows it in `timeZone`: "Thursday 10 December 2026, 12:00–12:30".
    static func shown(_ interval: DateInterval, in timeZone: TimeZone) -> String {
        let day = DateFormatter(), time = DateFormatter()
        for formatter in [day, time] {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
        }
        day.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        time.dateFormat = "HH:mm"
        return "\(day.string(from: interval.start))–\(time.string(from: interval.end))"
    }
}
