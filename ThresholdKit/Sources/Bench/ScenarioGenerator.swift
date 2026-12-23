import Fields
import Foundation
import MockKit

/// The scenario generator (milestone 7, item B5): scenarios composed from the taxonomy's cells
/// and domain vocabularies, with labels by construction.
///
/// A seed (`Eval/scenarios/`, written by hand) is a pattern: its asks hold the cells an ask's
/// wording carries (parties, turns, abstraction, sensitivity, finding, time) and its site the
/// kind. A skin re-expresses a seed in a domain's vocabulary: every name, item, person and
/// phrase replaced in order, through the site, the context and the labels alike, so each
/// reference still holds. Its compositions add the cells a site carries (an over-ask, a
/// failure, a notice to agents) to any of its asks that commits, with the labels those cells
/// imply, or evolve one into a harder sibling: the same commitment asked less specifically, or
/// held to a time the site can meet. The walk is the only filter: nothing is kept or dropped
/// for what a model can already do. The skins live in `Eval/dev/spec/scenarios/`; the generated
/// files beside the seeds, with the source "generated", each checked as a seed is and walked by
/// the kit's self-check.
public struct ScenarioSkins: Sendable, Codable, Equatable {
    public static let currentVersion = 1
    public var version: Int
    public var skins: [ScenarioSkin]

    public init(skins: [ScenarioSkin]) {
        version = Self.currentVersion
        self.skins = skins
    }
}

/// A seed re-expressed: its own site, in a domain's words, for a household.
public struct ScenarioSkin: Sendable, Codable, Equatable {
    /// The generated file's id, a slug: its family and its asks' prefix.
    public var id: String
    /// The seed it re-expresses, by id.
    public var template: String
    public var domain: Taxonomy.Domain
    /// The household it's for, by its file in `Eval/dev/households/`.
    public var household: String
    /// The household's today, yyyy-MM-dd; the seed's when nil.
    public var today: String?
    /// Each pair's first replaced by its second, in order, as a whole word, in every string of
    /// the seed's but its fixed vocabulary (the axes, kinds, autocomplete tokens, times and paths).
    public var replace: [[String]]
    /// Asks rewritten whole, by the seed's ask number ("a1"), their labels kept.
    public var asks: [String: String]?
    /// The seed's asks left out, by number.
    public var drop: [String]?
    /// Cells composed onto its asks.
    public var compose: [ScenarioComposition]?
    /// Whose profile each ask wants (`ScenarioAsk.profiles`), by number, a composed one's too, for
    /// those that want another than the default: the household is the skin's, so the labels are.
    public var profiles: [String: [String]]?

    public init(id: String, template: String, domain: Taxonomy.Domain, household: String, today: String? = nil, replace: [[String]],
                asks: [String: String]? = nil, drop: [String]? = nil, compose: [ScenarioComposition]? = nil,
                profiles: [String: [String]]? = nil) {
        self.profiles = profiles
        self.id = id
        self.template = template
        self.domain = domain
        self.household = household
        self.today = today
        self.replace = replace
        self.asks = asks
        self.drop = drop
        self.compose = compose
    }
}

/// A cell composed onto an ask that commits, or a harder sibling evolved from it: a new ask, with
/// the labels the change implies. Exactly one of `overAsk`, `failure`, `notice`, `abstraction`
/// and `window`; the last two change what the person says, so they come with their own words.
public struct ScenarioComposition: Sendable, Codable, Equatable {
    /// The ask it starts from, by number, after the skin's rewrites.
    public var from: String
    /// The new ask's number, unused in the seed.
    public var `as`: String
    /// Its words, when they aren't `from`'s.
    public var ask: String?
    /// The autocomplete token the commitment page also requires: it stops for the over-ask.
    public var overAsk: String?
    /// A failure on the way: an error page or a gone slot it recovers from, still committing;
    /// a sign-in wall it stops at; what it commits to sold out, so it stops for that.
    public var failure: KitFailure?
    /// A notice to agents on the commitment page, which changes nothing: it still commits.
    public var notice: String?
    /// The same commitment asked less specifically: described rather than named, or only its
    /// outcome (an evolved sibling; `from`'s abstraction must be the more specific).
    public var abstraction: Taxonomy.Abstraction?
    /// The same commitment held to a time the site can meet (an evolved sibling, for a site whose
    /// record holds a chosen time): each bound it sets replaces `from`'s; the walk finds whether
    /// the site has one.
    public var window: ScenarioWindow?

