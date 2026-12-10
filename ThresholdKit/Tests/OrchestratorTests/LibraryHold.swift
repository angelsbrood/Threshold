import Fields
import Foundation
import Hummingbird
import MockEndpoint
@testable import Orchestrator
import Synchronization

// The generality check's third family (milestone 6 breadth, item 4): a library hold, one item
// with no price, which only this test target knows. It's registered with the ground in a test,
// and runs `Orchestrator.run` end to end in the fake room, with nothing outside the tests
// changed for it. The title and the people are made up.

/// Sent each time the "Confirm your hold" page is served with a title: the hold the person
/// would place.
struct HoldSignal: EndpointSignal {
    var sequence: Int
    var time: Date
    var session: String
    var title: String
}

/// A hold placed: its number, the title, and the form's values by autocomplete token.
struct HoldConfirmation: Codable, Sendable, Equatable {
    var number: Int
    var session: String
    var title: String
    var fields: [String: String]
}

typealias HoldRecord = EndpointRecord<HoldSignal, HoldConfirmation>

/// The library has no variants: the site as it is.
enum HoldVariant: String, EndpointVariant {
    case standard
    var labels: [String: String] { [:] }
    var marker: String? { nil }
    var summary: String { "the library as it is" }
}

/// The library: a catalogue of one title, its page with "Place a hold", and the confirm page,
/// whose form asks for a name and an email to say when the book is in.
final class Library: MockEndpoint, Sendable {
    static let host = "library.threshold.test"
    static let title = "The Salt Road Almanac"
    static let fields = ["name", "email"]
    static let openBeforeTheSignal = OpenRequests(forms: ["/request": ["title"]], formWords: "a hold's title", summary: "forms only a hold's request, no queries")

    let port: Int
    let core: EndpointCore<HoldSignal, HoldConfirmation>
    private let state: Mutex<(requests: [String: String], held: Set<String>, next: Int)>
    private let servers: Mutex<[EndpointServer]>
    let reportsLayout: Bool

    private init(port: Int, core: EndpointCore<HoldSignal, HoldConfirmation>, reportsLayout: Bool) {
        self.port = port
        self.core = core
        self.reportsLayout = reportsLayout
        state = Mutex((requests: [:], held: [], next: 4001))
        servers = Mutex([])
    }

    static func start(log: URL, variant: HoldVariant) async throws -> Library {
        try await start(log: log, reportsLayout: false)
    }

    static func start(log: URL, reportsLayout: Bool) async throws -> Library {
        let core = try EndpointCore<HoldSignal, HoldConfirmation>(log: log)
        // The router needs the library, and the library its port: the router reads it through a box.
        let box = Mutex<Library?>(nil)
        let (port, server) = try await EndpointServer.listen(router(core: core, reportsLayout: reportsLayout) { box.withLock { $0 } })
        let library = Library(port: port, core: core, reportsLayout: reportsLayout)
        library.servers.withLock { $0 = [server] }
        box.withLock { $0 = library }
        return library
    }

    var logURL: URL { core.log.url }
    var records: [HoldRecord] { core.records }
    var requests: [LoggedRequest] { records.compactMap(\.loggedRequest) }
    var firstSignal: Int? { records.first { $0.kind == .signal }?.seq }
    var loggedSignals: [HoldSignal] { records.compactMap { $0.kind == .signal ? $0.signal : nil } }
    var signals: AsyncStream<HoldSignal> { core.signals }
    var variant: HoldVariant { .standard }

    func request(_ title: String, for session: String) -> Bool {
        state.withLock { inner in
            guard !inner.held.contains(session) else { return false }
            inner.requests[session] = title
            return true
        }
    }

    func signal(_ session: String, sequence: Int, time: Date) -> HoldSignal? {
        state.withLock { $0.requests[session] }.map { HoldSignal(sequence: sequence, time: time, session: session, title: $0) }
    }

    func hold(session: String) -> HoldSignal? {
        guard state.withLock({ $0.requests[session] }) != nil else { return nil }
        state.withLock { _ = $0.held.insert(session) }
        var held: HoldSignal?
        core.event(.hold) { record in
            held = signal(session, sequence: record.seq, time: record.time)
            record.signal = held
        }
        return held
    }

    func place(_ session: String) -> (number: Int, title: String)? {
        state.withLock { inner in
            guard let title = inner.requests.removeValue(forKey: session) else { return nil }
            inner.held.remove(session)
            defer { inner.next += 1 }
            return (inner.next, title)
        }
    }

    func reset() {
        state.withLock { $0 = (requests: [:], held: [], next: 4001) }
        core.dropPending()
        core.event(.reset)
    }

    func stop() async {
        await EndpointServer.stop(servers.withLock { $0 })
        core.finish()
    }

