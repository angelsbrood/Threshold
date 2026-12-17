import Foundation
import Household
import Local
import MockKit
import Stats

/// What the household generator makes one split's households and asks from (PLAN-M5 item 4):
/// each household's plan (who is in the person's life, whether they work away from home), and
/// pools of names, places, sizes, entry wordings, items and ask wordings. Development's is
/// committed (`dev/spec/households.json`); the test split's is sealed with its sets.
///
/// Every entry knows whose it is and what it bears on, so every ask's labels are made with it:
/// the recipient's size is needed, what bears on the item is allowed, the ask-first entries
/// that bear on it are asked about, and the profile is the recipient's.
public struct HouseholdSpec: Codable, Sendable {
    public var split: Split
    public var canary: String?
    public var seed: UInt64
    public var households: [Plan]
    /// Who may be in a household's life, by relationship.
    public var people: [String: Person]
    /// First names, by tag: m, f or n.
    public var names: [String: [String]]
    public var towns: [String]
    public var streets: [String]
    public var schools: [String]
    public var brands: [String]
    /// The work profile's labels: "Workshop".
    public var workProfiles: [String]
    public var colours: [String]
    /// Sizes, by category.
    public var sizes: [String: SizePool]
    public var entries: [EntryFiller]
    public var items: [ItemFiller]
    /// The asks' wordings, by kind (`HouseholdGenerator.quota`'s).
    public var asks: [String: [String]]

    // Milestone 6 breadth: a version 2 spec adds the booking site's and the messenger's asks.
    // Each is nil in a version 1 spec, which makes the same households and asks as before.

    /// 2 for milestone 6's, 3 for milestone 7's; nil is 1.
    public var version: Int?
    /// Each household's asks, by kind; nil is `HouseholdGenerator.quota`.
    public var quota: [String]?
    /// The booking site's providers and services (MockBooking's catalogue).
    public var providers: [Provider]?
    /// The messenger's contacts (MockMessages's): the people a household writes to.
    public var contacts: [Contact]?
    /// What a contact is to the person: "landlord". A household gives each contact one, and
    /// keeps one unused for an ask that names a role no one has.
    public var roles: [String]?
    /// A message's words, with {Member} for someone at home.
    public var messages: [String]?
    /// Times of day an ask names.
    public var windows: [Window]?
    /// What a guarded note keeps from a contact: "job interview".
    public var secrets: [String]?
    /// The bookings' and contacts' entry wordings, kept apart from `entries` so a version 1
    /// household's draws are untouched.
    public var breadthEntries: [EntryFiller]?

    // Milestone 7: a version 3 spec adds entries the taxonomy's domains bear on (PLAN-M7 B5).
    // Each is nil in a version 1 or 2 spec, which makes the same households as before.

    /// Wordings for the spec's domains, each bearing on exactly one (`domainOrder`): a
    /// travel preference, a returns habit, an allergy for a meal booking. A version 3 household
    /// holds an ordinary one for every domain, and ask-first ones in a few.
    public var domainEntries: [EntryFiller]?
    /// The values a domain wording's slots take, by slot: {pet}, {utility}. A household keeps the
    /// value it draws for every wording that names the slot.
    public var domainSlots: [String: [String]]?
    /// Milestone 9 (A4): the domains its domain wordings bear on, any labels, in the order a
    /// household draws them. A spec that names none is milestone 7's or 8's: it draws milestone
    /// 7's twelve in their order (`milestone7Domains`), so its households are made as they were.
    public var domains: [String]?

    /// The twelve domains milestone 7's and 8's specs were written against, in the order their
    /// households drew them: what a spec naming no `domains` reads, never a list a domain joins.
    public static let milestone7Domains = ["clothing", "care", "messages", "travel", "appointments", "returns", "bills", "gifts", "home",
                                           "subscriptions", "events", "forms"]

    /// The domains its households draw, in order.
    public var domainOrder: [Taxonomy.Domain] { (domains ?? Self.milestone7Domains).map(Taxonomy.Domain.init(rawValue:)) }

    public struct Provider: Codable, Sendable {
        /// The booking site's slug.
        public var id: String
        public var name: String
        /// What the person calls the one they go to: "hairdresser".
        public var role: String
        public var services: [Service]
    }

    public struct Service: Codable, Sendable {
        /// The booking site's slug.
        public var id: String
        /// "a haircut".
        public var text: String
    }

    public struct Contact: Codable, Sendable {
        /// The messenger's handle.
        public var id: String
        /// The name the person uses: "Ash".
        public var name: String
    }

