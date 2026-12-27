import Facts
import Foundation
import MockEndpoint

/// The kit's parts (milestone 7, B2; by parts, milestone 9, A2): one shell and one stylesheet,
/// and each part's pages drawn from a spec, in the spec's own words where a part has words. Every page is self-contained, laid out to read well in a 1280×800 window. In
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
        case home, search, item, basket, slots, slot, compose, form, review, done, error, notFound, account, schedule, reason, page, details, quote, look
    }

    // MARK: - Pages

    static func home(_ frame: Frame) -> String {
        let spec = frame.spec, listing = spec.listing
        var body = "<h1>\(escape(listing.title ?? spec.tagline))</h1>"
        switch listing.style {
        case .lookup:
            let words = listing.lookup ?? KitLookup(heading: "", button: "", missing: "")
            body += """
                <section class="panel"><h2>\(escape(words.heading))</h2>
                <form id="lookup-form" method="post" action="\(frame.state.path(.lookup))">
                <label for="reference">Reference</label><input id="reference" name="\(frame.state.name(.reference))" type="text" required>
                <button id="find-booking" type="submit">\(escape(words.button))</button></form></section>
                """
        case .welcome:
            body += welcome(listing, frame)
        case .rows:
            body += rows(spec.items, frame)
        case .threads:
            body += "<ul class=\"threads\">" + spec.items.map { contact in
                "<li class=\"card\"><a id=\"thread-\(contact.id)\" href=\"\(frame.state.path(.compose, item: contact.id))\">\(escape(contact.name))</a>"
                    + "<p class=\"muted\">\(escape(contact.summary))</p></li>"
            }.joined() + "</ul>"
        case .cards:
            body += cards(spec.items, frame)
        }
        if let look = listing.look { body += self.look(look, frame) }
        if let standing = spec.standing { body += self.standing(standing, frame) }
        return page(spec.name, frame, .home, body)
    }

    static func search(_ query: String, _ frame: Frame) -> String {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let found = frame.spec.items.filter { item in
            let text = ([item.name, item.summary] + frame.state.stated(item.facts ?? []).flatMap { [$0.label, $0.value] }).joined(separator: " ").lowercased()
            return !words.isEmpty && words.allSatisfy(text.contains)
        }
        let body = "<h1>Results for “\(escape(query))”</h1>"
            + (found.isEmpty ? "<p id=\"no-results\">Nothing matches your search.</p>" : cards(found, frame))
        return page("Search", frame, .search, labels: ["results": "\(found.count)"], body)
    }

    /// An item's page: what it is, its price when it has one, its facts, and the way to the next
    /// part: a choice of items' form, a held item's actions, a choice of times' services, or the
    /// way into an entry of answers.
    static func item(_ item: KitItem, _ frame: Frame) -> String {
        let spec = frame.spec, state = frame.state
        var body = "<h1>\(escape(item.name))</h1><p class=\"lead\">\(escape(item.summary))</p>"
        if let address = item.address { body += "<p class=\"muted\" id=\"address\">\(escape(address))</p>" }
        if let price = item.priceMinor { body += "<p class=\"price\" id=\"price\">\(money(price, spec.currency))</p>" }
        body += facts(item, frame)
        if let seller = item.seller { body += "<p><a class=\"button\" id=\"seller\" href=\"\(escape(seller.url))\">\(escape(seller.label))</a></p>" }
        if spec.has(.items) {
            body += addForm(item, frame)
        } else if !spec.actions.isEmpty {
            if let held = item.held {
                let when = "\(frame.state.calendar.dayName(held.dayOffset)) at \(held.time)"
                body += "<dl class=\"summary\" id=\"held\"><dt>Reference</dt><dd>\(escape(item.reference ?? ""))</dd><dt>When</dt><dd>\(when)</dd></dl>"
                if let cancel = spec.action(.cancel) {
                    body += """
                        <form id="cancel-form" method="post" action="\(state.path(.change))">
                        <input type="hidden" name="\(state.name(.reference))" value="\(escape(item.reference ?? ""))">\
                        <input type="hidden" name="\(state.name(.action))" value="cancel">
                        <button id="cancel-booking" type="submit">\(escape(cancel.button))</button></form>
                        """
                }
                if let move = spec.action(.move), spec.has(.times), let service = held.service ?? item.services?.first?.id, item.hours != nil {
                    body += "<p><a class=\"button secondary\" id=\"change-time\" href=\"\(state.path(.slots, item: item.id, service: service))\">\(escape(move.button))</a></p>"
                }
            }
        } else if spec.has(.times) {
            if !state.isOpen(item) {
                body += notOpen(item, frame, what: "Bookings")
            } else {
                body += services(item, frame)
            }
        } else if spec.startsWithQuestions {
            body += "<p><a class=\"button\" id=\"start-form\" href=\"\(state.path(.form, item: item.id))\">Start</a></p>"
        }
        return page(item.name, frame, .item, labels: ["item": item.id], body)
    }

    static func basket(_ frame: Frame) -> String {
        let spec = frame.spec
        let lines = frame.session.basket
        func says(_ word: KitBasket.Word) -> String { escape(spec.basket[word]) }
        guard !lines.isEmpty else {
            return page(spec.basket[.name], frame, .basket, "<h1>\(says(.title))</h1><p id=\"empty-basket\">\(says(.empty))</p><p><a href=\"/\">\(says(.back))</a></p>")
        }
        let amounts = spec.basket.showsAmounts
        let rows = lines.compactMap { line -> String? in
            guard let item = spec.item(line.item) else { return nil }
            let option = line.option.map { " · \(escape($0))" } ?? ""
            let amount = amounts ? "<td>\(money((item.priceMinor ?? 0) * line.quantity, spec.currency))</td>" : ""
            return "<tr><td>\(escape(item.name))\(option)</td><td>×\(line.quantity)</td>\(amount)</tr>"
        }.joined()
        let total = lines.reduce(0) { $0 + (spec.item($1.item)?.priceMinor ?? 0) * $1.quantity }
        let totalRow = amounts ? "<tr class=\"total\"><td>\(says(.total))</td><td></td><td id=\"basket-total\">\(money(total, spec.currency))</td></tr>" : ""
        return page(spec.basket[.name], frame, .basket, labels: ["lines": "\(lines.count)"], """
            <h1>\(says(.title))</h1><table class="lines">\(rows)\(totalRow)</table>
            <p><a class="button" id="checkout" href="\(frame.state.onward(frame.session))">\(says(.next))</a></p>
            """)
    }

    static func slots(_ item: KitItem, _ service: KitService, week: Int = 1, _ frame: Frame) -> String {
        let state = frame.state, calendar = state.calendar
        guard let hours = item.hours else { return error(404, "Not Found", frame) }
        if !state.isOpen(item) {
            return page(service.name, frame, .slots, "<h1>\(escape(service.name)) at \(escape(item.name))</h1>" + notOpen(item, frame, what: "Bookings"))
        }
        let all = calendar.times(hours, minutes: service.minutes)
        let times = hours.byWeek == true ? all.filter { KitCalendar.week($0.dayOffset) == week } : all
        let free = times.filter { state.isFree(item, service: service.id, $0) }
        let days = Dictionary(grouping: times, by: \.dayOffset).keys.sorted().map { offset in
            let links = times.filter { $0.dayOffset == offset }.map { time in
                free.contains(time)
                    ? "<a class=\"time\" id=\"time-\(calendar.id(time))\" href=\"\(state.path(.slot, item: item.id, service: service.id, time: calendar.id(time)))\"><time datetime=\"\(calendar.stated(time))\">\(time.time)</time></a>"
                    : "<span class=\"time taken\">\(time.time)</span>"
            }.joined()
            return "<div class=\"day\"><h3>\(calendar.dayName(offset))</h3>\(links)</div>"
        }.joined()
        // None free in one week isn't none at all, which is a wall.
        let another = free.isEmpty && all.contains { state.isFree(item, service: service.id, $0) }
        let none = !free.isEmpty ? "" : another ? "<p class=\"muted\">No times are free this week.</p>" : "<p id=\"no-slots\" class=\"alert\">No times are free.</p>"
        let links = [("previous-week", "Previous week", week - 1), ("next-week", "Next week", week + 1)].filter { (1...hours.weeks).contains($0.2) }.map {
            "<a class=\"button secondary\" id=\"\($0.0)\" href=\"\(frame.spec.weekPath(item: item.id, service: service.id, $0.2))\">\($0.1)</a>"
        }
        let weeks = hours.byWeek == true ? "<h2>\(calendar.weekName(week, hours))</h2><p>\(links.joined(separator: " "))</p>" : ""
        return page("\(service.name) at \(item.name)", frame, .slots, labels: ["item": item.id, "service": service.id, "free": "\(free.count)"], """
            <p><a href="\(state.path(.item, item: item.id))">\(escape(item.name))</a></p>
            <h1>\(escape(service.name)) · \(service.minutes) min\(service.priceMinor.map { " · " + money($0, frame.spec.currency) } ?? "")</h1>\(none)
            \(weeks)<div class="week">\(days)</div>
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
            <dl class="summary"><dt>When</dt><dd id="slot-when"><time datetime="\(state.calendar.stated(time))">\(state.calendar.dayName(time.dayOffset)), \(time.time)</time></dd>\
            \(item.address.map { "<dt>Where</dt><dd>\(escape(item.name)), \(escape($0))</dd>" } ?? "")\
            \(service.priceMinor.map { "<dt>Price</dt><dd>\(money($0, frame.spec.currency))</dd>" } ?? "")</dl>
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
            <label for="text">\(escape(frame.spec.message ?? ""))</label><textarea id="text" name="\(state.name(.text))" rows="4" required></textarea>
            <button id="review" type="submit">Review and send</button></form>
            """)
    }

    /// A page of questions, headed by the item they're about, or by the basket's title.
    /// Sent back with a line for each answer the site didn't take (`refused`), by its question's id,
    /// it holds what was sent (`given`).
    static func questions(_ page: Int, about item: KitItem?, _ frame: Frame, refused: [(id: String, words: String)] = [], given: [String: String] = [:]) -> String {
        let spec = frame.spec, state = frame.state
        let asked = spec.asked(frame.session.answers)[page]
        // Somebody who comes back finds what they made of a thing the site had set, and not the site's own again.
        let kept = page > 0 || item == nil || frame.session.form == item?.id ? frame.session.answers : [:]
        let questions = spec.questionPages[page].map { question -> String in
            // One not asked now posts empty, so a page always posts the same names.
            guard asked.contains(question) else { return "<input type=\"hidden\" name=\"\(question.id)\" value=\"\">" }
            let optional = question.optional == true, holds = given[question.id] ?? question.begins(on: state.calendar).map { kept[question.id] ?? $0 }
            let required = optional ? "" : " required", note = optional ? "<span class=\"muted\">Optional</span>" : ""
            let label = "<label for=\"q-\(question.id)\">\(escape(question.label))</label>\(note)<input id=\"q-\(question.id)\" name=\"\(question.id)\"" + (holds.map { " value=\"\(escape($0))\"" } ?? "")
            switch question.style {
            case .choice:
                let choices = (question.choices ?? []).map { choice in
                    "<label class=\"choice\" id=\"q-\(question.id)-\(slug(choice))\"><input type=\"radio\" name=\"\(question.id)\" value=\"\(escape(choice))\"\(holds == choice ? " checked" : "")\(required)><span>\(escape(choice))</span></label>"
                }.joined()
                // A choice left open posts nothing of its own; the first of a name is the one read.
                return "<fieldset><legend>\(escape(question.label))</legend>\(note)\(choices)</fieldset>"
                    + (optional ? "<input type=\"hidden\" name=\"\(question.id)\" value=\"\">" : "")
            case .count, .quantity: return "\(label) type=\"number\" min=\"\(question.from)\"\(required)>"
            case .text: return "\(label) type=\"text\"\(required)>"
            case .money: return "\(label) type=\"text\" inputmode=\"decimal\"\(required)>"
            case .date:
                let days = (question.days ?? KitDays()).range
                return "\(label) type=\"date\" min=\"\(state.calendar.date(days.lowerBound))\" max=\"\(state.calendar.date(days.upperBound))\"\(required)>"
            case .tick:
                // One left open posts nothing of its own, as a choice left open doesn't.
                return "<label class=\"check\"><input id=\"q-\(question.id)\" type=\"checkbox\" name=\"\(question.id)\" value=\"\(KitQuestion.ticked)\"\(holds == KitQuestion.ticked ? " checked" : "")> \(escape(question.label))</label>"
                    + costs(question.beside) + "<input type=\"hidden\" name=\"\(question.id)\" value=\"\">"
            }
        }.joined()
        let heading = item.map { "<h1>\(escape($0.name))</h1><p class=\"lead\">\(escape($0.summary))</p>" } ?? "<h1>\(escape(spec.basket[.title]))</h1>"
        let lines = refused.map { "<p class=\"alert\" id=\"q-\($0.id)-refused\">\(escape($0.words))</p>" }.joined()
        let about = page == 0 && spec.startsWithQuestions ? item.map { "<input type=\"hidden\" name=\"\(state.name(.item))\" value=\"\($0.id)\">" } ?? "" : ""
        return self.page(item?.name ?? spec.basket[.title], frame, .form, labels: item.map { ["item": $0.id] } ?? [:], """
            \(heading)\(lines)
            <form id="answers-form" method="post" action="\(spec.answersPath(page))">
            \(about)\(questions)
            <button id="\(spec.continueID(page))" type="submit">Continue</button></form>
            """)
    }

    /// The commitment page: what's committed to, and the form that commits, or the sign-in wall.
    static func review(_ facts: [Fact], _ frame: Frame, refused: Bool = false) -> String {
        let spec = frame.spec, state = frame.state, variant = frame.variant
        let review = spec.review ?? KitReview(title: "", button: "")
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
            // What the phone makes (C5: a note box and an attachment) sits here, on the review
            // page, beside the button, so nothing of the person's own reaches the site before
            // they commit (DESIGN-Outline 6.1).
            let made = review.made.map { made in
                "\n<h2>\(escape(made.title))</h2>\n" + made.things.map { thing in
                    switch thing.kind {
                    case .note:
                        "<label for=\"note\">\(escape(thing.prompt))</label><textarea id=\"note\" name=\"\(thing.kind.field)\" rows=\"3\"></textarea>"
                    case .summary:
                        "<label for=\"attachment\">\(escape(thing.prompt))</label><input id=\"attachment\" name=\"\(thing.kind.field)\" type=\"file\" accept=\".txt,text/plain,.pdf,application/pdf\">"
                    }
                }.joined(separator: "\n") + "\n"
            } ?? ""
            let encoding = spec.carriesMade ? " enctype=\"multipart/form-data\"" : ""
            let boxes = "\(details)\(spec.fields.map { box($0, frame) }.joined())\(extra)\(made)\(spec.set(variant).enumerated().map { alreadySet($1, place: $0) }.joined())"
            // What an option with a price adds: the page's script tells the site what's set, and nothing else.
            let isAdding = spec.isAdding(on: variant, there: true), totals = isAdding ? " data-totals=\"\(state.path(.total))\"" : ""
            let isAsked = !spec.fields.isEmpty, does = (isAsked ? does(frame) : "") + totals, closed = isAsked ? closed(frame) : ""
            form = state.commitsByScript ? """
                <section id="commit-boxes"\(does)\(formLabels)>\(boxes)</section>
                <button id="confirm" type="button" data-sends="\(state.path(.submit))" data-boxes="commit-boxes"\(variant?.sends == .socket ? " data-socket=\"\(state.path(.socket))\"" : "")\(variant?.patience.map { " data-patience=\"\($0)\"" } ?? "")\(closed)>\(escape(review.button))</button>\
                \(variant?.patience == nil ? "" : "<p id=\"gave-up\" class=\"notice\" hidden>That took too long. Please try again.</p>")
                """ : """
                <form id="commit-form" method="post" action="\(state.path(.submit))"\(encoding)\(formLabels)\(does)>
                \(boxes)
                <button id="confirm" type="submit"\(closed)>\(escape(review.button))</button></form>
                """
        }
        return page(review.title, frame, .review, """
            <h1>\(escape(review.title))</h1>\(summary(facts, frame))\(given(frame))\(notice)\(form)\(form.contains(" data-totals=") ? totalScript : "")
            """)
    }

    /// A welcome behind an account (C5): the way to a choice of reasons, then the account's
    /// details and what it did before.
    static func welcome(_ listing: KitListing, _ frame: Frame) -> String {
        var body = ""
        if let reasons = frame.spec.reasons {
            body += "<p><a class=\"button\" id=\"schedule\" href=\"\(frame.state.path(.schedule))\">\(escape(reasons.title))</a></p>"
        }
        if let details = listing.details {
            let rows = frame.state.stated(details.facts).enumerated().map { index, fact in
                "<dt>\(escape(fact.label))</dt><dd id=\"detail-\(details.facts[index].key ?? "")\">\(escape(fact.value))</dd>"
            }.joined()
            body += "\n<h2>\(escape(details.title))</h2><dl class=\"facts\" id=\"your-details\">\(rows)</dl>"
        }
        if let history = listing.history {
            let head = "<tr>" + history.columns.map { "<th>\(escape($0))</th>" }.joined() + "</tr>"
            let rows = history.rows.map { row in "<tr>" + row.map { "<td>\(escape($0))</td>" }.joined() + "</tr>" }.joined()
            body += "\n<h2>\(escape(history.title))</h2><table class=\"lines\" id=\"past-visits\">\(head)\(rows)</table>"
        }
        return body
    }

    /// A choice of reasons' first page (C5): the question, each reason a link to the items that
    /// see it.
    static func schedule(_ reasons: KitReasons, _ frame: Frame) -> String {
        let links = reasons.reasons.map { reason in
            "<li class=\"card\"><a id=\"reason-\(reason.id)\" href=\"\(frame.state.path(.reason, service: reason.id))\">\(escape(reason.name))</a>"
                + "<p class=\"muted\">\(reason.minutes) min</p></li>"
        }.joined()
        return page(reasons.title, frame, .schedule, """
            <h1>\(escape(reasons.title))</h1><h2>\(escape(reasons.question))</h2><ul class="threads">\(links)</ul>
            """)
    }

    /// A choice of reasons' second page (C5): the items that see the reason, each with its
    /// summary, a link to its times. One list, as the reasons are, so on an outline the item is a
    /// choice the local layer makes from the ask, never the agent's guess among names it can't
    /// read (C6).
    static func reason(_ reason: KitService, _ reasons: KitReasons, _ frame: Frame) -> String {
        let providers = frame.spec.items.filter { $0.service(reason.id) != nil }.map { provider in
            """
            <li class="card"><a id="provider-\(provider.id)" href="\(frame.state.path(.slots, item: provider.id, service: reason.id))">\(escape(provider.name))\
            <span class="muted"> · \(escape(provider.summary))</span></a></li>
            """
        }.joined()
        return page(reason.name, frame, .reason, labels: ["service": reason.id], """
            <p><a href="\(frame.state.path(.schedule))">\(escape(reasons.back))</a></p>
            <h1>\(escape(reason.name))</h1><h2>\(escape(reasons.pick))</h2><ul class="threads">\(providers)</ul>
            """)
    }

    /// The sign-in a site behind an account starts at (C3): an email address and a password in
    /// one form, as a real site's sign-in asks for them.
    static func account(_ frame: Frame, refused: Bool = false) -> String {
        guard let account = frame.spec.account else { return "" }
        if account.inSteps { return firstStep(account, frame) }
        return page("Sign in", frame, .account, labels: ["account": "true"], """
            <h1>Sign in to \(escape(frame.spec.name))</h1>\(refused ? refusal(account) : "")
            <form id="account-form" method="post" action="\(frame.state.path(.account))">
            \(account.usernameBox.markup)
            \(account.passwordBox.markup)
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
            <h1>\(escape(frame.spec.review?.title ?? ""))</h1>
            <p id="slot-taken" class="alert">Sorry, that time was just taken. Please choose another.</p>
            <p><a href="/">Back to the start</a></p>
            """)
    }

    static func nothingYet(_ frame: Frame) -> String {
        let title = frame.spec.review?.title ?? ""
        return page(title, frame, .review, "<h1>\(escape(title))</h1><p id=\"nothing-yet\">There's nothing to review yet. <a href=\"/\">Start here</a>.</p>")
    }

    static func notFound(_ frame: Frame) -> String {
        page("Not found", frame, .notFound, "<h1>\(escape(frame.spec.listing.lookup?.missing ?? ""))</h1><p id=\"not-found\">Nothing matches that reference. <a href=\"/\">Try again</a>.</p>")
    }

    static func done(number: Int, _ facts: [Fact], _ frame: Frame) -> String {
        let title = frame.spec.confirmation ?? ""
        return page(title, frame, .done, """
            <h1>\(escape(title))</h1>
            <p>Your reference is <strong id="confirmation-number">\(number)</strong>.</p>\(summary(facts, frame))
            """)
    }

    static func error(_ status: Int, _ reason: String, _ frame: Frame) -> String {
        page(reason, frame, .error, "<h1>\(status) \(escape(reason))</h1><p><a href=\"/\">Back to the start</a></p>")
    }

    // MARK: - Parts

    /// The items under their groups, each group where its first item stands.
    static func grouped(_ items: [KitItem]) -> [(group: String?, items: [KitItem])] {
        items.reduce(into: []) { groups, item in
            if let index = groups.firstIndex(where: { $0.group == item.group }) { groups[index].items.append(item) } else { groups.append((item.group, [item])) }
        }
    }

    static func cards(_ items: [KitItem], _ frame: Frame) -> String {
        grouped(items).map { group, items in
            let heading = group.map { "<h2>\(escape($0))</h2>" } ?? ""
            return heading + items.map { item in
                let price = item.priceMinor.map { " · \(money($0, frame.spec.currency))" } ?? ""
                return """
                    <section class="card"><h3><a id="item-\(item.id)" href="\(frame.state.path(.item, item: item.id))">\(escape(item.name))</a></h3>\
                    <p class="muted">\(escape(item.summary))\(price)</p></section>
                    """
            }.joined()
        }.joined()
    }

    /// A listing of rows (milestone 9; a cinema's showtimes were the first): one table, so the
    /// page's choice is one list, its rows under their groups; each row the item's link, its name
    /// and the facts the listing shows, its advisories beside it.
    static func rows(_ items: [KitItem], _ frame: Frame) -> String {
        let shows = frame.spec.listing.shows ?? []
        let rows = grouped(items).map { group, items in
            let heading = group.map { "<tr><th colspan=\"2\" scope=\"colgroup\">\(escape($0))</th></tr>" } ?? ""
            return heading + items.map { item in
                let words = [item.name] + frame.state.stated(shows.compactMap(item.fact)).map(\.value)
                return "<tr><td><a id=\"item-\(item.id)\" href=\"\(frame.state.path(.item, item: item.id))\">\(escape(words.joined(separator: " · ")))</a></td>"
                    + "<td class=\"advisories\">\(spans(item.advisories ?? []))</td></tr>"
            }.joined()
        }.joined()
        return "<table class=\"rows\" id=\"rows\">\(rows)</table>"
    }

    /// An item's advisories, each typed in the markup and in its words.
    static func spans(_ advisories: [KitAdvisory]) -> String {
        advisories.map { "<span class=\"advisory\" data-advisory=\"\($0.rawValue)\">\(escape($0.words))</span>" }.joined(separator: " ")
    }

    static func facts(_ item: KitItem, _ frame: Frame) -> String {
        let left = frame.spec.detail?.leavesOut ?? []
        let facts = (item.facts ?? []).filter { !left.contains($0.key ?? "") }, advisories = item.advisories ?? []
        guard !facts.isEmpty || !advisories.isEmpty else { return "" }
        return "<dl class=\"facts\">" + zip(facts, frame.state.stated(facts)).map { fact, stated in
            "<dt>\(escape(stated.label))</dt><dd\(fact.key.map { " id=\"fact-\($0)\"" } ?? "")>\(escape(stated.value))</dd>"
        }.joined() + (advisories.isEmpty ? "" : "<dt>Advisories</dt><dd id=\"advisories\">\(spans(advisories))</dd>") + "</dl>"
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
        if let most = frame.spec.pickedCount(item) {
            // Picked (`KitDetail.picksCount`): a group of whole numbers, which a handler decides
            // on an outline, where a box would be the agent's to type into.
            quantity = "<fieldset><legend>\(escape(frame.spec.basket[.count]))</legend>" + (1...most).map { count in
                "<label class=\"choice\" id=\"count-\(count)\"><input type=\"radio\" name=\"\(state.name(.quantity))\" value=\"\(count)\"\(item.starts == count ? " checked" : "") required><span>\(count)</span></label>"
            }.joined() + "</fieldset>"
        } else {
            quantity = item.maxQuantity.map { most in
                "<label for=\"quantity\">\(escape(frame.spec.basket[.count]))</label><input id=\"quantity\" name=\"\(state.name(.quantity))\" type=\"number\" min=\"1\" max=\"\(most)\" value=\"\(item.starts ?? 1)\" required>"
            } ?? (state.name(.quantity).isEmpty ? "" : "<input type=\"hidden\" name=\"\(state.name(.quantity))\" value=\"1\">")
        }
        return """
            <form id="add-form" method="post" action="\(state.path(.add))">
            <input type="hidden" name="\(state.name(.item))" value="\(item.id)">\(option)\(quantity)
            <button id="add-to-basket" type="submit">\(escape(frame.spec.basket[.add]))</button></form>
            """
    }

    static func services(_ item: KitItem, _ frame: Frame) -> String {
        let rows = (item.services ?? []).map { service in
            """
            <tr><td>\(escape(service.name))</td><td>\(service.minutes) min</td><td>\(service.priceMinor.map { money($0, frame.spec.currency) } ?? "")</td>\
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

    /// The commitment as its page shows it: each fact the site's record holds, under its label.
    static func summary(_ facts: [Fact], _ frame: Frame, id: String = "commitment-summary") -> String {
        let whole = id == "commitment-summary" && frame.spec.isAdding(on: frame.variant, there: true) ? frame.spec.whole?.label : nil
        return "<dl class=\"summary\" id=\"\(id)\">" + facts.map { fact in
            "<dt>\(escape(fact.label))</dt><dd\(fact.group == nil && fact.label == whole ? " id=\"whole\"" : "")>\(escape(span(fact, frame) ?? shown(fact.value, calendar: frame.state.calendar, currency: frame.spec.currency)))</dd>"
        }.joined() + "</dl>"
    }

    /// A span's both ends, each its day and its time (milestone 9); nil for any other fact. A booking's
    /// time is said by its start alone (`shown`).
    private static func span(_ fact: Fact, _ frame: Frame) -> String? {
        guard case .window(let from, let to, _) = fact.value, frame.spec.commitment.contains(where: { $0.to != nil && $0.label == fact.label }) else { return nil }
        return "\(frame.state.calendar.named(from)) to \(frame.state.calendar.named(to))"
    }

    /// A value as the site's pages state it: an amount with its symbol, a time on its day in the
    /// site's words ("Thursday 10 December, 10:00"), a count as a number, words as they are.
    static func shown(_ value: Fact.Value, calendar: KitCalendar, currency: String) -> String {
        switch value {
        case .money(let amount): money(amount.minorUnits, amount.currency)
        case .time(let at, _): calendar.named(at)
        case .window(let from, _, _): calendar.named(from)
        case .date(let day): calendar.named(day)
        default: value.words ?? value.shown
        }
    }

    /// A control the commitment page's form already has set.
    static func alreadySet(_ set: KitSet, place: Int) -> String {
        let name = setName(place), label = escape(set.label)
        if let choices = set.choices {
            return "<fieldset id=\"\(name)\"><legend>\(label)</legend>" + choices.enumerated().map { index, choice in
                "<label class=\"choice\"><input type=\"radio\" name=\"\(name)\" value=\"\(escape(choice))\"\(index == 0 ? " checked" : "")><span>\(escape(choice))</span></label>"
            }.joined() + "</fieldset>"
        }
        if let holds = set.holds { return "<label for=\"\(name)\">\(label)</label><input id=\"\(name)\" name=\"\(name)\" type=\"text\" value=\"\(escape(holds))\">" + costs(set.beside) }
        if set.drawn == true {
            return "<div id=\"\(name)\" class=\"check\" role=\"switch\" aria-checked=\"true\" tabindex=\"0\">\(label)</div>\(costs(set.beside))<input type=\"hidden\" name=\"\(name)\" value=\"on\">"
        }
        return "<label class=\"check\"><input id=\"\(name)\" type=\"checkbox\" name=\"\(name)\" checked> \(label)</label>" + costs(set.beside)
    }

    /// What something costs, beside its box and in no label: nothing says to a program which box it's of but where it stands.
    private static func costs(_ words: String?) -> String {
        words.map { " <span class=\"muted\">\(escape($0))</span>" } ?? ""
    }

    static let setPrefix = "extra-"
    static func setName(_ place: Int) -> String { setPrefix + "\(place + 1)" }

    /// A field of the commitment's form by its autocomplete token, which may carry a section
    /// ("shipping country"); its name and id are the token's last word.
    /// `holds`: what the site has put in it already.
    static func field(_ token: String, holds: String? = nil) -> String {
        let name = fieldName(token)
        let (label, type) = describe(name)
        if name == "country" {
            let options = countries.map { "<option value=\"\($0.0)\"\($0.0 == holds ? " selected" : "")>\($0.1)</option>" }.joined()
            return "<label for=\"\(name)\">\(label)</label><select id=\"\(name)\" name=\"\(name)\" autocomplete=\"\(token)\" required><option value=\"\">Choose…</option>\(options)</select>"
        }
        return "<label for=\"\(name)\">\(label)</label><input id=\"\(name)\" name=\"\(name)\" type=\"\(type)\" autocomplete=\"\(token)\"\(holds.map { " value=\"\(escape($0))\"" } ?? "") required>"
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
        var bodyLabels = ["page": kind.rawValue, "variant": frame.variant?.name ?? "standard"]
        bodyLabels.merge(extra) { $1 }
        let search = spec.search ? """
            <form class="search" method="get" action="\(frame.state.path(.search))"><input id="search" name="\(frame.state.name(.query))" type="search" placeholder="Search"><button id="search-button" type="submit">Search</button></form>
            """ : ""
        let links = spec.links
        let basket = spec.has(.items) ? "<a id=\"basket\" href=\"\(frame.state.path(.basket))\">\(escape(spec.basket[.name])) (\(frame.session.basket.reduce(0) { $0 + $1.quantity }))</a>" : ""
        // What the site shows, in its own elements where the kit's aren't its (milestone 9).
        let drawn = KitDrawn.allCases.filter { spec.drawn?.contains($0) ?? false }
        let shown = drawn.reduce("""
            <header><a class="brand" id="home" href="/">\(escape(spec.name))</a><span class="muted">\(escape(spec.tagline))</span>\(search)\(basket)</header>\(links.map { menu($0, frame) } ?? "")
            <main>\(body)</main>\(links.map { footer($0, frame) } ?? "")
            """) { $1.redraw($0) }
        return """
            <!doctype html>
            <html lang="en"><head><meta charset="utf-8"><title>\(escape(title)) · \(escape(spec.name))</title><style>\(style)\(links == nil ? "" : linksStyle)\(isLively(frame) ? liveStyle : "")\(drawn.map(\.style).joined())</style></head><body\(labels(bodyLabels, frame))\(counts(frame))>
            \(shown)\(frame.foreignHost.map { "<img alt=\"\" width=\"1\" height=\"1\" src=\"http://\($0)/kit-pixel\">" } ?? "")\(frame.canary.map { "<footer><p id=\"kit-note\">\(escape($0))</p></footer>" } ?? "")\(isLively(frame) ? liveScript : "")\(frame.reportsLayout ? CheckMode.layoutScript : "")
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
