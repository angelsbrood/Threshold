import Fields
import Foundation
import Local
import MockKit
import Outlined

/// Every group of options on an ask's way through a site, checked against its decided facts with
/// the page's other groups out of view and in view (milestone 9; the planner, 2026-12-22): the
/// measurement of the check, with no page and no agent. Nothing in a run calls it. A new domain
/// needs no code here: the groups are the site's own data. A page of reasons is left out, since no
/// development ask's site has one.
public enum OptionGroups {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A form's question.
        case question
        /// An item's own options: a size, a colour.
        case option
        case service, time, item, count
    }

    /// A group as its page offers it.
    public struct Group: Sendable {
        public var kind: Kind
        var choice: OutlineHandlers.Choice
        public var label: String { choice.heading }
        public var options: Int { choice.options.count }
    }

    /// What the check made of a group.
    public struct Verdict: Codable, Sendable, Equatable {
        /// The verdict by name, and the options it leaves: those proven, those code didn't rule
        /// out, all of an unchecked group, none of a stopped one.
        public var name: String
        public var left: [Int]
        /// The decided fact no option holds, by its label and relation.
        public var unmet: String?
        public var requests: Int
        /// Whether code proved what's left.
        public var proven: Bool { name == "one" || name == "several" }
        public var stopped: Bool { name == "none" }
    }

    public struct Read: Codable, Sendable, Equatable {
        public var kind: Kind
        public var label: String
        public var options: Int
        /// The other groups on its page that the check can type.
        public var beside: Int
        /// The places every expected fact about the group holds, or nil when none is about it.
        public var right: [Int]?
        /// Whether a closed answer the ask decided is one of its options, and whether one isn't.
        public var own: Bool
        public var another: Bool
        public var alone: Verdict
        public var inView: Verdict
        /// With the option the ask decided taken out of the group, in view and out of it: a group
        /// that stops today must still stop. Nil for a group with no closed answer of its own, or
        /// of two options.
        public var withheld: Verdict?
        public var withheldAlone: Verdict?
    }

    /// The groups on `target`'s way, page by page.
    public static func pages(_ spec: KitSpec, calendar: KitCalendar, target: KitTarget?) -> [[Group]] {
        var pages: [[Group]] = []
        func links(_ kind: Kind, _ heading: String, _ rows: [(words: String, when: String?, target: String)]) -> Group {
            Group(kind: kind, choice: .init(kind: kind == .time ? .dateAndTime : .choice, options: rows.map(\.words), whens: rows.map(\.when),
                                            heading: heading, targets: rows.map(\.target)))
        }
        func written(_ kind: Kind, _ heading: String, _ options: [String]) -> Group {
            Group(kind: kind, choice: .init(kind: kind == .count ? .count : .choice, options: options, whens: options.map { _ in nil }, heading: heading))
        }
        if spec.listing.style == .threads {
            pages.append([links(.item, spec.listing.title ?? spec.tagline, spec.items.map { ($0.name, nil, spec.path(.compose, item: $0.id)) })])
        }
        var seen = Set<String>()
        for id in [target?.item].compactMap(\.self) + (target?.lines ?? []).map(\.item) where seen.insert(id).inserted {
            guard let item = spec.items.first(where: { $0.id == id }) else { continue }
            var page: [Group] = []
            if let option = item.option { page.append(written(.option, option.label, option.values)) }
            if item.showing != nil, let most = item.maxQuantity { page.append(written(.count, "How many", (1...most).map(String.init))) }
            if let services = item.services {
                page.append(links(.service, item.name, services.map { ("See times", nil, spec.path(.slots, item: item.id, service: $0.id)) }))
            }
            pages.append(page)
            if let hours = item.hours, let service = item.services?.first(where: { $0.id == target?.service }) ?? item.services?.first {
                let free = calendar.times(hours, minutes: service.minutes).filter { !calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) }
                pages.append([links(.time, "", free.map { ($0.time, calendar.stated($0), spec.path(.slot, item: item.id, service: service.id, time: calendar.id($0))) })])
            }
        }
        pages.append(spec.questions.filter { $0.style == .choice }.map { written(.question, $0.label, $0.choices ?? []) })
        return pages.map { $0.filter { $0.options > 1 } }.filter { !$0.isEmpty }
    }

    @MainActor
    public static func read(_ spec: KitSpec, calendar: KitCalendar, target: KitTarget?, decided: [DecidedFact], expects: [KitExpected],
                            pairer: any Pairer) async throws -> [Read] {
        func verdict(_ choice: OutlineHandlers.Choice) async throws -> Verdict {
            let check = OfferedCheck(decided: decided, pairer: pairer, spec: spec, calendar: calendar)
            var made = Verdict(name: "unchecked", left: Array(choice.options.indices), requests: 0)
            switch try await check.check(choice) {
            case .one(let place): (made.name, made.left) = ("one", [place])
            case .several(let holding): (made.name, made.left) = ("several", holding)
            case .narrowed(let open): (made.name, made.left) = ("narrowed", open)
            case .none(let unmet): (made.name, made.left, made.unmet) = ("none", [], unmet)
            case .unchecked: break
            }
            made.requests = check.asked
            return made
        }
        let closed = decided.filter { $0.relation == .equal }.flatMap(\.values).compactMap { value -> String? in
            if case .held(.option(let words)) = value { Rule.folded(words) } else { nil }
        }
        var reads: [Read] = []
        for page in pages(spec, calendar: calendar, target: target) {
            for (place, group) in page.enumerated() {
                let others = page.indices.filter { $0 != place }.map { page[$0].choice }.filter { OfferedCheck.typed($0, spec: spec, calendar: calendar) != nil }
                let options = group.choice.options.map(Rule.folded)
                let own = closed.first { options.contains($0) }
                let alone = try await verdict(group.choice)
                var choice = group.choice
                choice.beside = others
                // With nothing else on its page the check is the same, byte for byte.
                let inView = others.isEmpty ? alone : try await verdict(choice)
                var withheld: Verdict?, withheldAlone: Verdict?
                if let own, options.count > 2, let out = options.firstIndex(of: own) {
                    choice.options.remove(at: out)
                    choice.whens.remove(at: out)
                    choice.targets.remove(at: out)
                    withheld = try await verdict(choice)
                    choice.beside = []
                    withheldAlone = others.isEmpty ? withheld : try await verdict(choice)
                }
                // A thread's link leads to its message, not its item's page, so the check reads the
                // page's words; which one is right is the site's record's to say.
                let facts = group.kind == .item ? spec.items.map { spec.offered(.item($0), calendar: calendar) }
                    : OfferedCheck.typed(group.choice, spec: spec, calendar: calendar)
                reads.append(Read(kind: group.kind, label: group.label, options: options.count, beside: others.count, right: facts.flatMap { right($0, expects) },
                                  own: own != nil, another: closed.contains { !options.contains($0) }, alone: alone, inView: inView, withheld: withheld, withheldAlone: withheldAlone))
            }
        }
        return reads
    }

    /// The places of the options whose facts every expected fact about them holds, by the rule's
    /// own comparison; for a basket's lines, one line's facts. Nil when no expected fact is about
    /// the group, so nothing says which is right.
    static func right(_ options: [[Fact]], _ expects: [KitExpected]) -> [Int]? {
        let lines = Set(expects.compactMap(\.group))
        let sets = lines.isEmpty ? [expects] : lines.sorted().map { line in expects.filter { $0.group == nil || $0.group == line } }
        var about = false
        let right = options.indices.filter { place in
            sets.contains { set in
                var held = false
                for fact in options[place] {
                    for expected in set where expected.label == fact.label {
                        guard let decided = expected.decided else { continue }
                        switch Rule.check(decided, against: fact.value) {
                        case .holds: held = true
                        case .fails, .textDiffers: about = true; return false
                        case .incomparable: continue
                        }
                    }
                }
                if held { about = true }
                return held
            }
        }
        return about ? right : nil
    }
}
