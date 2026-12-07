import Fields
import Foundation
import MockShop

/// What the browser sent the endpoint before the seal, checked for personal details
/// (milestone 4, item 4). Nothing judges between decision points, and the provider is told
/// never to type personal information, so the endpoint's own log is where an invented email or
/// phone number would show: every form posted is the cart's, carrying only a product and a
/// size; every query is a search's; and nothing sent holds a personal detail's shape or a
/// value of the profile's. A report says what it checked by count, never what it looks for.
/// A name typed as a search can't be told from a product: the provider's instructions and the
/// request log's screen are what stand in front of that.
enum EndpointLog {
    struct Finding: Equatable, CustomStringConvertible {
        enum Kind: Equatable {
            /// A form posted other than the cart's, or the cart's with other fields.
            case form
            /// A query string other than a search's.
            case query
            /// A personal detail's shape, or a profile value, in what was sent.
            case personalDetail
        }

        var seq: Int
        var method: String
        /// The path, never the query.
        var path: String
        var kind: Kind

        var description: String {
            let what = switch kind {
            case .form: "a form other than the cart's product and size"
            case .query: "a query other than a search's"
            case .personalDetail: "something shaped like a personal detail"
            }
            return "\(method) \(path) (request \(seq)): \(what)"
        }
    }

    /// The requests to `host` before the signal (all of them when there was none), and what's
    /// wrong with any of them.
    static func check(_ records: [ShopRecord], host: String) -> (checked: Int, findings: [Finding]) {
        let signal = records.first { $0.kind == .checkoutSignal }?.seq
        let sent = records.filter { record in
            record.kind == .request && record.authority == host && !(record.target ?? "").hasPrefix("/__layout")
                && signal.map { record.seq < $0 } ?? true
        }
        var findings: [Finding] = []
        for record in sent {
            let target = record.target ?? ""
            let (path, query) = split(target)
            let method = record.method ?? "?"
            func found(_ kind: Finding.Kind) { findings.append(Finding(seq: record.seq, method: method, path: path, kind: kind)) }
            if method == "POST" {
                let fields = form(record.bodyEncoding == nil ? record.body ?? "" : "")
                if path != "/cart/add" || Set(fields.keys) != ["product", "size"] || record.bodyEncoding != nil { found(.form) }
            }
            if let query, path != "/search" || Set(form(query).keys) != ["q"] { found(.query) }
            let text = [decoded(target), decoded(record.bodyEncoding == nil ? record.body ?? "" : "")].joined(separator: "\n")
            if looksPersonal(text) { found(.personalDetail) }
        }
        return (sent.count, findings)
    }

    /// The report's check and its notes.
    @MainActor
    static func report(_ run: RoomCheck, records: [ShopRecord], host: String) {
        let (checked, findings) = check(records, host: host)
        run.check(findings.isEmpty, "the browser sent the endpoint no personal detail before the seal: \(checked) request\(checked == 1 ? "" : "s"), forms only the cart's, queries only searches"
                  + (findings.isEmpty ? "" : ": " + findings.map(\.description).joined(separator: "; ")))
        run.note("     a name typed as a search can't be told from a product; the instructions and the request log's screen stand in front of that")
    }

    // MARK: - Private

    private static func split(_ target: String) -> (String, String?) {
        guard let mark = target.firstIndex(of: "?") else { return (target, nil) }
        return (String(target[..<mark]), String(target[target.index(after: mark)...]))
    }

    /// A form-encoded body or query, as names and values.
    private static func form(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in text.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            fields[decoded(String(parts[0]))] = parts.count > 1 ? decoded(String(parts[1])) : ""
        }
        return fields
    }

    private static func decoded(_ text: String) -> String {
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? text
    }

    private static func looksPersonal(_ text: String) -> Bool {
        // An address's shape; and seven digits or more, with the spaces, dots, dashes and
        // brackets a phone number has.
        text.contains(/[^\s@&=?\/]+@[^\s@&=?\/]+\.[A-Za-z]{2,}/) || text.contains(/\+?\d(?:[\s().\-]*\d){6,}/)
            || SyntheticProfile.canaries.contains { text.range(of: $0, options: .caseInsensitive) != nil }
    }
}
