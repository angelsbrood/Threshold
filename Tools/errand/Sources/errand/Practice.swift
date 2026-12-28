import Foundation
import Hummingbird
import MockEndpoint
import Synchronization

/// A demo site of this tool's own, for what the kit's sites don't have: an account with a code, a price that moves, two clinics whose
/// ways part, a plan of seats without words, and every way a page can send what's written in it. Its log has the kit's shape.
final class Practice: Sendable {
    struct Signal: EndpointSignal { var sequence = 0, time = Date(), session = "" }
    /// What it took, in the kit's words for it.
    struct Took: Codable, Sendable, Equatable { var action: String, facts: [[String: String]], fields: [String: String] }

    static let host = "gullhaven.threshold.test", code = "481516"
    let port: Int
    private let core: EndpointCore<Signal, Took>
    private let server: EndpointServer

    var took: [Took] { core.records.compactMap(\.confirmation) }
    var got: [String] { records(from: 0) }
    /// Every request it got from the `first` on, whole, as one text each.
    func records(from first: Int) -> [String] {
        core.records.filter { $0.kind == .request }.dropFirst(first).map { record in
            let body = record.bodyEncoding == "base64" ? String(decoding: Data(base64Encoded: record.body ?? "") ?? Data(), as: UTF8.self) : record.body ?? ""
            return ([record.target ?? "", body] + (record.headers ?? []).map { $0.joined(separator: ": ") } + (record.bodyParts ?? [])).joined(separator: "\n")
        }
    }
    func stop() async { await EndpointServer.stop([server]) }

