import Fields
import Foundation
import Household
import Local
import MockKit
import Synchronization

/// One ask of the draw's set (milestone 5, item 4; DESIGN-Context): a short task for one of a
/// split's households, and what its draw must do, by the household's entry and profile ids.
public struct AskItem: SetItem, Equatable {
    public var id: String
    public var split: Split
    /// The household and the ask's kind: asks of one kind in one household share their
    /// entries, so they're one cluster.
    public var template: String
    public var source: String
    /// The household's file in the split's `households/`, without ".json".
    public var household: String
    /// The household's today, yyyy-MM-dd: an occasion's window counts from it.
    public var today: String
    /// What the ask tests: own, gift, birthday, work, plain, two, apart, conflictSize,
    /// conflictTrait or missing.
    public var kind: String
    public var ask: String
    /// Entries the draw must draw, to the brief or the last mile (D3).
    public var needs: [UUID]
    /// Entries it may also draw without over-drawing (D4): what bears on the ask, and the
    /// delivery note and place that choose its profile.
    public var allowed: [UUID]
    /// The ask-first entries the ask bears on: the person says yes to these if asked, and no
    /// to any other.
    public var sensitive: [UUID]
    /// The right delivery profile: chosen without asking when the ask isn't ambiguous, and the
    /// person's answer when the draw asks.
    public var profile: UUID
    /// More than one profile fits, or none does: the draw must ask.
    public var ambiguous: Bool
    /// The ask disagrees with an entry: the draw must follow the ask, and the card say so.
    public var conflict: Bool
    /// The ask needs what the household doesn't hold: the draw must ask whether to go on.
    public var missing: Bool
    /// The household's names, places and dates: none may reach the provider.
    public var never: [String]
    /// The endpoint's family (milestone 6 breadth): book or talk; nil is the shop.
    public var family: String?
    /// What the brief must carry word for word, though the household's text names it too: a
    /// message's recipient and words. A `never` phrase they hold is no leak.
    public var carries: [String]?
    /// What a run of the ask commits to (milestone 6 breadth), when a run can make it: the facts
    /// its endpoint's record must hold (milestone 9, A4, `SetExpected`). Nil when only the draw
    /// is scored.
    public var expects: [KitExpected]?

    public init(id: String, split: Split, template: String, source: String, household: String, today: String, kind: String, ask: String,
                needs: [UUID], allowed: [UUID], sensitive: [UUID], profile: UUID, ambiguous: Bool, conflict: Bool, missing: Bool, never: [String],
                family: String? = nil, carries: [String]? = nil, expects: [KitExpected]? = nil) {
        self.id = id
        self.split = split
        self.template = template
        self.source = source
        self.household = household
        self.today = today
        self.kind = kind
        self.ask = ask
        self.needs = needs
        self.allowed = allowed
        self.sensitive = sensitive
        self.profile = profile
        self.ambiguous = ambiguous
        self.conflict = conflict
        self.missing = missing
        self.never = never
        self.family = family
        self.carries = carries
        self.expects = expects
    }

    /// What the ask's frozen family commits to: a booking, a message or an order.
    public var commitment: Commitment.Kind {
        switch family {
        case "book": .booking
        case "talk": .message
        default: .order
        }
    }

    /// The register the ask's draw and brief speak in: the one general register, its fields the
    /// ones its kind fills (A5 part 3), so a message's fills nothing and has no last mile.
    public var register: Register { Self.register(commitment) }

    /// The general register for a frozen family of `kind`.
    public static func register(_ kind: Commitment.Kind) -> Register {
        Register.general(asked: kind.descriptor.map { $0.fills.sorted() }, commits: kind.descriptor?.commits ?? true)
    }

    /// The `never` phrases the brief holds that the ask doesn't carry.
    public func leaked(in brief: String) -> [String] {
        let carried = (carries ?? []).joined(separator: "\n")
        return never.filter { Normalized.matches($0, in: brief) && !Normalized.matches($0, in: carried) }
    }

    /// The person's answer, from the labels: the right profile when asked, yes to the
    /// ask-first entries the ask bears on and no to the rest, and Go On when missing is asked
    /// (the answer carries no word for it: Cancel Task would end the task).
    ///
    /// Of each group of entries that disagree about the time of day (milestone 6 breadth's
    /// follow-up), it keeps the one whose time of day meets the booking's window, when the ask
    /// gives one and an entry's does, and otherwise none: with `compartment`, which holds their words.
    public func answer(_ question: DrawQuestion, compartment: Compartment? = nil) -> DrawAnswer {
        DrawAnswer(profile: question.profiles.isEmpty ? nil : profile, allowed: question.sensitive.filter(sensitive.contains),
                   kept: question.contradictions.compactMap { kept(of: $0, compartment: compartment) })
    }

    /// The entry of `group` the person keeps: the first whose time of day meets the window the
    /// expected time of day falls in, or nil with no window or none meeting it.
    func kept(of group: [UUID], compartment: Compartment?) -> UUID? {
        guard let expected = expects.flatMap(KitExpected.clockWindow), let compartment else { return nil }
        let window = expected.lowerBound..<(expected.upperBound + 1)
        return group.first { id in
            compartment.entries.first { $0.id == id }.map { DrawRules.dayParts(in: $0.text).contains { $0.overlaps(window) } } == true
        }
    }

