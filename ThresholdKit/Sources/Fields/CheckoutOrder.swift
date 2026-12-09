import Foundation

/// The order a release is for, as the endpoint's checkout signal named it: each item's name,
/// size and quantity, and the total when the checkout shows one. The phone shows it on the
/// release sheet before Face ID, and the release key signs it (`ReleaseProof`), so the Mac takes
/// a release only for the order the phone showed. None of it is a value of the person's.
public struct CheckoutOrder: Sendable, Equatable, Codable, CustomStringConvertible {
    public struct Line: Sendable, Equatable, Codable {
        /// The item's name, as the endpoint gives it.
        public var name: String
        /// Empty when the item has no size.
        public var size: String
        public var quantity: Int

        public init(name: String, size: String, quantity: Int) {
            self.name = name
            self.size = size
            self.quantity = quantity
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

    /// In the order the endpoint listed them, which is the order the sheet shows and the proof signs.
    public var lines: [Line]
    /// Nil when the checkout shows no total.
    public var total: Total?

    public init(lines: [Line], total: Total? = nil) {
        self.lines = lines
        self.total = total
    }

    /// Whether the sheet can show it whole: at least one line, each with a name and a quantity
    /// of one or more. The Mac asks the phone only with such an order, and the phone reviews
    /// nothing else.
    public var isShowable: Bool {
        !lines.isEmpty && lines.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.quantity >= 1 }
    }

    /// Why `shop`, the order as the endpoint holds or took it, isn't this one, or nil when it
    /// is: the same names, sizes and quantities in the same order, and the same total when this
    /// one has one. The one rule for the handoff's stop and the report's check (2026-12-08).
    public func mismatch(_ shop: CheckoutOrder) -> String? {
        guard shop.lines == lines else { return "the shop's was \(CheckoutOrder(lines: shop.lines).description)" }
        if let total, shop.total != total {
            return "the shop's total was " + (shop.total.map { $0.shown(locale: Locale(identifier: "en_US")) } ?? "none")
        }
        return nil
    }

    /// The order in a report's words: "Plain white t-shirt M ×1, total $18.00".
    public var description: String {
        let items = lines.map { "\($0.name)\($0.size.isEmpty ? "" : " \($0.size)") ×\($0.quantity)" }.joined(separator: ", ")
        return items + (total.map { ", total \($0.shown(locale: Locale(identifier: "en_US")))" } ?? "")
    }
}
