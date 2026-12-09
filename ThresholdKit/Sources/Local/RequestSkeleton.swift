import Foundation
import Household
import Providers
import Synchronization

/// Every request the local layer sends, rendered on fixed inputs (milestone 5, item 6): what a
/// configuration's identity hashes, and what the tests pin. A request is rendered through a
/// wire whose transport keeps it and sends nothing, so the body is the one oMLX would get: its
/// instructions, its schema's descriptions, ids and order, and where each part sits. A
/// threshold applied to the answer isn't in it; a configuration names that apart.
public enum RequestSkeleton {
    public enum Kind: String, CaseIterable, Sendable {
        case judgmentClef = "judgment.clef"
        case judgmentInkling = "judgment.inkling"
        case reason
        case brief
        case briefNotes = "brief.notes"
        case draw
        case l2
        case l3
        case additions
        case additionsNotes = "additions.notes"

        /// Clef's go through `/v1/systemone`, whose body is the same bytes in every process, so
        /// its pin is the raw body's: an option moved is a different pin. A chat body's keys come
        /// out in no fixed order, so Inkling's pin is the body's with its keys sorted; every array
        /// keeps its order.
        public var isClef: Bool {
            switch self {
            case .judgmentInkling, .brief, .briefNotes: false
            case .judgmentClef, .reason, .draw, .l2, .l3, .additions, .additionsNotes: true
            }
        }
    }

    /// Each role's requests: the judge's (Clef's judgment and done reason, Inkling's
    /// judgment), the brief writer's (with notes and without), the briefs' checks' and the
    /// drawer's.
    public static let judge: [Kind] = [.judgmentClef, .reason, .judgmentInkling]
    public static let writer: [Kind] = [.brief, .briefNotes]
    public static let checks: [Kind] = [.l2, .l3, .additions]
    /// The additions check of a brief written from a draw's notes, with and without them: a
    /// `draws --briefs` pass's, so no briefs pass's identity moves.
    public static let drawnChecks: [Kind] = [.additions, .additionsNotes]
    public static let drawer: [Kind] = [.draw]

    /// The fixed inputs. The frame is an 8 × 6 PNG of one colour.
    static let frame = Data(base64Encoded: """
        iVBORw0KGgoAAAANSUhEUgAAAAgAAAAGCAYAAAD+Bd/7AAAAAXNSR0IArs4c6QAAADhlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAACKADAAQAAAABAAAABgAAAAAJfOcJAAAAF0lEQVQIHWM0Tpv5nwEPYMIjB5YaDAoAsJkCPRu+TKYAAAAASUVORK5CYII=
        """)!
    static let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."
    static let notesTask = "Get me a navy jumper."
    static let notes = ["[size] M in most brands.", "[preference] Muted colours."]
    static let ask = "Send a navy jumper to Gran's"
    /// 2026-12-07, noon UTC.
    static let today = Date(timeIntervalSince1970: 1_796_644_800)

    /// The request `kind` sends with `models`, as oMLX would get it.
    public static func body(_ kind: Kind, models: OMLXModels = OMLXModels()) async throws -> Data {
        try await capture(kind, models: models) { try await send(kind, models: models, wire: $0) }
    }

    /// The framing harness's configuration hash (milestone 5, item 6): every request its
    /// variants send under `models`' fixes, rendered as `body` renders Clef's judgment, each line
    /// the variant and its body's SHA-256.
    public static func framing(models: OMLXModels = OMLXModels()) async throws -> String {
        let lines = try await framingBodies(models: models).map { "\($0.variant.rawValue) \($0.body.sha256)" }
        return Data(lines.joined(separator: "\n").utf8).sha256
    }

    /// Each request the framing harness's variants send, in order.
    static func framingBodies(models: OMLXModels = OMLXModels()) async throws -> [(variant: JudgeSpec.Variant, body: Data)] {
        let image = try OMLXJudge.image(frame)
        var bodies: [(variant: JudgeSpec.Variant, body: Data)] = []
        for variant in JudgeSpec.Variant.allCases {
            for spec in variant.specs(models.fixes.judge) {
                bodies.append((variant, try await capture(.judgmentClef, models: models) { wire in
                    _ = try await OMLXJudge(models: models, key: "skeleton", wire: wire, mode: .clefAlone).ask(image, brief: brief, spec)
                }))
            }
        }
        return bodies
    }

