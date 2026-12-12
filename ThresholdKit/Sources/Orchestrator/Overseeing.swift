import Foundation
import Handoff
import Local
import Loop
import Providers

/// A run's oversight (milestone 7, A4): the planning seat's overseer, every k steps and when the
/// model ends its turn, or Clef's judgment every k steps when K fills the seat. What it sees and
/// says crosses the trust domain's edges screened (row 17): an inside executor's report to an
/// outside overseer, and an inside overseer's step-in line to an outside executor. At the signal
/// every agent is sealed, so there the signal and the judgment are the gate.
@MainActor
final class Overseeing {
    /// The writing overseer's gate and agent: the planning seat's.
    private let seat: (gate: PlanGate, agent: RunAgent)?
    /// Clef's judgment, when K fills the seat.
    private let judgment: RunJudgment?
    private let brief: String
    private let plan: String?
    private let wordsEdge: EdgeScreen?
    private let framesEdge: EdgeScreen?
    private let run: RoomCheck
    private let frames: FrameLog
    let every: Int
    private(set) var answers: [(point: OversightPoint, answer: Oversight)] = []
    /// A writing overseer's requests that failed (the memory guard, a status, a spent budget):
    /// each went on, as Clef's do.
    private(set) var failed = 0
    private(set) var lastLine: String?
    /// At most one step-in at the model's end of turn sends the loop on.
    var steppedInAtEnd = false

    init(seat: (gate: PlanGate, agent: RunAgent)?, clef judgment: RunJudgment?, brief: String, plan: String?, wordsEdge: EdgeScreen?, framesEdge: EdgeScreen?,
         run: RoomCheck, frames: FrameLog, every: Int) {
        self.seat = seat?.gate.overseer == nil ? nil : seat
        self.judgment = judgment
        self.brief = brief
        self.plan = plan
        self.wordsEdge = wordsEdge
        self.framesEdge = framesEdge
        self.run = run
        self.frames = frames
        self.every = every
    }

    /// Whether anything oversees the run.
    var isOn: Bool { seat != nil || judgment != nil }
    /// Whether the overseer writes (and so is asked at the model's end too).
    var writes: Bool { seat != nil }

    /// The overseer's answer at `point`, after `step`, of `history` and the frame `latest`.
    func ask(_ point: OversightPoint, step: Int, history: [HistoryEntry], latest: Frame) async throws -> Oversight {
        var answer: Oversight
        if let seat {
            let report = StepRequest(step: step, instructions: "", brief: "", history: history, screenshot: latest).historyText
            _ = try framesEdge?.pass(report)
            let given = [plan.map { TaskLoop.Settings.planHeading + "\n" + $0 }, lastLine.map { TaskLoop.Settings.noteHeading + " " + $0 }]
                .compactMap { $0 }.joined(separator: "\n\n")
            do {
                answer = try await seat.gate.oversee(OversightRequest(point: point, step: step, brief: brief, given: given, report: report, frame: latest),
                                                     log: seat.agent.requests, step: seat.agent.requests.records.count + 1)
            } catch let error where !(error is RequestLog.Tripped || error is ProviderGate.Sealed || error is CancellationError) {
                // The signal and the judgment stay the gate: a failed answer goes on. The screen,
                // the tripwire and the seal still stop the run.
                failed += 1
                run.note("     the overseer (\(seat.agent.engine.name)) gave no answer after step \(step), and the run went on: \(type(of: error))")
                return .goOn
            }
            if case .stepIn(let line) = answer { answer = .stepIn(try wordsEdge?.pass(line) ?? line) }
        } else if let judgment, point == .checkpoint {
            answer = await judgment.atCheckpoint(run, frame: latest, frames: frames, step: step)
        } else {
            return .goOn
        }
        if case .stepIn(let line) = answer { lastLine = line }
        answers.append((point, answer))
        return answer
    }

    /// The loop's checkpoint, every `every` steps.
    var checkpoint: TaskLoop.Checkpoint? {
        guard isOn else { return nil }
        return TaskLoop.Checkpoint(every: every) { [self] step, history, latest in
            try await ask(.checkpoint, step: step, history: history, latest: latest)
        }
    }

    /// The report's line: who oversaw, how often, and what it said, by kind; never a line's words.
    func report() {
        guard isOn else { return }
        let who = seat.map { "the overseer (\($0.agent.engine.name))" } ?? "Clef, through the judgment's questions,"
        let counts = ["go on", "step in", "stop"].map { kind in "\(answers.filter { $0.answer.kind == kind }.count) \(kind)" }.joined(separator: ", ")
        let unreadable = (seat.map { ($0.gate.overseer as? OMLXPlanner)?.unreadable ?? ($0.gate.overseer as? ClaudePlanner)?.unreadable ?? 0 }) ?? 0
        run.note("oversight: \(who) answered \(answers.count) time\(answers.count == 1 ? "" : "s"), every \(every) steps"
            + (writes ? " and at the model's end of turn" : "") + ": \(counts)" + (unreadable > 0 ? "; \(unreadable) unreadable, each taken as go on" : "")
            + (failed > 0 ? "; \(failed) failed, and the run went on" : "")
            + "; at the signal, the signal and the judgment are the gate")
    }
}
