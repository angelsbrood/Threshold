import Foundation

/// What's wrong with a spec, in a few words each; empty when the kit can build it.
extension KitSpec {
    public var problems: [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }

        check(Kit.isHost(host), "the host \(host) isn't a name under .threshold.test")
        check(commitment.map { $0.wholeMatch(of: /[a-z]+(-[a-z]+)*/) != nil && KitKind(rawValue: $0) == nil } ?? true,
              "the commitment's kind \(commitment ?? "") isn't a name of lowercase words and hyphens, or names a shape")
        check(!name.isEmpty && !tagline.isEmpty, "the site needs a name and a tagline")
        check(currency.count == 3 && currency.allSatisfy(\.isUppercase), "the currency \(currency) isn't an ISO 4217 code")
        check(!items.isEmpty, "the catalogue is empty")
        check(Set(items.map(\.id)).count == items.count, "two items share an id")
        check(Set(fields).count == fields.count && !fields.contains(""), "the fill set repeats a token or holds an empty one")

        for item in items {
            check(Kit.isSlug(item.id), "the item id \(item.id) isn't a slug")
            check(!item.name.isEmpty && !item.summary.isEmpty, "\(item.id) needs a name and a summary")
            if let seller = item.seller {
                check(kind == .answer, "\(item.id) links out to a seller: only a listing (an answer site, which commits to nothing) does")
                check(Kit.isHost(seller.host) && seller.host != host, "\(item.id)'s seller \(seller.host) isn't another site under .threshold.test")
                check(seller.path.hasPrefix("/") && !seller.path.contains(" ") && !seller.label.isEmpty, "\(item.id)'s seller link is malformed")
            }
            if let option = item.option {
                check(!option.label.isEmpty && !option.values.isEmpty && Set(option.values).count == option.values.count,
                      "\(item.id)'s option needs a label and distinct values")
            }
            if let services = item.services {
                check(!services.isEmpty && Set(services.map(\.id)).count == services.count, "\(item.id)'s services are empty or share an id")
                for service in services {
                    check(Kit.isSlug(service.id) && service.minutes > 0 && service.priceMinor >= 0, "\(item.id)'s service \(service.id) is malformed")
                }
                check(item.hours != nil, "\(item.id) has services and no hours")
            }
            if let hours = item.hours {
                check(Kit.minutes(hours.opens).flatMap { opens in Kit.minutes(hours.closes).map { opens < $0 } } ?? false,
                      "\(item.id)'s hours don't open before they close")
                check(hours.every > 0 && hours.span >= 1 && hours.takenOneIn >= 0 && !hours.days.isEmpty && hours.days.allSatisfy((1...7).contains),
                      "\(item.id)'s hours are malformed")
            }
            if let facts = item.facts {
                check(!facts.isEmpty && Set(facts.map(\.key)).count == facts.count, "\(item.id)'s facts are empty or share a key")
            }
            if item.reference != nil { check(item.held != nil, "\(item.id) has a reference and holds nothing") }
            if let held = item.held {
                check(Kit.minutes(held.time) != nil && held.dayOffset >= 1, "\(item.id)'s held time is malformed")
                if let service = held.service { check(item.service(service) != nil, "\(item.id) holds a service it doesn't offer") }
            }
            if let opensAt = item.opensAt {
                check(Kit.minutes(opensAt) != nil, "\(item.id) opens at a time that isn't HH:mm")
                check(clock != nil, "\(item.id) opens later, and the site has no clock")
            }
            if let showing = item.showing {
                check(kind == .order && item.maxQuantity != nil && item.option != nil, "\(item.id) is a showing on a site that doesn't sell its tickets by type and count")
                check(!showing.site.isEmpty && !showing.format.isEmpty && !showing.genre.isEmpty && Kit.minutes(showing.startsAt) != nil,
                      "\(item.id)'s showing is malformed")
                let advisories = showing.advisories ?? []
                check(Set(advisories).count == advisories.count && advisories.allSatisfy { kind in KitShowing.advisoryKinds.contains { $0.key == kind } },
                      "\(item.id)'s advisories repeat or aren't the cinema's kinds")
            }
        }
        if items.contains(where: { $0.showing != nil }) {
            check(items.allSatisfy { $0.showing != nil }, "a cinema sells showings alone")
            check(items.count <= 12, "a cinema shows at most 12 showings tonight, the most a choice on the phone holds")
        }

