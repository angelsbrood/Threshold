import ArgumentParser
import Fields
import Local

/// The judge's candidates (milestone 8, A3), each off by default: what `local eval rejudge`
/// measures on the checkout set and `local eval scenarios` runs, each in the pass's
/// configuration (the judge's identity) only when set.
struct JudgeCandidates: ParsableArguments {
    @Flag(help: "A candidate (milestone 8, A3): Clef and Inkling read the site's own record of what a checkout holds beside its frame, at the signal.")
    var typedLines = false
    @Flag(help: "A candidate (milestone 8, A3): Clef and Inkling are told the day the task runs on (a checkout item's scenario's), after the brief.")
    var todayLine = false
    @Option(help: "A candidate (milestone 8, A3): a kind's cost ratio over a run's, as kind=r, such as booking=5. Repeat for each kind.")
    var ratio: [String] = []
    @Option(help: "A candidate (milestone 8, A3): Inkling also judges a ready whose order question is within this of the rule's line (0.5), such as 0.2, under the run's escalation cap.")
    var matchBand: Double?
    @Flag(help: "A candidate (milestone 8, A3): the message register's order question asks for the person the brief names, not someone whose name is only similar.")
    var recipientByName = false
    @Flag(help: "A candidate (milestone 8, A3): at the signal, a ready goes on only when the commitment's day, by the site's record, is one the brief's day words name; no request carries it.")
    var dayCheck = false
    @Flag(help: "A candidate (milestone 8, A3): at the signal, a message's ready goes on only when a word of its recipient's name, by the site's record, is a word of the brief; no request carries it.")
    var recipientCheck = false

    func validate() throws {
        _ = try knobs()
    }

    /// The knobs as a pass carries them.
    func knobs() throws -> JudgeKnobs {
        if let matchBand, !(matchBand > 0 && matchBand <= 0.5) { throw ValidationError("--match-band takes a width above 0 and at most 0.5") }
        return JudgeKnobs(typedLines: typedLines, todayLine: todayLine, ratios: try Self.ratios(ratio), matchBand: matchBand, recipientByName: recipientByName,
                          dayCheck: dayCheck, recipientCheck: recipientCheck)
    }

    /// kind=r for each --ratio: a kind with a register, a ratio of at least 1, each kind once.
    static func ratios(_ given: [String]) throws -> [String: Double]? {
        guard !given.isEmpty else { return nil }
        var ratios: [String: Double] = [:]
        for pair in given {
            let parts = pair.split(separator: "=").map(String.init)
            guard parts.count == 2, let r = Double(parts[1]), r >= 1, Register.of(Commitment.Kind(rawValue: parts[0])) != nil,
                  ratios[parts[0]] == nil else {
                throw ValidationError("--ratio \(pair): kind=r, a kind with a register, r at least 1, each kind once")
            }
            ratios[parts[0]] = r
        }
        return ratios
    }
}

/// The judge's candidate knobs a pass runs with: none set is a run's judge.
struct JudgeKnobs: Sendable, Equatable {
    var typedLines = false
    var todayLine = false
    var ratios: [String: Double]?
    var matchBand: Double?
    var recipientByName = false
    var dayCheck = false
    var recipientCheck = false

    /// The checks by code at the signal these knobs turn on.
    var checks: SignalChecks { SignalChecks(day: dayCheck, recipient: recipientCheck) }

    /// `models` with these knobs on it.
    func applied(to models: OMLXModels) -> OMLXModels {
        var models = models
        models.typedLines = typedLines
        models.todayLine = todayLine
        models.decisionRatios = ratios
        models.matchBand = matchBand
        models.recipientByName = recipientByName
        models.dayCheck = dayCheck
        models.recipientCheck = recipientCheck
        return models
    }
}
