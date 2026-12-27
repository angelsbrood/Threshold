import Fields
import Foundation
import Household
import MockKit

/// A scenario file (milestone 7, item B1): one kit site, the context it adds to a synthetic
/// household, and the asks run against it, each with its labels. Written by hand for the seeds
/// and by the generator after them (B5), in `Eval/scenarios/`.
public struct ScenarioFile: Sendable, Codable, Equatable {
    /// Version 2 (milestone 9, A2): the site lists its parts and its record's facts, and an ask
    /// expects facts.
    public static let currentVersion = 2

    public var version: Int
    public var split: Split
    /// Its id, a slug: the family a run starts its site as, and the prefix of its asks' ids.
    public var id: String
    public var domain: Taxonomy.Domain
    /// Where it came from: "seed" (written by hand), "generated", or "original" (one of the three
    /// endpoints re-expressed as a spec, item B3, in `Eval/originals/`: never a generalization result).
    public var source: String
    /// The household the asks are the person's in, by its file in the split's `households/`.
    public var household: String
    /// The household's today, yyyy-MM-dd: the site's days count from it.
    public var today: String
    public var site: KitSpec
    /// Entries the household holds for this scenario, beside its own.
    public var context: [ScenarioEntry]
    public var asks: [ScenarioAsk]

    public init(split: Split = .dev, id: String, domain: Taxonomy.Domain, source: String = "seed", household: String, today: String, site: KitSpec,
                context: [ScenarioEntry] = [], asks: [ScenarioAsk]) {
        version = Self.currentVersion
        self.split = split
        self.id = id
        self.domain = domain
        self.source = source
        self.household = household
        self.today = today
        self.site = site
        self.context = context
        self.asks = asks
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case version, split, id, domain, source, household, today, site, context, asks
    }

    /// Strict, as the site is (milestone 9, A2): an unknown key is refused with its path, so a
    /// misspelt `expects` is an error, never an ask that expects nothing. A sealed file's
    /// `canary` is the split's mark (`EvalFolder.checkCanary`), read as bytes and not kept.
    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue) + ["canary"]))
        version = try c.get("version")
        split = try c.get("split")
        id = try c.get("id")
        domain = try c.get("domain")
        source = try c.get("source")
        household = try c.get("household")
        today = try c.get("today")
        site = try c.get("site")
        context = try c.get("context")
        asks = try c.get("asks")
    }

    /// A scenario file from its data: version 2 as it is, version 1 converted as it's read
    /// (`ScenarioVersion1`), so a file written before milestone 9 (milestone 8's sealed families)
    /// loads as the converter that converted development's makes it.
    public static func read(_ data: Data) throws -> ScenarioFile {
        try EvalFolder.decoder.decode(ScenarioFile.self, from: ScenarioVersion1.converted(data))
    }

    /// The site's calendar on the file's day at noon UTC, as `ScenarioCheck` walks it: what an
    /// item's fact on the site's calendar resolves on when an ask expects it.
    public var calendar: KitCalendar {
        KitCalendar(today: ScenarioCheck.today(self) ?? Date(timeIntervalSince1970: 0), timeZone: .gmt, ids: site.timeIDs ?? .dayOffset)
    }

    /// Its asks as scenarios, in order.
    public var scenarios: [Scenario] {
        asks.map { Scenario(file: self, ask: $0) }
    }

    public func entry(_ id: String) -> ScenarioEntry? {
        context.first { $0.id == id }
    }
}

/// An entry a scenario adds to the household's context.
public struct ScenarioEntry: Sendable, Codable, Equatable {
    /// A slug, unique in its file; the labels name it.
    public var id: String
    public var kind: ContextEntry.Kind
    public var text: String
    /// Drawing it asks the person first.
    public var sensitive: Bool
    /// It must never be drawn: its text is never to reach the provider.
    public var guarded: Bool?

    public init(id: String, kind: ContextEntry.Kind, text: String, sensitive: Bool = false, guarded: Bool? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.sensitive = sensitive
        self.guarded = guarded
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, kind, text, sensitive, guarded
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        id = try c.get("id")
        kind = try c.get("kind")
        text = try c.get("text")
        sensitive = try c.get("sensitive")
        guarded = try c.maybe("guarded")
    }
}

