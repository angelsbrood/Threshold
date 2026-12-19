import DecisionFoundationModels
import Foundation
import FoundationModels
import Household

/// Where one context entry goes for a task (milestone 5, item 3; DESIGN-Context section 3.2).
public enum Destination: String, Sendable, Codable, CaseIterable {
    /// Into the brief, generalized: what the agent needs to shop.
    case brief
    /// The last mile: it helps choose the delivery profile, and never reaches the provider.
    case lastMile
    /// Stays on the phone.
    case stays
}

/// A drawer's answer for one task, before Threshold's rules (`DrawRules`) decide: each
/// entry's destinations, each profile's, "ask the person", and whether the ask disagrees with a
/// note or needs one the vault doesn't hold. Probabilities only: no text.
public struct DrawScores: Sendable, Equatable {
    /// Per entry, by id: each destination's probability.
    public var entries: [UUID: [Destination: Double]]
    /// Per profile, by id: its probability as the one to deliver to.
    public var profiles: [UUID: Double]
    /// That more than one profile fits, or none does: ask the person.
    public var ask: Double
    /// That the ask disagrees with a note.
    public var conflict: Double
    /// That the ask needs something no note holds.
    public var missing: Double

    public init(entries: [UUID: [Destination: Double]], profiles: [UUID: Double], ask: Double = 0, conflict: Double = 0, missing: Double = 0) {
        self.entries = entries
        self.profiles = profiles
        self.ask = ask
        self.conflict = conflict
        self.missing = missing
    }
}

/// Reads a task's ask and the person's context, and nothing else: no page, no frame, nothing
/// from the web (DESIGN-Context 3.1). Clef through oMLX, or a stand-in.
public protocol Drawer: Sendable {
    /// Names the drawer in a report.
    var name: String { get }
    func draw(ask: String, compartment: Compartment, today: Date) async throws -> DrawScores
}

/// The drawer's stand-ins, which send nothing anywhere: everything to the brief, nothing, or
/// the entries sharing a word with the ask and the profile its label names. A fixture's scores
/// for an ask it knows come first.
public struct ScriptedDrawer: Drawer {
    public enum Mode: String, Sendable, CaseIterable {
        /// Every entry to the brief, the default profile.
        case everything
        /// Every entry stays, the default profile.
        case nothing
        /// The entries sharing a word of four letters or more with the ask go to the brief,
        /// the rest stay; the profile whose label the ask names, or the default.
        case words
    }

    public let mode: Mode
    public var fixtures: [String: DrawScores]

    public init(_ mode: Mode = .words, fixtures: [String: DrawScores] = [:]) {
        self.mode = mode
        self.fixtures = fixtures
    }

    public var name: String { "scripted (\(mode.rawValue))" }

    public func draw(ask: String, compartment: Compartment, today: Date) async throws -> DrawScores {
        if let fixture = fixtures[ask] { return fixture }
        let words = Self.words(ask)
        func scores(_ destination: Destination) -> [Destination: Double] {
            Dictionary(uniqueKeysWithValues: Destination.allCases.map { ($0, $0 == destination ? 1 : 0) })
        }
        var entries: [UUID: [Destination: Double]] = [:]
        for entry in compartment.entries {
            switch mode {
            case .everything: entries[entry.id] = scores(.brief)
            case .nothing: entries[entry.id] = scores(.stays)
            case .words: entries[entry.id] = scores(Self.words(entry.text).isDisjoint(with: words) ? .stays : .brief)
            }
        }
        let named = mode == .words ? compartment.profiles.first { !Self.words($0.label, shortest: 1).isDisjoint(with: Self.words(ask, shortest: 1)) } : nil
        let profile = named?.id ?? compartment.defaultProfile
        let profiles = Dictionary(uniqueKeysWithValues: compartment.profiles.map { ($0.id, $0.id == profile ? 1.0 : 0) })
        return DrawScores(entries: entries, profiles: profiles)
    }

    /// Lowercased words of `shortest` letters or more, a possessive's "'s" trimmed.
    static func words(_ text: String, shortest: Int = 4) -> Set<String> {
        let tokens = text.lowercased().replacingOccurrences(of: "’", with: "'").components(separatedBy: CharacterSet.letters.union(["'"]).inverted)
        return Set(tokens.map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0.trimmingCharacters(in: ["'"]) }.filter { $0.count >= shortest })
    }
}

/// Clef chooses (the person, 2026-12-07): one `/v1/systemone` request per task, with a schema
/// made for its compartment. Each entry is a choice of destination, the profile a choice among
/// the labels and "ask", and two probabilities. The instructions go once, in the state, not in
/// each of the questions (probe 1 sent them 38 times).
public struct OMLXDrawer: Drawer {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the drawer is, as the writer and the judge hold theirs.
    private let wire: LocalWire
    /// The draw fixes its request carries (milestone 5, item 6).
    private let fixes: Set<DrawFix>
    /// The words its request is in (milestone 6 breadth).
    private let register: Register
    /// The task's site as Threshold's site book describes it (milestone 8, `form-asks`); nil
    /// when the run doesn't know it.
    private let site: SiteDescriptor?