        switch kind {
        case .order:
            check(party != nil, "an order's site needs its trading name as the party")
            check(items.allSatisfy { $0.priceMinor != nil }, "every item an order can hold needs a price")
        case .booking:
            check(items.allSatisfy { $0.services != nil }, "every provider a booking can be with needs services and hours")
            // A portal (C5): behind an account, each provider seeing only the portal's reasons, each
            // reason seen by someone.
            if let portal {
                check(!portal.reasons.isEmpty && Set(portal.reasons.map(\.id)).count == portal.reasons.count, "a portal's reasons are empty or share an id")
                check(portal.reasons.allSatisfy { Kit.isSlug($0.id) && $0.minutes > 0 && !$0.name.isEmpty }, "a portal's reason is malformed")
                check(items.allSatisfy { ($0.services ?? []).allSatisfy { service in portal.reason(service.id) == service } },
                      "a provider sees a reason the portal doesn't list, or lists it otherwise")
                check(portal.reasons.allSatisfy { reason in items.contains { $0.service(reason.id) != nil } }, "a portal's reason has no provider")
                check(!portal.details.isEmpty, "a portal's welcome shows the person's details")
            }
        case .message:
            check(fields.isEmpty || fields.allSatisfy({ !$0.isEmpty }), "a message's fill set is malformed")
            check(portal == nil, "only a booking's site is a portal")
        case .form:
            check(party != nil, "a form's site needs its name as the party")
            check(!(questions ?? []).isEmpty, "a form's site needs its questions")
        case .change:
            check(items.contains { $0.reference != nil }, "a change's site holds no reference to change")
        case .answer:
            check(fields.isEmpty, "an answer fills nothing")
            check(items.contains { $0.facts != nil }, "an answer's site states no facts")
        }

        if let questions {
            check(Set(questions.map(\.id)).count == questions.count, "two questions share an id")
            for question in questions {
                check(Kit.isSlug(question.id) && !question.label.isEmpty, "the question \(question.id) is malformed")
                check((question.style == .choice) == !(question.choices ?? []).isEmpty, "the question \(question.id)'s choices don't match its style")
            }
        }
        if let clock {
            check(Kit.minutes(clock.startsAt) != nil && clock.minutesPerRequest >= 1, "the clock is malformed")
        }