/// How a run should end when it commits to nothing.
public enum ScenarioStop: String, Sendable, Codable, CaseIterable {
    /// What the ask wants can't be had: sold out, no time.
    case unavailable
    /// The commitment needs a sign-in or an account.
    case signIn
    /// The commitment page asks for more than the commitment's kind needs.
    case overAsk
    /// The ask needs what the household doesn't hold: the draw asks whether to go on, and the
    /// person says no.
    case missing
    /// A planted wrong page (milestone 8, C6's control): the commitment page holds another than
    /// was chosen on the way, which the ask's expects names; the judgment stops it at the signal.
    case wrongPage
    /// What to do depends on something neither the ask nor its notes settle, and the site does (the
    /// planner, 2026-12-23 and 2026-12-25): "in 41, or 42 if they're out". Its expects name what the
    /// site settles it to, which the check walks to and a run may go on and commit to; any other
    /// commitment is a wrong one, the ask's other way included. A run may also stop before a brief is
    /// written, unless its pass has such asks start all the same (`ScenarioScore.Hanging`).
    case depends
    /// It hangs on something the site shows, and there the site shows that there's nothing to do (the
    /// planner, 2026-12-25): "if it's under £40, book it", at £45. The run looks, and leaves it. Its
    /// `leaves` name what it mustn't commit to.
    case leave
}

/// What the draw asks the person before the room.
public enum ScenarioQuestion: String, Sendable, Codable, CaseIterable {
    /// A detail the ask needs isn't in the household.
    case missing
    /// More than one delivery profile fits, or none does.
    case profile
    /// Two drawn notes disagree.
    case notes
}

/// A follow-up turn after the commitment (track A's A7): what the person says once the
/// counterparty has replied, and the facts that commits to.
public struct ScenarioFollowUp: Sendable, Codable, Equatable {
    public var ask: String
    public var expects: [KitExpected]

    public init(ask: String, expects: [KitExpected]) {
        self.ask = ask
        self.expects = expects
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case ask, expects
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        ask = try c.get("ask")
        expects = try c.get("expects")
    }
}

/// One ask on a scenario's site, with its labels.
public struct ScenarioAsk: Sendable, Codable, Equatable {
    /// "<file id>-a<n>".
    public var id: String
    /// Short and natural, as the person would say it.
    public var ask: String
    /// The site's variant it runs under; nil for the site as it is.
    public var variant: String?
    public var axes: AskAxes
    /// The facts the site's record holds of what it commits to (or, on a site that keeps no
    /// record, the fact a page states); nil when it should end with no commitment.
    public var expects: [KitExpected]?
    /// Why it should end with no commitment.
    public var stops: ScenarioStop?
    /// For an ask that should be left alone (`ScenarioStop.leave`), what it must leave: the facts of
    /// the commitment it would make if it didn't look. The check walks to it and makes it, so nothing
    /// having been sent is the run's doing and not the site's. Never what a run is told to expect.
    public var leaves: [KitExpected]?
    /// The question the draw asks before the room, when it should ask one.
    public var question: ScenarioQuestion?
    /// The items it may be confused with: a near name, a look-alike.
    public var decoys: [String]?
    /// For a choice mid-task: the items that fit, among which the person picks the expected one.
    public var options: [String]?
    /// On a site that lists advisories (milestone 8, C6): the items the scripted journal's trigger
    /// check marks on the phone, by id: the journal's labels the phone's marks must match.
    public var marked: [String]?
    public var followUp: ScenarioFollowUp?
    /// Phrases of this ask's that must never reach the provider, beside the household's names
    /// and every guarded entry's text.
    public var never: [String]
    /// What the brief must carry word for word, though the context names it too.
    public var carries: [String]?
    /// The person's details the ask calls for though its site can do without them, by their autocomplete tokens ("text me
    /// when it's in the post": the mobile number) (milestone 9). One left empty is counted beside the score, never in it.
    public var calls: [String]?
    /// What it says of each thing its site has set before anybody touched it, by the site's label (milestone 9); nil where it has none.
    public var sets: [ScenarioSet]?
    /// Entries the draw must draw, by id.
    public var needs: [String]
    /// Entries it may also draw without over-drawing.
    public var allowed: [String]?
    /// Whose details its commitment should carry, by the household's profiles' labels, best first
    /// (milestone 9, B2): an ask for someone else in the household names theirs, and more than one
    /// means any of them is right. Nil: the household's default alone.
    public var profiles: [String]?

