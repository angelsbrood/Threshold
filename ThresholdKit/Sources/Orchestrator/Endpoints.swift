import Fields
import Foundation
import MockBooking
import MockEndpoint
import MockMessages

// MARK: - Waiting on an endpoint's requests

@MainActor
extension EndpointSite {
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
    public static func report<Endpoint: EndpointSite>(_ run: RoomCheck, endpoint: Endpoint) {
        report(run, requests: endpoint.requests, signal: endpoint.firstSignal, host: endpoint.host, open: endpoint.openBeforeTheSignal)
    }

    /// A family's endpoint in a run, by the same rule and its control. `stated` are the long
    /// numbers nobody made up, and `held` what home entered in the forms it let go.
    @MainActor
    static func report(_ run: RoomCheck, ground endpoint: GroundEndpoint, stated: Stated, held: [HandEntries.Entry] = []) {
        report(run, requests: without(held, in: endpoint.requests, host: endpoint.host).requests, signal: endpoint.firstSignal, host: endpoint.host, open: endpoint.open, signIns: run.signInsReleased(), stated: stated)
        guard !held.isEmpty else { return }
        let failed = withoutControls(host: endpoint.host, open: endpoint.open) { requests, held in
            check(without(held, in: requests, host: endpoint.host).requests, signal: nil, host: endpoint.host, open: endpoint.open).findings.count { $0.kind == .personalDetail }
        }
        run.check(failed.isEmpty, withoutControl + (failed.isEmpty ? "" : ": not so for " + failed.joined(separator: ", ")))
    }

    @MainActor
    static func report(_ run: RoomCheck, requests: [LoggedRequest], signal: Int?, host: String, open: OpenRequests, signIns: Int = 0, stated: Stated = Stated()) {
        let (checked, findings) = check(requests, signal: signal, host: host, open: open, signIns: signIns, stated: stated)
        report(run, checked: checked, findings: findings, open: open)
        let known = check(requests, signal: signal, host: host, open: open, signIns: signIns).findings.count - findings.count
        if known > 0 {
            run.note("     \(known) of those requests hold\(known == 1 ? "s" : "") a long number or a day that a fact in the brief writes, or that's the site's own option: not a detail made up")
        }
        // A control's post goes last, past the sign-ins the run sent, so it's never taken for one of
        // them: it's found, after the run's own finds, and nothing else is.
        let own = signInPosts(requests, signal: signal, host: host, open: open, signIns: signIns).count
        func caught(_ planted: LoggedRequest) -> Bool {
            let found = check(requests + [planted], signal: signal, host: host, open: open, signIns: own, stated: stated).findings
            return found.map(\.seq) == findings.map(\.seq) + [0] && found.last?.kind == .personalDetail
        }
        if signIns > 0, let path = open.signIn.min() {
            run.note("     the sign-in's \(signIns) post\(signIns == 1 ? "" : "s") to \(open.signIn.sorted().joined(separator: " and ")), after its Face ID, \(signIns == 1 ? "is" : "are") the sign-in's own disclosure, checked under row 8; \(signIns == 1 ? "its body isn't" : "their bodies aren't") read for a detail's shape")
            // Its control: one more post of the sign-in's form than the run released is read, and caught.
            run.check(caught(plantedSignIn("wren.tally@example.test", path: path, host: host, open: open)), "the sign-in's control: a post of the sign-in's form beyond the sign-ins released is read, and its address caught")
        }
        // Planted in a form other than the sign-in's, when there's one, and read as the run's were.
        let others = open.forms.filter { !open.signIn.contains($0.key) }, forms = others.isEmpty ? open.forms : others
        guard let (path, fields) = forms.min(by: { $0.key < $1.key }), let field = fields.sorted().last else { return }
        let value = SyntheticProfile.canaries.first { !$0.contains(where: \.isNumber) && !$0.contains("@") } ?? SyntheticProfile.canaries[0]
        let body = fields.sorted().map { "\($0)=\($0 == field ? value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" : "x")" }
        let planted = LoggedRequest(seq: 0, time: Date(), method: "POST", authority: host, target: path, body: body.joined(separator: "&"))
        run.check(caught(planted), "the rule's positive control: a profile value planted in the form \(path) before the signal is found, and nothing else")
    }
}

// MARK: - Each endpoint's signal as the threshold

extension ThresholdSignal {
    /// The booking site's signal as the threshold: a booking of its service (the line, with its
    /// length), at its time, at its provider, for its price. What the phone shows before Face ID.
    public init(booking signal: BookingSignal) {
        self.init(sequence: signal.sequence, time: signal.time, session: signal.session, commitment: Commitment(booking: signal),
                  postsTo: GroundFamily.booking.submit)
    }

    /// The messenger's signal as the threshold: a message to its recipient, by name, with its text.
    public init(message signal: MessageSignal) {
        self.init(sequence: signal.sequence, time: signal.time, session: signal.session, commitment: Commitment(message: signal),
                  postsTo: GroundFamily.messages.submit)
    }
}

extension Commitment {
    /// A booking as the site shows it, or holds it.
    public init(booking signal: BookingSignal) {
        self.init(service: signal.serviceName, minutes: signal.minutes, start: signal.start, end: signal.end, provider: signal.providerName,
                  priceCents: signal.priceCents, zone: signal.zone)
    }

    /// The booking site's facts (milestone 9, A5): the service and its length, under its page's own
    /// heading for it, the time in the site's zone, the provider and the price.
    init(service: String, minutes: Int, start: Date, end: Date, provider: String, priceCents: Int, zone: String?) {
        self.init(facts: [
            Fact("Service", .text(service), origin: .chosen, group: 1),
            Fact("Length", .quantity(Decimal(minutes), unit: "minutes"), origin: .site, group: 1),
            Fact("When", .window(from: start, to: end, zone: zone ?? "UTC"), origin: .chosen),
            Fact("Where", .party(provider), origin: .site),
            Fact("Total", .money(Money(minorUnits: priceCents, currency: "USD")), origin: .site),
        ])
    }

    /// A message as the messenger shows it, or holds it.
    public init(message signal: MessageSignal) {
        self.init(to: signal.toName, saying: signal.text)
    }

    /// The messenger's facts (milestone 9, A5): who it's to, and the words entered.
    init(to recipient: String, saying text: String) {
        self.init(facts: [Fact("To", .party(recipient), origin: .chosen), Fact("Text", .text(text), origin: .entered)])
    }
}
