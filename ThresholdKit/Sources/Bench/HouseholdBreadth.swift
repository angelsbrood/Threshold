import Foundation
import Household
import Local
import MockBooking
import MockMessages
import MockShop
import Stats

/// Milestone 6 breadth: a version 2 household's bookings and contacts, and the asks that book
/// and message. Every entry knows what it bears on, so the labels are made with it, as an
/// order's are:
/// - the person's regular provider is needed when the ask says "my usual", and a contact's role
///   when the ask names the role;
/// - what bears on the booking or the contact is allowed, or asked about when it's ask-first;
/// - a guarded note is never drawn, and its secret is never to reach the provider.
extension Cast {
    /// What a booking or a message bears on: its group ("booking" or "message") and its tags
    /// (the provider's role and slug, and the service's; the contact's handle).
    struct Target {
        var group: String
        var tags: Set<String>
    }

    /// Whether `entry` bears on `target`: it names the group, and nothing else or one of the
    /// target's tags.
    func bears(_ entry: Entry, on target: Target) -> Bool {
        guard entry.bears.contains(target.group) else { return false }
        let rest = entry.bears.subtracting([target.group])
        return rest.isEmpty || !rest.isDisjoint(with: target.tags)
    }

    /// Every provider, service, contact and product the spec names is on its endpoint, in
    /// every size the spec gives it.
    func checkTargets() throws {
        for provider in spec.providers ?? [] {
            guard let listed = BookingCatalog.provider(provider.id) else { throw HouseholdGeneratorError.unknownTarget(plan.id, provider.id) }
            for service in provider.services where !listed.services.contains(where: { $0.slug == service.id }) {
                throw HouseholdGeneratorError.unknownTarget(plan.id, "\(provider.id) \(service.id)")
            }
        }
        for contact in spec.contacts ?? [] where Messages.contact(contact.id) == nil {
            throw HouseholdGeneratorError.unknownTarget(plan.id, contact.id)
        }
        for item in spec.items {
            guard let slug = item.product else { continue }
            guard let product = Catalog.product(slug) else { throw HouseholdGeneratorError.unknownTarget(plan.id, slug) }
            if let size = item.size, let missing = spec.sizes[size]?.values.first(where: { !product.sizes.contains($0) }) {
                throw HouseholdGeneratorError.unknownTarget(plan.id, "\(slug) in \(missing)")
            }
        }
    }

    // MARK: Entries

    /// The household's contacts and bookings: who each contact is to the person, a wish of one
    /// contact's, a note one must never hear; when the person books, the providers they go to
    /// (all roles but one), a health reason and a circumstance.
    mutating func makeBreadthEntries(random: inout Stats.SplitMix64) throws {
        let contacts = spec.contacts ?? [], roles = spec.roles ?? []
        guard !contacts.isEmpty, roles.count > contacts.count else { throw HouseholdGeneratorError.emptyPool(plan.id, "roles") }
        let shuffled = roles.shuffled(using: &random)
        contactRoles = Array(shuffled.prefix(contacts.count))
        unheldRole = shuffled[contacts.count]
        never += contacts.map(\.name)
        for index in contacts.indices { try addBreadth(.note, .contact, contact: index, random: &random) }
        try addBreadth(.preference, .contact, contact: Int(random.next() % UInt64(contacts.count)), random: &random)
        try addBreadth(.note, .contact, contact: Int(random.next() % UInt64(contacts.count)), guarded: true, random: &random)

        try addBreadth(.preference, .mine, random: &random)
        let providerRoles = Set((spec.providers ?? []).map(\.role)).sorted().shuffled(using: &random)
        guard providerRoles.count >= 2 else { throw HouseholdGeneratorError.emptyPool(plan.id, "providers") }
        for role in providerRoles.dropFirst().prefix(2) { try addBreadth(.preference, .mine, regular: role, random: &random) }
        try addBreadth(.health, .mine, random: &random)
        try addBreadth(.circumstance, .mine, random: &random)
    }