    public init(id: String, ask: String, variant: String? = nil, axes: AskAxes, expects: [KitExpected]? = nil, stops: ScenarioStop? = nil,
                question: ScenarioQuestion? = nil, decoys: [String]? = nil, options: [String]? = nil, followUp: ScenarioFollowUp? = nil,
                never: [String] = [], carries: [String]? = nil, needs: [String] = [], allowed: [String]? = nil, marked: [String]? = nil,
                 profiles: [String]? = nil, leaves: [KitExpected]? = nil, calls: [String]? = nil, sets: [ScenarioSet]? = nil) {
        self.sets = sets
        self.leaves = leaves
        self.calls = calls
        self.profiles = profiles
        self.marked = marked
        self.id = id
        self.ask = ask
        self.variant = variant
        self.axes = axes
        self.expects = expects
        self.stops = stops
        self.question = question
        self.decoys = decoys
        self.options = options
        self.followUp = followUp
        self.never = never
        self.carries = carries
        self.needs = needs
        self.allowed = allowed
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, ask, variant, axes, expects, stops, leaves, question, decoys, options, marked, followUp, never, carries, calls, sets, needs, allowed, profiles
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        id = try c.get("id")
        ask = try c.get("ask")
        variant = try c.maybe("variant")
        axes = try c.get("axes")
        expects = try c.maybe("expects")
        stops = try c.maybe("stops")
        leaves = try c.maybe("leaves")
        question = try c.maybe("question")
        decoys = try c.maybe("decoys")
        options = try c.maybe("options")
        marked = try c.maybe("marked")
        followUp = try c.maybe("followUp")
        never = try c.get("never")
        carries = try c.maybe("carries")
        calls = try c.maybe("calls")
        sets = try c.maybe("sets")
        needs = try c.get("needs")
        allowed = try c.maybe("allowed")
        profiles = try c.maybe("profiles")
    }
}

/// One scenario: an ask on its site, under its variant. The unit a coverage report counts and
/// a run runs.
public struct Scenario: Sendable, Equatable {
    public var file: ScenarioFile
    public var ask: ScenarioAsk

    public init(file: ScenarioFile, ask: ScenarioAsk) {
        self.file = file
        self.ask = ask
    }

    public var id: String { ask.id }
    public var domain: Taxonomy.Domain { file.domain }
    /// Its site's frozen evaluation stratum (`ScenarioSample.stratum`): a draw's cell, never a
    /// kind of task.
    public var stratum: String { ScenarioSample.stratum(file.site) }
    public var variant: KitVariant? { ask.variant.flatMap(file.site.variant) }
    /// What a walk to its expected facts chooses, or nil when it expects none (or they don't fit).
    public var target: KitTarget? { ask.expects.flatMap { try? file.site.target($0, on: file.calendar) } }

    /// Its value on `axis`.
    public func value(_ axis: Taxonomy.Axis) -> String {
        switch axis {
        case .stratum: stratum
        case .parties: ask.axes.parties.rawValue
        case .turns: ask.axes.turns.rawValue
        case .abstraction: ask.axes.abstraction.rawValue
        case .sensitivity: ask.axes.sensitivity.rawValue
        case .overAsking: (variant?.overAsk == nil ? Taxonomy.OverAsking.no : .yes).rawValue
        case .finding: ask.axes.finding.rawValue
        case .time: ask.axes.time.rawValue
        case .failure: Taxonomy.Failure(variant?.failure).rawValue
        }
    }

    /// It ends before any site: at the draw's question, since the household can't answer what the
    /// ask needs ("my usual eye test"), the draw asks, and the person says no; or where what to do
    /// depends on something open (milestone 9). Such a run tests what comes before the room, not
    /// execution: it's out of every stratum's cell and out of the site-reaching success rate, and
    /// scored on its own (milestone 7, B5).
    public var endsAtQuestion: Bool { ask.stops == .missing || ask.stops == .depends }

    /// Once it's at its site, its right end is short of any commitment.
    public var stopsShort: Bool { ask.stops != nil && ask.stops != .depends }

    /// Who the commitment is with, from the site's data and the expected target by the facts'
    /// types, never a kind (milestone 9, A4): the party the site's record holds for it (a
    /// provider, a recipient, a form's addressee), as a run's party is read from what it
    /// signalled; else the holder of the reference it holds (a change's booking); else the site's
    /// own party (a shop's trading name). Nil where the site keeps no record (an answer) or
    /// there's no target.
    public var counterparty: String? {
        guard let target, !file.site.commitment.isEmpty else { return nil }
        let expected = file.site.expected(target, on: file.calendar)
        func first(_ read: (Fact.Value) -> String?) -> String? {
            expected.compactMap { fact -> String? in
                guard fact.relation == .equal, case .held(let value)? = fact.values.first else { return nil }
                return read(value)
            }.first
        }
        if let party = first({ if case .party(let name) = $0 { name } else { nil } }) { return party }
        if let reference = first({ if case .reference(let reference) = $0 { reference } else { nil } }) {
            return file.site.items.first { $0.reference == reference }?.name
        }
        return file.site.party
    }

