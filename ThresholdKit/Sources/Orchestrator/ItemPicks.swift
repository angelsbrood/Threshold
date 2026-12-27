import Fields
import Foundation
import Local
import MockKit
import Outlined

/// A listing's items offered as one choice (milestone 9; the planner, 2026-12-22), measured before
/// anything is built: on an outlined page the executor opens an item by its link, and a pick of
/// its carries no source. This puts the site's items, as its record holds them, through what every
/// other choice on an outline goes through, the check against the decided facts and then the
/// sourced pick, with no page and no agent. A run uses it only to settle which item's options to
/// read and ask about (`SettledItem`), never to open one. A new domain needs no code
/// here: the options are the site's own items.
public enum ItemPicks {
    /// What settled the choice.
    public enum Settled: String, Codable, Sendable, CaseIterable {
        /// One item holds every decided fact, proven by code.
        case code
        /// The local layer picked it, naming what it follows from.
        case sourced
        /// Neither, so a run would ask the person.
        case person
        /// No item holds what the person decided: a run would stop.
        case none
    }

    public struct Read: Codable, Sendable, Equatable {
        public var settled: Settled
        /// The item picked, by its place in the site's items.
        public var item: Int?
        /// Whether the pick's source is the ask; false for a decided fact, nil for no sourced pick.
        public var fromAsk: Bool?
        /// The check's verdict by name, and how many items it left to the pick.
        public var verdict: String
        public var left: Int
        /// Whether the site's record types every item; else the check read the page's own words.
        public var recorded: Bool
        /// Whether a decided fact paired with the fact the record takes from the item's name.
        public var namePaired: Bool
        /// The decided fact no item holds, by its label and relation.
        public var unmet: String?
        /// The requests it took: the pairing's and the pick's.
        public var requests: Int
        /// The local layer's pick, by its place, where a run asks the person all the same: something
        /// decided is open (`OfferedCheck.stands`).
        public var heldBack: Int?
    }

    /// The choice of `spec`'s items, its question the listing's title.
    static func choice(_ spec: KitSpec) -> OutlineHandlers.Choice {
        OutlineHandlers.Choice(kind: .choice, options: spec.items.map(\.name), whens: spec.items.map { _ in nil }, heading: spec.listing.title ?? spec.tagline,
                               targets: spec.items.map { spec.path(.item, item: $0.id) })
    }

    @MainActor
    public static func read(ask: String, decided: [DecidedFact], spec: KitSpec, calendar: KitCalendar, pairer: any Pairer,
                            chooser: any OptionChooser, lost: Bool = false) async throws -> Read {
        let checked = try await checked(decided: decided, spec: spec, calendar: calendar, pairer: pairer, lost: lost)
        var read = try await picked(checked, ask: ask, decided: decided, spec: spec, calendar: calendar, chooser: chooser)
        guard read.settled == .sourced, let item = read.item else { return read }
        let check = OfferedCheck(decided: decided, pairer: pairer, spec: spec, calendar: calendar, lost: lost)
        if try await !check.stands(OutlineHandlers.Pick(index: item, by: .localLayer), of: choice(spec)) {
            (read.settled, read.item, read.fromAsk, read.heldBack) = (.person, nil, nil, item)
        }
        read.requests += check.asked
        return read
    }

    /// The items code leaves, by their place in the site's items, before any pick.
    struct Checked {
        var read: Read
        var places: [Int]
        var narrowed = false
    }

    /// The first half: the check against the decided facts, by the rule's own pairing.
    @MainActor
    static func checked(decided: [DecidedFact], spec: KitSpec, calendar: KitCalendar, pairer: any Pairer, lost: Bool = false) async throws -> Checked {
        let choice = choice(spec)
        let check = OfferedCheck(decided: decided, pairer: pairer, spec: spec, calendar: calendar, lost: lost)
        var read = Read(settled: .person, verdict: "unchecked", left: choice.options.count,
                        recorded: OfferedCheck.recorded(choice, spec: spec, calendar: calendar) != nil, namePaired: false, requests: 0)
        var places = Array(choice.options.indices)
        var narrowed = false
        switch try await check.check(choice) {
        case .one(let place): (read.settled, read.item, read.verdict, places) = (.code, place, "one", [place])
        case .several(let holding): (read.verdict, places) = ("several", holding)
        case .narrowed(let open, _): (read.verdict, places, narrowed) = ("narrowed", open, true)
        case .none(let unmet): (read.settled, read.verdict, read.unmet, places) = (.none, "none", unmet, [])
        case .unchecked: break
        }
        read.left = places.count
        read.namePaired = spec.commitment.contains { ($0.from == "item.name" || $0.from == "line.name") && $0.label.map(check.pairedLabels.contains) == true }
        read.requests = check.asked
        return Checked(read: read, places: places, narrowed: narrowed)
    }

    /// The second half: the sourced pick among the items code left, when it settled on none.
    @MainActor
    static func picked(_ checked: Checked, ask: String, decided: [DecidedFact], spec: KitSpec, calendar: KitCalendar, chooser: any OptionChooser) async throws -> Read {
        var read = checked.read
        guard read.settled == .person else { return read }
        let local = RunChooser((chooser: chooser, wire: nil))
        local.says = { OfferedCheck.says($0, spec: spec, calendar: calendar) }
        if let made = try await OutlineHandlers.pick(among: checked.places, of: choice(spec), narrowed: checked.narrowed, by: { try await local.pick(ask: ask, decided: decided, $0) }) {
            (read.settled, read.item, read.fromAsk) = (.sourced, made.index, made.source == .ask)
        }
        read.requests += local.asked
        return read
    }
}