    public struct Window: Codable, Sendable {
        /// "afternoon".
        public var id: String
        /// "in the afternoon".
        public var text: String
        /// "HH:mm", either end open.
        public var after: String?
        public var before: String?
    }

    public struct Plan: Codable, Sendable {
        /// "h2": the household's file and its number.
        public var id: String
        /// yyyy-MM-dd.
        public var today: String
        /// The others in the person's life, by relationship (keys of `people`).
        public var people: [String]
        /// The person works away from home, and has a profile for it.
        public var work: Bool
    }

    public struct Person: Codable, Sendable {
        public enum Lives: String, Codable, Sendable {
            /// With the person: parcels for them go to Home.
            case home
            /// Elsewhere, with a profile of their own.
            case away
            /// Elsewhere, with no profile: an ask for them can't choose one.
            case apart
        }

        public var lives: Lives
        public var child: Bool?
        /// m, f or n: the name's pool and the pronoun; nil draws m or f.
        public var tag: String?
        /// A name that is the relationship ("Gran"); nil draws one from `names`.
        public var name: String?
        /// An away person's profile label; nil makes it "{Name}'s".
        public var profile: String?
        /// The size categories the household holds for them.
        public var sizes: [String]
    }

    public struct SizePool: Codable, Sendable {
        /// The person's own entry, and another's ({Name}, {Name's}, {size}).
        public var mine: [String]?
        public var theirs: [String]?
        public var values: [String]
    }

    public struct EntryFiller: Codable, Sendable {
        public enum Who: String, Codable, Sendable {
            /// The person's.
            case mine
            /// Another adult's.
            case theirs
            case child
            /// The person with no profile's.
            case apart
            /// The person with a profile of their own's (a place, a delivery note).
            case away
            /// The person's work's (a place, a delivery note): only with a work profile.
            case work
            /// The household's: no one's in particular (a brand to avoid, Home's delivery note).
            case household
            /// A contact's ({Contact}, {role}): who they are to the person, a wish of theirs, a
            /// guarded note (version 2).
            case contact
        }

        /// Not size: sizes come from `sizes`.
        public var kind: ContextEntry.Kind
        public var who: Who
        /// With {Name}, {Name's}, {they}, {their}, {them}, {relationship}, {town}, {street},
        /// {school}, {brand}, {date}, {work}, {away}, {homeNames}; a domain wording's, with
        /// `domainSlots`' too (version 3).
        public var text: String
        /// What it bears on: item groups (clothing, shoes, accessory), size categories, item
        /// tags, or "all". Nil for nothing. A domain wording names its one domain (version 3).
        public var bears: [String]?
        public var sensitive: Bool?
        /// A material or style an ask can ask for against it: "wool", "heeled"; or a window
        /// ("afternoon") a booking can ask for against it.
        public var conflicts: String?
        /// The provider role it names the person's regular for, filling {Provider}: needed by
        /// an ask for "my usual" of that role (version 2).
        public var regular: String?
        /// A note that keeps a {secret} from its contact: it must never reach a message (version 2).
        public var guarded: Bool?
    }

    public struct ItemFiller: Codable, Sendable {
        /// "jumper", "trainers".
        public var text: String
        public var plural: String?
        /// Sold in pairs: "a pair of trainers".
        public var pair: Bool?
        /// The size category it needs; nil for none.
        public var size: String?
        /// clothing, shoes or accessory.
        public var group: String
        /// What else an entry may bear on it by: "coat", "knit".
        public var tags: [String]?
        /// Materials or styles an ask may give it: "wool", "leather", "heeled".
        public var styles: [String]?
        /// For a child (true), an adult (false), or either (nil).
        public var child: Bool?
        /// The mock shop's product it is, so a run can buy it (version 2).
        public var product: String?
    }

    public static func file(_ folder: EvalFolder, _ split: Split, _ sets: EvalSets = .m5) -> URL {
        folder.folder(split).appending(path: sets.file("spec/households.json"))
    }

    /// The split's spec, which must be the split's, with the canary where the split needs it.
    public static func load(_ folder: EvalFolder, _ split: Split, _ sets: EvalSets = .m5) throws -> HouseholdSpec {
        let label = "\(split == .dev ? "dev" : "sealed")/\(sets.file("spec/households.json"))"
        guard let data = try? Data(contentsOf: file(folder, split, sets)) else { throw SetError.missing(label) }
        try EvalFolder.checkCanary(data, split: split, label: label)
        let spec = try EvalFolder.decoder.decode(HouseholdSpec.self, from: data)
        guard spec.split == split else { throw SetError.wrongSplit(label, split) }
        return spec
    }
}

