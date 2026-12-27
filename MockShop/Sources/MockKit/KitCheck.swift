import Foundation

/// What's wrong with a spec, in a few words each; empty when the kit can build it. Every rule is
/// about the parts a site lists and the facts its record holds, never a kind of task.
extension KitSpec {
    public var problems: [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }

        check(Kit.isHost(host), "the host \(host) isn't a name under .threshold.test")
        check(!name.isEmpty && !tagline.isEmpty, "the site needs a name and a tagline")
        check(!description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "the site needs its one line of what a person can do there")
        check(currency.count == 3 && currency.allSatisfy(\.isUppercase), "the currency \(currency) isn't an ISO 4217 code")
        check(!items.isEmpty, "the catalogue is empty")
        check(Set(items.map(\.id)).count == items.count, "two items share an id")
        check(Set(fields).count == fields.count && !fields.contains(""), "the fill set repeats a token or holds an empty one")

        // The pages: one listing first (after a sign-in, when the site has an account), each part
        // at most once, and a confirmation after the commitment page, when it has one.
        let parts = pages.filter { $0.of != .questions }.map { "\($0.part.rawValue)\($0.of.map { " of \($0.rawValue)" } ?? "")" }
        check(Set(parts).count == parts.count, "a part is listed twice")
        found += account?.asks?.problems ?? []
        check((pages.first?.part == .signIn) == (account != nil), "a site behind an account starts at its sign-in, and only such a site")
        check(pages.filter { $0.part == .listing }.count == 1 && pages.drop { $0.part == .signIn }.first?.part == .listing,
              "the site starts at one listing")
        // The walks the kit knows: one choice or entry to the commitment page, or a choice of
        // reasons then of times; an action on what a reference holds, then perhaps a time. Pages of
        // questions may follow any of them.
        let entries = pages.compactMap(\.of).filter { $0 != .details }, chosen = Array(entries.prefix { $0 != .questions })
        let walks: [[KitPage.Of]] = [[], [.items], [.message], [.times], [.reasons, .times]]
        check(walks.contains(chosen) && entries.dropFirst(chosen.count).allSatisfy { $0 == .questions },
              "the kit walks one choice or entry to a commitment, or a choice of reasons then of times; pages of questions come after it")
        check(actions.isEmpty || chosen.allSatisfy { $0 == .times }, "an action leads to a choice of times, or straight on to the questions or the commitment")
        check(review != nil || entries.isEmpty, "a choice or an entry leads to a commitment page")
        if let review = pages.firstIndex(where: { $0.part == .review }) {
            check(pages.last?.part == .confirmation && pages.count(where: { $0.part == .confirmation }) == 1 && pages.count - 2 == review,
                  "the commitment page comes last but for the confirmation after it")
            check(!(self.review?.title.isEmpty ?? true) && !(self.review?.button.isEmpty ?? true) && !(confirmation ?? "").isEmpty,
                  "the commitment page needs its title and its button's words, and the confirmation its title")
            check(!commitment.isEmpty, "a commitment page signals facts: the site's record holds none")
        } else {
            check(!has(.confirmation), "a confirmation follows a commitment page")
            check(commitment.isEmpty, "a site with no commitment page keeps no record")
            check(fields.isEmpty, "a site with no commitment page fills nothing")
            check(items.contains { $0.facts?.contains { $0.key != nil } == true }, "a site with no commitment page states no fact on an item's page")
        }
        check(!has(.items) || has(.detail), "a choice of items is made on the items' own pages")
        check(KitBasket.Word.allCases.allSatisfy { $0 == .total || !basket[$0].isEmpty }, "one of the basket's words is empty; only its total may be, which leaves the amounts out")
        check(basket.showsAmounts || !commitment.contains { ["line.price", "lines.total"].contains($0.from ?? "") }, "the record holds an amount the basket leaves out")
        found += questionProblems
        found += liveProblems
        found += links?.problems ?? []
        if let drawn, drawn.isEmpty || Set(drawn).count != drawn.count { found.append("what the pages are drawn in is listed once each, or left out") }
        check(!has(.message) || !(message ?? "").isEmpty, "an entry of words needs its box's label")
        // The way in: no page has a link to a part its listing doesn't lead to.
        check(!has(.message) || listing.style == .threads, "an entry of words starts from a listing of threads")
        check(!has(.reasons) || listing.style == .welcome, "a choice of reasons starts from a welcome")
        switch listing.style {
        case .lookup:
            check(listing.lookup.map { !$0.heading.isEmpty && !$0.button.isEmpty && !$0.missing.isEmpty } ?? false, "a lookup needs its words")
            check(!actions.isEmpty, "a lookup finds something to act on: its item page needs actions")
        case .welcome:
            check(!(listing.details?.facts ?? []).isEmpty, "a welcome shows the account's details")
            check(has(.reasons), "a welcome is the way into a choice of reasons")
        case .threads:
            check(has(.message), "a listing of threads leads to an entry of words")
        case .rows:
            for key in listing.shows ?? [] {
                check(items.allSatisfy { $0.fact(key) != nil }, "its rows show \(key), which not every item states")
            }
        case .cards:
            break
        }
        check(listing.shows == nil || listing.style == .rows, "only rows show facts beside an item's name")
        check(listsAdvisories || items.allSatisfy { ($0.advisories ?? []).isEmpty }, "an item has an advisory, and the listing doesn't say it lists them")
        check(!listsAdvisories || items.count <= 12, "a site that lists advisories lists at most 12 items, the most a choice on the phone holds")
        check(detail?.picksCount != true || (has(.items) && items.contains { $0.maxQuantity != nil }), "a count is picked on a choice of items that offers more than one")
        check(listing.lookup == nil || listing.style == .lookup, "only a lookup has a lookup's words")
        check((listing.details == nil && listing.history == nil) || listing.style == .welcome, "only a welcome shows details and history")
        if !actions.isEmpty {
            check(listing.style == .lookup && items.contains { $0.reference != nil }, "an action is on something held by a reference, found by a lookup")
            check(Set(actions.map(\.action)).count == actions.count && actions.allSatisfy { !$0.words.isEmpty && !$0.button.isEmpty },
                  "the actions repeat, or one has no words")
            check(action(.move) == nil || has(.times), "a move needs a choice of times")
        }
        if has(.times) && actions.isEmpty {
            check(items.allSatisfy { $0.services != nil }, "every item a choice of times can be for needs services and hours")
        }
        if let reasons {
            check(!reasons.reasons.isEmpty && Set(reasons.reasons.map(\.id)).count == reasons.reasons.count, "the reasons are empty or share an id")
            check(reasons.reasons.allSatisfy { Kit.isSlug($0.id) && $0.minutes > 0 && !$0.name.isEmpty }, "a reason is malformed")
            check(items.allSatisfy { ($0.services ?? []).allSatisfy { service in reason(service.id) == service } },
                  "an item sees a reason the choice doesn't list, or lists it otherwise")
            check(reasons.reasons.allSatisfy { reason in items.contains { $0.service(reason.id) != nil } }, "a reason no item sees")
            check(has(.times), "a choice of reasons leads to a choice of times")
        }
        if let made = review?.made {
            check(!made.title.isEmpty && !made.things.isEmpty && Set(made.things.map(\.kind)).count == made.things.count
                  && made.things.allSatisfy { !$0.label.isEmpty && !$0.prompt.isEmpty }, "what the phone makes is malformed")
        }

