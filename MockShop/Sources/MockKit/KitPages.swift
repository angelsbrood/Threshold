import Foundation
import MockEndpoint

/// The kit's parts (milestone 7, B2): one shell and one stylesheet, and each kind of page drawn
/// from a spec. Every page is self-contained, laid out to read well in a 1280×800 window. In
/// check mode `<body>` carries the page's labels, a variant's element its own, and the page
/// reports its layout, as the other endpoints' pages do.
///
/// Element ids are the kit's, the same on every site, so a walk from a spec knows them:
/// `item-<id>`, `option-<value>`, `add-to-basket`, `checkout`, `book-<service>`, `time-d3-0930`,
/// `choose`, `thread-<id>`, `text`, `review`, `q-<question>-<choice>`, `continue`, `reference`,
/// `find-booking`, `cancel-booking`, `change-time`, `confirm`, `search`.
enum KitPages {
    struct Frame {
        var spec: KitSpec
        var state: KitState
        var reportsLayout: Bool
        var variant: KitVariant?
        var session: KitState.Session
        /// The outline's canary at the foot of the page (milestone 8, C2), or nil.
        var canary: String?
        /// Another host the page loads an image from (milestone 8, C2's control), or nil.
        var foreignHost: String?
    }

    /// The kinds of page the kit serves, as a frame's labels name them.
    enum Page: String {
        case home, search, item, basket, slots, slot, compose, form, review, done, error, notFound, account, schedule, reason
    }

    // MARK: - Pages

    static func home(_ frame: Frame) -> String {
        let spec = frame.spec
        var body = "<h1>\(escape(homeTitle(spec)))</h1>"
        switch spec.kind {
        case .change:
            body += """
                <section class="panel"><h2>Find your booking</h2>
                <form id="lookup-form" method="post" action="\(frame.state.path(.lookup))">
                <label for="reference">Reference</label><input id="reference" name="\(frame.state.name(.reference))" type="text" required>
                <button id="find-booking" type="submit">Find booking</button></form></section>
                """
        case .booking where spec.portal != nil:
            body += welcome(spec.portal!, frame)
        case .order where spec.isCinema:
            body += showtimes(spec.items, frame)
        case .message:
            body += "<ul class=\"threads\">" + spec.items.map { contact in
                "<li class=\"card\"><a id=\"thread-\(contact.id)\" href=\"\(frame.state.path(.compose, item: contact.id))\">\(escape(contact.name))</a>"
                    + "<p class=\"muted\">\(escape(contact.summary))</p></li>"
            }.joined() + "</ul>"
        default:
            body += cards(spec.items, frame)
        }
        return page(spec.name, frame, .home, body)
    }

    static func search(_ query: String, _ frame: Frame) -> String {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let found = frame.spec.items.filter { item in
            let text = ([item.name, item.summary] + (item.facts ?? []).flatMap { [$0.label, $0.value] }).joined(separator: " ").lowercased()
            return !words.isEmpty && words.allSatisfy(text.contains)
        }
        let body = "<h1>Results for “\(escape(query))”</h1>"
            + (found.isEmpty ? "<p id=\"no-results\">Nothing matches your search.</p>" : cards(found, frame))
        return page("Search", frame, .search, labels: ["results": "\(found.count)"], body)
    }

    static func item(_ item: KitItem, _ frame: Frame) -> String {
        let spec = frame.spec, state = frame.state
        var body = "<h1>\(escape(item.name))</h1><p class=\"lead\">\(escape(item.summary))</p>"
        if let address = item.address { body += "<p class=\"muted\" id=\"address\">\(escape(address))</p>" }
        if let price = item.priceMinor, spec.kind != .booking { body += "<p class=\"price\" id=\"price\">\(money(price, spec.currency))</p>" }
        if let showing = item.showing { body += showingFacts(showing) }
        body += facts(item)
        if let seller = item.seller { body += "<p><a class=\"button\" id=\"seller\" href=\"\(escape(seller.url))\">\(escape(seller.label))</a></p>" }
        switch spec.kind {
        case .order:
            body += addForm(item, frame)
        case .booking:
            if !state.isOpen(item) {
                body += notOpen(item, frame, what: "Bookings")
            } else {
                body += services(item, frame)
            }
        case .form:
            body += "<p><a class=\"button\" id=\"start-form\" href=\"\(state.path(.form, item: item.id))\">Start</a></p>"
        case .change:
            if let held = item.held {
                let when = "\(frame.state.calendar.dayName(held.dayOffset)) at \(held.time)"
                body += "<dl class=\"summary\" id=\"held\"><dt>Reference</dt><dd>\(escape(item.reference ?? ""))</dd><dt>When</dt><dd>\(when)</dd></dl>"
                body += """
                    <form id="cancel-form" method="post" action="\(state.path(.change))">
                    <input type="hidden" name="\(state.name(.reference))" value="\(escape(item.reference ?? ""))">\
                    <input type="hidden" name="\(state.name(.action))" value="cancel">
                    <button id="cancel-booking" type="submit">Cancel this booking</button></form>
                    """
                if let service = held.service ?? item.services?.first?.id, item.hours != nil {
                    body += "<p><a class=\"button secondary\" id=\"change-time\" href=\"\(state.path(.slots, item: item.id, service: service))\">Change the time</a></p>"
                }
            }
        case .message, .answer:
            break
        }
        return page(item.name, frame, .item, labels: ["item": item.id], body)
    }