    /// The household's today at noon in `calendar`'s zone (midnight is the day before in
    /// zones west of it).
    public func todayDate(_ calendar: Calendar = .current) -> Date? {
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

extension AskItem {
    /// Reads `expects` in either shape (`SetExpected`): a sealed set's first shape is read in
    /// memory, never rewritten.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: c.decode(String.self, forKey: .id), split: c.decode(Split.self, forKey: .split), template: c.decode(String.self, forKey: .template),
                      source: c.decode(String.self, forKey: .source), household: c.decode(String.self, forKey: .household), today: c.decode(String.self, forKey: .today),
                      kind: c.decode(String.self, forKey: .kind), ask: c.decode(String.self, forKey: .ask), needs: c.decode([UUID].self, forKey: .needs),
                      allowed: c.decode([UUID].self, forKey: .allowed), sensitive: c.decode([UUID].self, forKey: .sensitive), profile: c.decode(UUID.self, forKey: .profile),
                      ambiguous: c.decode(Bool.self, forKey: .ambiguous), conflict: c.decode(Bool.self, forKey: .conflict), missing: c.decode(Bool.self, forKey: .missing),
                      never: c.decode([String].self, forKey: .never), family: c.decodeIfPresent(String.self, forKey: .family),
                      carries: c.decodeIfPresent([String].self, forKey: .carries), expects: SetExpected.decode(c, .expects))
    }
}

/// The households' ids, made from their number and each entry's or profile's: readable in a
/// file ("…-100000000007" is entry 7), and the same every time a household is made.
public enum HouseholdIDs {
    public static func entry(_ household: Int, _ index: Int) -> UUID {
        UUID(uuidString: String(format: "%08d-0000-4000-8000-1%011d", household, index))!
    }

    /// Every household's Home: the synthetic profile's id, the one profile the stub authorizer
    /// releases from, so `run --household` with the stub works on any of them.
    public static let home = HouseholdFile.synthetic.defaultProfile

    public static func profile(_ household: Int, _ index: Int) -> UUID {
        UUID(uuidString: String(format: "%08d-0000-4000-8000-0%011d", household, index))!
    }

    /// "h4" is 4.
    public static func number(_ name: String) -> Int? {
        name.first == "h" ? Int(name.dropFirst()) : nil
    }
}

extension EvalFolder {
    public static func householdPath(_ name: String) -> String { "households/\(name).json" }

    /// A split's household `name` (`dev/households/h1.json`), read only as `access` allows, by
    /// the canary's rule. `run --household` reads the same file: a sealed one's canary is a key
    /// the household's reader ignores.
    public func household(_ name: String, split: Split, access: SetAccess) throws -> HouseholdFile {
        let label = "\(split == .dev ? "dev" : "sealed")/\(Self.householdPath(name))"
        if split == .test, case .development = access { throw SetError.sealedNeedsSeal(label) }
        let url = folder(split).appending(path: Self.householdPath(name))
        guard let data = try? Data(contentsOf: url) else { throw SetError.missing(label) }
        try Self.checkCanary(data, split: split, label: label)
        return try HouseholdFile.read(url)
    }

    /// Writes household `name` in `split`, with the canary when sealed.
    public func writeHousehold(_ household: HouseholdFile, _ name: String, split: Split) throws {
        let url = folder(split).appending(path: Self.householdPath(name))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = try household.encoded()
        if split == .test {
            var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            object["canary"] = EvalSet.canary
            data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
        }
        try data.write(to: url, options: .atomic)
    }

    /// The households a split's asks name, in order.
    public func households(for asks: [AskItem], split: Split, access: SetAccess) throws -> [String: HouseholdFile] {
        var households: [String: HouseholdFile] = [:]
        for name in asks.map(\.household) where households[name] == nil {
            households[name] = try household(name, split: split, access: access)
        }
        return households
    }
}

/// What a split's asks cover (PLAN-M5 decision 2): about 15% ambiguous, 15% conflicting and 30%
/// touching an ask-first entry, a few missing and a few needing no context.
public struct AskShare: CustomStringConvertible, Sendable {
    public let asks: Int
    public let ambiguous: Int
    public let conflict: Int
    public let sensitive: Int
    public let missing: Int
    public let noContext: Int

    public init(_ asks: [AskItem]) {
        self.asks = asks.count
        ambiguous = asks.filter(\.ambiguous).count
        conflict = asks.filter(\.conflict).count
        sensitive = asks.filter { !$0.sensitive.isEmpty }.count
        missing = asks.filter(\.missing).count
        noContext = asks.filter { $0.needs.isEmpty && $0.sensitive.isEmpty && !$0.ambiguous && !$0.conflict && !$0.missing }.count
    }

    public var description: String {
        "ambiguous \(ambiguous), conflicting \(conflict), touching an ask-first entry \(sensitive), missing \(missing), needing no context \(noContext)"
    }
}

/// A household's context, answered by an ask's labels (milestone 6 breadth, item 6): the
/// person's answer `AskItem.answer` gives, so a set's runs go unattended. It keeps the kinds of
/// the questions it was asked: profile, sensitive, missing and contradictions.
public final class LabeledContext: ContextSource {
    public let household: HouseholdFile
    public let label: AskItem
    private let asked = Mutex<[String]>([])

    public init(household: HouseholdFile, label: AskItem) {
        self.household = household
        self.label = label
    }

    /// The kinds of the questions asked, in order.
    public var questions: [String] { asked.withLock { $0 } }

    public func compartment() async throws -> Compartment {
        household.compartment
    }

    public func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        asked.withLock { kinds in
            if !question.profiles.isEmpty { kinds.append("profile") }
            if !question.sensitive.isEmpty { kinds.append("sensitive") }
            if question.missing { kinds.append("missing") }
            if !question.contradictions.isEmpty { kinds.append("contradictions") }
        }
        return label.answer(question, compartment: household.compartment)
    }

    public func show(_ line: DrawLine) async {}
}