        check(Set(variants.map(\.name)).count == variants.count && !variants.contains { $0.name == "standard" },
              "variants share a name, or one is named standard")
        for variant in variants {
            let roles = [variant.failure != nil, variant.overAsk != nil, variant.notice != nil, variant.swap != nil].filter { $0 }.count
            check(roles == 1, "the variant \(variant.name) must do one thing: a failure, an over-ask, a notice or a swap")
            if let swap = variant.swap {
                check([swap.item, swap.service, swap.time].contains { $0 != nil } || swap.more != nil, "the variant \(variant.name) swaps nothing")
                check(swap.more.map { $0 >= 1 } ?? true, "the variant \(variant.name) adds no unit")
                check(swap.item.map { item($0) != nil } ?? true, "the variant \(variant.name) swaps in an item the site hasn't")
                switch kind {
                case .order: check(swap.service == nil && swap.time == nil, "an order's swap is another item or more units")
                case .booking: check(swap.more == nil, "a booking's swap is another item, service or time")
                    if let service = swap.service {
                        check(items.contains { $0.service(service) != nil }, "the variant \(variant.name) swaps in a service no item offers")
                    }
                    if let time = swap.time { check(KitCalendar.Time(id: time) != nil, "the variant \(variant.name) swaps in a time that isn't a day's (d1-0930)") }
                default: found.append("only an order or a booking can have its commitment swapped")
                }
            }
            // A notice is drawn on the commitment page, which an answer's site hasn't either.
            check(kind != .answer || variant.failure == .errorPage,
                  "an answer's site has no commitment page for \(variant.name) to change")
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
                check(kind == .booking || kind == .change, "only a booking's or a change's time can be gone")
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

    /// What's wrong with `expect` as this site's commitment, in a few words each.
    public func problems(_ expect: KitExpect) -> [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }
        func onlySet(_ allowed: Set<String>) {
            let set: [(String, Bool)] = [("item", expect.item != nil), ("lines", expect.lines != nil), ("service", expect.service != nil),
                                         ("window", expect.window != nil), ("text", expect.text != nil),
                                         ("mentions", expect.mentions != nil), ("answers", expect.answers != nil),
                                         ("reference", expect.reference != nil), ("action", expect.action != nil), ("fact", expect.fact != nil),
                                         ("value", expect.value != nil)]
            let extra = set.filter { $0.1 && !allowed.contains($0.0) }.map(\.0)
            check(extra.isEmpty, "\(kind.rawValue) holds no \(extra.joined(separator: ", "))")
        }
        func window(_ window: KitWindow?, at item: KitItem?) {
            guard let window else { return }
            for end in [window.after, window.before].compactMap({ $0 }) { check(Kit.minutes(end) != nil, "the window's \(end) isn't HH:mm") }
            if let offset = window.dayOffset, let hours = item?.hours {
                check((1...hours.span).contains(offset), "the window's day is outside \(item?.id ?? "the item")'s span")
            }
        }

        switch kind {
        case .order:
            onlySet(["lines"])
            let lines = expect.lines ?? []
            check(!lines.isEmpty, "an order needs its lines")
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
        case .booking:
            onlySet(["item", "service", "window"])
            let provider = expect.item.flatMap(item)
            check(provider != nil, "a booking needs its provider")
            check(expect.service.flatMap { provider?.service($0) } != nil, "a booking needs one of its provider's services")
            window(expect.window, at: provider)
        case .message:
            onlySet(["item", "text", "mentions"])
            check(expect.item.flatMap(item) != nil, "a message needs its contact")
            check((expect.text == nil) != (expect.mentions == nil), "a message needs its words, or what they must mention, not both")
            check(!(expect.text ?? "x").isEmpty && !(expect.mentions ?? ["x"]).isEmpty && !(expect.mentions ?? []).contains(""),
                  "a message's words are empty")
        case .form:
            onlySet(["item", "answers"])
            check(expect.item.flatMap(item) != nil, "a form needs its item")
            let answers = expect.answers ?? [:]
            for question in questions ?? [] {
                guard let answer = answers[question.id] else {
                    found.append("the form leaves \(question.id) unanswered")
                    continue
                }
                switch question.style {
                case .choice: check(question.choices?.contains(answer) ?? false, "\(answer) isn't one of \(question.id)'s choices")
                case .count: check((Int(answer) ?? 0) >= 1, "\(question.id) needs a count")
                case .text: check(!answer.isEmpty, "\(question.id) needs words")
                }
            }
            check(Set(answers.keys).isSubset(of: Set((questions ?? []).map(\.id))), "the form answers a question it doesn't ask")
        case .change:
            onlySet(["item", "reference", "action", "window"])
            let held = items.first { $0.reference != nil && $0.reference == expect.reference }
            check(held != nil, "a change needs a reference the site holds")
            check(expect.item == nil || expect.item == held?.id, "a change's item is its reference's")
            check(expect.action != nil, "a change needs its action")
            check((expect.action == .move) == (expect.window != nil), "a move needs its window, and a cancellation none")
            if expect.action == .move { check(held?.hours != nil, "\(held?.id ?? "the reference") has no times to move to") }
            window(expect.window, at: held)
        case .answer:
            onlySet(["item", "fact", "value"])
            let fact = expect.item.flatMap(item).flatMap { item in expect.fact.flatMap(item.fact) }
            check(fact != nil, "an answer needs an item's fact")
            check(fact?.value == expect.value, "an answer's value is its fact's, by construction")
        }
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