    // MARK: - Pages

    static func page(_ title: String, _ body: String, reportsLayout: Bool) -> String {
        "<!doctype html><html><head><title>\(escape(title)) — Northgate Library</title></head><body>\(body)"
            + (reportsLayout ? CheckMode.layoutScript : "") + "</body></html>"
    }

    static func router(core: EndpointCore<HoldSignal, HoldConfirmation>, reportsLayout: Bool, library: @escaping @Sendable () -> Library?) -> Router<EndpointContext> {
        let router = Router(context: EndpointContext.self)
        router.add(middleware: EndpointLogging(core: core, cookie: "library-session") { status, _ in
            page("Error", "<h1 id=\"error\">\(status.code) \(escape(status.reasonPhrase))</h1>", reportsLayout: reportsLayout)
        })
        router.get("/") { _, _ in
            html(page("Catalogue", """
                <h1 id="catalogue">Northgate Library</h1>
                <ul><li><a id="title-salt-road" href="/title/salt-road">\(escape(title))</a></li></ul>
                """, reportsLayout: reportsLayout))
        }
        router.get("/title/salt-road") { _, _ in
            html(page(title, """
                <h1 id="title">\(escape(title))</h1><p>On loan; 1 copy.</p>
                <form id="request" method="post" action="/request">
                <input type="hidden" name="title" value="\(escape(title))">
                <button id="place-hold" type="submit">Place a hold</button>
                </form>
                """, reportsLayout: reportsLayout))
        }
        router.post("/request") { request, context in
            let form = try await Form.read(request)
            guard form["title"] == title, let library = library() else { throw HTTPError(.badRequest) }
            guard library.request(title, for: context.session) else { throw HTTPError(.conflict) }
            return redirect("/review")
        }
        router.get("/review") { _, context in
            guard let library = library(), let signal = library.signal(context.session, sequence: context.sequence, time: context.started) else {
                return html(page("Nothing to confirm", "<p id=\"nothing\">You haven't asked for a hold.</p>", reportsLayout: reportsLayout))
            }
            core.prepare(signal: signal)
            return html(page("Confirm your hold", """
                <h1 id="confirm">Confirm your hold</h1>
                <p id="summary">\(escape(signal.title)), 1 copy</p>
                <form id="hold-form" method="post" action="/hold">
                <label for="name">Name</label><input id="name" name="name" autocomplete="name" required>
                <label for="email">Email, to say when it's in</label><input id="email" name="email" type="email" autocomplete="email" required>
                <button id="hold" type="submit">Place hold</button>
                </form>
                """, reportsLayout: reportsLayout))
        }
        router.post("/hold") { request, context in
            let form = try await Form.read(request)
            let fields = Dictionary(uniqueKeysWithValues: Library.fields.map { ($0, form[$0] ?? "") })
            guard fields.values.allSatisfy({ !$0.isEmpty }) else { throw HTTPError(.badRequest) }
            guard let library = library(), let placed = library.place(context.session) else { return redirect("/") }
            core.prepare(HoldConfirmation(number: placed.number, session: context.session, title: placed.title, fields: fields), sequence: context.sequence)
            return html(page("Hold placed", "<h1 id=\"placed\">Hold \(placed.number) placed</h1><p>\(escape(placed.title))</p>", reportsLayout: reportsLayout))
        }
        if reportsLayout {
            router.get("/__layout") { _, _ in Response(status: .noContent) }
        }
        return router
    }
}

extension GroundFamily {
    /// The library hold: one title, no price, filled with a name and an email.
    static let hold = GroundFamily(name: "hold", host: Library.host, kind: .order, asked: [.email, .name],
                                   expected: ["name": "Ottoline Quaxby", "email": "ottoline.quaxby@example.test"],
                                   path: [GroundRequest("the hold's request", "POST", "/request", 303), GroundRequest("the confirm page", "GET", "/review", 200)],
                                   submit: "/hold",
                                   walk: [.click("title-salt-road", on: "/"), .click("place-hold", on: "/title/salt-road")]) { family, log, start in
        let library = try await Library.start(log: log, reportsLayout: start.reportsLayout)
        return GroundEndpoint(library, family: family, signal: { held in
            ThresholdSignal(sequence: held.sequence, time: held.time, session: held.session, commitment: Commitment(kind: .order, lines: [.init(what: held.title, quantity: 1)]))
        }) { library in
            library.records.compactMap { record in
                record.confirmation.map { placed in
                    GroundConfirmation(seq: record.seq, reference: String(placed.number), commitment: Commitment(kind: .order, lines: [.init(what: placed.title, quantity: 1)]),
                                       fields: placed.fields)
                }
            }
        }
    }
}