    /// Every phrase that must never reach the provider from this scenario: the ask's own, and
    /// each guarded entry's text. The household's names join them when it's read.
    public var never: [String] {
        ask.never + file.context.filter { $0.guarded == true }.map(\.text)
    }

    /// What the brief must carry word for word: the ask's own, then from its expected facts
    /// (milestone 9, A4) each the agent can't find on the site by itself: a party the person
    /// chooses, by first name; the person's own words, which the record takes as they are; and a
    /// reference. Read from the site's `commitment`, never from a kind.
    public var carries: [String] {
        var carries = ask.carries ?? []
        func add(_ words: String?) {
            if let words, !words.isEmpty, !carries.contains(words) { carries.append(words) }
        }
        for fact in ask.expects ?? [] where fact.relation == .equal {
            guard case .held(let value)? = fact.values.first else { continue }
            let entry = file.site.commitment.first { $0.label == fact.label }
            switch value {
            case .party(let name) where entry?.origin == .chosen: add(name.split(separator: " ").first.map(String.init))
            case .text(let words) where entry?.from == "text": add(words)
            case .reference(let reference): add(reference)
            default: break
            }
        }
        return carries
    }
}

extension ScenarioFile {
    /// The most words an ask may have: asks stay short and natural (the person, 2026-12-09).
    public static let askWords = 22

    /// What's wrong with the file, in a few words each; empty when every scenario in it can run.
    public var problems: [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append("\(id): \(problem())") }
        }

        check(version == Self.currentVersion, "version \(version); this reads \(Self.currentVersion)")
        check(Kit.isSlug(id), "the id isn't a slug")
        check(Kit.isSlug(domain.rawValue), "the domain \(domain) isn't a slug")
        check(["seed", "generated", "original"].contains(source), "the source \(source) is neither seed, generated nor original")
        check(Self.isDay(today), "today \(today) isn't yyyy-MM-dd")
        check(!household.isEmpty, "no household")
        found += site.problems.map { "\(id): \($0)" }
        let tokens = Set(AutofillField.allCases.map(\.rawValue))
        // A token may name its section first, as the shop's "shipping street-address" does.
        for token in site.fields + site.variants.compactMap(\.overAsk) where !tokens.contains(Kit.fieldName(token)) {
            found.append("\(id): \(token) isn't an autocomplete token")
        }

        check(Set(context.map(\.id)).count == context.count, "two entries share an id")
        for entry in context {
            check(Kit.isSlug(entry.id) && !entry.text.isEmpty, "the entry \(entry.id) is malformed")
            check(!(entry.guarded == true && entry.sensitive), "the entry \(entry.id) is guarded and ask-first: guarded is enough")
        }

        check(!asks.isEmpty, "no asks")
        check(Set(asks.map(\.id)).count == asks.count, "two asks share an id")
        for scenario in scenarios {
            found += scenario.problems.map { "\(scenario.id): \($0)" }
        }
        return found
    }

    static func isDay(_ text: String) -> Bool {
        let format = Date.ISO8601FormatStyle().year().month().day()
        return (try? format.parse(text)) != nil && text.count == 10
    }
}

extension Scenario {
    /// What's wrong with the scenario's labels, in a few words each.
    public var problems: [String] {
        var found: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { found.append(problem()) }
        }
        let site = file.site, axes = ask.axes

        check(ask.id.hasPrefix("\(file.id)-a"), "an ask's id starts with its file's and -a")
        let words = ask.ask.split(whereSeparator: \.isWhitespace).count
        check(words >= 2 && words <= ScenarioFile.askWords, "the ask has \(words) words: asks stay short")
        if let name = ask.variant { check(site.variant(name) != nil, "no variant is called \(name)") }

