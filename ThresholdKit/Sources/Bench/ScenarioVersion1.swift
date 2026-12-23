import Fields
import Foundation
import MockKit

/// The kit's first format read as its second (milestone 9, A2): the converter that turned
/// development's scenario files to version 2, and that reads any file still at version 1 (milestone
/// 8's sealed families) as version 2 in memory, as it's loaded.
///
/// Version 1 named a site's shape by a kind (order, booking, message, form, change, answer), and
/// the kit's Swift knew each kind's pages and what its record held. Version 2 names neither: a site
/// lists its pages, drawn from the kit's parts, and its commitment's facts, each with its label, its
/// origin and where its value comes from; an ask expects facts, with the relations a person's
/// decided facts have. This is the one place that still knows the kinds, and only to read version
/// 1: it writes each kind's pages and facts out as data, exactly as version 1's kit and
/// `Commitment(kit:as:)` made them, which `KitGoldenTests` checks walk by walk. A new domain is
/// written at version 2 and never comes here.
public enum ScenarioVersion1 {
    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ description: String) { self.description = description }
    }

    typealias JSON = [String: Any]

    /// A scenario file's data as version 2: a file at version 2 as it is; one at version 1
    /// converted.
    public static func converted(_ data: Data) throws -> Data {
        guard let file = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Refusal("a scenario file is an object") }
        guard number(file["version"]) == 1 else { return data }
        return try JSONSerialization.data(withJSONObject: convert(file), options: [.sortedKeys])
    }

    /// A version 1 file as version 2.
    static func convert(_ file: JSON) throws -> JSON {
        guard let todayText = file["today"] as? String, let today = CalendarDay(todayText) else { throw Refusal("today isn't a day") }
        guard let old = file["site"] as? JSON else { throw Refusal("site is missing") }
        var out: JSON = [:]
        for (key, value) in file where !(value is NSNull) {
            switch key {
            case "version": out[key] = 2
            case "site": out[key] = try site(old)
            case "asks":
                out[key] = try objects(value, "asks").map { ask -> JSON in
                    var ask = ask
                    if let expected = ask["expects"] as? JSON { ask["expects"] = try expects(old, expected, today: today) }
                    if var follow = ask["followUp"] as? JSON {
                        if let expected = follow["expects"] as? JSON { follow["expects"] = try expects(old, expected, today: today) }
                        ask["followUp"] = follow
                    }
                    return ask
                }
            default: out[key] = value
            }
        }
        return out
    }

    // MARK: - The site

    /// What a site of each kind lets a person do, as milestone 8's kind-first router put it: the
    /// second half of each converted site's description.
    static let does: [String: String] = [
        "order": "Buy or pay for something: goods, tickets, a bill, a subscription.",
        "booking": "Book a time or a place: an appointment, a class, a stay, a journey.",
        "message": "Send a message to a person or a group.",
        "form": "Fill in and send a form: sign up, apply, register, claim or return something.",
        "change": "Change or cancel something already booked, ordered or held.",
        "answer": "Find something out: a time, a rule, a price, a place.",
    ]

    /// Each kind's review and confirmation words, as version 1's pages had them.
    static let review: [String: (title: String, button: String, done: String)] = [
        "order": ("Check out", "Place order", "Thank you for your order"),
        "booking": ("Review your booking", "Confirm booking", "You're booked"),
        "message": ("Review and send", "Send", "Sent"),
        "form": ("Review and submit", "Submit", "Submitted"),
        "change": ("Review your change", "Confirm change", "Your change is confirmed"),
    ]

    /// A held booking's actions: the words the record holds each in, and its button's.
    static var actions: [JSON] {
        [["action": "cancel", "words": "Cancel it", "button": "Cancel this booking"], ["action": "move", "words": "Move it", "button": "Change the time"]]
    }

    /// The words of version 1's pages that were the kind's, now the site's.
    static var lookup: JSON { ["heading": "Find your booking", "button": "Find booking", "missing": "No booking found"] }
    static var reasons: JSON {
        ["title": "Schedule an appointment", "question": "What is the reason for your visit?", "pick": "Choose a provider", "back": "Reasons for a visit"]
    }
    static var made: JSON {
        ["title": "For your visit", "things": [["label": "Note", "kind": "note", "prompt": "A note for the clinic"],
                                              ["label": "Summary", "kind": "summary", "prompt": "Attach a file"]]]
    }

    /// The keys version 1's site held; any other is refused, as version 2 refuses it.
    static let siteKeys: Set<String> = ["host", "name", "tagline", "kind", "commitment", "party", "search", "items", "questions", "fields", "currency",
                                        "clock", "variants", "paths", "formNames", "timeIDs", "account", "portal"]

    static func site(_ site: JSON) throws -> JSON {
        let host = site["host"] as? String ?? "a site"
        guard let kind = site["kind"] as? String, let purpose = Self.does[kind] else { throw Refusal("\(host) names no kind version 1 had") }
        let named = site["commitment"] as? String
        guard named == nil || named == "visit" else {
            throw Refusal("\(host) names a kind added as data, \(named!), which this converter doesn't know")
        }
        let visit = named == "visit"
        let items = try objects(site["items"], "site.items")
        let cinema = kind == "order" && items.contains { present($0["showing"]) }
        let unknown = Set(site.keys.filter { present(site[$0]) }).subtracting(siteKeys)
        guard unknown.isEmpty else { throw Refusal("\(host) has \(unknown.sorted())") }
        guard let tagline = site["tagline"] as? String else { throw Refusal("\(host): site.tagline is missing") }
        var new: JSON = ["host": host, "name": site["name"] ?? NSNull(), "tagline": tagline, "description": "\(tagline). \(purpose)"]
        new["currency"] = site["currency"]
        new["items"] = try items.map { try item($0, visit: visit, host: host) }
        new["pages"] = try pages(site, kind: kind, cinema: cinema, visit: visit)
        new["commitment"] = commitment(site, items: items, kind: kind, cinema: cinema, visit: visit)
        for key in ["party", "fields", "variants", "clock", "account", "paths", "formNames", "timeIDs"] where present(site[key]) {
            new[key] = site[key]
        }
        if visit { new["kind"] = "visit" }
        return new.filter { !($0.value is NSNull) }
    }

    /// A commitment fact: its label, origin, group, type and source (or template).
    static func fact(_ label: String?, _ source: String?, _ origin: String, group: String? = nil, as type: String? = nil, text: String? = nil) -> JSON {
        var entry: JSON = ["origin": origin]
        if let group { entry["group"] = group }
        if let label { entry["label"] = label }
        if let type { entry["as"] = type }
        if let text { entry["text"] = text } else { entry["from"] = source }
        return entry
    }

    /// The record's facts in order, as version 1's kinds made them.
    static func commitment(_ site: JSON, items: [JSON], kind: String, cinema: Bool, visit: Bool) -> [JSON] {
        switch kind {
        case "order":
            [
                fact("Item", "line.name", "chosen", group: "line"),
            ]
            // A showing's time and place, facts of their own beside the film's name.
            + (cinema ? [fact("Starts", "item.fact:starts", "chosen", group: "line"), fact("Cinema", "item.fact:cinema", "site", group: "line")] : [])
            + [
                fact(nil, "line.option", "chosen", group: "line"),
                fact("Quantity", "line.count", "chosen", group: "line"),
                fact("Price each", "line.price", "site", group: "line"),
                fact("Total", "lines.total", "site"),
            ]
        case "booking" where visit:
            [
                fact("Reason", "service.name", "chosen", group: "service"),
                fact("Length", "service.minutes", "site", group: "service"),
                fact("With", "item.name", "site"),
                fact("Focus", "item.summary", "site"),
                fact("When", "time", "chosen"),
                fact("Where", present(site["party"]) ? "site.party" : "site.name", "site", as: "party"),
            ]
        case "booking":
            [
                fact("Service", "service.name", "chosen", group: "service"),
                fact("Length", "service.minutes", "site", group: "service"),
                fact("When", "time", "chosen"),
                fact("Where", "item.name", "site", as: "party"),
                fact("Total", "service.price", "site"),
            ]
        case "message":
            [fact("To", "item.name", "chosen", as: "party"), fact("Text", "text", "entered")]
        case "form":
            [fact("Form", "item.name", "site"), fact("To", "site.party", "chosen", as: "party"), fact(nil, "answers", "entered")]
                + (items.contains { present($0["priceMinor"]) } ? [fact("Total", "item.price", "site")] : [])
        case "change":
            [
                fact("Booking", "item.name", "site"),
                fact("Reference", "reference", "site", as: "reference"),
                fact("Change", "action", "chosen"),
                fact("New time", "time", "chosen"),
            ]
        default:
            []
        }
    }

    /// The flow, in order, with each part's settings.
    static func pages(_ site: JSON, kind: String, cinema: Bool, visit: Bool) throws -> [JSON] {
        var flow: [JSON] = []
        if present(site["account"]) { flow.append(["part": "sign-in"]) }
        var listing: JSON = ["part": "listing"]
        if site["search"] as? Bool == true { listing["search"] = true }
        if kind == "change" {
            listing.merge(["style": "lookup", "title": "Manage a booking", "lookup": lookup]) { $1 }
        } else if kind == "message" {
            listing.merge(["style": "threads", "title": "Messages"]) { $1 }
        } else if visit {
            guard let portal = site["portal"] as? JSON else { throw Refusal("a visit's site has no portal") }
            let visits = try objects(portal["visits"], "site.portal.visits")
            let details = try objects(portal["details"], "site.portal.details").map(itemFact)
            let rows: [[Any]] = visits.map { [$0["date"] ?? NSNull(), $0["provider"] ?? NSNull(), $0["reason"] ?? NSNull()] }
            listing.merge(["style": "welcome", "details": ["title": "Your details", "facts": details] as JSON,
                           "history": ["title": "Past visits", "columns": ["Date", "Provider", "Reason"], "rows": rows] as JSON]) { $1 }
        } else {
            listing["style"] = "cards"
            // Version 1's showtimes page: tonight's rows, each film with its start and format, on a
            // site that lists advisories.
            if cinema { listing.merge(["style": "rows", "title": "Tonight", "shows": ["starts", "format"], "advisories": true]) { $1 } }
        }
        flow.append(listing)
        switch kind {
        case "order":
            flow += [cinema ? ["part": "detail", "picksCount": true] : ["part": "detail"], ["part": "choice", "of": "items"]]
        case "booking" where visit:
            let portal = site["portal"] as? JSON ?? [:]
            let offered = try objects(portal["reasons"], "site.portal.reasons").map(unpriced)
            var choice: JSON = ["part": "choice", "of": "reasons", "reasons": offered]
            choice.merge(reasons) { $1 }
            flow += [choice, ["part": "choice", "of": "times"]]
        case "booking":
            flow += [["part": "detail"], ["part": "choice", "of": "times"]]
        case "message":
            flow += [["part": "entry", "of": "message", "label": "Message"]]
        case "form":
            flow += [["part": "detail"], ["part": "entry", "of": "questions", "questions": site["questions"] as? [Any] ?? []]]
        case "change":
            flow += [["part": "detail", "actions": actions], ["part": "choice", "of": "times"]]
        default:
            flow += [["part": "detail"]]
        }
        if let words = review[kind] {
            var page: JSON = ["part": "review", "title": words.title, "button": words.button]
            if visit { page["made"] = made }
            flow += [page, ["part": "confirmation", "title": words.done]]
        }
        return flow
    }

    static func itemFact(_ old: JSON) -> JSON {
        ["key": old["key"] ?? NSNull(), "label": old["label"] ?? NSNull(), "value": ["text": old["value"] ?? NSNull()]]
    }

    /// A portal's service: version 1 gave it a price of 0, which no page showed and no record held.
    static func unpriced(_ service: JSON) throws -> JSON {
        guard (number(service["priceMinor"]) ?? 0) == 0 else { throw Refusal("a portal's service \(service["id"] as? String ?? "") has a price") }
        return service.filter { $0.key != "priceMinor" }
    }

    static let itemKeys = ["id", "name", "summary", "group", "address", "priceMinor", "option", "maxQuantity", "services", "hours"]
    static let laterItemKeys = ["reference", "held", "opensAt", "seller"]

    /// A version 1 cinema's showing as facts any item can state: which of its sites, when tonight,
    /// its format and genre; its site as the item's group; and its advisories, typed.
    static func showing(_ old: Any, into new: inout JSON, host: String) throws {
        guard let old = old as? JSON, Set(old.keys.filter { present(old[$0]) }).isSubset(of: ["site", "startsAt", "format", "genre", "advisories"]),
              let site = old["site"] as? String, let starts = old["startsAt"] as? String, let format = old["format"] as? String,
              let genre = old["genre"] as? String else { throw Refusal("\(host): a showing") }
        func stated(_ key: String, _ label: String, _ value: JSON) -> JSON { ["key": key, "label": label, "value": value] }
        new["group"] = site
        new["facts"] = [stated("cinema", "Cinema", ["text": site]), stated("starts", "Starts", ["calendar": ["day": 0, "time": starts] as JSON]),
                        stated("format", "Format", ["text": format]), stated("genre", "Genre", ["text": genre])] + (new["facts"] as? [JSON] ?? [])
        if let advisories = old["advisories"] as? [Any], !advisories.isEmpty { new["advisories"] = advisories }
    }

    static func item(_ old: JSON, visit: Bool, host: String) throws -> JSON {
        var new: JSON = [:]
        for key in itemKeys + laterItemKeys where present(old[key]) { new[key] = old[key] }
        if visit, present(new["services"]) { new["services"] = try objects(new["services"], "item.services").map(unpriced) }
        if present(old["facts"]) { new["facts"] = try objects(old["facts"], "item.facts").map(itemFact) }
        if let old = old["showing"], present(old) { try showing(old, into: &new, host: host) }
        if let reply = old["reply"], present(reply) { new["status"] = [["label": "Reply", "value": ["text": reply]] as JSON] }
        let unknown = Set(old.keys.filter { present(old[$0]) }).subtracting(itemKeys + laterItemKeys + ["facts", "reply", "showing"])
        guard unknown.isEmpty else { throw Refusal("item \(old["id"] as? String ?? "") has \(unknown.sorted())") }
        return new
    }

    // MARK: - What an ask expects

    /// An answer's value as the kit's record holds it (milestone 9, after B's P4): typed by its
    /// question's style, a count for a count of whole digits, a quantity in the question's unit
    /// for a quantity (a span, milestone 9), an option for a choice, else words. A money
    /// question's answer stays words here, as version 1 stored it.
    static func answered(_ question: JSON, _ answer: Any) -> JSON {
        func whole(_ answer: Any) -> Int? {
            if let words = answer as? String, let count = Int(words.trimmingCharacters(in: .whitespaces)), count >= 0 { return count }
            if let count = number(answer), count >= 0 { return count }
            return nil
        }
        switch question["style"] as? String {
        case "count":
            if let count = whole(answer) { return ["count": count] }
        case "quantity":
            if let count = whole(answer), let unit = question["unit"] as? String { return ["quantity": ["amount": String(count), "unit": unit]] }
        case "choice": return ["option": answer]
        default: break
        }
        return ["text": answer]
    }

    static func expect(_ label: String, _ relation: String, _ values: [JSON], group: Int? = nil) -> JSON {
        var entry: JSON = ["label": label, "relation": relation, "values": values]
        if let group { entry["group"] = group }
        return entry
    }

    /// A version 1 window as expected facts: its day, then its ends by the start's time of day.
    static func window(_ label: String, _ old: JSON, today: CalendarDay) throws -> [JSON] {
        var facts: [JSON] = []
        if let offset = number(old["dayOffset"]) {
            guard let day = ScenarioGenerator.day(today, plus: offset) else { throw Refusal("a window's day") }
            facts.append(expect(label, "equal", [["date": day.description]]))
        }
        if let after = old["after"] as? String, !after.isEmpty { facts.append(expect(label, "atLeast", [["clock": after]])) }
        if let before = old["before"] as? String, !before.isEmpty {
            // Version 1's end was exclusive and could be "24:00"; a decided time is the last minute in.
            let parts = before.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, parts[0] * 60 + parts[1] >= 1 else { throw Refusal("a window ends before \(before)") }
            let minutes = parts[0] * 60 + parts[1] - 1
            facts.append(expect(label, "atMost", [["clock": String(format: "%02d:%02d", minutes / 60, minutes % 60)]]))
        }
        return facts
    }

    /// The keys each kind's expectation held in version 1.
    static let expectKeys: [String: Set<String>] = [
        "order": ["lines"], "booking": ["item", "service", "window"], "message": ["item", "text", "mentions"],
        "form": ["item", "answers"], "change": ["item", "reference", "action", "window"], "answer": ["item", "fact", "value"],
    ]

    /// An ask's expectation as the facts its commitment must hold.
    static func expects(_ site: JSON, _ old: JSON, today: CalendarDay) throws -> [JSON] {
        let host = site["host"] as? String ?? "a site"
        guard let kind = site["kind"] as? String, let known = expectKeys[kind] else { throw Refusal("\(host) names no kind version 1 had") }
        let unknown = Set(old.keys.filter { present(old[$0]) }).subtracting(known)
        guard unknown.isEmpty else { throw Refusal("\(host): an expectation holds \(unknown.sorted())") }
        let all = try objects(site["items"], "site.items")
        let items = Dictionary(all.compactMap { item in (item["id"] as? String).map { ($0, item) } }) { first, _ in first }
        func named(_ id: Any?) throws -> JSON {
            guard let id = id as? String, let item = items[id] else { throw Refusal("\(host): an expectation names no item of the site's") }
            return item
        }
        let visit = site["commitment"] as? String == "visit"
        var facts: [JSON] = []
        switch kind {
        case "order":
            for (index, line) in try objects(old["lines"], "expects.lines").enumerated() {
                let item = try named(line["item"])
                facts.append(expect("Item", "equal", [["text": item["name"] ?? ""]], group: index + 1))
                if let showing = item["showing"] as? JSON {
                    // Tonight, at its time and place: the day the ask says, and the showing picked.
                    guard let starts = showing["startsAt"] as? String, ClockTime(starts) != nil else { throw Refusal("\(host): a showing's time") }
                    facts.append(expect("Starts", "equal", [["date": today.description]], group: index + 1))
                    facts.append(expect("Starts", "equal", [["clock": starts]], group: index + 1))
                    facts.append(expect("Cinema", "equal", [["text": showing["site"] ?? ""]], group: index + 1))
                }
                if let option = line["option"], present(option) {
                    let label = (item["option"] as? JSON)?["label"] as? String ?? ""
                    facts.append(expect(label, "equal", [["option": option]], group: index + 1))
                }
                facts.append(expect("Quantity", "equal", [["count": number(line["quantity"]) ?? 1]], group: index + 1))
            }
        case "booking":
            let item = try named(old["item"])
            guard let service = try objects(item["services"], "item.services").first(where: { ($0["id"] as? String) == old["service"] as? String }) else {
                throw Refusal("\(host): an expectation names no service of the item's")
            }
            if visit {
                facts.append(expect("Reason", "equal", [["text": service["name"] ?? ""]], group: 1))
                facts.append(expect("With", "equal", [["text": item["name"] ?? ""]]))
            } else {
                facts.append(expect("Service", "equal", [["text": service["name"] ?? ""]], group: 1))
                facts.append(expect("Where", "equal", [["party": item["name"] ?? ""]]))
            }
            if let window = old["window"] as? JSON { facts += try self.window("When", window, today: today) }
        case "message":
            facts.append(expect("To", "equal", [["party": try named(old["item"])["name"] ?? ""]]))
            if let text = old["text"], present(text) { facts.append(expect("Text", "equal", [["text": text]])) }
            if let mentions = old["mentions"] as? [Any] { facts.append(expect("Text", "mentions", mentions.map { ["text": $0] })) }
        case "form":
            facts.append(expect("Form", "equal", [["text": try named(old["item"])["name"] ?? ""]]))
            let answers = old["answers"] as? JSON ?? [:]
            for question in try objects(site["questions"] as? [Any] ?? [], "site.questions") {
                guard let id = question["id"] as? String, let answer = answers[id], present(answer) else { continue }
                facts.append(expect(question["label"] as? String ?? "", "equal", [answered(question, answer)]))
            }
        case "change":
            facts.append(expect("Reference", "equal", [["reference": old["reference"] ?? ""]]))
            guard let words = actions.first(where: { ($0["action"] as? String) == old["action"] as? String })?["words"] else {
                throw Refusal("\(host): a change's action")
            }
            facts.append(expect("Change", "equal", [["text": words]]))
            if let window = old["window"] as? JSON { facts += try self.window("New time", window, today: today) }
        default:
            // A found-out fact: the value version 1 checked the answer's row against (its own, or
            // the item's), which the first item showing it must be the one named.
            let item = try named(old["item"])
            guard let shown = try objects(item["facts"] as? [Any] ?? [], "item.facts").first(where: { ($0["key"] as? String) == old["fact"] as? String }),
                  let label = shown["label"] as? String else { throw Refusal("\(host): an expectation names no fact of the item's") }
            let value = (old["value"] as? String) ?? (shown["value"] as? String) ?? ""
            let holder = all.first { other in
                ((other["facts"] as? [JSON]) ?? []).contains { ($0["label"] as? String) == label && ($0["value"] as? String) == value }
            }
            guard (holder?["id"] as? String) == item["id"] as? String else {
                throw Refusal("\(host): the fact \(label) is shown by an item before \(item["id"] as? String ?? "")")
            }
            facts.append(expect(label, "equal", [["text": value]]))
        }
        return facts
    }

    // MARK: - A record version 1 stored

    /// The checkout set at version 1 as version 2: each item's stored record (`commitment`) as the
    /// facts its converted site's record holds (`held`), its window checked against the day and
    /// time version 1 stored beside it, in `zone` (the zone the passes' sites ran in). `sites` are
    /// the set's own scenario copies, by file id, already at version 2.
    public static func checkouts(_ data: Data, sites: [String: ScenarioFile], zone: String) throws -> CheckoutSet {
        guard var set = try JSONSerialization.jsonObject(with: data) as? JSON else { throw Refusal("the checkout set is an object") }
        guard number(set["version"]) == 1 else { throw Refusal("the checkout set isn't at version 1") }
        guard let timeZone = TimeZone(identifier: zone) else { throw Refusal("no zone \(zone)") }
        var items: [JSON] = []
        for var item in try objects(set["items"], "items") {
            if let old = item.removeValue(forKey: "commitment") as? JSON {
                guard let id = item["site"] as? String, let file = sites[id] else { throw Refusal("an item's site isn't among the set's scenarios") }
                guard let site = try JSONSerialization.jsonObject(with: EvalFolder.encoder.encode(file.site)) as? JSON else { throw Refusal("a site") }
                let facts = try held(old, site: site, zone: zone, today: file.today)
                try sameTime(facts, as: old, today: file.today, in: timeZone)
                item["held"] = facts
            }
            items.append(item)
        }
        set["items"] = items
        set["version"] = 2
        return try EvalFolder.decoder.decode(CheckoutSet.self, from: JSONSerialization.data(withJSONObject: set, options: [.sortedKeys]))
    }

    /// Version 1 stored a time's day (from the scenario's today) and its time of day beside it:
    /// the converted window must start on both, in `zone`.
    static func sameTime(_ facts: [JSON], as old: JSON, today: String, in zone: TimeZone) throws {
        guard let offset = number(old["dayOffset"]), let time = old["time"] as? String else { return }
        guard let window = facts.lazy.compactMap({ $0["window"] as? JSON }).first,
              let from = (window["from"] as? String).flatMap({ try? Date($0, strategy: .iso8601) }),
              let day = CalendarDay(today).flatMap({ ScenarioGenerator.day($0, plus: offset) }) else { throw Refusal("a stored time has no window") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: from)
        guard let year = parts.year, let month = parts.month, let date = parts.day, let hour = parts.hour, let minute = parts.minute,
              CalendarDay(year: year, month: month, day: date) == day, String(format: "%02d:%02d", hour, minute) == time else {
            throw Refusal("a stored time isn't its record's window in \(zone.identifier)")
        }
    }

    /// A record version 1 stored (`KitCommitment`, in the checkout set) as the facts version 2's
    /// record holds: the converted site's own commitment template, filled from what the record kept
    /// (its lines' names, counts and prices, its service, time, words, answers, reference, action and
    /// total) and from the site's items for what the site states. `zone` is the zone the passes'
    /// sites ran in; an item's time on the site's calendar is resolved from `today` in it, as the
    /// kit's record resolves it.
    static func held(_ old: JSON, site: JSON, zone: String, today: String) throws -> [JSON] {
        let items = try Dictionary(objects(site["items"], "site.items").compactMap { item in (item["id"] as? String).map { ($0, item) } }) { first, _ in first }
        let item = (old["item"] as? String).flatMap { items[$0] }
        let currency = old["currency"] as? String ?? site["currency"] as? String ?? ""
        let pages = try objects(site["pages"], "site.pages")
        let words = Dictionary(pages.filter { $0["part"] as? String == "detail" }.flatMap { (($0["actions"] as? [JSON]) ?? []) }
            .compactMap { action in (action["action"] as? String).map { ($0, action["words"] ?? "") } }) { first, _ in first }
        var minutes: Int?
        if let start = (old["start"] as? String).flatMap({ try? Date($0, strategy: .iso8601) }),
           let end = (old["end"] as? String).flatMap({ try? Date($0, strategy: .iso8601) }) {
            minutes = Int(end.timeIntervalSince(start) / 60)
        }
        func money(_ minor: Any?) -> JSON? {
            guard let minor = number(minor) else { return nil }
            return ["money": ["currency": currency, "minorUnits": minor] as JSON]
        }
        // A site's value as the record holds it: a time on the site's calendar (a held booking's) at
        // its day from `today` and its time of day, in `zone`; any other value as the site holds it.
        func resolved(_ value: JSON) throws -> JSON {
            guard let held = value["calendar"] as? JSON else { return value }
            var calendar = Calendar(identifier: .gregorian)
            guard let timeZone = TimeZone(identifier: zone), let offset = number(held["day"]), let time = held["time"] as? String,
                  let day = CalendarDay(today).flatMap({ ScenarioGenerator.day($0, plus: offset) }) else { throw Refusal("an item's time on the site's calendar") }
            calendar.timeZone = timeZone
            let clock = time.split(separator: ":").compactMap { Int($0) }
            guard clock.count == 2, let at = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: clock[0], minute: clock[1])) else {
                throw Refusal("an item's time on the site's calendar")
            }
            return ["time": ["at": at.formatted(.iso8601), "zone": zone] as JSON]
        }
        func fact(_ item: JSON?, _ key: String) throws -> JSON? {
            guard let value = (item?["facts"] as? [JSON])?.first(where: { $0["key"] as? String == key })?["value"] as? JSON else { return nil }
            return try resolved(value)
        }
        func worded(_ text: Any?, _ entry: JSON) -> JSON? {
            guard let text, present(text) else { return nil }
            return [entry["as"] as? String ?? "text": text]
        }
        func source(_ name: String?, _ entry: JSON, line: JSON? = nil) throws -> JSON? {
            if let line {
                // A line's name is its item's in the site, as the kit's record names it, where the
                // site still has the item; else the name version 1 stored.
                let lineItem = (line["item"] as? String).flatMap { items[$0] }
                if name == "line.name" || present(entry["text"]) { return ["text": lineItem?["name"] ?? line["name"] ?? ""] }
                if name == "line.count" { return ["count": line["quantity"] ?? 1] }
                if name == "line.price" { return money(line["unitMinor"]) }
                if let name, name.hasPrefix("item.fact:") { return try fact(lineItem, String(name.dropFirst("item.fact:".count))) }
                throw Refusal("a line's source \(name ?? "none")")
            }
            switch name ?? "" {
            case "item.name": return worded(item?["name"] ?? old["name"], entry)
            case "item.summary": return worded(item?["summary"], entry)
            case "item.address": return worded(item?["address"], entry)
            case "item.price", "service.price", "lines.total": return money(old["totalMinor"])
            case "site.party": return worded(site["party"], entry)
            case "site.name": return worded(site["name"], entry)
            case "service.name": return worded(old["service"], entry)
            case "time":
                guard let start = old["start"] as? String, !start.isEmpty else { return nil }
                return ["window": ["from": start, "to": old["end"] ?? NSNull(), "zone": zone] as JSON]
            case "text": return worded(old["text"], entry)
            case "reference": return worded(old["reference"], entry)
            case "action": return worded((old["action"] as? String).flatMap { words[$0] }, entry)
            case let name where name.hasPrefix("item.fact:"):
                return try fact(item, String(name.dropFirst("item.fact:".count)))
            default: throw Refusal("a source \(name ?? "none")")
            }
        }
        func labelled(_ entry: JSON, _ value: JSON, group: Int? = nil) -> JSON {
            var fact: JSON = ["label": entry["label"] ?? NSNull(), "origin": entry["origin"] ?? NSNull()]
            if let group { fact["group"] = group }
            return fact.merging(value) { $1 }
        }

        var facts: [JSON] = []
        var group = 0
        let template = try objects(site["commitment"], "site.commitment")
        var index = 0
        while index < template.count {
            let entry = template[index]
            guard let kind = entry["group"] as? String else {
                let from = entry["from"] as? String
                if from == "answers" {
                    // Version 2 asks its questions on its pages (an entry page's), version 1 on the site.
                    let questions = ((site["questions"] as? [JSON]) ?? []) + pages.flatMap { ($0["questions"] as? [JSON]) ?? [] }
                    for answer in (old["answers"] as? [JSON]) ?? [] {
                        let question = questions.first { $0["label"] as? String == answer["label"] as? String } ?? [:]
                        let value = answered(question, answer["value"] ?? "")
                        facts.append(["label": answer["label"] ?? "", "origin": entry["origin"] ?? NSNull()].merging(value) { $1 })
                    }
                } else if from?.hasPrefix("answer:") == true {
                    throw Refusal("a single answer's source, which no version 1 record holds")
                } else if present(entry["text"]) {
                    throw Refusal("words around sources outside a group, which no version 1 template has")
                } else if let value = try source(from, entry) {
                    facts.append(labelled(entry, value))
                }
                index += 1
                continue
            }
            var end = index
            while end < template.count, template[end]["group"] as? String == kind { end += 1 }
            let run = template[index..<end]
            if kind == "line" {
                for line in (old["lines"] as? [JSON]) ?? [] {
                    group += 1
                    let itemOption = (line["item"] as? String).flatMap { items[$0] }?["option"] as? JSON
                    let optionLabel = itemOption?["label"]
                    for entry in run {
                        if entry["from"] as? String == "line.option" {
                            if let option = line["option"], present(option) {
                                // What the record keeps for the value, where the option holds one (a
                                // delivery's day as its date), as the kit's record keeps it.
                                let values = itemOption?["values"] as? [String] ?? [], kept = itemOption?["held"] as? [JSON] ?? []
                                let value = try values.firstIndex(of: option as? String ?? "").flatMap { $0 < kept.count ? try resolved(kept[$0]) : nil } ?? ["option": option]
                                facts.append(["group": group, "label": optionLabel ?? NSNull(), "origin": entry["origin"] ?? NSNull()].merging(value) { $1 })
                            }
                            continue
                        }
                        if let value = try source(entry["from"] as? String, entry, line: line) { facts.append(labelled(entry, value, group: group)) }
                    }
                }
            } else if present(old["service"]) {
                group += 1
                for entry in run {
                    let value: JSON?
                    if let text = entry["text"] as? String {
                        throw Refusal("a service's words \(text)")
                    } else if entry["from"] as? String == "service.minutes" {
                        // The service's length, a quantity in minutes, as the kit's record keeps it.
                        value = minutes.map { ["quantity": ["amount": "\($0)", "unit": "minutes"] as JSON] as JSON }
                    } else {
                        value = try source(entry["from"] as? String, entry)
                    }
                    if let value { facts.append(labelled(entry, value, group: group)) }
                }
            }
            index = end
        }
        return facts
    }

    // MARK: - JSON

    static func present(_ value: Any?) -> Bool {
        guard let value else { return false }
        return !(value is NSNull)
    }

    /// An integer, never a boolean that JSON's numbers would bridge to one.
    static func number(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.intValue
    }

    static func objects(_ value: Any?, _ path: String) throws -> [JSON] {
        guard let list = value as? [Any] else { throw Refusal("\(path) isn't a list") }
        return try list.map {
            guard let object = $0 as? JSON else { throw Refusal("\(path) holds something other than objects") }
            return object
        }
    }
}
