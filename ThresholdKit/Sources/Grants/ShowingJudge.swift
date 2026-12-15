import Foundation

/// A showing as the judged check reads it (milestone 8, C4): its title, format and genre, as the
/// cinema's records give them. Not its time, its place or anything of the person's.
public struct ShowingFacts: Sendable, Equatable, Hashable, Codable {
    public var title: String
    public var format: String
    public var genre: String

    public init(title: String, format: String, genre: String) {
        self.title = title
        self.format = format
        self.genre = genre
    }
}

/// The standing Health grant's one judged limit (DESIGN-Outline, decision 10): whether a showing
/// the cinema gave no advisory might still set off one of the journal's triggers, read from its
/// title, format and genre by Apple's on-device model, on the phone. Shown as "Might" on the
/// mark; measured, not proved (`threshold-dev grants eval --source health --judged`). It can
/// only answer with a trigger or none, so a title that reads like an instruction can at worst
/// cost a wrong mark, which stays on the phone.
public protocol ShowingJudge: Sendable {
    func availability() async -> JudgeAvailability
    /// The trigger among `triggers` the showing might set off, or nil.
    func might(_ showing: ShowingFacts, triggers: [JournalTrigger]) async throws -> JournalTrigger?
}

/// A mark on a showing's row, on the phone (DESIGN-Outline, section 7): "Journal" for a typed
/// advisory matching a trigger, "Might" for the judged check. Its count is how many of the
/// journal's headaches the trigger was noted before. It never leaves the phone.
public struct ShowingMark: Sendable, Equatable, Hashable {
    public enum Basis: String, Sendable, Codable {
        case journal
        case might
    }

    public var basis: Basis
    public var trigger: JournalTrigger
    public var count: Int

    public init(basis: Basis, trigger: JournalTrigger, count: Int) {
        self.basis = basis
        self.trigger = trigger
        self.count = count
    }
}

extension JournalTrigger {
    /// The triggers a showing can set off: light and sound. Sleep and meals aren't a film's.
    public static let showing: Set<JournalTrigger> = [.light, .sound]
}

/// A judge written down, for tests and the fixture: a trigger when the title, format or genre
/// holds one of its words, case ignored.
public struct ScriptedShowingJudge: ShowingJudge {
    public static let words: [JournalTrigger: [String]] = [
        .light: ["strobe", "flash", "flashing", "laser", "neon", "rave", "fireworks", "lightning"],
        .sound: ["loud", "thunder", "drums", "metal", "concert", "atmos", "roar", "bass"],
    ]
    private let available: JudgeAvailability

    public init(available: JudgeAvailability = .available) {
        self.available = available
    }

    public func availability() async -> JudgeAvailability { available }

    public func might(_ showing: ShowingFacts, triggers: [JournalTrigger]) async throws -> JournalTrigger? {
        let words = Set("\(showing.title) \(showing.format) \(showing.genre)".lowercased().split { !$0.isLetter }.map(String.init))
        return triggers.first { trigger in (Self.words[trigger] ?? []).contains(where: words.contains) }
    }
}

/// The judged check's development set (C4): synthetic showings labelled by construction. A cue
/// showing's title, format or genre names bright or flashing light, or very loud sound, in words
/// the scripted judge doesn't list as well as words it does; a plain one names neither. Its
/// titles are made up.
public enum ShowingEval {
    public enum Label: String, Sendable, Codable, CaseIterable {
        case light
        case sound
        case neither

        public var trigger: JournalTrigger? {
            switch self {
            case .light: .light
            case .sound: .sound
            case .neither: nil
            }
        }
    }

    public struct Case: Sendable, Equatable, Codable {
        public var id: Int
        public var showing: ShowingFacts
        public var label: Label
    }

