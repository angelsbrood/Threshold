import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels

// Milestone 9, D (the planner, 2026-12-23): "rent the hut from 5 to 9 January" and "deliver it from 5 to
// 9 January" are written as the same fact, a period with both ends, and only the first wants all of it.
// Written as exactly that period it's two facts by code, its start and its end (`Typed.ends`). Written as
// within it, one scored question asks which of the two the person meant. Over the line it's exactly that
// period; under it, it stays any time in it. `threshold-dev local eval periods` measures it.

/// Reads whether the person wants the whole of a period, or some time in it.
public protocol PeriodReader: Sendable {
    var name: String { get }
    /// The probability that `text`, the person's ask, with the `note` the period is from, if it's from
    /// one, asks for all of `period`.
    func whole(_ period: DecidedFact, ask: String, note: String?, today: Date, calendar: Calendar) async throws -> Double
}

extension PeriodReader {
    /// `kept` with each period the person wants whole written as exactly that, and how many were asked
    /// about: those written as within, but for a week or a month by its name, which is any day of it.
    public func settled(_ kept: [Grounding.Kept], ask: String, notes: [String], today: Date, calendar: Calendar) async throws -> (kept: [Grounding.Kept], asked: Int) {
        var kept = kept, asked = 0
        for place in kept.indices where kept[place].fact.type == .window && kept[place].fact.relation == .within {
            let note = kept[place].note.map { notes[$0] }
            guard !Grounding.isNamed(kept[place].fact.value, in: Said(note ?? ask, today: today, calendar: calendar)),
                  let period = Typed.decided([kept[place]], entries: notes.map { _ in UUID() }, zone: calendar.timeZone).decided.first else { continue }
            asked += 1
            if try await whole(period, ask: ask, note: note, today: today, calendar: calendar) > PeriodWords.line { kept[place].fact.relation = .equal }
        }
        return (kept, asked)
    }
}

/// The question's words. They name no trade, no kind of site and none of an ask's words.
public struct PeriodWords: Codable, Sendable, Equatable {
    public var instructions: String
    public var question: String
    public var whole: String
    /// The other ways a period is meant.
    public var not: [String]

    public init(instructions: String, question: String, whole: String, not: [String]) {
        (self.instructions, self.question, self.whole, self.not) = (instructions, question, whole, not)
    }

    /// The probability above which the person wants the whole period. Of the 48 development periods
    /// (`whole-or-any.json`) the 24 wanted whole are above it, the nearest at 0.60, and the 24 that fall
    /// anywhere in it are below, the nearest at 0.10.
    public static let line = 0.5

    public static let ours = PeriodWords(
        instructions: """
            A person asked an assistant to do something on a website, and gave a period: a first day or time and a last one. A helper wrote the period down. The same words can mean two \
            things. Either what's asked for lasts the whole period, so that it begins at the first and is over at the last; or it's shorter than the period, or happens once, and may fall \
            anywhere in it. Whether the words are "from" and "to" or "between" doesn't tell which: read what is asked for, and how long such a thing lasts.
            """,
        question: "What does the person want of the period?",
        whole: "All of it: what's asked for begins at the first day or time and ends at the last, and one that began later or ended earlier would be wrong.",
        not: ["Some time in it: what's asked for is shorter than the period or happens once, and any day or time between the two will do.",
              "Neither: the period says when somebody is free, when a place is open or when something is on, and what's asked for falls within that.",
              "The words leave it open which is meant."])

    /// Every word the request carries but the ask and the period, and the line.
    public var all: [String] { [instructions, question, whole] + not + ["\(Self.line)"] }

    /// The period by its first and its last alone: "between" or "from … to" would lean one way.
    static func prompt(_ period: DecidedFact, ask: String, note: String?, today: Date, calendar: Calendar) -> String {
        let ends = Typed.ends(period).flatMap(\.values).map(FactLines.value)
        return (["Today: \(Grounding.day(today, calendar: calendar)).", "The person's ask: " + ask] + (note.map { ["A note of the person's: " + $0] } ?? [])
            + ["The period, as the helper wrote it: \(period.label), first \(ends.first ?? ""), last \(ends.last ?? "")"]).joined(separator: "\n")
    }
}

/// Clef, through the local layer's wire: one `/v1/systemone` request for each period.
public struct OMLXPeriodReader: PeriodReader {
    public let name: String
    private let clef: SystemOneLanguageModel
    private let words: PeriodWords
    /// Held for as long as the reader is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire, words: PeriodWords = .ours) {
        self.wire = wire
        self.words = words
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func whole(_ period: DecidedFact, ask: String, note: String?, today: Date, calendar: Calendar) async throws -> Double {
        let options = [(name: "whole", criterion: words.whole)] + words.not.enumerated().map { (name: "not\($0.offset + 1)", criterion: $0.element) }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Period", properties: [
            .init(name: "period", description: words.question, schema: .choice(named: "period_choice", options: options)),
        ]), dependencies: [])
        return try await LanguageModelSession(model: clef, instructions: words.instructions)
            .respond(to: PeriodWords.prompt(period, ask: ask, note: note, today: today, calendar: calendar), schema: schema)
            .content.value(GeneratedContent.self, forProperty: "period").value(Double.self, forProperty: "whole")
    }
}

/// The stand-in, no model: the person wants the whole of the periods it's told of, by label. Told of none, any time will do.
public struct ScriptedPeriodReader: PeriodReader {
    public let name = "the stand-in (the periods it's told)"
    private let told: Set<String>

    public init(whole: Set<String> = []) { told = whole }

    public func whole(_ period: DecidedFact, ask: String, note: String?, today: Date, calendar: Calendar) async throws -> Double {
        told.contains(period.label) ? 1 : 0
    }
}
