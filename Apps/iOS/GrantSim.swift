#if DEBUG && targetEnvironment(simulator)
import Foundation
import FoundationModels
import Grants
import Household
import Link

/// `scripts/build.sh grant-sim` (milestone 6 grants, item 7): with `-ThresholdGrantSim` beside
/// `-ThresholdPairSim`, the app pairs with `threshold-dev link serve --test --enroll --grant`,
/// whose desk runs the calendar task end to end. It answers the draw's question as the person
/// going on would, allows the grant once on its sheet, goes on without a date if asked, and
/// waits for the task's card. Then the card's row: the Mac's footprint names the grants this
/// iPhone's log holds for the task, kind for kind. It prints `GRANTSIM` lines, never a title, a
/// date or an entry. The calendar is the synthetic one, seeded (`-ThresholdSeedCalendar`).
///
/// With `-ThresholdGrantSimHealth` (milestone 8, C4) the task is the Health one: the standing
/// grant is on before pairing, its use runs with no sheet, and the card's row is the same, source
/// by source. The journal is the demo one, seeded (`scripts/build.sh journal-seed`).
@MainActor
enum GrantSim {
    static let argument = "-ThresholdGrantSim"
    static let healthArgument = "-ThresholdGrantSimHealth"

    static var asked: Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    static var health: Bool { ProcessInfo.processInfo.arguments.contains(healthArgument) }