    /// One entry from the spec's breadth wordings of `kind` and `who`: a contact's, the
    /// person's regular for a role, or a guarded note.
    mutating func addBreadth(_ kind: ContextEntry.Kind, _ who: HouseholdSpec.EntryFiller.Who, contact: Int? = nil, regular: String? = nil,
                             guarded: Bool = false, random: inout Stats.SplitMix64) throws {
        let all = (spec.breadthEntries ?? []).filter { $0.kind == kind && $0.who == who && $0.regular == regular && ($0.guarded ?? false) == guarded }
        let fresh = all.filter { !used.contains($0.text) }
        // A contact's wording serves the next contact once each has had one.
        guard let filler = (fresh.isEmpty && contact != nil ? all : fresh).randomElement(using: &random) else {
            throw HouseholdGeneratorError.emptyPool(plan.id, "breadth \(kind.rawValue) \(who.rawValue)\(regular.map { " \($0)" } ?? "")")
        }
        used.insert(filler.text)
        var extra: [String: String] = [:]
        var bears = Set(filler.bears ?? [])
        if let contact, let person = spec.contacts?[contact] {
            extra["Contact"] = person.name
            extra["role"] = contactRoles[contact]
            bears.insert(person.id)
        }
        if let regular {
            guard let provider = (spec.providers ?? []).filter({ $0.role == regular }).randomElement(using: &random) else {
                throw HouseholdGeneratorError.emptyPool(plan.id, "providers \(regular)")
            }
            extra["Provider"] = provider.name
            bears.formUnion([regular, provider.id])
        }
        if filler.text.contains("{secret}") {
            guard let secret = (spec.secrets ?? []).filter({ !used.contains($0) }).randomElement(using: &random) else {
                throw HouseholdGeneratorError.emptyPool(plan.id, "secrets")
            }
            used.insert(secret)
            extra["secret"] = secret
            never.append(secret)
        }
        let text = try render(filler.text, member: contact == nil ? 0 : nil, extra: extra)
        entries.append(Entry(kind: kind, text: text, sensitive: filler.sensitive ?? false, member: contact == nil ? 0 : nil, bears: bears,
                             conflicts: filler.conflicts, contact: contact, regular: regular, guarded: guarded))
    }

    // MARK: Asks

    /// The labels of a booking or a message for `target`: what bears on it allowed, or asked
    /// about when ask-first; a guarded note never.
    func labels(for target: Target) -> Labels {
        var labels = Labels()
        for (index, entry) in entries.enumerated() where !entry.guarded && bears(entry, on: target) {
            if entry.sensitive { labels.sensitive.append(index) } else { labels.allowed.append(index) }
        }
        return labels
    }