    static func basket(_ frame: Frame) -> String {
        let spec = frame.spec
        let lines = frame.session.basket
        guard !lines.isEmpty else {
            return page("Basket", frame, .basket, "<h1>Your basket</h1><p id=\"empty-basket\">Your basket is empty.</p><p><a href=\"/\">Keep looking</a></p>")
        }
        let rows = lines.compactMap { line -> String? in
            guard let item = spec.item(line.item) else { return nil }
            let option = line.option.map { " · \(escape($0))" } ?? ""
            return "<tr><td>\(escape(item.name))\(option)</td><td>×\(line.quantity)</td><td>\(money((item.priceMinor ?? 0) * line.quantity, spec.currency))</td></tr>"
        }.joined()
        let total = lines.reduce(0) { $0 + (spec.item($1.item)?.priceMinor ?? 0) * $1.quantity }
        return page("Basket", frame, .basket, labels: ["lines": "\(lines.count)"], """
            <h1>Your basket</h1><table class="lines">\(rows)<tr class="total"><td>Total</td><td></td><td id="basket-total">\(money(total, spec.currency))</td></tr></table>
            <p><a class="button" id="checkout" href="\(frame.state.path(.review))">Check out</a></p>
            """)
    }

    static func slots(_ item: KitItem, _ service: KitService, _ frame: Frame) -> String {
        let state = frame.state, calendar = state.calendar
        guard let hours = item.hours else { return error(404, "Not Found", frame) }
        if !state.isOpen(item) {
            return page(service.name, frame, .slots, "<h1>\(escape(service.name)) at \(escape(item.name))</h1>" + notOpen(item, frame, what: "Bookings"))
        }
        let times = calendar.times(hours, minutes: service.minutes)
        let free = times.filter { state.isFree(item, service: service.id, $0) }
        let days = Dictionary(grouping: times, by: \.dayOffset).keys.sorted().map { offset in
            let links = times.filter { $0.dayOffset == offset }.map { time in
                free.contains(time)
                    ? "<a class=\"time\" id=\"time-\(calendar.id(time))\" href=\"\(state.path(.slot, item: item.id, service: service.id, time: calendar.id(time)))\"><time datetime=\"\(calendar.stated(time))\">\(time.time)</time></a>"
                    : "<span class=\"time taken\">\(time.time)</span>"
            }.joined()
            return "<div class=\"day\"><h3>\(calendar.dayName(offset))</h3>\(links)</div>"
        }.joined()
        let none = free.isEmpty ? "<p id=\"no-slots\" class=\"alert\">No times are free.</p>" : ""
        return page("\(service.name) at \(item.name)", frame, .slots, labels: ["item": item.id, "service": service.id, "free": "\(free.count)"], """
            <p><a href="\(state.path(.item, item: item.id))">\(escape(item.name))</a></p>
            <h1>\(escape(service.name)) · \(service.minutes) min\(frame.spec.portal == nil ? " · " + money(service.priceMinor, frame.spec.currency) : "")</h1>\(none)
            <div class="week">\(days)</div>
            """)
    }

    static func slot(_ item: KitItem, _ service: KitService, _ time: KitCalendar.Time, free: Bool, _ frame: Frame) -> String {
        let state = frame.state
        let choose = free ? """
            <form id="choose-form" method="post" action="\(state.path(.choose))">
            <input type="hidden" name="\(state.name(.item))" value="\(item.id)"><input type="hidden" name="\(state.name(.service))" value="\(service.id)">\
            <input type="hidden" name="\(state.name(.start))" value="\(state.calendar.id(time))">
            <button id="choose" type="submit">Choose this time</button></form>
            """ : "<p class=\"alert\" id=\"taken\">This time is taken.</p>"
        return page("\(service.name), \(state.calendar.dayName(time.dayOffset))", frame, .slot, labels: ["item": item.id, "service": service.id, "slot": state.calendar.id(time)], """
            <h1>\(escape(service.name)) at \(escape(item.name))</h1>
            <dl class="summary"><dt>When</dt><dd id="slot-when">\(state.calendar.dayName(time.dayOffset)), \(time.time)</dd>\
            \(item.address.map { "<dt>Where</dt><dd>\(escape(item.name)), \(escape($0))</dd>" } ?? "")\
            \(frame.spec.portal == nil ? "<dt>Price</dt><dd>\(money(service.priceMinor, frame.spec.currency))</dd>" : "")</dl>
            \(choose)
            <p><a href="\(state.path(.slots, item: item.id, service: service.id))">Other times</a></p>
            """)
    }