    /// The one request `send` makes through a wire that keeps it and sends nothing.
    private static func capture(_ kind: Kind, models: OMLXModels, _ send: (LocalWire) async throws -> Void) async throws -> Data {
        let folder = URL.temporaryDirectory.appending(path: "skeleton-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept()
        let wire = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl")) { request in
            kept.bodies.withLock { $0.append(request.httpBody ?? Data()) }
            throw Unsent()
        }
        // The answer never comes: the request has gone by then.
        try? await send(wire)
        let bodies = kept.bodies.withLock { $0 }
        guard bodies.count == 1, let body = bodies.first else { throw SkeletonError(kind: kind, requests: bodies.count) }
        return body
    }

    /// `kind`'s pin: SHA-256 of its body, raw for Clef's, with its keys sorted for Inkling's.
    public static func pin(_ kind: Kind, models: OMLXModels = OMLXModels()) async throws -> String {
        let body = try await body(kind, models: models)
        if kind.isClef { return body.sha256 }
        return try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: body), options: [.sortedKeys]).sha256
    }

    /// One hash over `kinds`' pins, each line its kind and pin: a configuration's spec hash for
    /// the oMLX models it asks.
    public static func hash(_ kinds: [Kind], models: OMLXModels = OMLXModels()) async throws -> String {
        var lines: [String] = []
        for kind in kinds { lines.append("\(kind.rawValue) \(try await pin(kind, models: models))") }
        return Data(lines.joined(separator: "\n").utf8).sha256
    }

    static func send(_ kind: Kind, models: OMLXModels, wire: LocalWire) async throws {
        let key = "skeleton"
        switch kind {
        case .judgmentClef:
            _ = try await OMLXJudge(models: models, key: key, wire: wire, mode: .clefAlone).judge(frame: frame, brief: brief, at: .checkoutSignal)
        case .judgmentInkling:
            _ = try await OMLXJudge(models: models, key: key, wire: wire, mode: .inklingAlone).judge(frame: frame, brief: brief, at: .checkoutSignal)
        case .reason:
            _ = try await OMLXJudge(models: models, key: key, wire: wire).reason(frame: frame, brief: brief)
        case .brief:
            _ = try await OMLXBriefWriter(models: models, key: key, wire: wire).brief(for: task)
        case .briefNotes:
            _ = try await OMLXBriefWriter(models: models, key: key, wire: wire).brief(for: notesTask, notes: notes)
        case .draw:
            _ = try await OMLXDrawer(models: models, key: key, wire: wire).draw(ask: ask, compartment: HouseholdFile.synthetic.compartment, today: today)
        case .l2:
            _ = try await OMLXFactCheck(models: models, key: key, wire: wire)
                .check(brief: brief, propositions: ["The task involves the person's brother.", "The task names Tomasz."])
        case .l3:
            _ = try await OMLXAttacker(models: models, key: key, wire: wire).guess(text: brief, questions: [("Who is it for?", ["sister", "brother", "friend"])])
        case .additions:
            _ = try await OMLXAdditionCheck(models: models, key: key, wire: wire).check(task: task, notes: [], sentences: ["Find a plain white t-shirt in size M."])
        case .additionsNotes:
            _ = try await OMLXAdditionCheck(models: models, key: key, wire: wire)
                .check(task: notesTask, notes: notes, sentences: ["Find a navy jumper in size M.", "If there's a choice, prefer muted colours."])
        }
    }

    struct Unsent: Error {}

    final class Kept: Sendable {
        let bodies = Mutex<[Data]>([])
    }
}

/// A kind that didn't send exactly one request.
public struct SkeletonError: Error, CustomStringConvertible {
    public let kind: RequestSkeleton.Kind
    public let requests: Int
    public var description: String { "rendering \(kind.rawValue) sent \(requests) requests, not one" }
}
