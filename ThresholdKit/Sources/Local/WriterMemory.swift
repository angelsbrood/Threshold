import Foundation
import Synchronization

/// Milestone 9, the mask: what a brief's writer answered, by all it was given. The swap's arms share one, so an arm that
/// gives the writer the very same request gets the same answer, and what differs between two arms is what a note
/// changed and never the writer's chance. No run uses it.
public final class WriterMemory: Sendable {
    /// All a writer reads: `refused` and `fault` are a question's second try.
    private struct Asked: Hashable {
        var ask: String, notes: [String] = [], today: Date? = nil, site: String?, commits: Bool? = nil, calendar: Calendar? = nil, refused: String? = nil, fault: String? = nil
    }
    private enum Answer { case task(DecidedTask), question(String?) }
    private struct Kept { var answers: [Asked: Answer] = [:], reused: [Bool] = [] }
    private let kept = Mutex(Kept())

    public init() {}

    /// Whether each request since the last call was one it knew already, in their order.
    public func reused() -> [Bool] { kept.withLock { kept in defer { kept.reused = [] }; return kept.reused } }

    public func over(_ writer: any DecidedWriter) -> any DecidedWriter { Remembering(writer: writer, memory: self) }

    /// A failure isn't kept: the next one asks again.
    private func answer(_ asked: Asked, else make: () async throws -> Answer) async throws -> Answer {
        let known = kept.withLock { kept in
            kept.reused.append(kept.answers[asked] != nil)
            return kept.answers[asked]
        }
        if let known { return known }
        let made = try await make()
        kept.withLock { $0.answers[asked] = made }
        return made
    }

    private struct Remembering: DecidedWriter {
        let writer: any DecidedWriter
        let memory: WriterMemory
        var name: String { writer.name }

        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            let asked = Asked(ask: ask, notes: notes, today: today, site: site, commits: commits, calendar: calendar)
            guard case .task(let task) = try await memory.answer(asked, else: { .task(try await writer.decide(ask: ask, notes: notes, today: today, site: site, commits: commits, calendar: calendar)) }) else { return DecidedTask() }
            return task
        }

        func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String? {
            let asked = Asked(ask: ask, site: site, refused: refused, fault: "\(fault)")
            guard case .question(let question) = try await memory.answer(asked, else: { .question(try await writer.question(ask: ask, site: site, refused: refused, fault: fault)) }) else { return nil }
            return question
        }
    }
}

extension LocalLayer {
    /// This layer with its brief's writer in `memory`'s hands.
    public func remembering(_ memory: WriterMemory) -> LocalLayer {
        guard let facts else { return self }
        return LocalLayer(mode: mode, briefs: briefs, judge: judge, drawer: drawer, wire: wire, fixes: fixes,
                          facts: FactsLayer(decided: memory.over(facts.decided), chooser: facts.chooser, needs: facts.needs, pairer: facts.pairer, asks: facts.asks, answers: facts.answers, periods: facts.periods, seconds: facts.seconds))
    }
}