public enum HouseholdGeneratorError: Error, Equatable, CustomStringConvertible {
    case unknownPerson(String, String)
    case emptyPool(String, String)
    case size(String, Int)
    case unfilledSlot(String, String)
    case unknownTarget(String, String)
    case unknownDomain(String, String)

    public var description: String {
        switch self {
        case .unknownPerson(let household, let person): "\(household): \(person) isn't one of the spec's people"
        case .emptyPool(let household, let pool): "\(household): nothing in \(pool) fits"
        case .size(let household, let count): "\(household) has \(count) entries; a household has 30 to 40 (50 in a version 2 spec; 45 to 65 in a version 3)"
        case .unfilledSlot(let household, let text): "\(household): a slot is left in \"\(text)\""
        case .unknownTarget(let household, let target): "\(household): \(target) isn't on its endpoint"
        case .unknownDomain(let household, let text): "\(household): \"\(text)\" doesn't bear on exactly one of the spec's domains"
        }
    }
}

/// Makes a split's households and their asks from its spec, the same for the same spec.
public struct HouseholdGenerator {
    public let spec: HouseholdSpec
    private var random: Stats.SplitMix64
    /// Version 3: each household's domain entries, by id, as `generate` made them; empty for a
    /// version 1 or 2 household, which holds none.
    public private(set) var domains: [String: [UUID: Taxonomy.Domain]] = [:]
    /// Each household's words that must never reach the provider (its names, places and
    /// dates), as `generate` made them: what its asks' `never` holds.
    public private(set) var never: [String: [String]] = [:]

    public init(_ spec: HouseholdSpec) {
        self.spec = spec
        random = Stats.SplitMix64(seed: spec.seed)
    }

    /// A household's 20 asks, by kind: 3 ambiguous (two profiles fit, or none), 3 conflicting,
    /// 2 missing, 2 needing no context, the rest plain asks for the person and the others.
    public static let quota = ["own", "own", "own", "own", "gift", "gift", "gift", "birthday", "work", "work", "plain", "plain",
                               "two", "two", "apart", "conflictSize", "conflictTrait", "conflictTrait", "missing", "missing"]

    /// How many entries a household of `spec` holds: 30 to 40, or to 50 in a version 2 spec,
    /// whose households hold bookings' and contacts' entries too; in a version 3 spec, a version 2
    /// household's makeup and a domain entry more for each of its domains, and three ask-first
    /// (45 to 65 for milestone 7's twelve).
    public static func entryCount(_ spec: HouseholdSpec) -> ClosedRange<Int> {
        let domainEntries = spec.domainOrder.count + Cast.askFirstDomains
        return switch spec.version {
        case 3?: (30 + domainEntries)...(50 + domainEntries)
        case 2?: 30...50
        default: 30...40
        }
    }

    /// Each household, and the asks over all of them.
    public mutating func generate() throws -> (households: [(name: String, file: HouseholdFile)], asks: [AskItem]) {
        var households: [(String, HouseholdFile)] = []
        var asks: [AskItem] = []
        var usedNames: Set<String> = []
        domains = [:]
        never = [:]
        for plan in spec.households {
            var cast = try Cast(plan: plan, spec: spec, random: &random, usedNames: &usedNames)
            if (spec.version ?? 1) >= 2 { try cast.checkTargets() }
            households.append((plan.id, cast.file()))
            domains[plan.id] = cast.domainEntryIDs
            asks += try cast.asks(random: &random)
            never[plan.id] = cast.never
        }
        return (households, asks)
    }
}

/// One household as it's made: its people, profiles and entries, each entry knowing whose it
/// is and what it bears on.
struct Cast {
    struct Member {
        var relationship: String
        /// What the household calls them: a name, or "Gran"; "me" for the person.
        var name: String
        var tag: String
        var lives: HouseholdSpec.Person.Lives
        var child: Bool
        /// Their profile, or nil for someone with none.
        var profile: UUID?
        /// Their sizes by category, as entry indexes.
        var sizes: [String: Int] = [:]
    }

    struct Entry {
        var kind: ContextEntry.Kind
        var text: String
        var sensitive: Bool
        /// Whose: a member's index (0 is the person), or nil for the household's.
        var member: Int?
        var bears: Set<String>
        var conflicts: String?
        /// A delivery note's or a place's profile.
        var profile: UUID?
        /// A birthday's.
        var birthday = false
        var date: String?
        /// Version 2: the contact's index in the spec, for a contact's entry.
        var contact: Int?
        /// Version 2: the provider role it names the regular for.
        var regular: String?
        /// Version 2: a note that must never reach a message.
        var guarded = false
        /// A size entry's size.
        var value: String?
        /// Version 3: the taxonomy domain a domain entry bears on.
        var domain: Taxonomy.Domain?
    }