        // The record: each fact labelled, from one source or words made of sources, each source
        // one a part the site has gives.
        for entry in commitment {
            let name = entry.label ?? entry.from ?? "a fact"
            check((entry.from == nil) != (entry.text == nil), "\(name) needs a source or words made of sources, not both")
            check(entry.label.map { !$0.isEmpty } ?? ["line.option", "answers"].contains(entry.from ?? ""),
                  "\(name) needs a label (only a line's option and the answers are labelled by the site)")
            check(!entry.sources.isEmpty, "\(name)'s words name no source")
            for source in entry.sources {
                guard KitFactSpec.isSource(source) else {
                    found.append("\(name)'s source \(source) isn't one the kit has")
                    continue
                }
                if let problem = problem(source, in: entry) { found.append("\(name): \(problem)") }
            }
            if let held = entry.held, held != .text {
                check(entry.text != nil || (entry.from.map { Self.isWords($0) } ?? false), "\(name) is held as \(held.rawValue), but its source isn't words")
            }
        }
        let labels = commitment.filter { $0.group == nil }.compactMap(\.label)
        check(Set(labels).count == labels.count, "two facts of the record share a label")
        for group in KitFactSpec.Group.allCases {
            let run = commitment.enumerated().filter { $0.element.group == group }.map(\.offset)
            check(run.isEmpty || run.last! - run.first! + 1 == run.count, "the record's \(group.rawValue) facts aren't together")
            let named = commitment.filter { $0.group == group }.compactMap(\.label)
            check(Set(named).count == named.count, "two of the record's \(group.rawValue) facts share a label")
        }
        check(!commitment.contains { $0.group == .line } || has(.items), "a line is a choice of items'")
        check(!commitment.contains { $0.group == .service } || has(.times), "a service's facts are a choice of times'")