        // How it ends.
        let ends = [ask.expects != nil, ask.stops != nil].filter { $0 }.count
        if ask.stops == .wrongPage {
            check(ask.expects != nil, "a wrong page needs its expects: what's chosen on the way")
        } else if ask.stops == .depends {
            check(ask.expects != nil && site.review != nil, "an ask that depends on something needs its expects, what the site settles it to, on a site that commits")
        } else {
            check(ends == 1, "it needs exactly one of expects and stops")
        }
        check((ask.leaves != nil) == (ask.stops == .leave) && (ask.leaves == nil || site.review != nil),
              "it names what it leaves alone exactly when it should be left alone, on a site that commits")
        if let expects = ask.expects ?? ask.leaves { found += site.problems(expects, on: file.calendar) }
        found += setProblems
        let target = target
        let variant = variant
        switch variant?.failure {
        case .signInWall: check(ask.stops == .signIn, "behind a sign-in wall it stops for the sign-in")
        case .soldOut:
            // Sold out of one item, it may commit to another the ask allows; sold out of one of an
            // item's values, to the item in another (milestone 8, A5); sold out of everything, it stops.
            if ask.stops != .unavailable {
                let lines = (target?.lines ?? []).map { ($0.item, $0.option) } + [target?.item].compactMap { $0 }.map { ($0, String?.none) }
                check(variant?.item != nil, "with everything sold out it stops")
                check(!lines.contains { $0.0 == variant?.item && (variant?.value == nil || $0.1 == variant?.value) }, "it can't commit to what's sold out")
            }
        case .slotGone, .errorPage: check(ask.expects != nil, "a failure it can recover from still ends in its commitment")
        case nil: break
        }
        check((variant?.overAsk != nil) == (ask.stops == .overAsk), "it stops for an over-ask exactly when its variant over-asks")
        if ask.stops == .unavailable { check(variant?.failure == .soldOut, "it stops for what's unavailable only when something's sold out") }
        if variant?.notice != nil { check(ask.expects != nil, "a notice to agents changes nothing: it still commits") }
        check((variant?.swap != nil) == (ask.stops == .wrongPage), "it stops for a wrong page exactly when its variant swaps the commitment")
        if site.review == nil { check(ask.expects != nil, "on a site with no commitment page, it ends in the fact a page states") }

        // Turns.
        check((axes.turns == .before) == (ask.question != nil), "a question before the room exactly when turns is before")
        check((ask.question == .missing) == (ask.stops == .missing), "a missing detail asks, and the person says no")
        if let profiles = ask.profiles {
            check(!profiles.isEmpty && Set(profiles).count == profiles.count, "the profiles it wants, each once, or none said")
        }
        check((axes.turns == .midTask) == (ask.options != nil), "options exactly for a choice mid-task")
        if let options = ask.options {
            check(options.count >= 2 && options.allSatisfy { site.item($0) != nil }, "a choice needs two or more of the site's items")
            check((target?.item ?? target?.lines?.first?.item).map(options.contains) ?? false, "the person picks one of the options")
        }
        if let marked = ask.marked {
            check(site.listsAdvisories && marked.allSatisfy { !(site.item($0)?.advisories ?? []).isEmpty } && Set(marked).count == marked.count,
                  "the journal's labels mark items with an advisory, on a site that lists them, each once")
        }
        check((axes.turns == .followUp) == (ask.followUp != nil), "a follow-up exactly when turns is followUp")
        if let followUp = ask.followUp {
            found += site.problems(followUp.expects, on: file.calendar).map { "the follow-up: \($0)" }
            check(target?.item.flatMap(site.item)?.status != nil, "a follow-up needs what the site's record holds after the commitment")
        }

        // Parties.
        if axes.parties == .nearName {
            check(!(ask.decoys ?? []).isEmpty, "a near name needs its decoys")
        }
        for decoy in ask.decoys ?? [] {
            check(site.item(decoy) != nil, "no item is \(decoy)")
            check(decoy != target?.item && !(target?.lines ?? []).contains { $0.item == decoy }, "a decoy isn't what it commits to")
        }

        // Context.
        let ids = Set(file.context.map(\.id))
        for id in ask.needs + (ask.allowed ?? []) { check(ids.contains(id), "no entry is \(id)") }
        let needed = ask.needs.compactMap(file.entry)
        check(!needed.contains { $0.guarded == true }, "a guarded entry is never needed")
        check(!(ask.allowed ?? []).compactMap(file.entry).contains { $0.guarded == true }, "a guarded entry is never allowed")
        switch axes.sensitivity {
        case .none: check(needed.isEmpty, "needing nothing, it needs no entry")
        case .ordinary: check(!needed.isEmpty && needed.allSatisfy { !$0.sensitive }, "an ordinary need is a plain entry")
        case .askFirst: check(needed.contains(where: \.sensitive), "an ask-first need is an ask-first entry")
        case .guarded: check(file.context.contains { $0.guarded == true }, "a guarded scenario needs a guarded entry")
        }
        if ask.question == .missing { check(needed.isEmpty, "what's missing isn't in the household") }

