import Fields
import Foundation
import Local
import MockKit

/// The item an ask settles on before its run starts (milestone 9, the question before the run; the
/// planner, 2026-12-22), so that an option or a service still open is read against the notes, and
/// asked of the person, with that item's own answers. It says only which options to read and ask
/// about: the agent still picks the item, and the rule still judges it at the signal. A new domain
/// needs no code here: the items, their options and their services are the site's own data.
public struct SettledItem: Sendable, Equatable {
    public enum How: String, Codable, Sendable, CaseIterable {
        /// The site has one item.
        case only
        /// Every item has the same answers to what's open.
        case alike
        /// Code proves one item by the decided facts.
        case code
        /// Code leaves several, and those have the same answers to what's open.
        case narrowed
        /// The local layer picked one, naming what the pick follows from.
        case sourced
    }

    /// The settled item, or the several whose answers are the same; empty when nothing settles it.
    public var items: [KitItem] = []
    public var how: How?
    /// The requests it took, whether or not they settled anything: the pairing's and the pick's.
    public var requests = 0

    /// `open` holds the labels of the choices still open, in the site's words. An ask that names
    /// two or more different items settles on none: one answer couldn't be for both.
    @MainActor
    public static func settled(ask: String, decided: [DecidedFact], open: [String], spec: KitSpec, calendar: KitCalendar, pairer: any Pairer,
                            chooser: any OptionChooser) async throws -> SettledItem {
        guard !spec.items.isEmpty, named(decided, in: spec) < 2 else { return SettledItem() }
        if spec.items.count == 1 { return SettledItem(items: spec.items, how: .only) }
        if alike(spec.items, open: open, spec: spec) { return SettledItem(items: spec.items, how: .alike) }
        let checked = try await ItemPicks.checked(decided: decided, spec: spec, calendar: calendar, pairer: pairer)
        let left = checked.places.map { spec.items[$0] }
        switch checked.read.settled {
        case .code: return SettledItem(items: left, how: .code, requests: checked.read.requests)
        case .none: return SettledItem(requests: checked.read.requests)
        case .sourced, .person: break
        }
        if left.count < spec.items.count, alike(left, open: open, spec: spec) {
            return SettledItem(items: left, how: .narrowed, requests: checked.read.requests)
        }
        let read = try await ItemPicks.picked(checked, ask: ask, decided: decided, spec: spec, calendar: calendar, chooser: chooser)
        guard read.settled == .sourced, let item = read.item else { return SettledItem(requests: read.requests) }
        return SettledItem(items: [spec.items[item]], how: .sourced, requests: read.requests)
    }

    /// How many of the site's items the decided facts name, by the rule's own comparison. A fact
    /// that allows either of two names no order for both.
    static func named(_ decided: [DecidedFact], in spec: KitSpec) -> Int {
        spec.items.filter { item in decided.contains { $0.relation == .equal && Rule.check($0, against: .text(item.name)) == .holds } }.count
    }

    /// Whether `items` all have the same answers to every choice in `open`. One that has no such
    /// choice (its one service is the item's own) differs from the rest: then the item decides it.
    static func alike(_ items: [KitItem], open: [String], spec: KitSpec) -> Bool {
        let answers = items.map { item in
            var alone = spec
            alone.items = [item]
            let choices = alone.choices
            return open.map { label in choices.first { $0.label == label }?.options }
        }
        return answers.allSatisfy { !$0.contains(nil) && $0 == answers.first }
    }
}