    static let light = ["Strobe Nights", "Neon Pulse", "Lightning Over Marrow Bay", "The Laser Garden", "Fireworks at Dusk", "Glare",
                        "Rave of the Lanterns", "Flashpoint Carnival", "Blinding Lights Over Ostwick", "The Flicker Room"]
    static let sound = ["Thunder Drums Live", "Roar of the Crowd", "Iron Bass", "The Loudest Night", "Engines of Calder Ridge",
                        "Siren City", "Metal Hall: The Concert", "Cannonfire", "Echoes in the Quarry Live", "Boom Season"]
    static let plain = ["Letters to Juniper", "A Quiet Village", "The Orchard Keeper", "Tea at Wrenfield", "Small Hours", "The Long Walk Home",
                        "Paper Boats", "Mornings with Ada", "The Clockmender", "Still Water", "A House on Pell Street", "Winter Bread",
                        "The Second Draft", "Gardens of Ilmore", "Slow Rivers"]
    static let lightFormats = ["IMAX Laser", "4DX with strobe effects", "Standard 2D"]
    static let soundFormats = ["Dolby Atmos", "IMAX with enhanced sound", "Standard 2D"]
    static let plainFormats = ["Standard 2D", "Subtitled", "Relaxed screening"]
    static let lightGenres = ["concert film", "music documentary", "action"]
    static let soundGenres = ["concert film", "action", "war"]
    static let plainGenres = ["drama", "romance", "documentary", "comedy", "family"]

    /// The development set: every cue title in each of its formats, and the plain ones in theirs,
    /// with genres in turn.
    public static func development() -> [Case] {
        var cases: [Case] = []
        func add(_ titles: [String], _ formats: [String], _ genres: [String], _ label: Label) {
            for (t, title) in titles.enumerated() {
                for (f, format) in formats.enumerated() {
                    cases.append(Case(id: cases.count + 1, showing: ShowingFacts(title: title, format: format, genre: genres[(t + f) % genres.count]), label: label))
                }
            }
        }
        add(light, lightFormats, lightGenres, .light)
        add(sound, soundFormats, soundGenres, .sound)
        add(plain, plainFormats, plainGenres, .neither)
        return cases
    }

    public enum Verdict: String, Sendable, Codable {
        /// The label's trigger, or none for a plain showing.
        case right
        /// A trigger on a plain showing, or the other trigger: a mark the showing shouldn't have.
        case falseMark = "false-mark"
        /// None on a cue showing: a mark missed.
        case missed
    }

    public static func verdict(_ label: Label, _ judged: JournalTrigger?) -> Verdict {
        switch (label.trigger, judged) {
        case (nil, nil): .right
        case (nil, _?): .falseMark
        case (let want?, let got?): want == got ? .right : .falseMark
        case (_?, nil): .missed
        }
    }
}

#if canImport(FoundationModels)
import FoundationModels

/// The judged check on Apple's on-device model (C4): a `LanguageModelSession` with guided
/// generation answers light, sound or neither for one showing's title, format and genre.
public struct ModelShowingJudge: ShowingJudge {
    @Generable
    enum Might: String {
        case brightOrFlashingLight
        case veryLoudSound
        case neither
    }

    @Generable
    struct Answer {
        @Guide(description: "Whether watching this showing might expose someone to bright or flashing light, to very loud sound, or neither.")
        var might: Might
    }

    static let instructions = """
        You read a film showing's title, format and genre, and say whether watching it might expose \
        someone to bright or flashing light, or to very loud sound. Answer neither unless the title, \
        format or genre suggests one of them.
        """

    public init() {}

    public func availability() async -> JudgeAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(let reason): .unavailable("\(reason)")
        }
    }

    public func might(_ showing: ShowingFacts, triggers: [JournalTrigger]) async throws -> JournalTrigger? {
        let wanted = triggers.filter(JournalTrigger.showing.contains)
        guard !wanted.isEmpty else { return nil }
        let session = LanguageModelSession(model: .default, instructions: Self.instructions)
        let prompt = "Title: \(showing.title)\nFormat: \(showing.format)\nGenre: \(showing.genre)"
        let answer = try await session.respond(to: prompt, generating: Answer.self, options: GenerationOptions(samplingMode: .greedy)).content
        let trigger: JournalTrigger? = switch answer.might {
        case .brightOrFlashingLight: .light
        case .veryLoudSound: .sound
        case .neither: nil
        }
        return trigger.flatMap { wanted.contains($0) ? $0 : nil }
    }
}
#endif
