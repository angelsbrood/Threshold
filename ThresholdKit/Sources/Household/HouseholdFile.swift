import Fields
import Foundation

/// A synthetic household on disk, for runs with no phone (`threshold-dev run --household`):
/// its entries and its delivery profiles by label and fields. It holds no value. A stub run
/// releases from the synthetic profile, whose values are in code.
public struct HouseholdFile: Sendable, Equatable, Codable {
    public static let currentVersion = 1

    public var version: Int
    public var defaultProfile: UUID
    public var profiles: [Compartment.Profile]
    public var entries: [Compartment.Entry]

    public init(defaultProfile: UUID, profiles: [Compartment.Profile], entries: [Compartment.Entry]) {
        version = Self.currentVersion
        self.defaultProfile = defaultProfile
        self.profiles = profiles
        self.entries = entries
    }

    /// The compartment a phone holding this household would grant.
    public var compartment: Compartment {
        Compartment(entries: entries, profiles: profiles, defaultProfile: defaultProfile)
    }

    /// The synthetic household as a Debug build seeds it: both seed sets.
    public static var synthetic: HouseholdFile {
        let profiles = SeedSet.allCases.flatMap(SyntheticHousehold.profiles).map { Compartment.Profile($0.profile) }
        let entries = SeedSet.allCases.flatMap(SyntheticHousehold.entries).map(Compartment.Entry.init)
        return HouseholdFile(defaultProfile: SyntheticProfile.id, profiles: profiles, entries: entries)
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case version(Int)
        case malformed(String)

        public var description: String {
            switch self {
            case .version(let version): "the household file's version is \(version); this build reads \(HouseholdFile.currentVersion)"
            case .malformed(let why): "the household file can't be used: \(why)"
            }
        }
    }

    public static func read(_ url: URL) throws -> HouseholdFile {
        let file = try decoder.decode(HouseholdFile.self, from: Data(contentsOf: url))
        guard file.version == currentVersion else { throw Failure.version(file.version) }
        if let why = file.compartment.malformation { throw Failure.malformed(why) }
        return file
    }

    /// The file's bytes: sorted keys, dates in ISO 8601, so a reviewer can read it.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self) + Data("\n".utf8)
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// A household file with scripted answers (`--answer`), so a run with questions works
/// unattended. A question its answers don't cover stops the run before the room.
public struct ScriptedContext: ContextSource {
    public enum Answer: Sendable, Equatable {
        /// `profile:<label>`: the profile with that label, ignoring case, picked at the approval
        /// where the draw isn't sure (`pick(_:)`).
        case profile(String)
        /// `sensitive:yes` or `sensitive:no`: every entry asked about may be used, or none.
        case sensitive(Bool)
        /// `missing:go` or `missing:cancel`: go on without what the vault doesn't hold, or
        /// cancel the task (item 3).
        case missing(go: Bool)
        /// `contradictions:first` or `contradictions:none`: keep the first entry of each group
        /// that disagrees about the time of day, or none (milestone 6 breadth's follow-up).
        case contradictions(keepFirst: Bool)

        public init?(_ text: String) {
            let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, !parts[1].isEmpty else { return nil }
            switch (parts[0], parts[1]) {
            case ("profile", let label): self = .profile(label)
            case ("sensitive", "yes"): self = .sensitive(true)
            case ("sensitive", "no"): self = .sensitive(false)
            case ("missing", "go"): self = .missing(go: true)
            case ("missing", "cancel"): self = .missing(go: false)
            case ("contradictions", "first"): self = .contradictions(keepFirst: true)
            case ("contradictions", "none"): self = .contradictions(keepFirst: false)
            default: return nil
            }
        }

        var kind: String {
            switch self {
            case .profile: "profile"
            case .sensitive: "sensitive"
            case .missing: "missing"
            case .contradictions: "contradictions"
            }
        }
    }

    public let household: HouseholdFile
    public let answers: [Answer]

    /// Refuses a profile answer whose label the household doesn't hold, and two answers of
    /// one kind.
    public init(household: HouseholdFile, answers: [Answer]) throws {
        for case .profile(let label) in answers where Self.profile(labeled: label, in: household) == nil {
            throw HouseholdFile.Failure.malformed("no profile is labeled as an answer names")
        }
        guard Set(answers.map(\.kind)).count == answers.count else {
            throw HouseholdFile.Failure.malformed("an answer of one kind is given twice")
        }
        self.household = household
        self.answers = answers
    }

    public var isInvented: Bool { true }

    public func compartment() async throws -> Compartment {
        household.compartment
    }

    /// Whose details the scripted person picks at the approval, of `profiles`: the scripted
    /// label's, or nobody's.
    public func pick(_ profiles: [UUID]) -> UUID? {
        answers.lazy.compactMap { answer -> UUID? in
            guard case .profile(let label) = answer else { return nil }
            return Self.profile(labeled: label, in: household)
        }.first.flatMap { profiles.contains($0) ? $0 : nil }
    }

    public func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        var answer = DrawAnswer()
        if !question.sensitive.isEmpty {
            let yes = answers.lazy.compactMap { answer -> Bool? in
                guard case .sensitive(let yes) = answer else { return nil }
                return yes
            }.first
            guard let yes else { throw ContextError.unscripted }
            answer.allowed = yes ? question.sensitive : []
        }
        if question.missing {
            let go = answers.lazy.compactMap { answer -> Bool? in
                guard case .missing(let go) = answer else { return nil }
                return go
            }.first
            guard let go else { throw ContextError.unscripted }
            guard go else { throw ContextError.cancelled }
        }
        if !question.contradictions.isEmpty {
            let first = answers.lazy.compactMap { answer -> Bool? in
                guard case .contradictions(let first) = answer else { return nil }
                return first
            }.first
            guard let first else { throw ContextError.unscripted }
            answer.kept = first ? question.contradictions.compactMap(\.first) : []
        }
        return answer
    }

    public func show(_ line: DrawLine) async {}

    private static func profile(labeled label: String, in household: HouseholdFile) -> UUID? {
        household.profiles.first { $0.label.compare(label, options: .caseInsensitive) == .orderedSame }?.id
    }
}