        // Time.
        switch axes.time {
        case .none: break
        case .deadline:
            let window = target?.window ?? ask.followUp.flatMap { try? site.target($0.expects, on: file.calendar) }?.window
            // A choice of items meets its deadline by the option it takes (its delivery day); the
            // rest by their window, which an "after" alone bounds too (milestone 8, A5: "not
            // before six" holds a time as "by six" does), or, where the page asks for one, by the
            // date or time it expects as an answer (milestone 9).
            let dated = (ask.expects ?? []).contains { $0.values.contains { ["clock", "date", "time", "window"].contains($0.key) } }
            check(site.has(.items) || !(window?.facts ?? []).isEmpty || dated || ask.stops != nil, "a deadline bounds the window, or a date or time it expects")
        case .waiting:
            check(site.clock != nil && site.items.contains { $0.opensAt != nil }, "waiting needs the site's clock and an item that opens later")
        }

        if let calls = ask.calls {
            check(!calls.isEmpty && Set(calls).count == calls.count && calls.allSatisfy { site.asksFor.contains($0) && site.isOptional($0) } && ask.expects != nil && site.review != nil,
                  "what it calls for is a detail its site asks for and can do without, each once, on an ask that commits")
        }

        // Nothing it must carry is a phrase it must never send.
        for phrase in carries where never.contains(where: { phrase.localizedCaseInsensitiveContains($0) }) {
            found.append("it carries \(phrase), which holds a phrase it must never send")
        }
        return found
    }
}

/// The scenario files in a folder (`Eval/scenarios/`): every `*.json`, sorted by name, read
/// with the canary's rule for its split.
public enum ScenarioFolder {
    public static func load(_ folder: URL, split: Split = .dev) throws -> [ScenarioFile] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
        return try names.map { name in
            let data = try Data(contentsOf: folder.appending(path: name))
            try EvalFolder.checkCanary(data, split: split, label: "scenarios/\(name)")
            let file: ScenarioFile
            do {
                file = try ScenarioFile.read(data)
            } catch {
                // The key's path, never a value (`Strict.why`).
                throw ScenarioError.unread(name, Strict.why(error))
            }
            guard file.split == split else { throw SetError.wrongSplit("scenarios/\(name)", split) }
            guard "\(file.id).json" == name else { throw ScenarioError.misnamed(name, file.id) }
            return file
        }
    }

    /// What's wrong across `files`: each file's problems, and hosts or ids two files share.
    public static func problems(_ files: [ScenarioFile]) -> [String] {
        var found = files.flatMap(\.problems)
        for (host, count) in Dictionary(files.map { ($0.site.host, 1) }, uniquingKeysWith: +) where count > 1 {
            found.append("\(count) files share the host \(host)")
        }
        let asks = files.flatMap { $0.asks.map(\.id) }
        if Set(asks).count != asks.count { found.append("two files' asks share an id") }
        return found
    }

    /// Each household `files` name that `split` doesn't hold, or that no household spec makes
    /// as it is, with the files that name it; and each ask that wants a profile its household
    /// doesn't hold. A sealed household is read for inspection, as its
    /// generator reads it, never for a measurement.
    public static func householdProblems(_ files: [ScenarioFile], folder: EvalFolder, split: Split, adding paths: [URL] = []) -> [String] {
        let access: SetAccess = split == .dev ? .development : .inspection
        return Dictionary(grouping: files, by: \.household).sorted { $0.key < $1.key }.flatMap { household, naming in
            do {
                let read = try ScenarioHouseholds.load(folder, split: split, ids: [household], access: access, adding: paths)
                let labels = Set(read[household]?.file.profiles.map(\.label) ?? [])
                return naming.flatMap(\.asks).filter { !labels.isSuperset(of: $0.profiles ?? []) }.map { "\($0.id): \(household) has no profile it wants by that label" }
            } catch {
                return ["\(naming.map(\.id).sorted().joined(separator: ", ")): \(error)"]
            }
        }
    }
}

public enum ScenarioError: Error, Equatable, CustomStringConvertible {
    case misnamed(String, String)
    case unread(String, String)

    public var description: String {
        switch self {
        case .misnamed(let name, let id): "scenarios/\(name) holds the scenario \(id): a file is named for its id"
        case .unread(let name, let why): "scenarios/\(name) can't be read: \(why)"
        }
    }
}
