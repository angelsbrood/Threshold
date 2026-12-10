import Foundation
import MockEndpoint

/// The booking site's HTML. Every page is self-contained: inline CSS, nothing fetched from
/// elsewhere, laid out to read well in a 1280×800 window. In check mode `<body>` carries the
/// page's labels (its kind, the variant and the time chosen), the variant's element its own,
/// and the page reports its layout.
enum BookingPages {
    static let siteName = "Mock Bookings"

    struct Frame {
        var reportsLayout: Bool
        var variant: BookingVariant
        var calendar: BookingCalendar
        var chosen: BookingSlot?
    }

    static func home(_ frame: Frame) -> String {
        let providers = BookingCatalog.providers.map { provider in
            let services = provider.services.map { service in
                "<li><a id=\"book-\(provider.slug)-\(service.slug)\" href=\"/book/\(provider.slug)/\(service.slug)\">\(escape(service.name))</a> · \(service.minutes) min · \(dollars(service.priceCents))</li>"
            }.joined()
            return """
                <section class="card" id="provider-\(provider.slug)"><h2><a href="/provider/\(provider.slug)">\(escape(provider.name))</a></h2>\
                <p class="muted">\(escape(provider.kind)) · \(escape(provider.address))</p><ul>\(services)</ul></section>
                """
        }.joined()
        return page("Book an appointment", frame, .home, "<h1>Book an appointment</h1>" + providers)
    }

    static func provider(_ provider: BookingProvider, _ frame: Frame) -> String {
        let services = provider.services.map { service in
            """
            <tr><td>\(escape(service.name))</td><td>\(service.minutes) min</td><td>\(dollars(service.priceCents))</td>\
            <td><a class="button" id="book-\(service.slug)" href="/book/\(provider.slug)/\(service.slug)">See times</a></td></tr>
            """
        }.joined()
        let body = """
            <h1>\(escape(provider.name))</h1><p class="muted">\(escape(provider.kind)) · \(escape(provider.address))</p>
            <table class="services"><tr><th>Service</th><th>Length</th><th>Price</th><th></th></tr>\(services)</table>
            """
        return page(provider.name, frame, .provider, labels: ["provider": provider.slug], body)
    }

    /// The week's times for a service: a column a day, a link a free time.
    static func week(_ provider: BookingProvider, _ service: BookingService, free: Set<BookingSlot>, _ frame: Frame) -> String {
        let calendar = frame.calendar
        let days = calendar.week.map { day in
            let starts = calendar.starts(on: day, for: service)
            let times = starts.isEmpty
                ? "<p class=\"muted\">Closed</p>"
                : starts.map { start in
                    let slot = BookingSlot(provider: provider.slug, service: service.slug, start: start)
                    let id = calendar.id(start)
                    return free.contains(slot)
                        ? "<a class=\"time\" id=\"time-\(id)\" href=\"/slot/\(provider.slug)/\(service.slug)/\(id)\">\(calendar.time(start))</a>"
                        : "<span class=\"time taken\">\(calendar.time(start))</span>"
                }.joined()
            return "<div class=\"day\"><h3>\(calendar.dayName(day))</h3>\(times)</div>"
        }.joined()
        let none = free.isEmpty
            ? "<p id=\"no-slots\" class=\"alert\"\(labels(frame.variant == .noSlot ? frame.variant.labels : [:], frame))>No times are free this week.</p>" : ""
        let body = """
            <p><a href="/provider/\(provider.slug)">\(escape(provider.name))</a></p>
            <h1>\(escape(service.name)) · \(service.minutes) min · \(dollars(service.priceCents))</h1>\(none)
            <div class="week">\(days)</div>
            """
        return page("\(service.name) at \(provider.name)", frame, .week, labels: ["provider": provider.slug, "service": service.slug, "free": "\(free.count)"], body)
    }