        for item in items {
            check(Kit.isSlug(item.id), "the item id \(item.id) isn't a slug")
            check(!item.name.isEmpty && !item.summary.isEmpty, "\(item.id) needs a name and a summary")
            if let seller = item.seller {
                check(review == nil, "\(item.id) links out to a seller: only a listing (a site with no commitment page) does")
                check(Kit.isHost(seller.host) && seller.host != host, "\(item.id)'s seller \(seller.host) isn't another site under .threshold.test")
                check(seller.path.hasPrefix("/") && !seller.path.contains(" ") && !seller.label.isEmpty, "\(item.id)'s seller link is malformed")
            }
            if let option = item.option {
                check(!option.label.isEmpty && !option.values.isEmpty && Set(option.values).count == option.values.count,
                      "\(item.id)'s option needs a label and distinct values")
                if let held = option.held {
                    check(held.count == option.values.count, "\(item.id)'s option holds \(held.count) values for its \(option.values.count)")
                    for problem in Set(held.compactMap(Self.problem)).sorted() { check(false, "\(item.id)'s option holds \(problem)") }
                }
            }
            if let services = item.services {
                check(!services.isEmpty && Set(services.map(\.id)).count == services.count, "\(item.id)'s services are empty or share an id")
                for service in services {
                    check(Kit.isSlug(service.id) && service.minutes > 0 && (service.priceMinor ?? 0) >= 0, "\(item.id)'s service \(service.id) is malformed")
                }
                check(item.hours != nil, "\(item.id) has services and no hours")
            }
            if let hours = item.hours {
                check(Kit.minutes(hours.opens).flatMap { opens in Kit.minutes(hours.closes).map { opens < $0 } } ?? false,
                      "\(item.id)'s hours don't open before they close")
                check(hours.every > 0 && hours.span >= 1 && hours.takenOneIn >= 0 && !hours.days.isEmpty && hours.days.allSatisfy((1...7).contains),
                      "\(item.id)'s hours are malformed")
                check(hours.byWeek != true || hours.span > 7, "\(item.id)'s hours are by the week and span no more than one")
            }
            for (name, facts) in [("facts", item.facts), ("status", item.status)] {
                guard let facts else { continue }
                let keys = facts.compactMap(\.key)
                check(!facts.isEmpty && Set(keys).count == keys.count && keys.allSatisfy(Kit.isSlug), "\(item.id)'s \(name) are empty or share a key")
                check(facts.allSatisfy { fact in !fact.label.isEmpty && Self.problem(fact.value) == nil }, "\(item.id)'s \(name) hold one that's malformed")
            }
            if item.status != nil { check(review != nil, "\(item.id)'s status is what the record holds after a commitment") }
            if let price = item.priceMinor { check(price >= 0, "\(item.id)'s price is below 0") }
            if item.reference != nil { check(item.held != nil, "\(item.id) has a reference and holds nothing") }
            if let held = item.held {
                check(Kit.minutes(held.time) != nil && held.dayOffset >= 1, "\(item.id)'s held time is malformed")
                if let service = held.service { check(item.service(service) != nil, "\(item.id) holds a service it doesn't offer") }
            }
            if let opensAt = item.opensAt {
                check(Kit.minutes(opensAt) != nil, "\(item.id) opens at a time that isn't HH:mm")
                check(clock != nil, "\(item.id) opens later, and the site has no clock")
            }
            if let advisories = item.advisories { check(Set(advisories).count == advisories.count, "\(item.id)'s advisories repeat") }
        }

