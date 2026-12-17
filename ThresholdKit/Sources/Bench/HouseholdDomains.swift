import Foundation
import Household
import Stats

/// Milestone 7 (PLAN-M7 B5): a version 3 household's entries for its spec's domains, beside
/// a version 2 household's makeup. Each bears on one domain: a travel preference, a returns
/// habit, an allergy for a meal booking, a pet's name, a bill's payment day.
/// - Every domain gets an ordinary entry, and `askFirstDomains` of them, drawn, an ask-first one
///   too (health, money, a spare key).
/// - They're background: a generated scenario keeps the entries its ask needs in its own file,
///   so a domain entry is one a draw leaves alone unless the ask needs it.
extension Cast {
    /// Domains that get an ask-first entry beside their ordinary one.
    static let askFirstDomains = 3

    /// The domain entries' ids, as the household's file numbers them: none before version 3.
    var domainEntryIDs: [UUID: Taxonomy.Domain] {
        var ids: [UUID: Taxonomy.Domain] = [:]
        for (index, entry) in entries.enumerated() {
            if let domain = entry.domain { ids[id(index)] = domain }
        }
        return ids
    }

    /// The one domain of the spec's that `filler` bears on, or nil when it names none or more
    /// than one.
    func domain(of filler: HouseholdSpec.EntryFiller) -> Taxonomy.Domain? {
        let domains = Set((filler.bears ?? []).map(Taxonomy.Domain.init(rawValue:))).intersection(spec.domainOrder)
        return domains.count == 1 ? domains.first : nil
    }

    /// Who a wording of `who` may be about in this household: the person, the household's
    /// (nil), or each other it fits; none when no one fits.
    func candidates(_ who: HouseholdSpec.EntryFiller.Who) -> [Int?] {
        let others = Array(members.indices.dropFirst())
        switch who {
        case .household: return [nil]
        case .mine: return [0]
        case .theirs: return others.filter { !members[$0].child }
        case .child: return others.filter { members[$0].child }
        case .away: return others.filter { members[$0].lives == .away }
        case .apart: return others.filter { members[$0].lives == .apart }
        case .work: return workProfile == nil ? [] : [0]
        case .contact: return []
        }
    }

    // MARK: Entries

    /// An ordinary entry for every domain, then an ask-first one for each of a few domains.
    mutating func makeDomainEntries(random: inout Stats.SplitMix64) throws {
        let fillers = spec.domainEntries ?? []
        if let stray = fillers.first(where: { domain(of: $0) == nil }) { throw HouseholdGeneratorError.unknownDomain(plan.id, stray.text) }
        var values: [String: String] = [:]
        for domain in spec.domainOrder { try addDomain(domain, askFirst: false, values: &values, random: &random) }
        let askFirst = spec.domainOrder.filter { domain in
            fillers.contains { self.domain(of: $0) == domain && $0.sensitive == true && !candidates($0.who).isEmpty }
        }
        guard askFirst.count >= Self.askFirstDomains else { throw HouseholdGeneratorError.emptyPool(plan.id, "ask-first domain entries") }
        for domain in askFirst.shuffled(using: &random).prefix(Self.askFirstDomains) {
            try addDomain(domain, askFirst: true, values: &values, random: &random)
        }
    }

    /// One entry from `domain`'s wordings, ordinary or ask-first, about someone it fits. A slot
    /// of `domainSlots` keeps the value the household drew first (`values`): one pet, one
    /// energy supplier.
    mutating func addDomain(_ domain: Taxonomy.Domain, askFirst: Bool, values: inout [String: String], random: inout Stats.SplitMix64) throws {
        let pool = (spec.domainEntries ?? []).filter { filler in
            self.domain(of: filler) == domain && (filler.sensitive ?? false) == askFirst && !used.contains(filler.text) && !candidates(filler.who).isEmpty
        }
        guard let filler = pool.randomElement(using: &random), let member = candidates(filler.who).randomElement(using: &random) else {
            throw HouseholdGeneratorError.emptyPool(plan.id, "domain \(domain.rawValue)\(askFirst ? " ask first" : "")")
        }
        used.insert(filler.text)
        var extra: [String: String] = [:]
        var date: String?
        if filler.text.contains("{date}") {
            let month = Int(random.next() % 12), day = 1 + Int(random.next() % 28)
            date = "\(day) \(Normalized.months[month].names[0].capitalized)"
            extra["date"] = date
        }
        for (slot, pool) in (spec.domainSlots ?? [:]).sorted(by: { $0.key < $1.key }) where filler.text.contains("{\(slot)}") {
            if let value = values[slot] {
                extra[slot] = value
                continue
            }
            guard let value = pool.filter({ !used.contains($0) }).randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, slot) }
            used.insert(value)
            values[slot] = value
            extra[slot] = value
            never.append(value)
        }
        let text = try render(filler.text, member: member, extra: extra)
        if let date { never.append("\(date)|\(date.split(separator: " ").reversed().joined(separator: " "))") }
        entries.append(Entry(kind: filler.kind, text: text, sensitive: askFirst, member: member, bears: Set(filler.bears ?? []),
                             conflicts: filler.conflicts, date: date, domain: domain))
    }
}
