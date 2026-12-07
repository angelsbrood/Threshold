import Foundation
import Local
import Loop
import Providers

/// The local layer's judgment, in shadow (milestone 4, items 1 and 3). The brief acts
/// (`RunBrief`); the judgment changes nothing yet: the handoff follows the loop's own ending.
/// Item 4 makes it act.
/// - The judgment is of the loop's last frame, against the brief, at its decision point: the
///   checkout signal, or the model ending its turn. A run that hits its step limit has none.
/// - Then the layer closes, before the handoff: any later request to oMLX is refused.
/// The report gives it by its shape: the judge's numbers and time. With oMLX, the wire's log is
/// checked too.
@MainActor
final class LocalShadow {
    let layer: LocalLayer
    /// The brief the provider got, which the judge judges against.
    private let brief: String
    private(set) var judgment: Judgment?
    private(set) var closedAt: Date?

    /// `layer` has written `brief`, through its wire.
    init(_ layer: LocalLayer, brief: String) {
        self.layer = layer
        self.brief = brief
    }

    /// Judges the loop's last frame at its decision point, reports it, and closes the layer.
    func judge(_ run: RoomCheck, outcome: TaskLoop.Outcome, frames: FrameLog) async {
        defer { close() }
        let point: DecisionPoint
        switch outcome.endState {
        case .readyForAuthorization: point = .checkoutSignal
        case .modelEnded: point = .modelEnded
        case .stepLimit:
            run.note("     no judgment: the loop hit its step limit, which isn't a decision point")
            return
        }
        guard let (png, which) = Self.lastFrame(outcome, frames: frames) else {
            run.fail("the local layer judged the loop's last frame before the handoff: the loop took no frame")
            return
        }
        let started = ContinuousClock.now
        do {
            let judgment = try await layer.judge.judge(frame: png, brief: brief, at: point)
            self.judgment = judgment
            run.note("     judgment by \(layer.judge.name) at \(point == .checkoutSignal ? "the checkout signal" : "the model's end of turn"), of \(which): \(judgment.summary); \(judgment.escalated ? "escalated" : "not escalated"), in \(started.duration(to: .now).brief)")
            run.check(true, "the local layer judged the loop's last frame before the handoff")
        } catch {
            run.fail("the local layer judged the loop's last frame before the handoff: \(error)")
        }
    }

    /// From now on, every request to the local models is refused. The first call's time stands.
    func close() {
        layer.close()
        if closedAt == nil { closedAt = Date() }
    }

    /// With oMLX: what the wire logged, checked. Every request went before the layer closed,
    /// was sent (so it carried `X-oMLX-Cache-Store: off`), and is one the layer made.
    func reportWire(_ run: RoomCheck) {
        guard let wire = layer.wire else { return }
        let records = wire.records
        let closedAt = closedAt ?? Date()
        let late = records.filter { $0.time >= closedAt }
        run.check(late.isEmpty, "every request to oMLX came before the layer closed for the handoff (\(records.count))" + (late.isEmpty ? "" : ": \(late.count) after"))
        let unsent = Dictionary(grouping: records.filter { $0.outcome != .sent }, by: \.outcome)
        run.check(unsent.isEmpty, "every request to oMLX was sent with X-oMLX-Cache-Store: off, none refused, tripped or failed"
                  + (unsent.isEmpty ? "" : ": " + unsent.map { "\($0.value.count) \($0.key.rawValue)" }.sorted().joined(separator: ", ")))
        // The brief went through the wire before the room started (`RunBrief`).
        let made = 1 + (judgment.map { $0.escalated ? 2 : 1 } ?? 0)
        let sent = records.filter { $0.outcome == .sent }.count
        run.check(sent == made, "the wire's log holds each request the layer made (\(made): the brief\(judgment.map { $0.escalated ? ", Clef, Inkling" : ", Clef" } ?? ""))" + (sent == made ? "" : ": it holds \(sent)"))
        let images = records.map(\.images).reduce(0, +)
        run.note("     oMLX: \(records.count) request\(records.count == 1 ? "" : "s"), \(images) image\(images == 1 ? "" : "s"), \(records.map(\.bytes).reduce(0, +)) bytes, \(String(format: "%.1f", records.map(\.seconds).reduce(0, +))) s in all")
    }

    /// The newest frame the loop took, and which it was: the screenshot after its last action,
    /// or, with none, its first.
    static func lastFrame(_ outcome: TaskLoop.Outcome, frames: FrameLog) -> (Data, String)? {
        if let last = outcome.history.last { return (last.screenshot.png, "the frame after step \(last.step)'s action") }
        guard let first = frames.records.first, let png = try? Data(contentsOf: frames.folder.appending(path: first.file)) else { return nil }
        return (png, "the loop's first frame")
    }
}