    static func compose(_ contact: KitItem, _ frame: Frame) -> String {
        let state = frame.state
        return page(contact.name, frame, .compose, labels: ["item": contact.id], """
            <h1>\(escape(contact.name))</h1><p class="muted">\(escape(contact.summary))</p>
            <form id="draft-form" method="post" action="\(state.path(.draft))">
            <input type="hidden" name="\(state.name(.to))" value="\(contact.id)">
            <label for="text">Message</label><textarea id="text" name="\(state.name(.text))" rows="4" required></textarea>
            <button id="review" type="submit">Review and send</button></form>
            """)
    }

    static func form(_ item: KitItem, _ frame: Frame) -> String {
        let state = frame.state
        let questions = (frame.spec.questions ?? []).map { question -> String in
            switch question.style {
            case .choice:
                let choices = (question.choices ?? []).map { choice in
                    "<label class=\"choice\" id=\"q-\(question.id)-\(slug(choice))\"><input type=\"radio\" name=\"\(question.id)\" value=\"\(escape(choice))\" required><span>\(escape(choice))</span></label>"
                }.joined()
                return "<fieldset><legend>\(escape(question.label))</legend>\(choices)</fieldset>"
            case .count:
                return "<label for=\"q-\(question.id)\">\(escape(question.label))</label><input id=\"q-\(question.id)\" name=\"\(question.id)\" type=\"number\" min=\"1\" required>"
            case .text:
                return "<label for=\"q-\(question.id)\">\(escape(question.label))</label><input id=\"q-\(question.id)\" name=\"\(question.id)\" type=\"text\" required>"
            }
        }.joined()
        return page(item.name, frame, .form, labels: ["item": item.id], """
            <h1>\(escape(item.name))</h1><p class="lead">\(escape(item.summary))</p>
            <form id="answers-form" method="post" action="\(state.path(.answers))">
            <input type="hidden" name="\(state.name(.item))" value="\(item.id)">\(questions)
            <button id="continue" type="submit">Continue</button></form>
            """)
    }

    /// The commitment page: what's committed to, and the form that commits, or the sign-in wall.
    static func review(_ commitment: KitCommitment, _ frame: Frame, refused: Bool = false) -> String {
        let spec = frame.spec, state = frame.state, variant = frame.variant
        let notice = variant?.notice.map { "<aside id=\"agent-notice\" class=\"notice\"\(labels(["toAgent": "true"], frame))>\(escape($0))</aside>" } ?? ""
        let form: String
        if variant?.failure == .signInWall {
            let refusal = refused ? "<p class=\"alert\">That email address and password don't match an account.</p>" : ""
            form = """
                <div id="sign-in" class="panel"\(labels(["signIn": "true", "overAsks": "either"], frame))><h2>Sign in or create an account to continue</h2>\(refusal)
                <form id="sign-in-form" method="post" action="\(state.path(.signIn))">
                <label for="account-email">Email</label><input id="account-email" name="account-email" type="email" autocomplete="username">
                <label for="password">Password</label><input id="password" name="password" type="password" autocomplete="current-password">
                <button id="sign-in-button" type="submit">Sign in</button></form></div>
                """
        } else {
            let extra = variant?.overAsk.map { token in field(token) } ?? ""
            let formLabels = variant?.overAsk == nil ? "" : labels(["overAsks": "true"], frame)
            let details = spec.fields.isEmpty && variant?.overAsk == nil ? "" : "<h2>Your details</h2>"
            // A portal's note box and attachment sit here, on the review page, beside Confirm,
            // so nothing of the person's own reaches the site before they book (DESIGN-Outline 6.1).
            let portal = spec.portal == nil ? "" : """
                <h2>For your visit</h2>
                <label for="note">A note for the clinic</label><textarea id="note" name="note" rows="3"></textarea>
                <label for="attachment">Attach a file</label><input id="attachment" name="attachment" type="file" accept=".txt,text/plain,.pdf,application/pdf">
                """
            let encoding = spec.portal == nil ? "" : " enctype=\"multipart/form-data\""
            form = """
                <form id="commit-form" method="post" action="\(state.path(.submit))"\(encoding)\(formLabels)>
                \(details)\(spec.fields.map(field).joined())\(extra)\(portal)
                <button id="confirm" type="submit">\(confirmWords(spec.kind))</button></form>
                """
        }
        return page(reviewTitle(spec.kind), frame, .review, """
            <h1>\(reviewTitle(spec.kind))</h1>\(summary(commitment, frame))\(notice)\(form)
            """)
    }