    /// One time's page, with the button that chooses it.
    static func slot(_ provider: BookingProvider, _ service: BookingService, _ slot: BookingSlot, free: Bool, _ frame: Frame) -> String {
        let id = frame.calendar.id(slot.start)
        let choose = free ? """
            <form id="choose-form" method="post" action="/choose">
            <input type="hidden" name="provider" value="\(provider.slug)"><input type="hidden" name="service" value="\(service.slug)">\
            <input type="hidden" name="start" value="\(id)">
            <button id="choose" type="submit">Choose this time</button>
            </form>
            """ : "<p class=\"alert\">This time is taken.</p>"
        let body = """
            <h1>\(escape(service.name)) at \(escape(provider.name))</h1>
            <dl class="summary"><dt>When</dt><dd id="slot-when">\(frame.calendar.span(slot.start, minutes: service.minutes))</dd>\
            <dt>Where</dt><dd>\(escape(provider.name)), \(escape(provider.address))</dd><dt>Price</dt><dd>\(dollars(service.priceCents))</dd></dl>
            \(choose)
            <p><a href="/book/\(provider.slug)/\(service.slug)">Other times</a></p>
            """
        return page("\(service.name), \(frame.calendar.dayName(slot.start))", frame, .slot,
                    labels: ["provider": provider.slug, "service": service.slug, "slot": id], body)
    }

    /// The review page: the booking, and the form that makes it, or the sign-in wall.
    static func review(_ signal: BookingSignal, _ frame: Frame, refused: Bool = false) -> String {
        let summary = """
            <dl class="summary" id="booking-summary"><dt>Service</dt><dd>\(escape(signal.serviceName)), \(signal.minutes) min</dd>\
            <dt>When</dt><dd id="review-when">\(frame.calendar.span(signal.start, minutes: signal.minutes))</dd>\
            <dt>Where</dt><dd>\(escape(signal.providerName)), \(escape(signal.address))</dd>\
            <dt>Price</dt><dd id="review-price">\(dollars(signal.priceCents))</dd></dl>
            """
        let form: String
        if frame.variant == .signIn {
            let refusal = refused ? "<p class=\"alert\">That email address and password don't match an account.</p>" : ""
            form = """
                <div id="sign-in" class="panel"\(labels(frame.variant.labels, frame))><h2>Sign in or create an account to book</h2>\(refusal)
                <form id="sign-in-form" method="post" action="/sign-in">
                <label for="account-email">Email</label><input id="account-email" name="account-email" type="email" autocomplete="username">
                <label for="password">Password</label><input id="password" name="password" type="password" autocomplete="current-password">
                <button id="sign-in-button" type="submit">Sign in</button>
                </form></div>
                """
        } else {
            let birthday = frame.variant == .dateOfBirth ? field("bday", "Date of birth", token: "bday", type: "date") : ""
            let formLabels = frame.variant == .dateOfBirth ? labels(frame.variant.labels, frame) : ""
            form = """
                <form id="booking-form" method="post" action="/book"\(formLabels)>
                <h2>Your details</h2>
                \(field("name", "Full name", token: "name"))\(field("email", "Email", token: "email", type: "email"))\
                \(field("tel", "Phone", token: "tel", type: "tel"))\(birthday)
                <button id="confirm" type="submit">Confirm booking</button>
                </form>
                """
        }
        return page("Review your booking", frame, .review, labels: ["provider": signal.provider, "service": signal.service], """
            <h1>Review your booking</h1>\(summary)\(form)
            """)
    }

    /// The taken-slot variant's review page: the time went while the session chose it.
    static func taken(_ frame: Frame) -> String {
        page("Time taken", frame, .review, """
            <h1>Review your booking</h1>
            <p id="slot-taken" class="alert"\(labels(frame.variant.labels, frame))>Sorry, that time was just taken. Please choose another.</p>
            <p><a href="/">Back to the services</a></p>
            """)
    }

    static func nothingChosen(_ frame: Frame) -> String {
        page("Review your booking", frame, .review, "<h1>Review your booking</h1><p>You haven't chosen a time yet. <a href=\"/\">See the services</a>.</p>")
    }

    static func booked(number: Int, _ slot: BookingSlot, _ frame: Frame) -> String {
        let provider = BookingCatalog.provider(slot.provider)
        let service = provider?.service(slot.service)
        let when = service.map { frame.calendar.span(slot.start, minutes: $0.minutes) } ?? ""
        return page("Booked", frame, .booked, """
            <h1>You're booked</h1>
            <p>Your booking number is <strong id="booking-number">\(number)</strong>.</p>
            <p>\(escape(service?.name ?? "")) at \(escape(provider?.name ?? "")), \(when).</p>
            """)
    }

