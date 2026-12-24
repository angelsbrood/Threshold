import Facts
import Foundation
@testable import MockKit
@testable import Orchestrator
import Providers

/// The second executor's stand-in for a run that goes back (milestone 9): it reads nothing but the
/// sentence after its brief, and does what it says and no more. From the site's own start it walks to the last page again with the one thing the sentence names changed, everything else as it was.
/// An option it can't find on the site, or a sentence it can't read, ends its turn.
@MainActor
final class DoesWhatItsTold: StepProvider {
    let name = "scripted"
    let spec: KitSpec
    let calendar: KitCalendar
    /// What the first pass chose.
    let was: KitTarget
    /// What it takes where the sentence names a line alone, as an agent reads that from its brief.
    let brief: KitTarget?
    private let first: ScriptedProvider
    private(set) var told: [String] = []
    private var from: Int?
    private var walk: ScriptedProvider?

    init(_ first: ScriptedProvider, spec: KitSpec, calendar: KitCalendar, was: KitTarget, brief: KitTarget? = nil) {
        (self.first, self.spec, self.calendar, self.was, self.brief) = (first, spec, calendar, was, brief)
    }

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        if walk == nil {
            told.append(request.brief)
            from = request.history.count
            guard let target = Self.target(of: request.brief, spec: spec, calendar: calendar, was: was, brief: brief) else {
                walk = ScriptedProvider(layout: first.layout, moves: [])
                return try await step(request, log: log)
            }
            let known = KitMoves.Calendar()
            known.set(calendar)
            walk = ScriptedProvider(layout: first.layout, moves: KitMoves.moves(try KitWalk.steps(spec, target: target, on: calendar), host: spec.host, calendar: known))
        }
        // The first's steps are in the history, and its own walk begins after them.
        return try await walk!.step(StepRequest(step: request.step, instructions: request.instructions, brief: request.brief,
                                                history: Array(request.history.dropFirst(from!)), screenshot: request.screenshot), log: log)
    }

    /// The words the sentence quotes: the line's label, then the option's when it names one.
    static func quoted(_ brief: String) -> [String] {
        guard let sentence = brief.components(separatedBy: "\n\n").last(where: { $0.hasPrefix("On the last page, ") }) else { return [] }
        return sentence.components(separatedBy: "\u{201C}").dropFirst().compactMap { $0.components(separatedBy: "\u{201D}").first }
    }

    static func target(of brief: String, spec: KitSpec, calendar: KitCalendar, was: KitTarget, brief right: KitTarget?) -> KitTarget? {
        let quoted = quoted(brief)
        guard quoted.count == 2 else { return quoted.count == 1 ? right : nil }
        var target = was
        if let item = spec.items.first(where: { $0.name == quoted[1] }) {
            target.item = item.id
            // The service of the same name there, since the rest is kept.
            if let service = was.service, let named = spec.items.first(where: { $0.id == was.item })?.service(service)?.name {
                target.service = item.services?.first { $0.name == named }?.id
            }
            // A time already taken there isn't offered still: another the brief allows.
            let still = times(spec, target, calendar).contains { time in
                (was.window?.admits(time, on: calendar) ?? true) && !calendar.takenAlready(time, item: item.id, service: target.service ?? "", hours: item.hours!)
            }
            if !still { target.window = right?.window }
        } else if let item = spec.items.first(where: { $0.id == was.item }), let service = item.services?.first(where: { $0.name == quoted[1] }) {
            target.service = service.id
        } else if let reason = spec.reasons?.reasons.first(where: { $0.name == quoted[1] }) {
            target.service = reason.id
        } else if let question = spec.questions.first(where: { $0.label == quoted[0] && $0.choices?.contains(quoted[1]) == true }) {
            target.answers = (was.answers ?? [:]).merging([question.id: quoted[1]]) { _, new in new }
        } else if let time = times(spec, was, calendar).first(where: { calendar.named(calendar.start($0)) == quoted[1] }) {
            target.window = KitWindow([KitExpected(quoted[0], .equal, [.held(.time(calendar.start(time), zone: calendar.timeZone.identifier))])])
        } else {
            return nil
        }
        return target
    }

    private static func times(_ spec: KitSpec, _ was: KitTarget, _ calendar: KitCalendar) -> [KitCalendar.Time] {
        guard let item = spec.items.first(where: { $0.id == was.item }), let hours = item.hours, let service = item.services?.first(where: { $0.id == was.service }) else { return [] }
        return calendar.times(hours, minutes: service.minutes)
    }
}
