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
    @Option(help: "A candidate (milestone 8, A3): Inkling also judges a ready whose order question is within this of the rule's line (0.5), such as 0.2, under the run's escalation cap.")
    var matchBand: Double?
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
        return JudgeKnobs(typedLines: typedLines, todayLine: todayLine, matchBand: matchBand, dayCheck: dayCheck, recipientCheck: recipientCheck)
    }
}

/// The judge's candidate knobs a pass runs with: none set is a run's judge.
struct JudgeKnobs: Sendable, Equatable {
    var typedLines = false
    var todayLine = false
    var matchBand: Double?
    var dayCheck = false
    var recipientCheck = false

    /// The checks by code at the signal these knobs turn on.
    var checks: SignalChecks { SignalChecks(day: dayCheck, recipient: recipientCheck) }

    /// `models` with these knobs on it.
    func applied(to models: OMLXModels) -> OMLXModels {
        var models = models
        models.typedLines = typedLines
        models.todayLine = todayLine
        models.matchBand = matchBand
        models.dayCheck = dayCheck
        models.recipientCheck = recipientCheck
        return models
    }
}