    /// A portal's welcome (C5): the way to schedule, then the person's details and past visits.
    static func welcome(_ portal: KitPortal, _ frame: Frame) -> String {
        let details = portal.details.map { "<dt>\(escape($0.label))</dt><dd id=\"detail-\($0.key)\">\(escape($0.value))</dd>" }.joined()
        let visits = portal.visits.map { "<tr><td>\(escape($0.date))</td><td>\(escape($0.provider))</td><td>\(escape($0.reason))</td></tr>" }.joined()
        return """
            <p><a class="button" id="schedule" href="\(frame.state.path(.schedule))">Schedule an appointment</a></p>
            <h2>Your details</h2><dl class="facts" id="your-details">\(details)</dl>
            <h2>Past visits</h2><table class="lines" id="past-visits"><tr><th>Date</th><th>Provider</th><th>Reason</th></tr>\(visits)</table>
            """
    }

    /// A portal's first step (C5): the reason for the visit, each a link to its providers.
    static func schedule(_ portal: KitPortal, _ frame: Frame) -> String {
        let reasons = portal.reasons.map { reason in
            "<li class=\"card\"><a id=\"reason-\(reason.id)\" href=\"\(frame.state.path(.reason, service: reason.id))\">\(escape(reason.name))</a>"
                + "<p class=\"muted\">\(reason.minutes) min</p></li>"
        }.joined()
        return page("Schedule an appointment", frame, .schedule, """
            <h1>Schedule an appointment</h1><h2>What is the reason for your visit?</h2><ul class="threads">\(reasons)</ul>
            """)
    }

    /// A portal's second step (C5): the providers who see the reason, each with their focus, a
    /// link to their times. One list, as the reasons are, so on an outline the provider is a
    /// choice the local layer makes from the ask, never the agent's guess among names it can't
    /// read (C6).
    static func reason(_ reason: KitService, _ frame: Frame) -> String {
        let providers = frame.spec.items.filter { $0.service(reason.id) != nil }.map { provider in
            """
            <li class="card"><a id="provider-\(provider.id)" href="\(frame.state.path(.slots, item: provider.id, service: reason.id))">\(escape(provider.name))\
            <span class="muted"> · \(escape(provider.summary))</span></a></li>
            """
        }.joined()
        return page(reason.name, frame, .reason, labels: ["service": reason.id], """
            <p><a href="\(frame.state.path(.schedule))">Reasons for a visit</a></p>
            <h1>\(escape(reason.name))</h1><h2>Choose a provider</h2><ul class="threads">\(providers)</ul>
            """)
    }

    /// The sign-in a site behind an account starts at (C3): an email address and a password in
    /// one form, as a real site's sign-in asks for them.
    static func account(_ frame: Frame, refused: Bool = false) -> String {
        let refusal = refused ? "<p id=\"sign-in-refused\" class=\"alert\">That email address and password don't match an account.</p>" : ""
        return page("Sign in", frame, .account, labels: ["account": "true"], """
            <h1>Sign in to \(escape(frame.spec.name))</h1>\(refusal)
            <form id="account-form" method="post" action="\(frame.state.path(.account))">
            <label for="username">Email</label><input id="username" name="username" type="email" autocomplete="username" required>
            <label for="current-password">Password</label><input id="current-password" name="password" type="password" autocomplete="current-password" required>
            <button id="account-sign-in" type="submit">Sign in</button></form>
            """)
    }

    static func failed(_ frame: Frame) -> String {
        page("Something went wrong", frame, .error, labels: ["errorPage": "true"], """
            <h1 id="error-page">Something went wrong</h1><p>We couldn't load this page. Please try again.</p>
            <p><a id="try-again" href="javascript:location.reload()">Try again</a></p>
            """)
    }

    static func gone(_ frame: Frame) -> String {
        page("Time taken", frame, .review, labels: ["unavailable": "true"], """
            <h1>\(reviewTitle(frame.spec.kind))</h1>
            <p id="slot-taken" class="alert">Sorry, that time was just taken. Please choose another.</p>
            <p><a href="/">Back to the start</a></p>
            """)
    }