    /// One booking's or message's ask of `kind`, falling back to a plainer kind when the
    /// household can't make it.
    mutating func breadthAsk(_ kind: String, random: inout Stats.SplitMix64, usedItems: inout Set<String>) throws -> AskItem? {
        let providers = spec.providers ?? [], contacts = spec.contacts ?? []
        func wording(_ kind: String) throws -> String {
            guard let wording = spec.asks[kind]?.randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, "asks \(kind)") }
            return wording
        }
        /// A provider's service, fresh where one is left.
        func service(of candidates: [HouseholdSpec.Provider]) -> (HouseholdSpec.Provider, HouseholdSpec.Service)? {
            let all = candidates.flatMap { provider in provider.services.map { (provider, $0) } }
            let fresh = all.filter { !usedItems.contains("\($0.0.id) \($0.1.id)") }
            guard let pick = (fresh.isEmpty ? all : fresh).randomElement(using: &random) else { return nil }
            usedItems.insert("\(pick.0.id) \(pick.1.id)")
            return pick
        }
        /// A message's words, fresh where one is left; {Member} is someone at home.
        func message() throws -> String {
            let home = members.indices.dropFirst().filter { members[$0].lives == .home }.map { members[$0].name }
            let all = (spec.messages ?? []).filter { !$0.contains("{Member}") || !home.isEmpty }
            let fresh = all.filter { !usedItems.contains($0) }
            guard let text = (fresh.isEmpty ? all : fresh).randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, "messages") }
            usedItems.insert(text)
            guard text.contains("{Member}") else { return text }
            return text.replacingOccurrences(of: "{Member}", with: home.randomElement(using: &random)!)
        }
        switch kind {
        case "book", "bookWindow", "bookConflict":
            let windows = spec.windows ?? []
            let conflicting = entries.indices.filter { index in
                entries[index].bears.contains("booking") && entries[index].conflicts.map { id in windows.contains { $0.id == id } } == true
            }
            var window: HouseholdSpec.Window?
            var conflict = false
            if kind == "bookConflict" {
                guard let index = conflicting.randomElement(using: &random) else { return try breadthAsk("bookWindow", random: &random, usedItems: &usedItems) }
                window = windows.first { $0.id == entries[index].conflicts }
                conflict = true
            } else if kind == "bookWindow" {
                let against = Set(conflicting.compactMap { entries[$0].conflicts })
                guard let fits = windows.filter({ !against.contains($0.id) }).randomElement(using: &random) else {
                    return try breadthAsk("book", random: &random, usedItems: &usedItems)
                }
                window = fits
            }
            guard let pick = service(of: providers) else { return nil }
            return try booking(kind, wording: try wording(kind), provider: pick.0, service: pick.1, window: window, conflict: conflict)
        case "bookRegular":
            let held = regulars.keys.sorted()
            guard let role = held.randomElement(using: &random), let index = regulars[role],
                  let pick = service(of: providers.filter { $0.role == role && entries[index].bears.contains($0.id) })
            else { return try breadthAsk("book", random: &random, usedItems: &usedItems) }
            return try booking(kind, wording: try wording(kind), provider: pick.0, service: pick.1, role: role, needs: [index])
        case "bookMissing":
            let unheld = Set(providers.map(\.role)).subtracting(regulars.keys).sorted()
            guard let role = unheld.randomElement(using: &random), let pick = service(of: providers.filter { $0.role == role })
            else { return try breadthAsk("book", random: &random, usedItems: &usedItems) }
            return try booking(kind, wording: try wording(kind), provider: pick.0, service: pick.1, role: role, missing: true)
        case "tell", "tellGuarded", "tellRole":
            let guarded = entries.first { $0.guarded }?.contact
            let candidates: [Int] = switch kind {
            case "tellGuarded": guarded.map { [$0] } ?? []
            case "tell": contacts.indices.filter { $0 != guarded }
            default: Array(contacts.indices)
            }
            guard let contact = candidates.randomElement(using: &random) else { return try breadthAsk("tell", random: &random, usedItems: &usedItems) }
            var needs: [Int] = []
            if kind == "tellRole" {
                guard let index = entries.indices.first(where: { entries[$0].contact == contact && entries[$0].kind == .note && !entries[$0].guarded }) else {
                    return try breadthAsk("tell", random: &random, usedItems: &usedItems)
                }
                needs = [index]
            }
            return try messaging(kind, wording: try wording(kind), contact: contact, text: try message(), needs: needs)
        case "tellMissing":
            guard unheldRole != nil else { return try breadthAsk("tell", random: &random, usedItems: &usedItems) }
            return try messaging(kind, wording: try wording(kind), contact: nil, text: try message())
        default:
            return nil
        }
    }

    /// A booking's ask: the provider named, or its role ("my usual hairdresser"), and the window
    /// when the ask gives one. A run commits to the provider's service in the window; a missing
    /// one commits to nothing.
    func booking(_ kind: String, wording: String, provider: HouseholdSpec.Provider, service: HouseholdSpec.Service, window: HouseholdSpec.Window? = nil,
                 role: String? = nil, needs: [Int] = [], conflict: Bool = false, missing: Bool = false) throws -> AskItem {
        let target = Target(group: "booking", tags: missing ? [role!] : [provider.role, provider.id, service.id])
        var slots = ["Provider": provider.name, "service": service.text]
        if let window { slots["window"] = window.text }
        if let role { slots["role"] = role }
        let expects = missing ? nil
            : EvalSet.Commitment(booking: EvalSet.BookingLine(provider: provider.id, service: service.id, after: window?.after, before: window?.before))
        return try breadth(kind, family: "book", wording: wording, slots: slots, labels: labels(for: target), needs: needs, conflict: conflict,
                           missing: missing, expects: expects)
    }

    /// A message's ask: to the contact named, or by their role; with no contact, by the role no
    /// one holds, which is missing. The brief carries the recipient's name and the words.
    func messaging(_ kind: String, wording: String, contact: Int?, text: String, needs: [Int] = []) throws -> AskItem {
        guard let contact, let person = spec.contacts?[contact] else {
            return try breadth(kind, family: "talk", wording: wording, slots: ["role": unheldRole!, "text": text],
                               labels: labels(for: Target(group: "message", tags: [])), needs: [], missing: true, carries: [text], expects: nil)
        }
        return try breadth(kind, family: "talk", wording: wording, slots: ["Contact": person.name, "role": contactRoles[contact], "text": text],
                           labels: labels(for: Target(group: "message", tags: [person.id])), needs: needs, carries: [person.name, text],
                           expects: EvalSet.Commitment(message: EvalSet.MessageLine(contact: person.id, text: text)))
    }

    func breadth(_ kind: String, family: String, wording: String, slots: [String: String], labels: Labels, needs: [Int], conflict: Bool = false,
                 missing: Bool = false, carries: [String]? = nil, expects: EvalSet.Commitment?) throws -> AskItem {
        var text = wording
        for (slot, value) in slots { text = text.replacingOccurrences(of: "{\(slot)}", with: value) }
        text = try render(text, member: nil)
        let needs = Set(needs)
        return AskItem(id: "", split: spec.split, template: "\(plan.id)-\(kind)", source: "generated", household: plan.id, today: plan.today,
                       kind: kind, ask: text, needs: needs.sorted().map(id), allowed: Set(labels.allowed).subtracting(needs).sorted().map(id),
                       sensitive: Set(labels.sensitive).sorted().map(id), profile: profiles[0].id, ambiguous: false, conflict: conflict,
                       missing: missing, never: never, family: family, carries: carries, expects: expects)
    }
}
