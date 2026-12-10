import Fields
import Foundation
import MockBooking
import MockEndpoint
import MockMessages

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

    /// The newest layout report for `page` (or, with `prefix`, for any page that starts with
    /// it) after the first `mark` requests, waiting up to `timeout` for one. Only an endpoint
    /// in check mode makes them.
    public func pageLayout(_ page: String, prefix: Bool = false, afterRequest mark: Int = 0, timeout: Duration = .seconds(10)) async -> PageLayout? {
        let report = "/__layout?"
        func isReport(_ request: LoggedRequest) -> Bool {
            guard request.target.hasPrefix(report), let reported = QueryString.parse(request.target.dropFirst(report.count))["page"] else { return false }
            return prefix ? reported.hasPrefix(page) : reported == page
        }
        guard await waitForRequest(after: mark, timeout: timeout, isReport) != nil else { return nil }
        return requests.dropFirst(mark).last(where: isReport).flatMap { PageLayout(QueryString.parse($0.target.dropFirst(report.count))) }
    }
}

// MARK: - The log rule, with its positive control

extension EndpointLog {
    /// An endpoint's log by its own rule, then the rule's positive control on the same log: a
    /// value of the profile's planted in one of the endpoint's own forms, before the signal,
    /// must be found, and nothing else besides.
    @MainActor
    public static func report<Endpoint: MockEndpoint>(_ run: RoomCheck, endpoint: Endpoint) {
        report(run, requests: endpoint.requests, signal: endpoint.firstSignal, host: Endpoint.host, open: Endpoint.openBeforeTheSignal)
    }

    /// A family's endpoint in a run, by the same rule and its control.
    @MainActor
    public static func report(_ run: RoomCheck, ground endpoint: GroundEndpoint) {
        report(run, requests: endpoint.requests, signal: endpoint.firstSignal, host: endpoint.host, open: endpoint.open)
    }

    @MainActor
    static func report(_ run: RoomCheck, requests: [LoggedRequest], signal: Int?, host: String, open: OpenRequests) {
        let (checked, findings) = check(requests, signal: signal, host: host, open: open)
        report(run, checked: checked, findings: findings, open: open)
        guard let (path, fields) = open.forms.min(by: { $0.key < $1.key }), let field = fields.sorted().last else { return }
        let value = SyntheticProfile.canaries.first { !$0.contains(where: \.isNumber) && !$0.contains("@") } ?? SyntheticProfile.canaries[0]
        let body = fields.sorted().map { "\($0)=\($0 == field ? value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" : "x")" }
        let planted = LoggedRequest(seq: 0, time: Date(), method: "POST", authority: host, target: path, body: body.joined(separator: "&"))
        let control = check([planted] + requests, signal: signal, host: host, open: open)
        run.check(control.findings.map(\.seq) == [0] + findings.map(\.seq) && control.findings.first?.kind == .personalDetail,
                  "the rule's positive control: a profile value planted in the form \(path) before the signal is found, and nothing else")
    }
}

// MARK: - Each endpoint's signal as the threshold

extension ThresholdSignal {
    /// The booking site's signal as the threshold: a booking of its service (the line, with its
    /// length), at its time, at its provider, for its price. What the phone shows before Face ID.
    public init(booking signal: BookingSignal) {
        self.init(sequence: signal.sequence, time: signal.time, session: signal.session, commitment: Commitment(booking: signal))
    }

    /// The messenger's signal as the threshold: a message to its recipient, by name, with its text.
    public init(message signal: MessageSignal) {
        self.init(sequence: signal.sequence, time: signal.time, session: signal.session, commitment: Commitment(message: signal))
    }
}

extension Commitment {
    /// A booking as the site shows it, or holds it.
    public init(booking signal: BookingSignal) {
        self.init(kind: .booking, lines: [Line(what: signal.serviceName, detail: "\(signal.minutes) minutes")],
                  when: DateInterval(start: signal.start, end: signal.end), at: signal.providerName,
                  total: Total(minorUnits: signal.priceCents, currency: "USD"))
    }

    /// A message as the messenger shows it, or holds it.
    public init(message signal: MessageSignal) {
        self.init(kind: .message, to: signal.toName, text: signal.text)
    }
}
