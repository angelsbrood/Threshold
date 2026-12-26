import Facts
import Foundation
import Local
import MockKit

extension KitSpec {
    /// Whoever its record can be with, when that's a choice among its items: their names under the
    /// record's own label ("Where"), each held as the record holds it. Nil when the record is with the
    /// site itself, with its one item, or with nobody. A new site's names and label are its own data.
    public var who: SiteChoice? {
        guard items.count > 1, let label = commitment.first(where: { $0.held == .party && $0.from == "item.name" })?.label else { return nil }
        return SiteChoice(label: label, options: items.map(\.name), values: items.map { .party($0.name) })
    }
}

/// How a run learned who an ask means that says it only by what they are to the person: for its
/// record and report, the site's label and counts, never a name.
public struct WhoAsked: Sendable, Equatable, Codable {
    public enum How: String, Sendable, Codable, CaseIterable {
        /// The ask's own words are one of the site's names after all.
        case said
        /// A note gives one of the site's names, whole, and no note gives another.
        case noted
        /// The person tapped one on the phone.
        case person
        /// Nobody was asked: no phone, or names it can't show. The approval's mark says so.
        case unasked
    }

    public var label: String
    public var listed: Int
    public var how: How
    /// The note whose name was marked on the phone, and whether the person tapped that one.
    public var marked: UUID?
    public var tookTheMark = false
    /// The local layer's requests it took: the read that marks a row, and the pairing of what the
    /// answer replaces. The wire's log is held to them (row 14).
    public var requests = 0
}

/// The question itself (milestone 9, B2; the planner, 2026-12-22 and 23): "my dentist" on a site
/// that lists several is asked of the person before the brief is written, with the site's own names
/// as the rows and, where a note points to one, that row marked. Everything after reads their answer
/// as decided: the brief carries it, and the rule at the signal meets it by code or stops.
struct WhoQuestion {
    var spec: KitSpec
    /// The notes read to mark a row (`Draw.naming`).
    var notes: [HomeNotes.Note] = []
    /// The phone; nil when there's none to ask.
    var chooser: (any Chooser)?
    /// Whether a question nobody answers in its time leaves it open, as with no phone (`no-early-stop`).
    var goesOn = false

    /// What was learned, and the item the person tapped, if they were asked.
    struct Settled {
        var asked: WhoAsked
        var item: KitItem?

        /// Their answer as a decided fact, with a source of its own.
        var fact: DecidedFact? { item.map { DecidedFact(asked.label, .equal, [.party($0.name)], source: .person) } }
    }

    /// Nil on a site with nobody to choose among. Throws `NoAnswer` when the person stops.
    @MainActor
    func settle(_ task: String, decided: [DecidedFact], reader: any OptionChooser) async throws -> Settled? {
        guard let choice = spec.who else { return nil }
        func settled(_ how: WhoAsked.How, _ requests: Int = 0) -> Settled { Settled(asked: WhoAsked(label: choice.label, listed: choice.options.count, how: how, requests: requests)) }
        func names(_ from: (DecidedFact.Source) -> Bool) -> Set<Int> {
            Set(decided.filter { $0.relation == .equal && from($0.source) }.flatMap { SiteChoices.options(of: choice, namedBy: $0, among: [choice]) })
        }
        if names({ $0 == .ask }).count == 1 { return settled(.said) }
        if names(\.isANote).count == 1 { return settled(.noted) }
        guard let chooser else { return settled(.unasked) }
        let mark = try await SiteChoices.mark(choice, ask: task, notes: notes, chooser: reader), read = notes.isEmpty ? 0 : 1
        let open = OpenChoice(label: choice.label, options: choice.options, marks: mark.map { [OpenChoice.Mark(option: $0.option, entry: $0.entry)] } ?? [])
        guard let answers = try await OpenChoice.ask([open], chooser: chooser, task: task, spec: spec, goesOn: goesOn) else { throw NoAnswer() }
        guard let place = answers.first?.option, spec.items.indices.contains(place) else { return settled(.unasked, read) }
        return Settled(asked: WhoAsked(label: choice.label, listed: choice.options.count, how: .person, marked: mark?.entry, tookTheMark: mark?.option == place, requests: read), item: spec.items[place])
    }

    /// `decided` without what the answer replaces: any fact that gives one of the site's names, and
    /// every party, the ask's words for them ("my dentist") or a note's name the site doesn't list,
    /// that pairs with who the record is with, by the rule's own pairing. Another person ("for Mia")
    /// pairs with nobody there and stays.
    static func without(_ answer: DecidedFact, _ decided: [DecidedFact], of choice: SiteChoice, pairer: any Pairer) async throws -> [DecidedFact] {
        let kept = decided.filter { SiteChoices.options(of: choice, namedBy: $0, among: [choice]).isEmpty }
        let parties = kept.indices.filter { place in
            kept[place].relation == .equal && kept[place].values.allSatisfy { if case .held(.party) = $0 { true } else { false } }
        }
        guard !parties.isEmpty, case .held(let value)? = answer.values.first else { return kept }
        let rows = try await pairer.pair(parties.map { kept[$0] }, held: [Fact(answer.label, value, origin: .site)])
        let theirs = Set(parties.enumerated().filter { at, _ in (rows.indices.contains(at) ? rows[at].first : nil) ?? 0 > RuleCheck.pairLine }.map(\.element))
        return kept.indices.filter { !theirs.contains($0) }.map { kept[$0] }
    }
}

extension RunBrief {
    /// What was learned of who it's with, for the run's report: the site's label and counts alone.
    var whoSaid: String? {
        guard let who else { return nil }
        let how = switch who.how {
        case .said: "the ask's own words are one of them"
        case .noted: "a note gives one of them, and nobody was asked"
        case .person: "the person tapped one on the phone" + (who.marked == nil ? ", with none marked" : who.tookTheMark ? ", the one a note points to" : ", not the one a note points to")
        case .unasked: "nobody was asked"
        }
        return "who it's with, which the ask says only by a role: \"\(who.label)\", one of \(who.listed) the site lists; \(how)"
    }
}