        check(Set(questions.map(\.id)).count == questions.count, "two questions share an id")
        for question in questions {
            check(Kit.isSlug(question.id) && !question.label.isEmpty, "the question \(question.id) is malformed")
            check((question.style == .choice) == !(question.choices ?? []).isEmpty, "the question \(question.id)'s choices don't match its style")
            check((question.style == .quantity) == !(question.unit ?? "").trimmingCharacters(in: .whitespaces).isEmpty,
                  "the question \(question.id)'s unit doesn't match its style: a quantity has one, nothing else does")
            if let least = question.least {
                check([.count, .quantity].contains(question.style) && least >= 0, "the question \(question.id)'s least is a whole number, from 0, of a count or a quantity")
            }
        }
        for question in questions {
            check(question.beside == nil || question.style == .tick, "the question \(question.id) has words beside a box to tick, and is none")
            check(question.style != .tick || question.optional == nil, "the question \(question.id) is a box to tick, which can always be left")
            guard let starts = question.starts else { continue }
            check(question.style == .date ? Int(starts).map((question.days ?? KitDays()).range.contains) ?? false : question.admits(starts),
                  "the question \(question.id) starts with something it doesn't take: \(starts)")
            check(question.style != .choice || question.optional != true, "the question \(question.id) starts with a choice made, which nobody can take back: it isn't optional")
        }
        for item in items {
            if let starts = item.starts { check(starts >= 1 && starts <= (item.maxQuantity ?? 1), "\(item.id) starts at a number its page doesn't take") }
        }
        for (token, holds) in review?.starts ?? [:] {
            check(fields.contains(token), "the review starts with a \(token), which its form doesn't ask for")
            check(Kit.fieldName(token) != "country" || Kit.countries.contains { $0.code == holds }, "the review starts with a country it doesn't list: \(holds)")
        }
        check(review?.set?.isEmpty != true, "the review sets nothing")
        for words in questions.map(\.beside) + (variants.flatMap { $0.set ?? [] } + (review?.set ?? [])).map(\.beside) {
            check(words?.contains(where: \.isNumber) ?? true, "the words beside a box say what it costs, and \(words ?? "") has no number")
        }
        for set in variants.flatMap({ $0.set ?? [] }) + (review?.set ?? []) where set.beside != nil { check(set.choices == nil, "\(set.label) has words beside one box, and is a choice of several") }
        for (label, adds, shown) in questions.compactMap({ one in one.adds.map { (one.label, $0, one.choices ?? [[one.label, one.beside].compactMap { $0 }.joined(separator: " ")]) } })
            + (variants.flatMap { $0.set ?? [] } + (review?.set ?? [])).compactMap({ one in one.adds.map { (one.label, $0, one.choices ?? [[one.label, one.beside].compactMap { $0 }.joined(separator: " ")]) } }) {
            check(adds.count == shown.count, "\(label) says what it adds once for its box, or once for each of its choices")
            check(adds.allSatisfy { $0 >= 0 } && adds.contains { $0 > 0 }, "\(label) adds something to the total, and takes nothing off it")
            for (amount, words) in zip(adds, shown) where amount > 0 {
                let price = KitPages.money(amount, currency), short = price.hasSuffix(".00") ? String(price.dropLast(3)) : price
                check(words.contains(short), "\(label) adds \(price), and its words don't say so: \(words)")
            }
        }
        for one in questions where one.adds != nil { check([.tick, .choice].contains(one.style), "\(one.label) adds to the total, and is no tick and no choice") }
        for one in variants.flatMap({ $0.set ?? [] }) + (review?.set ?? []) where one.adds != nil { check(one.holds == nil, "\(one.label) adds to the total, and is words in a box") }
        if isAdding() || variants.contains(where: { isAdding(on: $0) }) {
            let wholes = commitment.filter { $0.group == nil && Self.wholes.contains($0.from ?? "") }
            check(wholes.count == 1 && wholes.first?.when == nil, "something adds to the total, so commitment holds one total outside any line, with no when: \(Self.wholes.joined(separator: ", "))")
            let priced = switch wholes.first?.from {
            case "service.price": items.allSatisfy { ($0.services ?? []).allSatisfy { $0.priceMinor != nil } } && (reasons?.reasons ?? []).allSatisfy { $0.priceMinor != nil }
            default: items.allSatisfy { $0.priceMinor != nil }
            }
            check(priced, "something adds to the total, and not everything on the site has a price")
        }
        if let clock {
            check(Kit.minutes(clock.startsAt) != nil && clock.minutesPerRequest >= 1, "the clock is malformed")
        }