    static func run(_ link: PhoneLink) async {
        func say(_ line: String) {
            print("GRANTSIM \(line)")
            fflush(stdout)
        }
        func check(_ passed: Bool, _ line: String) {
            say("\(passed ? "PASS" : "FAIL") \(line)")
        }
        if health { return await runHealth(link, say: say, check: check) }
        let scripted = ProcessInfo.processInfo.arguments.contains(PhoneLink.scriptedJudge)
        switch SystemLanguageModel.default.availability {
        case .available: say("the on-device model is available; the judge is \(scripted ? "the scripted one" : "Apple's model")")
        case .unavailable(let why): say("the on-device model is unavailable (\(why)); the judge is \(scripted ? "the scripted one" : "Apple's model, so no model")")
        }
        // The draw's question, if it asks one, then the grant.
        var granted: GrantPrompt?
        for _ in 0..<(240 * 4) {
            if let question = link.questions.first(where: { !$0.missingDate }) {
                try? await link.answer(question, DrawAnswer(profile: question.profiles.first))
                say("answered the draw's question: the first profile offered, nothing marked to ask first")
                try? await Task.sleep(for: .milliseconds(250))
                continue
            }
            if case .grant(let prompt)? = link.prompt, prompt.stage == .open {
                granted = prompt
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let prompt = granted else {
            say("FAIL no grant came within 4 minutes")
            return
        }
        let days = Int((prompt.grant.window.duration / 86_400).rounded())
        check(prompt.grant.operation == .findEvent(about: SyntheticCalendar.about) && prompt.grant.breach == nil && link.task(prompt.ask.task) != nil,
              "the grant came: find, in the ask's words, over \(days) days, inside its limits, and the sheet names its task")
        await link.prepare(prompt)
        await link.allow(prompt)
        let outcome = prompt.outcome
        check(prompt.stage == .answered && outcome?.kind == .found,
              "Allow Once: the broker ran, and its answer went: \(outcome?.kind.rawValue ?? "none"), \(outcome?.returned ?? 0) date")
        // With no date, the Mac asks whether to go on without one: go on.
        let task = prompt.ask.task
        var answeredDate = false
        var card: LinkWire.Card?
        // Up to 15 minutes: a real agent's run takes minutes (GRANT_SIM_PROVIDER=claude).
        for _ in 0..<(900 * 4) {
            if !answeredDate, let question = link.questions.first(where: { $0.task == task && $0.missingDate }) {
                if case .grant(let shown)? = link.prompt { link.close(shown) }
                try? await link.answer(question, DrawAnswer())
                answeredDate = true
                say("went on without a date")
            }
            // The Mac sends the footprint before the final state, so a final card without one is
            // a run that wrote none: it stopped before its room, as a brief the run can't use does.
            if let entry = link.tasks.first(where: { $0.id == task }), entry.isFinal {
                card = entry.card
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let card else {
            say("FAIL the task's card didn't end within 15 minutes")
            return
        }
        guard let footprint = card.footprint else {
            say("FAIL the task's card ended \(card.state.rawValue) without a footprint: \(card.detail ?? "no detail")")
            return
        }
        let records = link.grantRecords(for: task)
        let counts = records.first?.counts
        check(footprint.agrees(with: records),
              "the card agrees with the broker: the Mac's footprint names \(footprint.grants?.count ?? 0) grant(s) (\(footprint.grants?.map { "\($0.operation) \($0.outcome)" }.joined(separator: ", ") ?? "none")), this iPhone's log \(records.count) (\(records.map { "\($0.grant.operation.kind) \($0.outcome.rawValue)" }.joined(separator: ", ")))")
        if let counts {
            say("the broker's log: \(counts.events) events in \(counts.calendars) calendars, \(counts.titlesRead) titles read, \(counts.matched) matched, \(counts.returned) date returned")
        }
        say("the card: \(card.state.rawValue)")
    }

    /// The Health task: the draw's question if asked, no grant sheet, then the card's row. The
    /// round's task is the one that used the standing grant, or failing that a task new since the
    /// round began: earlier rounds' cards stay in the list.
    private static func runHealth(_ link: PhoneLink, say: (String) -> Void, check: (Bool, String) -> Void) async {
        var card: LinkWire.Card?
        var task: UUID?
        var sheet = false
        let earlierTasks = Set(link.tasks.map(\.id))
        let earlierUses = Set(link.grantRecords.map(\.grant.task))
        for _ in 0..<(900 * 4) {
            if let question = link.questions.first(where: { !$0.missingDate && !earlierTasks.contains($0.task) }) {
                try? await link.answer(question, DrawAnswer(profile: question.profiles.first))
                say("answered the draw's question: the first profile offered, nothing marked to ask first")
            }
            if case .grant? = link.prompt { sheet = true }
            let used = link.grantRecords.first { $0.grant.source == .health && !earlierUses.contains($0.grant.task) }?.grant.task
            task = used ?? task ?? link.tasks.first { !earlierTasks.contains($0.id) }?.id
            if let task, let entry = link.tasks.first(where: { $0.id == task }), entry.isFinal {
                card = entry.card
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        check(!sheet, "the standing grant's use showed no sheet")
        guard let card, let task else {
            say("FAIL the task's card didn't end within 15 minutes")
            return
        }
        guard let footprint = card.footprint else {
            say("FAIL the task's card ended \(card.state.rawValue) without a footprint: \(card.detail ?? "no detail")")
            return
        }
        let records = link.grantRecords(for: task)
        let health = records.filter { $0.grant.source == .health }
        check(health.count == 1 && health.first?.grant.operation == .hoursToAvoid, "one use of the standing grant was logged: hours, over 90 days")
        check(footprint.agrees(with: records) && footprint.agrees(with: records, source: .health),
              "the card agrees with the broker: the Mac's footprint names \(footprint.grants?.count ?? 0) grant(s) (\(footprint.grants?.map { "\($0.source) \($0.operation) \($0.outcome)" }.joined(separator: ", ") ?? "none")), this iPhone's log \(records.count) (\(records.map { "\($0.grant.source.rawValue) \($0.grant.operation.kind) \($0.outcome.rawValue)" }.joined(separator: ", ")))")
        if let counts = health.first?.counts {
            say("the broker's log: \(counts.headaches ?? 0) headaches read, \(counts.returned) range returned")
        }
        say("the card: \(card.state.rawValue)")
    }
}
#endif