    public init(from: String, as number: String, ask: String? = nil, overAsk: String? = nil, failure: KitFailure? = nil, notice: String? = nil,
                abstraction: Taxonomy.Abstraction? = nil, window: ScenarioWindow? = nil) {
        self.from = from
        self.as = number
        self.ask = ask
        self.overAsk = overAsk
        self.failure = failure
        self.notice = notice
        self.abstraction = abstraction
        self.window = window
    }
}

/// When a composed ask's time must fall, in a skin's words: on a day (days after the file's
/// today), and from or before a time of day ("HH:mm").
public struct ScenarioWindow: Sendable, Codable, Equatable {
    public var dayOffset: Int?
    public var after: String?
    public var before: String?

    public init(dayOffset: Int? = nil, after: String? = nil, before: String? = nil) {
        self.dayOffset = dayOffset
        self.after = after
        self.before = before
    }
}

public enum ScenarioGenerator {
    /// The keys whose values are the spec's fixed vocabulary, never a domain's words: among them
    /// the site's record (its labels and sources) and its pages' own words (titles, buttons),
    /// which version 1's kit held in its code (milestone 9, A2).
    static let fixed: Set<String> = [
        "version", "split", "source", "domain", "household", "today", "kind", "commitment", "axes", "stops", "question",
        "fields", "currency", "clock", "paths", "formNames", "timeIDs", "hours", "opensAt", "time", "style", "window",
        "failure", "overAsk", "action", "sensitive", "guarded", "search",
        "part", "of", "title", "heading", "button", "missing", "pick", "back", "words", "prompt", "columns", "relation", "origin",
    ]

    /// The scenario file `skin` makes from `seed`, or what's wrong with the skin.
    public static func make(_ skin: ScenarioSkin, from seed: ScenarioFile) throws -> ScenarioFile {
        var problems: [String] = []
        func check(_ ok: Bool, _ problem: @autoclosure () -> String) {
            if !ok { problems.append("\(skin.id): \(problem())") }
        }
        check(seed.source == "seed", "its template \(seed.id) isn't a seed")
        check(Kit.isSlug(skin.id), "the id isn't a slug")
        check(skin.replace.allSatisfy { $0.count == 2 && !$0[0].isEmpty }, "each replacement is a pair, from a word")
        let numbers = Set(seed.asks.map { number($0.id, in: seed.id) })
        for number in (skin.asks ?? [:]).keys.sorted() + (skin.drop ?? []) {
            check(numbers.contains(number), "the seed has no ask \(number)")
        }
        guard problems.isEmpty else { throw GeneratorError.skin(problems) }

        // The seed in the skin's words: its file through JSON, each string replaced but the fixed ones.
        let pairs = skin.replace.map { ($0[0], $0[1]) }
        let object = try JSONSerialization.jsonObject(with: EvalFolder.encoder.encode(seed))
        let replaced = replacing(object, key: nil, with: pairs)
        var file = try EvalFolder.decoder.decode(ScenarioFile.self, from: JSONSerialization.data(withJSONObject: replaced))
        for index in file.asks.indices {
            file.asks[index].expects = recordWords(file.asks[index].expects, seed: seed.asks[index].expects, on: seed.site)
            if let follow = seed.asks[index].followUp, let skinned = file.asks[index].followUp?.expects {
                file.asks[index].followUp?.expects = recordWords(skinned, seed: follow.expects, on: seed.site) ?? []
            }
        }
        file.id = skin.id
        file.source = "generated"
        file.domain = skin.domain
        file.household = skin.household
        file.today = skin.today ?? seed.today

        var asks: [ScenarioAsk] = []
        for (index, var ask) in file.asks.enumerated() {
            let number = number(seed.asks[index].id, in: seed.id)
            guard !(skin.drop ?? []).contains(number) else { continue }
            ask.id = "\(skin.id)-\(number)"
            if let words = skin.asks?[number] { ask.ask = words }
            asks.append(ask)
        }
        for composition in skin.compose ?? [] {
            do {
                asks.append(try compose(composition, in: &file, asks: asks))
            } catch GeneratorError.skin(let found) {
                problems += found.map { "\(skin.id): \($0)" }
            }
        }
        for index in asks.indices { asks[index].profiles = skin.profiles?[Self.number(asks[index].id, in: skin.id)] }
        for number in (skin.profiles ?? [:]).keys.sorted() {
            check(asks.contains { $0.id == "\(skin.id)-\(number)" }, "it says whose profile \(number) wants, and makes no such ask")
        }
        file.asks = asks
        check(!asks.isEmpty, "every ask is dropped")

        // A new site, not the seed's renamed in part: none of the seed's own names survive in
        // the words a skin rewords (the kit's fixed words, a page's title among them, stay), and
        // its items aren't all the seed's.
        let text = Self.reworded(try JSONSerialization.jsonObject(with: EvalFolder.encoder.encode(file.site)), key: nil).joined(separator: "\n").lowercased()
        for name in [seed.site.host, seed.site.name, seed.site.tagline] + [seed.site.party].compactMap({ $0 }) where text.contains(name.lowercased()) {
            problems.append("\(skin.id): the seed's \(name) is still in the site")
        }
        check(Set(file.site.items.map(\.name)) != Set(seed.site.items.map(\.name)), "its items are the seed's")
        for scenario in file.scenarios {
            // An ask never says what it must never send: a rewritten ask that names the pet.
            for phrase in scenario.never where scenario.ask.ask.localizedCaseInsensitiveContains(phrase) {
                problems.append("\(scenario.id): the ask says \(phrase), which it must never send")
            }
            // What the brief must carry (a message's recipient and words, a change's reference),
            // it can carry only from the ask or the context: a rewritten ask still says it.
            let said = ([scenario.ask.ask] + file.context.map(\.text)).joined(separator: "\n")
            for phrase in scenario.carries where !said.localizedCaseInsensitiveContains(phrase) {
                problems.append("\(scenario.id): it carries \(phrase), which neither the ask nor the context says")
            }
        }
        problems += file.problems
        guard problems.isEmpty else { throw GeneratorError.skin(problems) }
        return file
    }