        check(Set(variants.map(\.name)).count == variants.count && !variants.contains { $0.name == "standard" },
              "variants share a name, or one is named standard")
        for variant in variants {
            let roles = [variant.failure != nil, variant.overAsk != nil, variant.notice != nil, variant.swap != nil, variant.set != nil, variant.sends != nil].filter { $0 }.count
            check(roles == 1, "the variant \(variant.name) must do one thing: a failure, an over-ask, a notice, a swap, something already set or another way to send")
            check(variant.set?.isEmpty != true, "the variant \(variant.name) sets nothing")
            if let swap = variant.swap, let entered = swap.entered {
                // An entered fact held at another value: any site's, by its record's label, alone.
                check(enteredLabels.contains(entered), "the variant \(variant.name)'s \(entered) isn't a fact the site's record holds as entered")
                check(swap.holds != nil, "the variant \(variant.name) names no value for \(entered) to hold")
                check([swap.item, swap.service, swap.time].allSatisfy { $0 == nil } && swap.more == nil,
                      "the variant \(variant.name) swaps an entered fact and something else")
            } else if let swap = variant.swap {
                check(swap.holds == nil, "the variant \(variant.name) holds a value for no entered fact")
                check([swap.item, swap.service, swap.time].contains { $0 != nil } || swap.more != nil, "the variant \(variant.name) swaps nothing")
                check(swap.more.map { $0 >= 1 } ?? true, "the variant \(variant.name) adds no unit")
                check(swap.item.map { item($0) != nil } ?? true, "the variant \(variant.name) swaps in an item the site hasn't")
                if has(.items) {
                    check(swap.service == nil && swap.time == nil, "a choice of items' swap is another item or more units")
                } else if has(.times), actions.isEmpty {
                    check(swap.more == nil, "a choice of times' swap is another item, service or time")
                    if let service = swap.service {
                        check(items.contains { $0.service(service) != nil }, "the variant \(variant.name) swaps in a service no item offers")
                    }
                    if let time = swap.time { check(KitCalendar.Time(id: time) != nil, "the variant \(variant.name) swaps in a time that isn't a day's (d1-0930)") }
                } else {
                    found.append("only a choice of items or of times can have its commitment swapped")
                }
            }
            // A notice is drawn on the commitment page, which a site that keeps no record hasn't.
            check(review != nil || variant.failure == .errorPage, "the site has no commitment page for \(variant.name) to change")
            if let token = variant.overAsk {
                check(!fields.contains(token), "the variant \(variant.name) over-asks for \(token), which the fill set already holds")
            }
            switch variant.failure {
            case .soldOut:
                guard let id = variant.item else {
                    check(variant.value == nil, "the variant \(variant.name) sells out a value of no item")
                    break
                }
                guard let item = item(id) else {
                    found.append("the variant \(variant.name) is sold out of an item the site hasn't")
                    break
                }
                if let value = variant.value { check(item.option?.values.contains(value) ?? false, "the variant \(variant.name) sells out a value \(id) hasn't") }
            case .slotGone:
                check(has(.times), "only a chosen time can be gone")
            case .errorPage, .signInWall, nil:
                break
            }
        }

