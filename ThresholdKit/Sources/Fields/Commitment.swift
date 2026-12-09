import Foundation

/// What a task commits the person to (milestone 6 breadth), as the endpoint's threshold signal
/// named it: an order placed, a slot booked, a message sent. Every task ends at one, a page
/// where something binding happens. The phone shows it on the release sheet before Face ID,
/// by kind, and the release key signs it (`ReleaseProof`), so the Mac takes a release only for
/// the commitment the phone showed. Families differ only in its shape: an order's lines and
/// total, a booking's service, time, place and price, a message's recipient and text. None of
/// it is a value of the person's.
public struct Commitment: Sendable, Equatable, Codable, CustomStringConvertible {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// Lines of items, each with a quantity, and a total.
        case order
        /// A service at a time, at a place, and its price.
        case booking
        /// A message to a recipient: sending it is the act.
        case message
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

        public init(what: String, detail: String? = nil, quantity: Int? = nil, unitMinor: Int? = nil) {
            self.what = what
            self.detail = detail
            self.quantity = quantity
            self.unitMinor = unitMinor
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

    public var kind: Kind
    /// In the order the endpoint listed them, which is the order the sheet shows and the proof
    /// signs. A message has none.
    public var lines: [Line]
    /// A booking's time. The endpoint gives it in whole seconds, so it signs the same on both ends.
    public var when: DateInterval?
    /// A booking's place or provider.
    public var at: String?
    /// A message's recipient.
    public var to: String?
    /// A message's body.
    public var text: String?
    /// Nil when the endpoint shows no total.
    public var total: Total?

    public init(kind: Kind, lines: [Line] = [], when: DateInterval? = nil, at: String? = nil, to: String? = nil, text: String? = nil,
                total: Total? = nil) {
        self.kind = kind
        self.lines = lines
        self.when = when
        self.at = at
        self.to = to
        self.text = text
        self.total = total
    }

    /// An order: its lines and its total.
    public static func order(_ lines: [Line], total: Total? = nil) -> Commitment {
        Commitment(kind: .order, lines: lines, total: total)
    }

    /// Whether the sheet can show it whole, so the person sees everything the proof signs:
    /// - an order: at least one line, each with a name and a quantity of one or more;
    /// - a booking: its service, by a name, and its time;
    /// - a message: its recipient and a text;
    ///
    /// and nothing the sheet doesn't show for its kind. The Mac asks the phone only with such
    /// a commitment, and the phone reviews nothing else.
    public var isShowable: Bool {
        let named = { (text: String?) in !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        switch kind {
        case .order:
            return !lines.isEmpty && lines.allSatisfy { named($0.what) && ($0.quantity ?? 0) >= 1 }
                && when == nil && at == nil && to == nil && text == nil
        case .booking:
            return lines.count == 1 && lines.allSatisfy { named($0.what) && $0.quantity == nil } && when != nil
                && (at == nil || named(at)) && to == nil && text == nil
        case .message:
            return lines.isEmpty && named(to) && named(text) && when == nil && at == nil && total == nil
        }
    }

    /// What the commitment counts, for the count check against the brief's: an order's
    /// quantities, one slot for a booking, one message. Nil when there's nothing to count: an
    /// order with no lines, a booking with no time, a message with no recipient.
    public var count: Int? {
        switch kind {
        case .order: lines.isEmpty ? nil : lines.reduce(0) { $0 + ($1.quantity ?? 0) }
        case .booking: when == nil ? nil : 1
        case .message: to == nil ? nil : 1
        }
    }

    /// Why `held`, the commitment as the endpoint holds or took it, isn't this one, or nil when
    /// it is: the same kind, the same lines (names, details, quantities and unit prices) in the
    /// same order, the same time, place, recipient and text, and the same total when this one
    /// has one. The one rule for the handoff's stop and the report's check (2026-12-08). A
    /// message's text is never quoted.
    public func mismatch(_ held: Commitment) -> String? {
        let party = kind == .order ? "the shop's" : "the endpoint's"
        guard held.kind == kind else { return "\(party) was \(held.kind.article), not \(kind.article)" }
        guard held.lines == lines else {
            // The same lines at another price: the report names the line and its price, since
            // the commitment's words show no unit price.
            let unpriced = { (lines: [Line]) in lines.map { Line(what: $0.what, detail: $0.detail, quantity: $0.quantity) } }
            if unpriced(held.lines) == unpriced(lines), let line = zip(held.lines, lines).first(where: { $0.unitMinor != $1.unitMinor })?.0 {
                let currency = total?.currency ?? held.total?.currency
                let price = line.unitMinor.map { minor in
                    currency.map { Total(minorUnits: minor, currency: $0).shown(locale: Locale(identifier: "en_US")) } ?? "\(minor) in minor units"
                }
                return "\(party) price for \(line.what) was \(price ?? "none")"
            }
            return "\(party) was \(Commitment(kind: kind, lines: held.lines).description)"
        }
        if held.when != when { return "\(party) time was \(held.when.map(Self.shown) ?? "none")" }
        if held.at != at { return "\(party) place was \(held.at ?? "none")" }
        if held.to != to { return "\(party) recipient was \(held.to ?? "none")" }
        if held.text != text { return "\(party) text was another, of \(held.text?.count ?? 0) characters" }
        if let total, held.total != total {
            return "\(party) total was " + (held.total.map { $0.shown(locale: Locale(identifier: "en_US")) } ?? "none")
        }
        return nil
    }

    /// The commitment in a report's words, never a message's text:
    /// - "Plain white t-shirt M ×1, total $18.00";
    /// - "Haircut, 2026-12-10 09:00–09:30 UTC, at Studio Fennick, total $40.00";
    /// - "a message to Ash, 42 characters".
    public var description: String {
        let total = total.map { ", total \($0.shown(locale: Locale(identifier: "en_US")))" } ?? ""
        switch kind {
        case .order:
            return lines.map { "\($0.what)\($0.detail.map { " \($0)" } ?? "") ×\($0.quantity ?? 0)" }.joined(separator: ", ") + total
        case .booking:
            let service = lines.map { "\($0.what)\($0.detail.map { " \($0)" } ?? "")" }.joined(separator: ", ")
            return [service, when.map(Self.shown), at.map { "at \($0)" }].compactMap { $0 }.joined(separator: ", ") + total
        case .message:
            return "a message to \(to ?? "no one"), \(text?.count ?? 0) characters"
        }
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
}

extension Commitment.Kind {
    /// "an order", "a booking", "a message".
    public var article: String {
        switch self {
        case .order: "an order"
        case .booking: "a booking"
        case .message: "a message"
        }
    }
}