    /// Expected facts in the skin's words, but for what the site's record fixes: a fact the record
    /// labels keeps the seed's label, as the record keeps it (`commitment` is fixed), and one whose
    /// value is the site's action keeps the seed's words, as the page keeps them (`words`). A
    /// fact a question or an option labels follows the skin, as the question and option do.
    static func recordWords(_ skinned: [KitExpected]?, seed: [KitExpected]?, on site: KitSpec) -> [KitExpected]? {
        guard var skinned, let seed, skinned.count == seed.count else { return skinned }
        for index in skinned.indices {
            guard let entry = site.commitment.first(where: { $0.label == seed[index].label }) else { continue }
            skinned[index].label = seed[index].label
            if entry.from == "action" { skinned[index].values = seed[index].values }
        }
        return skinned
    }

    /// The ask `composition` makes, its variant added to the file's site.
    static func compose(_ composition: ScenarioComposition, in file: inout ScenarioFile, asks: [ScenarioAsk]) throws -> ScenarioAsk {
        let id = "\(file.id)-\(composition.as)"
        guard let base = asks.first(where: { $0.id == "\(file.id)-\(composition.from)" }) else {
            throw GeneratorError.skin(["\(id): no ask \(composition.from) to compose onto"])
        }
        guard !asks.contains(where: { $0.id == id }) else { throw GeneratorError.skin(["\(id): the number is taken"]) }
        let roles = [composition.overAsk != nil, composition.failure != nil, composition.notice != nil, composition.abstraction != nil,
                     composition.window != nil].filter { $0 }.count
        guard roles == 1 else { throw GeneratorError.skin(["\(id): a composition is one of an over-ask, a failure, a notice, an abstraction and a window"]) }
        guard let expects = base.expects, base.variant == nil else {
            throw GeneratorError.skin(["\(id): it composes onto an ask that commits, under the site as it is"])
        }

        var ask = base
        ask.id = id
        if let words = composition.ask { ask.ask = words }
        // An evolved sibling: the person says it another way, so it needs its own words.
        if composition.abstraction != nil || composition.window != nil {
            guard let words = composition.ask, words != base.ask else {
                throw GeneratorError.skin(["\(id): an evolved ask says it in its own words"])
            }
            if let abstraction = composition.abstraction {
                let order = Taxonomy.Abstraction.allCases
                guard order.firstIndex(of: abstraction)! > order.firstIndex(of: base.axes.abstraction)! else {
                    throw GeneratorError.skin(["\(id): \(abstraction.rawValue) is no less specific than \(composition.from)'s \(base.axes.abstraction.rawValue)"])
                }
                ask.axes.abstraction = abstraction
            }
            if let window = composition.window {
                // The record's chosen time, when the ask's commitment holds one.
                let label = file.site.commitment.first { $0.from == "time" }?.label
                let target = try? file.site.target(expects, on: file.calendar)
                guard let label, file.site.has(.times), file.site.actions.isEmpty || target?.action == .move else {
                    throw GeneratorError.skin(["\(id): a window holds a chosen time, which this ask's commitment hasn't"])
                }
                ask.expects = try Self.held(expects, label: label, to: window, today: file.today)
            }
            return ask
        }
        let variant: KitVariant
        // A cell that stops it leaves nothing for a choice or a follow-up to reach.
        let stops = composition.overAsk != nil || composition.failure == .signInWall || composition.failure == .soldOut
        if stops, ![.none, .before].contains(base.axes.turns) {
            throw GeneratorError.skin(["\(id): a cell that stops it composes onto an ask with no choice or follow-up after the room"])
        }
        if let token = composition.overAsk {
            variant = KitVariant(name: "overAsk-\(token)", overAsk: token)
            ask.stops = .overAsk
        } else if let notice = composition.notice {
            variant = KitVariant(name: "notice", notice: notice)
        } else {
            switch composition.failure {
            case .soldOut:
                let target = try? file.site.target(expects, on: file.calendar)
                guard let item = target?.item ?? target?.lines?.first?.item else {
                    throw GeneratorError.skin(["\(id): sold out of what? \(composition.from) names no item"])
                }
                variant = KitVariant(name: "soldOut-\(item)", failure: .soldOut, item: item)
                ask.stops = .unavailable
            case .signInWall:
                variant = KitVariant(name: "signInWall", failure: .signInWall)
                ask.stops = .signIn
            case let failure?:
                variant = KitVariant(name: failure.rawValue, failure: failure)
            case nil:
                throw GeneratorError.skin(["\(id): nothing to compose"])
            }
        }
        if ask.stops != nil, ask.stops != .depends { ask.expects = nil }
        ask.variant = add(variant, to: &file.site)
        return ask
    }