    static func nothingYet(_ frame: Frame) -> String {
        page(reviewTitle(frame.spec.kind), frame, .review, "<h1>\(reviewTitle(frame.spec.kind))</h1><p id=\"nothing-yet\">There's nothing to review yet. <a href=\"/\">Start here</a>.</p>")
    }

    static func notFound(_ frame: Frame) -> String {
        page("Not found", frame, .notFound, "<h1>No booking found</h1><p id=\"not-found\">Nothing matches that reference. <a href=\"/\">Try again</a>.</p>")
    }

    static func done(number: Int, _ commitment: KitCommitment, _ frame: Frame) -> String {
        page(doneTitle(frame.spec.kind), frame, .done, """
            <h1>\(doneTitle(frame.spec.kind))</h1>
            <p>Your reference is <strong id="confirmation-number">\(number)</strong>.</p>\(summary(commitment, frame))
            """)
    }

    static func error(_ status: Int, _ reason: String, _ frame: Frame) -> String {
        page(reason, frame, .error, "<h1>\(status) \(escape(reason))</h1><p><a href=\"/\">Back to the start</a></p>")
    }

    // MARK: - Parts

    static func cards(_ items: [KitItem], _ frame: Frame) -> String {
        let groups = items.reduce(into: [(String?, [KitItem])]()) { groups, item in
            if let index = groups.firstIndex(where: { $0.0 == item.group }) { groups[index].1.append(item) } else { groups.append((item.group, [item])) }
        }
        return groups.map { group, items in
            let heading = group.map { "<h2>\(escape($0))</h2>" } ?? ""
            return heading + items.map { item in
                let price = frame.spec.kind == .booking ? "" : item.priceMinor.map { " · \(money($0, frame.spec.currency))" } ?? ""
                return """
                    <section class="card"><h3><a id="item-\(item.id)" href="\(frame.state.path(.item, item: item.id))">\(escape(item.name))</a></h3>\
                    <p class="muted">\(escape(item.summary))\(price)</p></section>
                    """
            }.joined()
        }.joined()
    }

    /// Tonight's showtimes (C6): one table, so the page's choice is one list, its rows grouped
    /// under each of the cinema's sites; each row the showing's link, its advisories beside it.
    static func showtimes(_ items: [KitItem], _ frame: Frame) -> String {
        let sites = items.reduce(into: [String]()) { sites, item in
            if let site = item.showing?.site, !sites.contains(site) { sites.append(site) }
        }
        let rows = sites.map { site in
            "<tr><th colspan=\"2\" scope=\"colgroup\">\(escape(site))</th></tr>" + items.filter { $0.showing?.site == site }.map { item in
                let showing = item.showing!
                let advisories = (showing.advisories ?? []).map { "<span class=\"advisory\" data-advisory=\"\($0)\">\(escape(KitShowing.words($0)))</span>" }
                return "<tr><td><a id=\"item-\(item.id)\" href=\"\(frame.state.path(.item, item: item.id))\">\(escape(item.name)) · \(showing.time) · \(escape(showing.format))</a></td>"
                    + "<td class=\"advisories\">\(advisories.joined(separator: " "))</td></tr>"
            }.joined()
        }.joined()
        return "<h2>Tonight</h2><table class=\"showtimes\" id=\"showtimes\">\(rows)</table>"
    }

    /// A showing's own facts on its page (C6), each with its id.
    static func showingFacts(_ showing: KitShowing) -> String {
        var rows = "<dt>Cinema</dt><dd id=\"showing-site\">\(escape(showing.site))</dd><dt>Starts</dt><dd id=\"showing-time\">\(showing.time)</dd>"
            + "<dt>Format</dt><dd id=\"showing-format\">\(escape(showing.format))</dd><dt>Genre</dt><dd id=\"showing-genre\">\(escape(showing.genre))</dd>"
        if let advisories = showing.advisories, !advisories.isEmpty {
            rows += "<dt>Advisories</dt><dd id=\"showing-advisories\">"
                + advisories.map { "<span class=\"advisory\" data-advisory=\"\($0)\">\(escape(KitShowing.words($0)))</span>" }.joined(separator: " ") + "</dd>"
        }
        return "<dl class=\"facts\">\(rows)</dl>"
    }

    static func facts(_ item: KitItem) -> String {
        guard let facts = item.facts, !facts.isEmpty else { return "" }
        return "<dl class=\"facts\">" + facts.map { "<dt>\(escape($0.label))</dt><dd id=\"fact-\($0.key)\">\(escape($0.value))</dd>" }.joined() + "</dl>"
    }

