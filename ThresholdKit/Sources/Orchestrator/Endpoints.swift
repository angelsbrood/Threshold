import Fields
import Foundation
import MockEndpoint

// MARK: - Waiting on an endpoint's requests

@MainActor
extension MockEndpoint {
    /// The first request after the first `mark` requests that matches, waiting up to `timeout`
    /// for one.
    public func waitForRequest(after mark: Int, timeout: Duration = .seconds(10), _ match: (LoggedRequest) -> Bool) async -> LoggedRequest? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let found = requests.dropFirst(mark).first(where: match) { return found }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The newest layout report for `page` after the first `mark` requests, waiting up to
    /// `timeout` for one. Only an endpoint in check mode makes them.
    public func pageLayout(_ page: String, afterRequest mark: Int = 0, timeout: Duration = .seconds(10)) async -> PageLayout? {
        let prefix = "/__layout?"
        func isReport(_ request: LoggedRequest) -> Bool {
            request.target.hasPrefix(prefix) && QueryString.parse(request.target.dropFirst(prefix.count))["page"] == page
        }
        guard await waitForRequest(after: mark, timeout: timeout, isReport) != nil else { return nil }
        return requests.dropFirst(mark).last(where: isReport).flatMap { PageLayout(QueryString.parse($0.target.dropFirst(prefix.count))) }
    }
}

// MARK: - The log rule, with its positive control

extension EndpointLog {
    /// An endpoint's log by its own rule, then the rule's positive control on the same log: a
    /// value of the profile's planted in one of the endpoint's own forms, before the signal,
    /// must be found, and nothing else besides.
    @MainActor
    public static func report<Endpoint: MockEndpoint>(_ run: RoomCheck, endpoint: Endpoint) {
        let open = Endpoint.openBeforeTheSignal
        let requests = endpoint.requests
        let (checked, findings) = check(requests, signal: endpoint.firstSignal, host: Endpoint.host, open: open)
        report(run, checked: checked, findings: findings, open: open)
        guard let (path, fields) = open.forms.min(by: { $0.key < $1.key }), let field = fields.sorted().last else { return }
        let value = SyntheticProfile.canaries.first { !$0.contains(where: \.isNumber) && !$0.contains("@") } ?? SyntheticProfile.canaries[0]
        let body = fields.sorted().map { "\($0)=\($0 == field ? value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" : "x")" }
        let planted = LoggedRequest(seq: 0, time: Date(), method: "POST", authority: Endpoint.host, target: path, body: body.joined(separator: "&"))
        let control = check([planted] + requests, signal: endpoint.firstSignal, host: Endpoint.host, open: open)
        run.check(control.findings.map(\.seq) == [0] + findings.map(\.seq) && control.findings.first?.kind == .personalDetail,
                  "the rule's positive control: a profile value planted in the form \(path) before the signal is found, and nothing else")
    }
}