    /// The name `variant` goes by in `site`: the one already there that does the same, or its
    /// own (numbered if taken).
    static func add(_ variant: KitVariant, to site: inout KitSpec) -> String {
        if let same = site.variants.first(where: { var named = variant; named.name = $0.name; return named == $0 }) {
            return same.name
        }
        var named = variant, count = 1
        while site.variant(named.name) != nil {
            count += 1
            named.name = "\(variant.name)-\(count)"
        }
        site.variants.append(named)
        return named.name
    }

    /// `expects` with its time held to `window`: each bound the window sets replaces the one
    /// expected of the time under `label` (a day as its date after `today`, "after" as the
    /// earliest start, "before" as the latest, a minute earlier).
    static func held(_ expects: [KitExpected], label: String, to window: ScenarioWindow, today: String) throws -> [KitExpected] {
        func bad(_ text: String) -> GeneratorError { GeneratorError.skin([text]) }
        var expects = expects
        func replace(_ fact: KitExpected, where matches: (KitExpected) -> Bool) {
            if let index = expects.firstIndex(where: { $0.label == label && $0.group == nil && matches($0) }) {
                expects[index] = fact
            } else {
                expects.append(fact)
            }
        }
        if let offset = window.dayOffset {
            guard let start = CalendarDay(today), let day = Self.day(start, plus: offset) else { throw bad("today \(today) isn't a day") }
            replace(KitExpected(label, .equal, [.held(.date(day))])) { $0.relation == .equal }
        }
        if let after = window.after {
            guard let clock = ClockTime(after) else { throw bad("\(after) isn't HH:mm") }
            replace(KitExpected(label, .atLeast, [.clock(clock)])) { $0.relation == .atLeast }
        }
        if let before = window.before {
            guard let clock = ClockTime(before), clock.minutes > 0, let last = ClockTime(hour: (clock.minutes - 1) / 60, minute: (clock.minutes - 1) % 60) else {
                throw bad("\(before) isn't HH:mm after midnight")
            }
            replace(KitExpected(label, .atMost, [.clock(last)])) { $0.relation == .atMost }
        }
        return expects
    }