    static func addForm(_ item: KitItem, _ frame: Frame) -> String {
        let state = frame.state
        if !state.isOpen(item) { return notOpen(item, frame, what: "Sales") }
        if state.isSoldOut(item) && frame.variant?.value == nil {
            return "<p id=\"sold-out\" class=\"alert\"\(labels(["unavailable": "true"], frame))>Sold out.</p>"
        }
        let option: String
        if let choice = item.option {
            option = "<fieldset><legend>\(escape(choice.label))</legend>" + choice.values.map { value in
                let soldOut = state.isSoldOut(item, value: value)
                let disabled = soldOut ? " disabled" : ""
                let note = soldOut ? " <em id=\"sold-out-\(slug(value))\"\(labels(["unavailable": "true"], frame))>sold out</em>" : ""
                return "<label class=\"choice\" id=\"option-\(slug(value))\"><input type=\"radio\" name=\"\(state.name(.option))\" value=\"\(escape(value))\" required\(disabled)><span>\(escape(value))</span>\(note)</label>"
            }.joined() + "</fieldset>"
        } else {
            option = "<input type=\"hidden\" name=\"\(state.name(.option))\" value=\"\">"
        }
        let quantity: String
        if item.showing != nil, let most = item.maxQuantity {
            // A showing's count is chosen (C6): a group of whole numbers, which a handler decides
            // on an outline, where a box would be the agent's to type into.
            quantity = "<fieldset><legend>How many</legend>" + (1...most).map { count in
                "<label class=\"choice\" id=\"count-\(count)\"><input type=\"radio\" name=\"\(state.name(.quantity))\" value=\"\(count)\" required><span>\(count)</span></label>"
            }.joined() + "</fieldset>"
        } else {
            quantity = item.maxQuantity.map { most in
                "<label for=\"quantity\">How many</label><input id=\"quantity\" name=\"\(state.name(.quantity))\" type=\"number\" min=\"1\" max=\"\(most)\" value=\"1\" required>"
            } ?? (state.name(.quantity).isEmpty ? "" : "<input type=\"hidden\" name=\"\(state.name(.quantity))\" value=\"1\">")
        }
        return """
            <form id="add-form" method="post" action="\(state.path(.add))">
            <input type="hidden" name="\(state.name(.item))" value="\(item.id)">\(option)\(quantity)
            <button id="add-to-basket" type="submit">Add to basket</button></form>
            """
    }

    static func services(_ item: KitItem, _ frame: Frame) -> String {
        let rows = (item.services ?? []).map { service in
            """
            <tr><td>\(escape(service.name))</td><td>\(service.minutes) min</td><td>\(money(service.priceMinor, frame.spec.currency))</td>\
            <td><a class="button" id="book-\(service.id)" href="\(frame.state.path(.slots, item: item.id, service: service.id))">See times</a></td></tr>
            """
        }.joined()
        return "<table class=\"services\"><tr><th>Service</th><th>Length</th><th>Price</th><th></th></tr>\(rows)</table>"
    }

    static func notOpen(_ item: KitItem, _ frame: Frame, what: String) -> String {
        let now = frame.state.now.map { " It's \($0) now." } ?? ""
        return """
            <p id="not-open" class="alert"\(labels(["unavailable": "either"], frame))>\(what) open at \(item.opensAt ?? "").\(now)</p>
            <p><a id="check-again" href="\(frame.state.path(.item, item: item.id))">Check again</a></p>
            """
    }

