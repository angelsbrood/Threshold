import Fields
import Foundation
import MockShop

/// The mock shop as a run reaches it: the demo endpoint, and what its checks expect of it.
public enum DemoShop {
    /// The name a room reaches the shop's storefront by.
    public static let host = "shop.threshold.test"
    /// The endpoint's origin: what signals checkout, and the one page the filler fills.
    public static let endpoint = "http://\(host)"
    /// A second host the shop serves in check mode: a look-alike checkout that needs no cart.
    public static let lookalikeHost = "lookalike.threshold.test"

    /// What the shop must receive for the ten fields: the synthetic profile's values, written
    /// out here rather than taken from the filler's own shaping.
    public static let expected: [String: String] = [
        "name": "Ottoline Quaxby", "email": "ottoline.quaxby@example.test", "tel": "+1 202 555 0147",
        "street-address": "77 Lanternwick Quay", "postal-code": "94110", "country": "US",
        "cc-name": "Ottoline Quaxby", "cc-number": "4242424242424242", "cc-exp": "12/39", "cc-csc": "737",
    ]
    /// The fields the standard checkout asks for, sorted as an `AuthorizationRequest` sorts them.
    public static let asked: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]

    /// A value as it is, and as a form body or a URL would encode it.
    public static func encodings(_ value: String) -> [String] {
        Array(Set([value, formEncoded(value), value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value]))
    }

    /// A value as a form body encodes it: spaces as "+".
    public static func formEncoded(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "*-._ ")
        return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value).replacingOccurrences(of: " ", with: "+")
    }
}

/// Why a run or a command can't go ahead. Not a usage error, so threshold-dev shows no usage hint after it.
public struct Refusal: Error, CustomStringConvertible {
    public let description: String

    public init(description: String) {
        self.description = description
    }
}

// MARK: - Waiting on the shop's records

@MainActor
extension Shop {
    /// The first record after the first `mark` records that matches, waiting up to `timeout` for one.
    public func waitForRecord(after mark: Int, timeout: Duration = .seconds(10), _ match: (ShopRecord) -> Bool) async -> ShopRecord? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let found = records.dropFirst(mark).first(where: match) { return found }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The newest layout report for `page` after the first `mark` records, waiting up to `timeout`
    /// for one. Only a shop in check mode makes them.
    public func layout(page: String, after mark: Int = 0, timeout: Duration = .seconds(10)) async -> PageLayout? {
        let prefix = "/__layout?"
        func isReport(_ record: ShopRecord) -> Bool {
            guard record.kind == .request, let target = record.target, target.hasPrefix(prefix) else { return false }
            return QueryString.parse(target.dropFirst(prefix.count))["page"] == page
        }
        guard await waitForRecord(after: mark, timeout: timeout, isReport) != nil else { return nil }
        let report = records.dropFirst(mark).last(where: isReport)
        return report?.target.flatMap { PageLayout(QueryString.parse($0.dropFirst(prefix.count))) }
    }
}