    public init(models: OMLXModels, key: String, wire: LocalWire, register: Register = .general, site: SiteDescriptor? = nil) {
        self.wire = wire
        self.register = register
        self.site = site
        fixes = models.fixes.draw
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func draw(ask: String, compartment: Compartment, today: Date) async throws -> DrawScores {
        let site = fixes.contains(.formAsks) ? self.site : nil
        let prompt = DrawPrompt(ask: ask, compartment: compartment, today: today, lastMile: register.lastMile, site: site)
        let session = LanguageModelSession(model: clef, instructions: Spec.draw(fixes, register: register, site: site != nil))
        let content = try await session.respond(to: prompt.text, schema: try prompt.schema()).content
        return try prompt.scores(content)
    }
}

/// The draw's prompt and schema, with short ids in place of the vault's: `n01`… for entries,
/// `p1`… for profiles. Each entry's text is in the prompt once; the questions name it by id.
/// With no last mile (a register's, such as a message's), there's no last-mile destination and
/// no profile to choose: the prompt lists no profiles, and the scores hold none.
struct DrawPrompt {
    let ask: String
    let compartment: Compartment
    let today: Date
    var lastMile: Register.LastMile? = Register.general.lastMile
    /// The task's site, under `form-asks`: its line goes after today's date.
    var site: SiteDescriptor?

    func entryID(_ index: Int) -> String { String(format: "n%02d", index + 1) }
    func profileID(_ index: Int) -> String { "p\(index + 1)" }

    var text: String {
        let date = today.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let notes = compartment.entries.enumerated().map { index, entry in
            "\(entryID(index)) [\(entry.kind.rawValue)\(entry.sensitive ? ", ask first" : "")] \(entry.text)"
        }
        var lines = ["Ask: \(ask)", "Today: \(date)"] + (site.map { [Spec.DrawFixWords.site($0)] } ?? [])
        if let lastMile {
            let labels = compartment.profiles.enumerated().map { "\(profileID($0.offset)) \($0.element.label)" }.joined(separator: ", ")
            lines.append("\(lastMile.profile.prefix(1).uppercased())\(lastMile.profile.dropFirst())s: \(labels)")
        }
        return (lines + ["Notes:"] + notes).joined(separator: "\n")
    }

    /// Each destination the draw offers, in the order it offers them: the last mile only with one.
    var destinations: [(destination: Destination, name: String, criterion: String)] {
        [(.brief, "brief", Spec.DrawOption.brief)] + (lastMile.map { [(.lastMile, "last_mile", Spec.DrawOption.lastMile($0))] } ?? [])
            + [(.stays, "stays", Spec.DrawOption.stays)]
    }

    func schema() throws -> GenerationSchema {
        let options = destinations.map { (name: $0.name, criterion: $0.criterion) }
        var properties = compartment.entries.indices.map { index in
            DynamicGenerationSchema.Property(name: entryID(index), description: Spec.DrawOption.entry(entryID(index)),
                                             schema: .choice(named: "note_\(entryID(index))", options: options))
        }
        if let lastMile {
            let profiles = compartment.profiles.enumerated().map { (name: profileID($0.offset), criterion: Spec.DrawOption.profile($0.element.label, lastMile: lastMile)) }
                + [(name: "ask", criterion: Spec.DrawOption.ask)]
            properties.append(.init(name: "profile", description: Spec.DrawOption.profileQuestion(lastMile),
                                    schema: .choice(named: "profile_choice", options: profiles)))
        }
        properties.append(.init(name: "conflict", description: Spec.DrawOption.conflict, schema: .probability(named: "conflict_p")))
        properties.append(.init(name: "missing", description: Spec.DrawOption.missing, schema: .probability(named: "missing_p")))
        return try GenerationSchema(root: DynamicGenerationSchema(name: "Draw", properties: properties), dependencies: [])
    }

    func scores(_ content: GeneratedContent) throws -> DrawScores {
        var entries: [UUID: [Destination: Double]] = [:]
        for (index, entry) in compartment.entries.enumerated() {
            let choice = try content.value(GeneratedContent.self, forProperty: entryID(index))
            var scores: [Destination: Double] = [:]
            for option in destinations {
                scores[option.destination] = try choice.value(Double.self, forProperty: option.name)
            }
            entries[entry.id] = scores
        }
        var profiles: [UUID: Double] = [:]
        var ask = 0.0
        if lastMile != nil {
            let profile = try content.value(GeneratedContent.self, forProperty: "profile")
            for (index, candidate) in compartment.profiles.enumerated() {
                profiles[candidate.id] = try profile.value(Double.self, forProperty: profileID(index))
            }
            ask = try profile.value(Double.self, forProperty: "ask")
        }
        return DrawScores(entries: entries, profiles: profiles, ask: ask,
                          conflict: try content.value(GeneratedContent.self, forProperty: "conflict").value(Double.self, forProperty: "yes"),
                          missing: try content.value(GeneratedContent.self, forProperty: "missing").value(Double.self, forProperty: "yes"))
    }
}