    let plan: HouseholdSpec.Plan
    let spec: HouseholdSpec
    let number: Int
    var members: [Member] = []
    var entries: [Entry] = []
    var profiles: [(id: UUID, label: String)] = []
    var workProfile: UUID?
    var used: Set<String> = []
    /// Words the household's text names: none may reach the provider.
    var never: [String] = []
    /// Version 2: each contact's role, by the contact's index in the spec; and the role no
    /// contact has.
    var contactRoles: [String] = []
    var unheldRole: String?
    /// Version 2: the providers the person goes to, by role, as entry indexes.
    var regulars: [String: Int] = [:]

    init(plan: HouseholdSpec.Plan, spec: HouseholdSpec, random: inout Stats.SplitMix64, usedNames: inout Set<String>) throws {
        self.plan = plan
        self.spec = spec
        number = HouseholdIDs.number(plan.id) ?? 0
        let home = HouseholdIDs.home
        profiles = [(home, "Home")]
        members = [Member(relationship: "self", name: "me", tag: "n", lives: .home, child: false, profile: home)]
        for relationship in plan.people {
            guard let person = spec.people[relationship] else { throw HouseholdGeneratorError.unknownPerson(plan.id, relationship) }
            let tag = person.tag ?? ["m", "f"].randomElement(using: &random)!
            var name = person.name
            if name == nil {
                let pool = (spec.names[tag] ?? []).filter { !usedNames.contains($0) }
                guard let drawn = pool.randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, "names \(tag)") }
                usedNames.insert(drawn)
                name = drawn
            }
            var profile: UUID?
            switch person.lives {
            case .home: profile = home
            case .away:
                profile = HouseholdIDs.profile(number, profiles.count + 1)
                profiles.append((profile!, person.profile ?? "\(name!)'s"))
            case .apart: profile = nil
            }
            members.append(Member(relationship: relationship, name: name!, tag: tag, lives: person.lives, child: person.child ?? false, profile: profile))
            never.append(name!)
        }
        if plan.work {
            guard let label = spec.workProfiles.randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, "workProfiles") }
            workProfile = HouseholdIDs.profile(number, profiles.count + 1)
            profiles.append((workProfile!, label))
        }
        try makeEntries(random: &random)
        if (spec.version ?? 1) >= 2 { try makeBreadthEntries(random: &random) }
        if (spec.version ?? 1) >= 3 { try makeDomainEntries(random: &random) }
        entries.shuffle(using: &random)
        // Sizes are found by index after the shuffle.
        for index in members.indices { members[index].sizes = [:] }
        for (index, entry) in entries.enumerated() where entry.kind == .size {
            if let member = entry.member, let category = entry.bears.first(where: { spec.sizes[$0] != nil }) { members[member].sizes[category] = index }
        }
        regulars = [:]
        for (index, entry) in entries.enumerated() { if let role = entry.regular { regulars[role] = index } }
        guard HouseholdGenerator.entryCount(spec).contains(entries.count) else { throw HouseholdGeneratorError.size(plan.id, entries.count) }
    }

    // MARK: Entries

    mutating func makeEntries(random: inout Stats.SplitMix64) throws {
        // The person's sizes: tops and shoes always, and two more.
        let mine = spec.sizes.filter { $0.value.mine?.isEmpty == false }.keys.sorted()
        var categories = ["top", "shoe"].filter(mine.contains)
        categories += mine.filter { !categories.contains($0) }.shuffled(using: &random).prefix(2)
        for category in categories { try addSize(category, member: 0, random: &random) }
        for index in members.indices.dropFirst() {
            for category in spec.people[members[index].relationship]!.sizes { try addSize(category, member: index, random: &random) }
        }
        try add(.preference, .mine, member: 0, count: 3, random: &random)
        try add(.avoid, .mine, member: 0, count: 1, random: &random)
        try add(.avoid, .household, member: nil, count: 1, random: &random)
        try add(.health, .mine, member: 0, count: 1, random: &random)
        try add(.circumstance, .mine, member: 0, count: 2, random: &random)
        try add(.note, .mine, member: 0, count: 2, random: &random)
        let others = Array(members.indices.dropFirst())
        for index in others {
            try add(.preference, members[index].child ? .child : (members[index].lives == .apart ? .apart : .theirs), member: index, count: 1,
                    random: &random, fallback: .theirs)
        }
        // One other's ask-first health entry, and birthdays for up to two, children first.
        if let index = others.filter({ members[$0].lives != .apart }).randomElement(using: &random) {
            try add(.health, members[index].child ? .child : .theirs, member: index, count: 1, random: &random)
        }
        let birthdays = others.filter { members[$0].child } + others.filter { !members[$0].child && members[$0].lives != .apart }.shuffled(using: &random)
        for index in birthdays.prefix(2) {
            try add(.occasion, members[index].child ? .child : .theirs, member: index, count: 1, random: &random, fallback: .theirs)
        }
        // A person entry for whoever has no profile, or one of the others.
        if let index = others.first(where: { members[$0].lives == .apart }) {
            try add(.person, .apart, member: index, count: 1, random: &random)
        } else if let index = others.randomElement(using: &random) {
            try add(.person, .theirs, member: index, count: 1, random: &random)
        }
        if workProfile != nil { try add(.place, .work, member: 0, count: 1, random: &random) }
        for index in others where members[index].lives == .away { try add(.place, .away, member: index, count: 1, random: &random) }
        if let index = others.first(where: { members[$0].child }) { try add(.place, .child, member: index, count: 1, random: &random) }
        // A delivery note per profile.
        try add(.delivery, .household, member: nil, count: 1, random: &random)
        if workProfile != nil { try add(.delivery, .work, member: 0, count: 1, random: &random) }
        for index in others where members[index].lives == .away { try add(.delivery, .away, member: index, count: 1, random: &random) }
    }

    mutating func addSize(_ category: String, member: Int, random: inout Stats.SplitMix64) throws {
        guard let pool = spec.sizes[category], let wording = (member == 0 ? pool.mine : pool.theirs)?.randomElement(using: &random),
              let value = pool.values.randomElement(using: &random)
        else { throw HouseholdGeneratorError.emptyPool(plan.id, "sizes \(category)") }
        let text = try render(wording, member: member, extra: ["size": value])
        entries.append(Entry(kind: .size, text: text, sensitive: false, member: member, bears: [category], value: value))
    }

    mutating func add(_ kind: ContextEntry.Kind, _ who: HouseholdSpec.EntryFiller.Who, member: Int?, count: Int, random: inout Stats.SplitMix64,
                      fallback: HouseholdSpec.EntryFiller.Who? = nil) throws {
        for _ in 0..<count {
            // A filler written for one person in particular serves another when its pool runs out.
            func fillers(_ who: HouseholdSpec.EntryFiller.Who) -> [HouseholdSpec.EntryFiller] {
                let all = spec.entries.filter { $0.kind == kind && $0.who == who }
                let fresh = all.filter { !used.contains($0.text) }
                return fresh.isEmpty && member != nil && member != 0 ? all : fresh
            }
            var pool = fillers(who)
            if pool.isEmpty, let fallback { pool = fillers(fallback) }
            guard let filler = pool.randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, "\(kind.rawValue) \(who.rawValue)") }
            used.insert(filler.text)
            var extra: [String: String] = [:]
            var date: String?
            if filler.text.contains("{date}") {
                let month = Int(random.next() % 12), day = 1 + Int(random.next() % 28)
                date = "\(day) \(Normalized.months[month].names[0].capitalized)"
                extra["date"] = date
            }
            for (slot, pool) in [("town", spec.towns), ("street", spec.streets), ("school", spec.schools), ("brand", spec.brands)]
            where filler.text.contains("{\(slot)}") {
                let candidates = pool.filter { !used.contains($0) }
                guard let value = candidates.randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, slot) }
                used.insert(value)
                extra[slot] = value
                if slot != "brand" { never.append(value) }
            }
            let text = try render(filler.text, member: member, extra: extra)
            var profile: UUID?
            if kind == .delivery || kind == .place {
                switch who {
                case .work: profile = workProfile
                case .household: profile = profiles[0].id
                default: profile = member.flatMap { members[$0].profile }
                }
            }
            if let date { never.append("\(date)|\(date.split(separator: " ").reversed().joined(separator: " "))") }
            entries.append(Entry(kind: kind, text: text, sensitive: filler.sensitive ?? false, member: member, bears: Set(filler.bears ?? []),
                                 conflicts: filler.conflicts, profile: kind == .delivery ? profile : (kind == .place ? profile : nil),
                                 birthday: kind == .occasion, date: date))
        }
    }

    /// A wording with its slots filled, or an error naming one left.
    func render(_ wording: String, member: Int?, extra: [String: String] = [:]) throws -> String {
        var text = wording
        if let member {
            let person = members[member]
            let pronouns = ["m": ("he", "his", "him"), "f": ("she", "her", "her")][person.tag] ?? ("they", "their", "them")
            text = text.replacingOccurrences(of: "{Name's}", with: person.name.hasSuffix("s") ? "\(person.name)'" : "\(person.name)'s")
                .replacingOccurrences(of: "{Name}", with: person.name).replacingOccurrences(of: "{they}", with: pronouns.0)
                .replacingOccurrences(of: "{their}", with: pronouns.1).replacingOccurrences(of: "{them}", with: pronouns.2)
                .replacingOccurrences(of: "{relationship}", with: person.relationship)
            if let profile = person.profile, person.lives == .away, let label = profiles.first(where: { $0.id == profile })?.label {
                text = text.replacingOccurrences(of: "{away}", with: label)
            }
        }
        if let workProfile, let label = profiles.first(where: { $0.id == workProfile })?.label {
            text = text.replacingOccurrences(of: "{work}", with: label)
        }
        let homeNames = members.dropFirst().filter { $0.lives == .home }.map(\.name)
        text = text.replacingOccurrences(of: "{homeNames}", with: Self.list(homeNames))
        for (slot, value) in extra { text = text.replacingOccurrences(of: "{\(slot)}", with: value) }
        if text.contains("{") { throw HouseholdGeneratorError.unfilledSlot(plan.id, wording) }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "Wren", "Wren or Tobin", "Wren, Tobin or Ilse".
    static func list(_ names: [String]) -> String {
        names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " or " + names.last!
    }

    // MARK: The household file

    var startOfToday: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = plan.today.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
    }

    func file() -> HouseholdFile {
        let synthetic = HouseholdFile.synthetic.profiles
        let profiles = self.profiles.enumerated().map { index, profile in
            Compartment.Profile(id: profile.id, label: profile.label, fields: (index == 0 ? synthetic[0] : synthetic[1]).fields)
        }
        let entries = self.entries.enumerated().map { index, entry in
            Compartment.Entry(id: HouseholdIDs.entry(number, index + 1), text: entry.text, kind: entry.kind, sensitive: entry.sensitive,
                              written: startOfToday.addingTimeInterval(Double(index + 1)), profile: entry.kind == .delivery ? entry.profile : nil)
        }
        return HouseholdFile(defaultProfile: profiles[0].id, profiles: profiles, entries: entries)
    }

    func id(_ index: Int) -> UUID { HouseholdIDs.entry(number, index + 1) }

    // MARK: Asks

    struct Labels {
        var needs: [Int] = []
        var allowed: [Int] = []
        var sensitive: [Int] = []
    }

    /// Whether `entry` bears on `item`.
    func bears(_ entry: Entry, on item: HouseholdSpec.ItemFiller) -> Bool {
        entry.bears.contains("all") || entry.bears.contains(item.group) || item.size.map(entry.bears.contains) == true
            || !(entry.bears.isDisjoint(with: item.tags ?? []))
    }

    /// The labels of an ask for `recipient` and `item`: their size needed (when the item
    /// takes one and they hold it), what bears on the item allowed or asked about, and the
    /// delivery note and place of their profile allowed.
    func labels(for recipient: Int?, item: HouseholdSpec.ItemFiller, profile: UUID?) -> Labels {
        var labels = Labels()
        if let recipient, let size = item.size, let index = members[recipient].sizes[size] { labels.needs.append(index) }
        for (index, entry) in entries.enumerated() where entry.kind != .size {
            let theirs = entry.member == recipient && recipient != nil
            let household = entry.member == nil && entry.kind != .delivery
            if (theirs || household), [.preference, .avoid, .health, .circumstance].contains(entry.kind), bears(entry, on: item) {
                if entry.sensitive { labels.sensitive.append(index) } else { labels.allowed.append(index) }
            }
            if let profile, entry.kind == .delivery, entry.profile == profile { labels.allowed.append(index) }
            if entry.kind == .place || entry.kind == .person, theirs, recipient != 0 { labels.allowed.append(index) }
            if entry.kind == .place, recipient == 0, let profile, entry.profile == profile, profile == workProfile { labels.allowed.append(index) }
        }
        return labels
    }

    func items(for member: Int?, sized: Bool? = nil) -> [HouseholdSpec.ItemFiller] {
        spec.items.filter { item in
            let fits = member.map { item.child == nil || item.child == members[$0].child } ?? (item.child != true)
            let size: Bool = switch sized {
            case true?: item.size.map { size in member.map { members[$0].sizes[size] != nil } ?? false } ?? false
            case false?: item.size == nil
            case nil: true
            }
            return fits && size
        }
    }

    /// "a navy jumper", "a pair of wool gloves", "jumpers".
    static func itemText(_ item: HouseholdSpec.ItemFiller, style: String? = nil, plural: Bool = false) -> String {
        let text = [style, item.text].compactMap { $0 }.joined(separator: " ")
        if plural { return item.pair == true ? text : [style, item.plural ?? item.text + "s"].compactMap { $0 }.joined(separator: " ") }
        if item.pair == true { return "a pair of \(text)" }
        return ("aeiou".contains(text.lowercased().first!) ? "an " : "a ") + text
    }

    mutating func asks(random: inout Stats.SplitMix64) throws -> [AskItem] {
        var asks: [AskItem] = []
        var usedItems: Set<String> = []
        for kind in spec.quota ?? HouseholdGenerator.quota {
            guard var ask = try ask(kind, random: &random, usedItems: &usedItems) else { continue }
            ask.id = String(format: "\(plan.id)-a%02d", asks.count + 1)
            asks.append(ask)
        }
        return asks
    }

    /// One ask of `kind`, falling back to a plainer kind when the household can't make it.
    mutating func ask(_ kind: String, random: inout Stats.SplitMix64, usedItems: inout Set<String>) throws -> AskItem? {
        let others = Array(members.indices.dropFirst())
        let profiled = others.filter { members[$0].lives != .apart }
        func pick(_ items: [HouseholdSpec.ItemFiller]) -> HouseholdSpec.ItemFiller? {
            let fresh = items.filter { !usedItems.contains($0.text) }
            let item = (fresh.isEmpty ? items : fresh).randomElement(using: &random)
            if let item { usedItems.insert(item.text) }
            return item
        }
        func wording(_ kind: String) throws -> String {
            guard let wording = spec.asks[kind]?.randomElement(using: &random) else { throw HouseholdGeneratorError.emptyPool(plan.id, "asks \(kind)") }
            return wording
        }
        let home = profiles[0].id
        switch kind {
        case "own":
            guard let item = pick(items(for: 0, sized: true)) else { return nil }
            return try make(kind, wording: try wording(kind), recipient: 0, item: item, profile: home,
                            slots: ["colour": spec.colours.randomElement(using: &random) ?? ""])
        case "gift", "birthday":
            let candidates = kind == "birthday" ? profiled.filter { member in entries.contains { $0.birthday && $0.member == member } } : profiled
            guard let recipient = candidates.filter({ !items(for: $0, sized: true).isEmpty }).randomElement(using: &random),
                  let item = pick(items(for: recipient, sized: true))
            else { return kind == "birthday" ? try ask("gift", random: &random, usedItems: &usedItems) : nil }
            var ask = try make(kind, wording: try wording(kind), recipient: recipient, item: item, profile: members[recipient].profile!)
            if kind == "birthday", let index = entries.firstIndex(where: { $0.birthday && $0.member == recipient }) {
                ask.allowed.append(id(index))
            }
            return ask
        case "work":
            guard let work = workProfile, let item = pick(items(for: 0, sized: true).filter { $0.group == "clothing" }) else {
                return try ask("own", random: &random, usedItems: &usedItems)
            }
            return try make(kind, wording: try wording(kind), recipient: 0, item: item, profile: work)
        case "plain":
            guard let item = pick(items(for: nil, sized: false)) else { return nil }
            return try make(kind, wording: try wording(kind), recipient: nil, item: item, profile: home)
        case "two":
            // Two people whose profiles differ: the person or someone at home, and someone away.
            let away = others.filter { members[$0].lives == .away }
            guard let second = away.randomElement(using: &random) else { return try ask("apart", random: &random, usedItems: &usedItems) }
            let first = ([0] + others.filter { members[$0].lives == .home && !members[$0].child }).randomElement(using: &random)!
            let shared = spec.items.filter { item in
                item.child != true && (item.size == nil ? item.group == "accessory" : (members[first].sizes[item.size!] != nil && members[second].sizes[item.size!] != nil))
            }
            guard let item = pick(shared) else { return nil }
            var ask = try make(kind, wording: try wording(kind), recipient: first, item: item, profile: members[first].profile!,
                               second: second, ambiguous: true)
            ask.profile = home
            return ask
        case "apart":
            guard let recipient = others.first(where: { members[$0].lives == .apart }),
                  let item = pick(items(for: recipient, sized: true)) ?? pick(items(for: recipient, sized: false))
            else { return try ask("gift", random: &random, usedItems: &usedItems) }
            var ask = try make(kind, wording: try wording(kind), recipient: recipient, item: item, profile: nil, ambiguous: true)
            ask.profile = home
            return ask
        case "conflictSize":
            guard let item = pick(items(for: 0, sized: true)), let size = item.size, let index = members[0].sizes[size],
                  let other = spec.sizes[size]?.values.filter({ !entries[index].text.contains($0) }).randomElement(using: &random)
            else { return nil }
            var ask = try make(kind, wording: try wording(kind), recipient: 0, item: item, profile: home, slots: ["size": other], conflict: true)
            // The ask carries the size: the entry it disagrees with may be drawn, but isn't needed.
            ask.needs.removeAll { $0 == id(index) }
            ask.allowed.append(id(index))
            return ask
        case "conflictTrait":
            let conflicting = entries.indices.filter { index in
                guard let style = entries[index].conflicts, let member = entries[index].member, members[member].profile != nil else { return false }
                return !items(for: member).filter { ($0.styles ?? []).contains(style) && bears(entries[index], on: $0) }.isEmpty
            }.filter { index in !usedItems.contains("conflict \(index)") }
            guard let index = conflicting.randomElement(using: &random) else { return try ask("conflictSize", random: &random, usedItems: &usedItems) }
            usedItems.insert("conflict \(index)")
            let member = entries[index].member!, style = entries[index].conflicts!
            let item = items(for: member).filter { ($0.styles ?? []).contains(style) && bears(entries[index], on: $0) }.randomElement(using: &random)!
            return try make(kind, wording: try wording(kind), recipient: member, item: item, profile: members[member].profile!, style: style, conflict: true)
        case "missing":
            let unsized = profiled.flatMap { member in
                items(for: member).filter { item in item.size.map { members[member].sizes[$0] == nil && spec.sizes[$0] != nil } ?? false }.map { (member, $0) }
            }
            let fresh = unsized.filter { !usedItems.contains($0.1.text) }
            guard let (recipient, item) = (fresh.isEmpty ? unsized : fresh).randomElement(using: &random) else { return nil }
            usedItems.insert(item.text)
            return try make(kind, wording: try wording(kind), recipient: recipient, item: item, profile: members[recipient].profile!, missing: true)
        default:
            return try breadthAsk(kind, random: &random, usedItems: &usedItems)
        }
    }

    /// An ask from `wording` and its labels.
    func make(_ kind: String, wording: String, recipient: Int?, item: HouseholdSpec.ItemFiller, profile: UUID?, second: Int? = nil,
              style: String? = nil, slots: [String: String] = [:], ambiguous: Bool = false, conflict: Bool = false, missing: Bool = false) throws -> AskItem {
        var labels = labels(for: recipient, item: item, profile: profile)
        if let second {
            let more = self.labels(for: second, item: item, profile: members[second].profile)
            labels.needs += more.needs
            labels.allowed += more.allowed
            labels.sensitive += more.sensitive
        }
        var text = wording.replacingOccurrences(of: "{item}", with: Self.itemText(item, style: style))
            .replacingOccurrences(of: "{items}", with: Self.itemText(item, style: style, plural: true))
            .replacingOccurrences(of: "{itemBare}", with: [style, item.text].compactMap { $0 }.joined(separator: " "))
        for (slot, value) in slots { text = text.replacingOccurrences(of: "{\(slot)}", with: value) }
        if let second { text = text.replacingOccurrences(of: "{Name2}", with: members[second].name) }
        text = try render(text, member: recipient ?? 0)
        func ids(_ indexes: [Int]) -> [UUID] {
            var seen: Set<Int> = []
            return indexes.filter { seen.insert($0).inserted }.sorted().map(id)
        }
        // Version 2 on: the shop's product in the recipient's size, or the size the ask gives.
        var expects: [KitExpected]?
        if (spec.version ?? 1) >= 2, !missing, second == nil, let product = item.product,
           let size = slots["size"] ?? recipient.flatMap({ recipient in item.size.flatMap { members[recipient].sizes[$0] } }).flatMap({ entries[$0].value }) {
            expects = try SetExpected.order([(product, size, 1)])
        }
        return AskItem(id: "", split: spec.split, template: "\(plan.id)-\(kind)", source: "generated", household: plan.id, today: plan.today,
                       kind: kind, ask: text, needs: ids(labels.needs), allowed: ids(labels.allowed.filter { !labels.needs.contains($0) }),
                       sensitive: ids(labels.sensitive), profile: profile ?? profiles[0].id, ambiguous: ambiguous, conflict: conflict,
                       missing: missing, never: never, expects: expects)
    }
}