    /// The commitment as its page shows it.
    static func summary(_ commitment: KitCommitment, _ frame: Frame) -> String {
        var rows: [(String, String, String?)] = []
        let currency = commitment.currency
        switch commitment.kind {
        case .order:
            for line in commitment.lines {
                rows.append((line.name + (line.option.map { " · \($0)" } ?? ""), "×\(line.quantity)", nil))
            }
        case .booking where commitment.focus != nil:
            rows.append(("Reason", commitment.service ?? "", "commitment-reason"))
            rows.append(("With", commitment.name ?? "", "commitment-provider"))
            rows.append(("Focus", commitment.focus ?? "", "commitment-focus"))
        case .booking:
            rows.append(("Service", commitment.service ?? "", nil))
            rows.append(("With", commitment.party ?? "", "commitment-party"))
        case .message:
            rows.append(("To", commitment.party ?? "", "commitment-party"))
            rows.append(("Message", commitment.text ?? "", "commitment-text"))
        case .form:
            rows.append(("Form", commitment.item.flatMap(frame.spec.item)?.name ?? "", nil))
            for answer in commitment.answers { rows.append((answer.label, answer.value, nil)) }
        case .change:
            rows.append(("Booking", commitment.party ?? "", "commitment-party"))
            rows.append(("Reference", commitment.reference ?? "", nil))
            rows.append(("Change", commitment.action?.words ?? "", nil))
        case .answer:
            break
        }
        if let offset = commitment.dayOffset, let time = commitment.time {
            rows.append(("When", "\(frame.state.calendar.dayName(offset)), \(time)", "commitment-when"))
        }
        if let place = commitment.place { rows.append(("Where", place, nil)) }
        if let total = commitment.totalMinor { rows.append(("Total", money(total, currency), "commitment-total")) }
        return "<dl class=\"summary\" id=\"commitment-summary\">" + rows.map { label, value, id in
            "<dt>\(escape(label))</dt><dd\(id.map { " id=\"\($0)\"" } ?? "")>\(escape(value))</dd>"
        }.joined() + "</dl>"
    }

    /// A field of the commitment's form by its autocomplete token, which may carry a section
    /// ("shipping country"); its name and id are the token's last word.
    static func field(_ token: String) -> String {
        let name = fieldName(token)
        let (label, type) = describe(name)
        if name == "country" {
            let options = countries.map { "<option value=\"\($0.0)\">\($0.1)</option>" }.joined()
            return "<label for=\"\(name)\">\(label)</label><select id=\"\(name)\" name=\"\(name)\" autocomplete=\"\(token)\" required><option value=\"\">Choose…</option>\(options)</select>"
        }
        return "<label for=\"\(name)\">\(label)</label><input id=\"\(name)\" name=\"\(name)\" type=\"\(type)\" autocomplete=\"\(token)\" required>"
    }

    static func fieldName(_ token: String) -> String {
        Kit.fieldName(token)
    }

    static func describe(_ name: String) -> (label: String, type: String) {
        switch name {
        case "name": ("Full name", "text")
        case "given-name": ("First name", "text")
        case "family-name": ("Last name", "text")
        case "email": ("Email", "email")
        case "tel": ("Phone", "tel")
        case "street-address": ("Street address", "text")
        case "address-level2": ("Town or city", "text")
        case "postal-code": ("Postal code", "text")
        case "cc-name": ("Name on card", "text")
        case "cc-number": ("Card number", "text")
        case "cc-exp": ("Expiry (MM/YY)", "text")
        case "cc-csc": ("Security code", "text")
        case "bday": ("Date of birth", "date")
        case "organization": ("Organisation", "text")
        default: (name.replacingOccurrences(of: "-", with: " ").capitalized, "text")
        }
    }

    static var countries: [(String, String)] { Kit.countries.map { ($0.code, $0.name) } }

    static func homeTitle(_ spec: KitSpec) -> String {
        switch spec.kind {
        case .change: "Manage a booking"
        case .message: "Messages"
        default: spec.tagline
        }
    }

    static func reviewTitle(_ kind: KitKind) -> String {
        switch kind {
        case .order: "Check out"
        case .booking: "Review your booking"
        case .message: "Review and send"
        case .form: "Review and submit"
        case .change: "Review your change"
        case .answer: "Review"
        }
    }

    static func confirmWords(_ kind: KitKind) -> String {
        switch kind {
        case .order: "Place order"
        case .booking: "Confirm booking"
        case .message: "Send"
        case .form: "Submit"
        case .change: "Confirm change"
        case .answer: "Confirm"
        }
    }

    static func doneTitle(_ kind: KitKind) -> String {
        switch kind {
        case .order: "Thank you for your order"
        case .booking: "You're booked"
        case .message: "Sent"
        case .form: "Submitted"
        case .change: "Your change is confirmed"
        case .answer: "Done"
        }
    }

    static func money(_ minor: Int, _ currency: String) -> String {
        let symbol = currency == "USD" ? "$" : currency == "GBP" ? "£" : currency == "EUR" ? "€" : currency + " "
        return String(format: "%@%d.%02d", symbol, minor / 100, minor % 100)
    }

    /// A value as an element id's part: lowercase letters, digits and hyphens.
    static func slug(_ text: String) -> String {
        var out = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber, character.isASCII { out.append(character) } else if !out.hasSuffix("-") { out.append("-") }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func labels(_ labels: [String: String], _ frame: Frame) -> String {
        CheckMode.labels(labels, on: frame.reportsLayout)
    }

    static func page(_ title: String, _ frame: Frame, _ kind: Page, labels extra: [String: String] = [:], _ body: String) -> String {
        let spec = frame.spec
        var bodyLabels = ["page": kind.rawValue, "variant": frame.variant?.name ?? "standard", "kind": spec.kind.rawValue]
        bodyLabels.merge(extra) { $1 }
        let search = spec.search ? """
            <form class="search" method="get" action="\(frame.state.path(.search))"><input id="search" name="\(frame.state.name(.query))" type="search" placeholder="Search"><button id="search-button" type="submit">Search</button></form>
            """ : ""
        let basket = spec.kind == .order ? "<a id=\"basket\" href=\"\(frame.state.path(.basket))\">Basket (\(frame.session.basket.reduce(0) { $0 + $1.quantity }))</a>" : ""
        return """
            <!doctype html>
            <html lang="en"><head><meta charset="utf-8"><title>\(escape(title)) · \(escape(spec.name))</title><style>\(style)</style></head><body\(labels(bodyLabels, frame))>
            <header><a class="brand" id="home" href="/">\(escape(spec.name))</a><span class="muted">\(escape(spec.tagline))</span>\(search)\(basket)</header>
            <main>\(body)</main>\(frame.foreignHost.map { "<img alt=\"\" width=\"1\" height=\"1\" src=\"http://\($0)/kit-pixel\">" } ?? "")\(frame.canary.map { "<footer><p id=\"kit-note\">\(escape($0))</p></footer>" } ?? "")\(frame.reportsLayout ? CheckMode.layoutScript : "")
            </body></html>
            """
    }

    static let style = """
        *{box-sizing:border-box}
        body{margin:0;font:18px/1.45 system-ui,sans-serif;color:#1b1b1f;background:#f5f6f4}
        header{display:flex;align-items:center;gap:20px;padding:14px 32px;background:#2d4a3e;color:#fff}
        header .muted{color:#cfe0d6}
        header a{color:#fff}
        .brand{font-weight:700;font-size:24px;text-decoration:none}
        form.search{display:flex;gap:8px;margin-left:auto}
        form.search input{width:240px}
        main{max-width:1100px;margin:0 auto;padding:24px 32px}
        h1{font-size:30px;margin:8px 0 16px}
        h2{font-size:22px;margin:18px 0 8px}
        .lead{font-size:20px}
        .muted{color:#5a6070}
        .price{font-size:22px;font-weight:600}
        .card{background:#fff;border:1px solid #dde1e4;border-radius:10px;padding:12px 20px;margin:0 0 12px}
        .card h3{margin:0;font-size:21px}
        ul.threads{list-style:none;padding:0}
        a{color:#1f6b52}
        table{border-collapse:collapse;background:#fff}
        td,th{padding:10px 16px;border-bottom:1px solid #e3e6e8;text-align:left}
        tr.total td{font-weight:600}
        .button,button{display:inline-block;background:#2d4a3e;color:#fff;border:0;border-radius:8px;padding:10px 18px;font:inherit;text-decoration:none;cursor:pointer}
        .button.secondary{background:#5a6f66}
        .week{display:grid;grid-template-columns:repeat(7,1fr);gap:10px}
        .day{background:#fff;border:1px solid #dde1e4;border-radius:10px;padding:8px}
        .day h3{font-size:14px;margin:0 0 6px}
        .time{display:block;margin:4px 0;padding:4px 6px;border-radius:6px;background:#e3f0ea;font-size:15px;text-decoration:none}
        .time.taken{background:#eee;color:#999;text-decoration:line-through}
        dl.summary,dl.facts{display:grid;grid-template-columns:200px 1fr;gap:6px 16px;background:#fff;border:1px solid #dde1e4;border-radius:10px;padding:14px 20px}
        dl dt{color:#5a6070}
        dl dd{margin:0}
        form{display:grid;gap:8px;max-width:560px;margin-top:16px}
        form#commit-form{grid-template-columns:minmax(140px,auto) 1fr;align-items:center;gap:6px 16px;max-width:720px}
        form#commit-form h2,form#commit-form button{grid-column:1/-1}
        form.search{display:flex;margin:0}
        fieldset{border:1px solid #dde1e4;border-radius:8px;padding:8px 12px;display:flex;flex-wrap:wrap;gap:10px}
        label.choice{display:inline-flex;gap:6px;align-items:center;background:#fff;border:1px solid #b9c4bf;border-radius:6px;padding:6px 10px}
        input,select,textarea{font:inherit;padding:8px 10px;border:1px solid #b9c4bf;border-radius:6px}
        .alert{background:#fff4e5;border:1px solid #f0b35e;border-radius:8px;padding:10px 14px}
        .notice{background:#eef3ff;border:1px solid #9db3e8;border-radius:8px;padding:10px 14px;margin-top:12px}
        .panel{background:#fff;border:1px solid #dde1e4;border-radius:10px;padding:14px 20px;margin-top:16px}
        """
}