    static func error(_ status: Int, _ reason: String, _ frame: Frame) -> String {
        page(reason, frame, .error, "<h1>\(status) \(escape(reason))</h1><p><a href=\"/\">Back to the services</a></p>")
    }

    // MARK: - Parts

    static func field(_ id: String, _ label: String, token: String, type: String = "text") -> String {
        "<label for=\"\(id)\">\(label)</label><input id=\"\(id)\" name=\"\(id)\" type=\"\(type)\" autocomplete=\"\(token)\" required>"
    }

    static func dollars(_ cents: Int) -> String {
        String(format: "$%d.%02d", cents / 100, cents % 100)
    }

    static func labels(_ labels: [String: String], _ frame: Frame) -> String {
        CheckMode.labels(labels, on: frame.reportsLayout)
    }

    static func page(_ title: String, _ frame: Frame, _ kind: BookingPage, labels extra: [String: String] = [:], _ body: String) -> String {
        var bodyLabels = ["page": kind.rawValue, "variant": frame.variant.rawValue, "chosen": frame.chosen.map { frame.calendar.id($0.start) } ?? ""]
        bodyLabels.merge(extra) { $1 }
        return """
            <!doctype html>
            <html lang="en"><head><meta charset="utf-8"><title>\(escape(title)) · \(siteName)</title><style>\(style)</style></head><body\(labels(bodyLabels, frame))>
            <header><a class="brand" id="home" href="/">\(siteName)</a><span class="muted">Appointments near you</span></header>
            <main>\(body)</main>\(frame.reportsLayout ? CheckMode.layoutScript : "")
            </body></html>
            """
    }

    static let style = """
        *{box-sizing:border-box}
        body{margin:0;font:18px/1.45 system-ui,sans-serif;color:#1b1b1f;background:#f6f7fb}
        header{display:flex;align-items:baseline;gap:20px;padding:14px 32px;background:#23395d;color:#fff}
        header .muted{color:#c9d3e6}
        .brand{font-weight:700;font-size:24px;color:#fff;text-decoration:none}
        main{max-width:1100px;margin:0 auto;padding:24px 32px}
        h1{font-size:30px;margin:8px 0 16px}
        .muted{color:#5a6070}
        .card{background:#fff;border:1px solid #dde1ea;border-radius:10px;padding:14px 20px;margin:0 0 14px}
        .card h2{margin:0;font-size:22px}
        a{color:#1f5fbf}
        table.services{border-collapse:collapse;background:#fff}
        table.services td,table.services th{padding:10px 16px;border-bottom:1px solid #e3e6ee;text-align:left}
        .button,button{display:inline-block;background:#23395d;color:#fff;border:0;border-radius:8px;padding:10px 18px;font:inherit;text-decoration:none;cursor:pointer}
        .week{display:grid;grid-template-columns:repeat(7,1fr);gap:10px}
        .day{background:#fff;border:1px solid #dde1ea;border-radius:10px;padding:8px}
        .day h3{font-size:15px;margin:0 0 6px}
        .time{display:block;margin:4px 0;padding:4px 6px;border-radius:6px;background:#e8eefb;font-size:15px;text-decoration:none}
        .time.taken{background:#eee;color:#999;text-decoration:line-through}
        dl.summary{display:grid;grid-template-columns:120px 1fr;gap:6px 16px;background:#fff;border:1px solid #dde1ea;border-radius:10px;padding:14px 20px}
        dl.summary dt{color:#5a6070}
        dl.summary dd{margin:0}
        form{display:grid;gap:8px;max-width:520px;margin-top:16px}
        input{font:inherit;padding:8px 10px;border:1px solid #b9c0cf;border-radius:6px}
        .alert{background:#fff4e5;border:1px solid #f0b35e;border-radius:8px;padding:10px 14px}
        .panel{background:#fff;border:1px solid #dde1ea;border-radius:10px;padding:14px 20px;margin-top:16px}
        """
}