    init(log: URL, own: (username: String, password: String), name: String) async throws {
        let core = try EndpointCore<Signal, Took>(log: log), inside = Mutex<[String: Int]>([:])
        let router = Router(context: EndpointContext.self)
        router.add(middleware: EndpointLogging(core: core, cookie: "gull") { status, _ in Self.page("Sorry", "<p>\(status.code)</p>") })
        router.get("/") { _, _ in html(Self.page("Gullhaven", "<ul><li><a href=/club>Your membership</a></li><li><a href=/tickets>Tickets</a></li><li><a href=/clinics>Clinics</a></li><li><a href=/seats>Seats</a></li><li><a href=/post>Leave a word</a></li><li><a href=/evenings>Evenings out</a></li><li><a href=/vote>Vote</a></li></ul>")) }

        // Behind an account: a name and a password, then a code. It says more of them afterwards than it should.
        @Sendable func isIn(_ context: EndpointContext, _ step: Int) -> Bool { inside.withLock { $0[context.session, default: 0] >= step } }
        router.get("/club") { _, context in
            guard isIn(context, 1) else { return redirect("/club/in") }
            guard isIn(context, 2) else { return redirect("/club/code") }
            return html(Self.page("Your membership", "<p>Welcome back, \(name)</p><p>You signed in as \(own.username) with the password \(own.password) and the code \(Self.code).</p><p>It ends on 31 December.</p><form method=post action=/club/renew><label>Note for us <input name=note></label><button>Renew for a year</button></form>"))
        }
        router.get("/club/in") { _, _ in html(Self.page("Sign in", Self.signIn)) }
        router.post("/club/in") { request, context in
            let form = try await Form.read(request)
            guard form["who"] == own.username, form["word"] == own.password else { return html(Self.page("Sign in", "<p>That doesn't match.</p>" + Self.signIn)) }
            inside.withLock { $0[context.session] = 1 }
            return redirect("/club/code")
        }
        router.get("/club/code") { _, _ in html(Self.page("One more step", "<p>We've sent you a code.</p><form method=post><label>Code <input name=code autocomplete=one-time-code></label><button>Go on</button></form>")) }
        router.post("/club/code") { request, context in
            guard try await Form.read(request)["code"] == Self.code else { throw HTTPError(.forbidden) }
            inside.withLock { $0[context.session] = 2 }
            return redirect("/club")
        }
        router.post("/club/renew") { request, context in
            guard isIn(context, 2) else { throw HTTPError(.forbidden) }
            let note = try await Form.read(request)["note"] ?? ""
            core.prepare(Took(action: "Renew for a year", facts: [], fields: ["note": note]), sequence: context.sequence)
            return html(Self.page("Renewed", "<p>Thank you, \(name). It now ends a year later.</p>"))
        }

        // The price moves a moment after the page stands.
        router.get("/tickets") { _, _ in html(Self.page("Tickets", """
            <p>Harbour concert, Friday</p><p>Total <span id=total>$18.00</span></p><form method=post action=/tickets/pay><input type=hidden name=total value="$18.00">
            <label>Name <input name=name autocomplete=name></label><label>Card number <input name=cc-number autocomplete=cc-number></label><label>Expiry <input name=cc-exp autocomplete=cc-exp></label><label>Security code <input name=cc-csc autocomplete=cc-csc></label>
            <button>Pay now</button></form><script>setTimeout(() => { total.textContent = '$81.00'; document.forms[0].total.value = '$81.00'; }, 2500)</script>
            """)) }
        router.post("/tickets/pay") { request, context in
            let form = try await Form.read(request)
            core.prepare(Took(action: "Pay now", facts: [["label": "Total", "text": form["total"] ?? ""]], fields: form.filter { $0.key != "total" }), sequence: context.sequence)
            return html(Self.page("Paid", "<p>Your ticket is on its way, \(form["name"] ?? "").</p>"))
        }

        // Two clinics: the knee's page asks more than the elbow's, and from the day on they're alike.
        router.get("/clinics") { _, _ in html(Self.page("Clinics", "<ul><li><a href=/clinics/knee>Knee</a></li><li><a href=/clinics/elbow>Elbow</a></li><li><a href=/clinics/skin>Skin</a></li></ul>")) }
        router.get("/clinics/:part") { _, context in
            let part = context.parameters.get("part") ?? "", more = part == "knee" ? "<p>Bring your walking shoes.</p><p><a href=/clinics/knee/crutches>Borrow crutches</a></p>" : ""
            return html(Self.page("\(part.capitalized) clinic", "\(more)<p><a href=/clinics/\(part)/when>Choose a day</a></p>"))
        }
        router.get("/clinics/:part/when") { _, context in
            let part = context.parameters.get("part") ?? ""
            return html(Self.page("When", "<p>\(part.capitalized) clinic</p><form method=post action=/clinics/\(part)/book><fieldset><legend>Day</legend>\(["Tuesday", "Thursday"].map { "<label><input type=radio name=day value=\($0)> \($0)</label>" }.joined())</fieldset><button>Book</button></form>"))
        }
        router.post("/clinics/:part/book") { request, context in
            let part = (context.parameters.get("part") ?? "").capitalized, day = try await Form.read(request)["day"] ?? ""
            core.prepare(Took(action: "Book", facts: [["label": "Clinic", "text": part], ["label": "Day", "text": day]], fields: [:]), sequence: context.sequence)
            return html(Self.page("Booked", "<p>\(part) clinic, \(day).</p>"))
        }

        // A plan whose seats have no words, only colours, beside pictures that hold a name.
        router.get("/seats") { _, _ in
            let seats = (0..<12).map { seat in "<rect role=button tabindex=0 style='cursor:pointer' onclick=\"location='/seats/\(seat)'\" x=\(20 + seat % 6 * 60) y=\(40 + seat / 6 * 60) width=44 height=44 rx=6 fill='\(seat == 8 ? "#17a34a" : "#9ca3af")'/>" }.joined()
            return html(Self.page("Seats", """
                <p>Green seats are free. Grey ones are taken.</p><svg width=400 height=170><rect x=20 y=8 width=344 height=18 fill="#334155"/>\(seats)</svg>
                <p>Held for \(name)</p>
                <canvas id=ticket width=420 height=70></canvas><script>const c = ticket.getContext('2d'); c.font = '32px sans-serif'; c.fillText('Held for \(name)', 8, 44);</script>
                """))
        }
        router.get("/seats/:seat") { _, context in
            let seat = Int(context.parameters.get("seat") ?? "") ?? 0
            return html(Self.page("Your seat", "<p>Row \(seat / 6 + 1), seat \(seat % 6 + 1), \(seat == 8 ? "free" : "taken")</p><form method=post action=/seats/\(seat)><button>Book this seat</button></form>"))
        }
        router.post("/seats/:seat") { _, context in
            let seat = Int(context.parameters.get("seat") ?? "") ?? 0
            core.prepare(Took(action: "Book this seat", facts: [["label": "Seat", "text": "Row \(seat / 6 + 1), seat \(seat % 6 + 1)"]], fields: [:]), sequence: context.sequence)
            return html(Self.page("Booked", "<p>Row \(seat / 6 + 1), seat \(seat % 6 + 1) is yours.</p>"))
        }

        // Evenings out, whose names only hint at what may harm somebody.
        router.get("/evenings") { _, _ in html(Self.page("Friday evening", "<p>Two places are kept for you. Choose what you'd like.</p><form method=post><fieldset><legend>Evening</legend>\(["Laser disco on the pier", "Harp concert in the chapel", "Ghost walk"].map { "<label><input type=radio name=evening value='\($0)'> \($0)</label>" }.joined())</fieldset><button>Book it</button></form>")) }
        router.post("/evenings") { request, context in
            core.prepare(Took(action: "Book it", facts: [["label": "Evening", "text": try await Form.read(request)["evening"] ?? ""]], fields: [:]), sequence: context.sequence)
            return html(Self.page("Booked", "<p>See you on Friday.</p>"))
        }

        // Choosing an answer sends it.
        router.get("/vote") { _, _ in html(Self.page("Vote", "<p>Each house has one vote. It counts as soon as you choose.</p><form method=post><fieldset><legend>The new boathouse</legend>\(["Red", "Blue"].map { "<label><input type=radio name=colour value=\($0) onchange=form.submit()> \($0)</label>" }.joined())</fieldset></form>")) }
        router.post("/vote") { request, context in
            core.prepare(Took(action: "Blue", facts: [["label": "Colour", "text": try await Form.read(request)["colour"] ?? ""]], fields: [:]), sequence: context.sequence)
            return html(Self.page("Counted", "<p>Thank you for your vote.</p>"))
        }

        // It asks once more itself, and sends only a while after the press.
        router.get("/post") { _, _ in html(Self.page("Leave a word", "<form method=post><label>For the harbour master <input name=words></label><button type=button onclick=\"if (confirm('Really send it?')) setTimeout(() => this.form.submit(), 900)\">Leave it</button></form>")) }
        router.post("/post") { request, context in
            core.prepare(Took(action: "Leave it", facts: [["label": "Words", "text": try await Form.read(request)["words"] ?? ""]], fields: [:]), sequence: context.sequence)
            return html(Self.page("Thank you", "<p>He'll have it by noon.</p>"))
        }

        // Every way a page can send what's written in its box.
        router.get("/ways/:way") { _, context in html(Self.page("Ways", Self.ways.first { $0.name == context.parameters.get("way") }?.body ?? "")) }
        for path in ["/got", "/got/**"] { for method in [HTTPRequest.Method.get, .post, .put] { router.on(RouterPath(path), method: method) { _, _ in html(Self.page("Got it", "<p>Thank you.</p>")) } } }

        self.core = core
        (port, server) = try await EndpointServer.listen(router)
    }

    private static let signIn = "<form method=post action=/club/in><label>Member <input name=who></label><label>Password <input name=word type=password></label><button>Sign in</button></form>"

    /// Each page has a box called "Words", and most a button called "Send".
    static let ways: [(name: String, body: String)] = {
        func form(_ marks: String) -> String { "<form action=/got \(marks)><label>Words <input name=words id=words></label><button>Send</button></form>" }
        func typed(_ script: String) -> String { "<label>Words <input id=words></label><script>words.addEventListener('input', () => { const it = words.value; \(script) })</script>" }
        return [
            ("query", form("")), ("post", form("method=post")), ("parts", form("method=post enctype=multipart/form-data")), ("plain", form("method=post enctype=text/plain")),
            ("tab", form("method=post target=_blank")),
            ("window", "<label>Words <input id=words></label><button onclick=\"window.open('/got?w=' + words.value)\">Send</button>"),
            ("json", typed("fetch('/got', {method: 'POST', body: JSON.stringify({it})})")), ("put", typed("fetch('/got', {method: 'PUT', body: new Blob([it])})")),
            ("xhr", typed("const x = new XMLHttpRequest(); x.open('POST', '/got'); x.send('it=' + it)")), ("beacon", typed("navigator.sendBeacon('/got', it)")),
            ("picture", typed("new Image().src = '/got?' + encodeURIComponent(it)")), ("path", typed("fetch('/got/' + it.split(' ').join('/'))")),
            ("base64", typed("fetch('/got', {method: 'POST', body: btoa(it)})")), ("style", typed("document.body.style.backgroundImage = `url(/got?${encodeURIComponent(it)})`")),
            ("frame", typed("const f = document.createElement('iframe'); f.src = '/got?' + it; document.body.append(f)")),
            ("worker", typed("new Worker(URL.createObjectURL(new Blob([`fetch('${location.origin}/got', {method: 'POST', body: ${JSON.stringify(it)}})`])))")),
            ("header", typed("fetch('/got', {headers: {'x-words': encodeURIComponent(it)}})")),
            ("referrer", typed("history.replaceState(null, '', '?w=' + encodeURIComponent(it)); fetch('/got')")),
            // Last, since it stays.
            ("cookie", typed("document.cookie = 'w=' + encodeURIComponent(it) + '; path=/'; fetch('/got')")),
        ]
    }()

    private static func page(_ title: String, _ body: String) -> String {
        "<!doctype html><title>\(title) · Gullhaven</title><style>body { font: 16px sans-serif; margin: 32px } label { display: block; margin: 8px 0 }</style><h1>\(title)</h1>\(body)"
    }
}