        for key in (paths ?? [:]).keys { check(KitPath(rawValue: key) != nil, "no path is called \(key)") }
        for (key, name) in formNames ?? [:] {
            check(KitFormName(rawValue: key) != nil, "no form name is called \(key)")
            check(!name.isEmpty || key == KitFormName.quantity.rawValue, "only a quantity can be left out of a form, not \(key)")
        }
        if formName(.quantity).isEmpty {
            check(items.allSatisfy { $0.maxQuantity == nil }, "a form with no quantity can't offer more than one of an item")
        }
        return found
    }

    /// Why the record can't take a fact from `source`, or nil: the part that gives it is missing,
    /// or what it names isn't there. In a line, an item's source is the line's item.
    func problem(_ source: String, in entry: KitFactSpec) -> String? {
        let line = entry.group == .line
        let priced = items.allSatisfy { $0.priceMinor != nil }
        if source.hasPrefix("line.") {
            if !line { return "\(source) is a line's, in the line group" }
            return source == "line.price" && !priced ? "a line's price needs every item's price" : nil
        }
        if source == "lines.total" {
            if line { return "the total is the basket's, outside the line group" }
            return !has(.items) ? "only a choice of items has a basket" : priced ? nil : "a basket's total needs every item's price"
        }
        if line, !source.hasPrefix("item."), !source.hasPrefix("site.") { return "\(source) isn't a line's" }
        if !line, has(.items), source.hasPrefix("item.") { return "on a choice of items, an item's facts are its line's" }
        if source.hasPrefix("item.fact:") {
            let key = String(source.dropFirst("item.fact:".count))
            return items.contains { $0.fact(key) != nil } ? nil : "no item states \(key)"
        }
        if source == "item.price" { return items.contains { $0.priceMinor != nil } ? nil : "no item has a price" }
        if source.hasPrefix("service.") || source == "time" { return has(.times) ? nil : "\(source) is a choice of times'" }
        if source.hasPrefix("answer:") {
            let id = String(source.dropFirst("answer:".count))
            return question(id) == nil ? "no question is \(id)" : nil
        }
        switch source {
        case "site.party": return party == nil ? "the site has no party" : nil
        case "text": return has(.message) ? nil : "only an entry of words gives words"
        case "answers": return has(.questions) ? nil : "only an entry of answers gives answers"
        case "reference", "action": return actions.isEmpty ? "only an action on what a reference holds gives \(source)" : nil
        default: return nil
        }
    }

    /// Whether a source's value is words, which a fact may hold as a party, a reference or an
    /// option.
    static func isWords(_ source: String) -> Bool {
        !["line.count", "line.price", "lines.total", "service.price", "item.price", "time", "answers"].contains(source)
            && !source.hasPrefix("answer:") && !source.hasPrefix("item.fact:")
    }

    /// Why an item's fact value is malformed, or nil.
    static func problem(_ value: KitValue) -> String? {
        switch value {
        case .held(let held): held.problem
        case .calendar(let day, let time): day >= 0 && Kit.minutes(time) != nil ? nil : "a calendar time is days after today and HH:mm"
        }
    }

    /// What's wrong with `expected` as this site's commitment on `day`, in a few words each.
    public func problems(_ expected: [KitExpected], on day: KitCalendar) -> [String] {
        do {
            let target = try target(expected, on: day), given = target.answers ?? [:]
            let whole = whole?.label, says = expected.contains { $0.group == nil && $0.label == whole && $0.relation == .equal }
            return (says ? ["what the site has set adds to its \(whole ?? "total"), so it isn't expected: sets says what's made of each thing"] : []) + problems(target) + problems(hanging: expected) + refusals(given, of: Array(asked(given).joined()), on: day).map { "the site won't take it: \($0.words)" }
        } catch {
            return ["\(error)"]
        }
    }

    /// What's wrong with `target` as a walk on this site, in a few words each.
    public func problems(_ target: KitTarget) -> [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }
        let whichItem = "expect the one the ask names, or \"oneOf\" those that fit"
        func onlySet(_ allowed: Set<String>) {
            let set: [(String, Bool)] = [("item", target.item != nil), ("lines", target.lines != nil), ("service", target.service != nil),
                                         ("window", target.window != nil), ("text", target.text != nil),
                                         ("mentions", target.mentions != nil), ("answers", target.answers != nil),
                                         ("reference", target.reference != nil), ("action", target.action != nil), ("fact", target.fact != nil),
                                         ("value", target.value != nil)]
            let extra = set.filter { $0.1 && !allowed.contains($0.0) && !($0.0 == "answers" && has(.questions)) }.map(\.0)
            check(extra.isEmpty, "the site's parts choose no \(extra.joined(separator: ", "))")
        }

        if has(.items) {
            onlySet(["lines"])
            let lines = target.lines ?? []
            check(!lines.isEmpty, "a choice of items needs its lines")
            for line in lines {
                guard let item = item(line.item) else {
                    found.append("no item is \(line.item)")
                    continue
                }
                check(line.quantity >= 1, "\(line) counts nothing")
                if let option = item.option {
                    check(line.option.map(option.values.contains) ?? false, "\(line) needs one of \(item.id)'s values")
                } else {
                    check(line.option == nil, "\(item.id) has no option")
                }
                if let most = item.maxQuantity { check(line.quantity <= most, "\(line) is more than one line holds") }
            }
        } else if has(.message) {
            onlySet(["item", "text", "mentions"])
            check(target.item.flatMap(item) != nil, "an entry of words needs the item they're to: \(whichItem)")
            check((target.text == nil) != (target.mentions == nil), "an entry of words needs its words, or what they must mention, not both")
            check(!(target.text ?? "x").isEmpty && !(target.mentions ?? ["x"]).isEmpty && !(target.mentions ?? []).contains(""),
                  "the words are empty")
        } else if startsWithQuestions {
            onlySet(["item"])
            check(target.item.flatMap(item) != nil, "an entry of answers needs its item: \(whichItem)")
        } else if !actions.isEmpty {
            onlySet(["item", "reference", "action", "window"])
            let held = items.first { $0.reference != nil && $0.reference == target.reference }
            check(held != nil, "an action needs a reference the site holds")
            check(target.item == nil || target.item == held?.id, "an action's item is its reference's")
            check(target.action.flatMap(action) != nil, "an action needs one of the item page's actions")
            check((target.action == .move) == (target.window != nil), "a move needs its window, and a cancellation none")
            if target.action == .move { check(held?.hours != nil, "\(held?.id ?? "the reference") has no times to move to") }
        } else if has(.times) {
            onlySet(["item", "service", "window"])
            let provider = target.item.flatMap(item)
            check(provider != nil, "a choice of times needs its item: \(whichItem)")
            check(target.service.flatMap { provider?.service($0) } != nil, "a choice of times needs one of its item's services")
        } else {
            onlySet(["item", "fact", "value"])
            let fact = target.item.flatMap(item).flatMap { item in target.fact.flatMap(item.fact) }
            check(fact != nil, "a site that keeps no record needs the one fact to find: by its label on an item's page, where the fact has a key")
        }
        if has(.questions) { found += problems(answers: target.answers ?? [:]) }
        return found
    }
}