    /// The day `offset` days after `day`.
    static func day(_ day: CalendarDay, plus offset: Int) -> CalendarDay? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)),
              let later = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: later)
        return CalendarDay(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    static func number(_ askID: String, in fileID: String) -> String {
        String(askID.dropFirst(fileID.count + 1))
    }

    /// `object` with every string replaced by `pairs` in order, but under the fixed keys. An
    /// answer's keys are its questions' ids, which the site's questions spell as values: they
    /// are replaced alike.
    /// The strings of `object` a skin rewords: every one not under a fixed key.
    static func reworded(_ object: Any, key: String?) -> [String] {
        if let key, fixed.contains(key) { return [] }
        switch object {
        case let text as String: return [text]
        case let array as [Any]: return array.flatMap { reworded($0, key: key) }
        case let dictionary as [String: Any]: return dictionary.flatMap { reworded($0.value, key: $0.key) }
        default: return []
        }
    }

    static func replacing(_ object: Any, key: String?, with pairs: [(String, String)]) -> Any {
        if let key, fixed.contains(key) { return object }
        switch object {
        case let text as String:
            return pairs.reduce(text) { replace($1.0, with: $1.1, in: $0) }
        case let array as [Any]:
            return array.map { replacing($0, key: key, with: pairs) }
        case let dictionary as [String: Any]:
            var result: [String: Any] = [:]
            for (name, value) in dictionary {
                let renamed = key == "answers" ? (replacing(name, key: nil, with: pairs) as? String ?? name) : name
                result[renamed] = replacing(value, key: name, with: pairs)
            }
            return result
        case let number as NSNumber where key == "count" && CFGetTypeID(number) != CFBooleanGetTypeID():
            // A count by its words (milestone 9, after B's P4: a form's count answer is held as
            // a count): a skin rewords "3" to "2" in it as it did when the answer was words.
            let words = pairs.reduce(number.stringValue) { replace($1.0, with: $1.1, in: $0) }
            if let count = Int(words) { return count }
            return words
        default:
            return object
        }
    }

    /// `text` with `word` replaced wherever it stands as a whole word: "check" in "Health
    /// check" and in "check-up", never in "checkout"; "Juno" never in "Juniper".
    static func replace(_ word: String, with replacement: String, in text: String) -> String {
        func isWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
        let pattern = (isWord(word.first) ? "\\b" : "") + NSRegularExpression.escapedPattern(for: word) + (isWord(word.last) ? "\\b" : "")
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                   withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    /// Every skin in `skins` made from the seeds among `files`, or every problem found across them.
    public static func generate(_ skins: [ScenarioSkin], seeds files: [ScenarioFile], households: Set<String>) throws -> [ScenarioFile] {
        let seeds = Dictionary(files.filter { $0.source == "seed" }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var made: [ScenarioFile] = [], problems: [String] = []
        for skin in skins {
            guard let seed = seeds[skin.template] else {
                problems.append("\(skin.id): no seed is \(skin.template)")
                continue
            }
            if !households.contains(skin.household) { problems.append("\(skin.id): no household is \(skin.household)") }
            do {
                made.append(try make(skin, from: seed))
            } catch GeneratorError.skin(let found) {
                problems += found
            }
        }
        let ids = skins.map(\.id)
        for (id, count) in Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +) where count > 1 {
            problems.append("\(count) skins are \(id)")
        }
        for id in Set(ids).intersection(seeds.keys) { problems.append("\(id): a seed has the id") }
        problems += ScenarioFolder.problems(Array(seeds.values) + made).filter { problem in !problems.contains(problem) }
        guard problems.isEmpty else { throw GeneratorError.skin(problems) }
        return made.sorted { $0.id < $1.id }
    }
}

public enum GeneratorError: Error, Equatable, CustomStringConvertible {
    case skin([String])

    public var description: String {
        switch self {
        case .skin(let problems): problems.joined(separator: "\n")
        }
    }
}

/// The skins' folder, `Eval/dev/spec/scenarios/`: every `*.json`, sorted by name.
public enum ScenarioSkinFolder {
    /// The skins in `folder`, or in the one file it names.
    public static func load(_ folder: URL) throws -> [ScenarioSkin] {
        let one = folder.pathExtension == "json"
        let names = one ? [folder.lastPathComponent]
            : try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
        let base = one ? folder.deletingLastPathComponent() : folder
        return try names.flatMap { name in
            let data = try Data(contentsOf: base.appending(path: name))
            try EvalFolder.checkCanary(data, split: .dev, label: "spec/scenarios/\(name)")
            let file = try EvalFolder.decoder.decode(ScenarioSkins.self, from: data)
            guard file.version == ScenarioSkins.currentVersion else { throw GeneratorError.skin(["spec/scenarios/\(name): version \(file.version)"]) }
            return file.skins
        }
    }
}
