import Fields
import Foundation
import MockEndpoint
import MockShop

/// What the browser sent the endpoint before the seal, checked for personal details
/// (milestone 4, item 4; every endpoint, milestone 6 breadth). Nothing judges between decision
/// points, and the provider is told never to type personal information, so the endpoint's own
/// log is where an invented email or phone number would show: every form posted is one the
/// endpoint's pages post before the signal, with only its fields (the shop's cart, a booking's
/// choice of time, a message's draft); every query is one of its pages' (the shop's searches);
/// and nothing sent holds a personal detail's shape or a value of the profile's. A report says
/// what it checked by count, never what it looks for. A name typed as a search, or into a
/// draft, can't be told from a product or a message: the provider's instructions and the
/// request log's screen are what stand in front of that.
public enum EndpointLog {
    struct Finding: Equatable, CustomStringConvertible {
        enum Kind: Equatable {
            /// A form posted other than the endpoint's open ones, or one of them with other fields.
            case form
            /// A query string other than the endpoint's open ones.
            case query
            /// A personal detail's shape, or a profile value, in what was sent.
            case personalDetail
        }

        var seq: Int
        var method: String
        /// The path, never the query.
        var path: String
        var kind: Kind
        /// What the endpoint allows, in the finding's words: "a form other than the cart's
        /// product and size".
        var what: String

        var description: String {
            "\(method) \(path) (request \(seq)): \(what)"
        }
    }

    /// The requests to `host` before the signal (all of them when there was none), and what's
    /// wrong with any of them, by the forms and queries `open` allows.
    ///
    /// A site behind an account (milestone 8, C3): the sign-in's own posts (`signInPosts`) are
    /// its own disclosure, released with Face ID (row 8 checks each), and their bodies aren't read
    /// for a detail's shape.
    static func check(_ requests: [LoggedRequest], signal: Int?, host: String, open: OpenRequests, signIns: Int = 0) -> (checked: Int, findings: [Finding]) {
        let sent = requests.filter { request in
            request.authority == host && !request.target.hasPrefix("/__layout") && signal.map { request.seq < $0 } ?? true
        }
        let own = signInPosts(sent, signal: signal, host: host, open: open, signIns: signIns)
        var findings: [Finding] = []
        for request in sent {
            let (path, query) = split(request.target)
            func found(_ kind: Finding.Kind) {
                let what = switch kind {
                case .form: "a form other than \(open.formWords)"
                case .query: open.queryWords.map { "a query other than \($0)" } ?? "a query"
                case .personalDetail: "something shaped like a personal detail"
                }
                findings.append(Finding(seq: request.seq, method: request.method, path: path, kind: kind, what: what))
            }
            let body = request.bodyEncoding == nil ? request.body ?? "" : ""
            if request.method == "POST" {
                // A form with a file, whose body the log never keeps (C5), is never an open form.
                if open.forms[path] != Set(form(body).keys) || request.bodyEncoding != nil || request.bodyWithheld != nil { found(.form) }
            }
            if let query, open.queries[path] != Set(form(query).keys) { found(.query) }
            if own.contains(request.seq) { continue }
            if looksPersonal([decoded(request.target), decoded(body)].joined(separator: "\n")) { found(.personalDetail) }
        }
        return (sent.count, findings)
    }

    /// The sign-in's own posts (milestone 8, C3), by request number: the first `signIns` posts to
    /// `host` before the signal of its sign-in form, with exactly that form's fields and no query.
    /// Threshold's handler sends each after the sign-in's Face ID, and row 8 checks each; a post
    /// beyond them, or of any other shape, isn't one.
    static func signInPosts(_ requests: [LoggedRequest], signal: Int?, host: String, open: OpenRequests, signIns: Int) -> Set<Int> {
        var posts: Set<Int> = []
        for request in requests where posts.count < signIns && request.method == "POST" && request.authority == host && request.bodyEncoding == nil
            && (signal.map { request.seq < $0 } ?? true) {
            let (path, query) = split(request.target)
            if path == open.signIn, query == nil, open.forms[path] == Set(form(request.body ?? "").keys) { posts.insert(request.seq) }
        }
        return posts
    }

    /// What the pages saw before the seal (milestone 7, A2, row 18): every request the browser
    /// sent before the signal (all of them when there was none), on any host, each as its number
    /// and its target and body decoded. The layout reports are the stand-in's, not the browser's,
    /// and the sign-in's own posts (`signInPosts`, milestone 8) are Threshold's, after the
    /// person's Face ID, not the browser's.
    ///
    /// The names of a form's fields are the site's words, not what anyone put in them: a message form
    /// posts "text=…", and a left-out "text" was found there (milestone 9, B2). So a request to `host`
    /// that is one of `open`'s forms or queries, its path and its fields exactly, is read by its values;
    /// any other is read whole.
    static func pages(_ requests: [LoggedRequest], signal: Int?, signInPosts: Set<Int> = [], host: String? = nil, open: OpenRequests? = nil) -> [(seq: Int, text: String)] {
        requests.filter { request in
            !request.target.hasPrefix("/__layout") && (signal.map { request.seq < $0 } ?? true) && !signInPosts.contains(request.seq)
        }.map { request in
            let body = request.bodyEncoding == nil ? request.body ?? "" : "", (path, query) = split(request.target)
            let open = request.authority == host ? open : nil
            let target = query.flatMap { values($0, of: open?.queries[path]) }.map { decoded(path) + "\n" + $0 } ?? decoded(request.target)
            return (request.seq, [target, (request.method == "POST" ? values(body, of: open?.forms[path]) : nil) ?? decoded(body)].joined(separator: "\n"))
        }
    }

    /// An endpoint's requests, by its own rule.
    static func check<Endpoint: EndpointSite>(_ endpoint: Endpoint) -> (checked: Int, findings: [Finding]) {
        check(endpoint.requests, signal: endpoint.firstSignal, host: endpoint.host, open: endpoint.openBeforeTheSignal)
    }

    /// The shop's records, by the shop's rule.
    static func check(_ records: [ShopRecord], host: String) -> (checked: Int, findings: [Finding]) {
        check(records.compactMap(\.loggedRequest), signal: records.first { $0.kind == .checkoutSignal }?.seq, host: host, open: Shop.openBeforeTheSignal)
    }

    /// The report's check and its notes.
    @MainActor
    static func report(_ run: RoomCheck, checked: Int, findings: [Finding], open: OpenRequests) {
        run.check(findings.isEmpty, "the browser sent the endpoint no personal detail before the seal: \(checked) request\(checked == 1 ? "" : "s"), \(open.summary)"
                  + (findings.isEmpty ? "" : ": " + findings.map(\.description).joined(separator: "; ")))
        run.note("     a name typed as a search or into a message can't be told from a product or a message; the instructions and the request log's screen stand in front of that")
    }

    @MainActor
    static func report(_ run: RoomCheck, records: [ShopRecord], host: String) {
        let (checked, findings) = check(records, host: host)
        report(run, checked: checked, findings: findings, open: Shop.openBeforeTheSignal)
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

    /// The values of a form or a query whose fields are exactly `own`, a line each; nil for any other.
    private static func values(_ text: String, of own: Set<String>?) -> String? {
        guard let own, Set(form(text).keys) == own else { return nil }
        return text.split(separator: "&").map { pair in decoded(pair.firstIndex(of: "=").map { String(pair[pair.index(after: $0)...]) } ?? "") }.joined(separator: "\n")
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