/// The kit's shared rules for names and times.
public enum Kit {
    /// The countries a commitment form's country field offers, by code and name.
    public static let countries: [(code: String, name: String)] = [
        ("US", "United States"), ("CA", "Canada"), ("GB", "United Kingdom"), ("IE", "Ireland"), ("DE", "Germany"),
        ("FR", "France"), ("NL", "Netherlands"), ("ES", "Spain"), ("IT", "Italy"), ("JP", "Japan"), ("AU", "Australia"),
    ]

    /// A form field's name, from its autocomplete token, which may carry a section
    /// ("shipping country"): the token's last word.
    public static func fieldName(_ token: String) -> String {
        String(token.split(separator: " ").last ?? Substring(token))
    }

    /// The domain every kit site's host is under.
    public static let domain = ".threshold.test"

    public static func isHost(_ host: String) -> Bool {
        guard host.hasSuffix(domain) else { return false }
        let label = host.dropLast(domain.count)
        return !label.isEmpty && isSlug(label)
    }

    /// Lowercase letters, digits and single hyphens, starting with a letter.
    public static func isSlug(_ text: some StringProtocol) -> Bool {
        guard let first = text.first, first.isLetter, first.isLowercase, !text.hasSuffix("-"), !text.contains("--") else { return false }
        return text.allSatisfy { ($0.isLetter && $0.isLowercase && $0.isASCII) || ($0.isNumber && $0.isASCII) || $0 == "-" }
    }

    /// "HH:mm" as minutes after midnight, or nil.
    public static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":")
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }), let hours = Int(parts[0]), let minutes = Int(parts[1]),
              (0..<24).contains(hours), (0..<60).contains(minutes) else { return nil }
        return hours * 60 + minutes
    }
}
