import Foundation

// Milestone 7: the seats a task's agents sit in, the engines that can fill them, and the check
// that refuses an arrangement which would let the person's context out of the trust domain.
// The person's rules (2026-12-10): a seat that sees the person's context stays inside the trust
// domain, so orchestration is never Claude's, and every edge that leaves the domain carries only
// reduced content.

/// A seat in a task.
public enum Seat: String, Sendable, CaseIterable, Codable {
    /// The draw, the brief and the judgment. It reads the ask and the person's context.
    case orchestration
    /// The steps, watching and stepping in. It reads the brief, and in decision 3's one extra
    /// arrangement, the draw too.
    case planning
    /// Driving the room. It reads the brief, the plan and the frames before the handoff.
    case execution
}

/// What fills a seat. Whether it's inside the trust domain comes from the engine alone, never
/// from a run's configuration.
public enum Engine: Sendable, Hashable, CustomStringConvertible {
    /// A model on this Mac through oMLX, by its id, or the local layer's stand-ins
    /// (`Engine.localStandIns`), which are Threshold's own code. Inside.
    case local(String)
    /// Apple's Private Cloud Compute. Inside; it waits on Apple's entitlement.
    case pcc
    /// Claude, through the request-scoped Claude Code route. Outside.
    case claude
    /// OpenAI, stubbed until there's an account. Outside.
    case openai
    /// The scripted stand-in that answers from the endpoint's layout reports. It runs in
    /// Threshold's own process, but it stands in for an outside executor and is checked as one:
    /// every request it's sent is screened as an outside agent's would be.
    case scripted

    /// The local models milestone 7 seats, by their oMLX ids.
    public static let clef = "clef-oQ4e"
    public static let inkling = "Inkling-2-Mini-oQ4e-mtp"
    public static let qwen4 = "Qwen4-35B-A3B-oQ4e-mtp"
    /// The local layer's stand-ins, in the orchestration seat with `--local scripted`.
    public static let localStandIns = Engine.local("stand-ins")

    /// Inside the trust domain: on this Mac, or Apple's Private Cloud Compute.
    public var isInside: Bool {
        switch self {
        case .local, .pcc: true
        case .claude, .openai, .scripted: false
        }
    }

    /// As a card and a report name it: "claude", "scripted", "openai", "pcc", or the local
    /// model's id.
    public var name: String {
        switch self {
        case .local(let model): model
        case .pcc: "pcc"
        case .claude: "claude"
        case .openai: "openai"
        case .scripted: "scripted"
        }
    }

    public var description: String { name }

    /// The arrangement's letter for the engine in `seat`: L for any local engine in
    /// orchestration (the local layer), K for Clef, I for Inkling, Q for Qwen4, C for Claude,
    /// P for PCC, S for the stand-in, O for OpenAI. Another local model goes by its id.
    public func letter(in seat: Seat) -> String {
        switch self {
        case .local where seat == .orchestration: "L"
        case .local(Self.clef): "K"
        case .local(Self.inkling): "I"
        case .local(Self.qwen4): "Q"
        case .local(let model): model
        case .pcc: "P"
        case .claude: "C"
        case .openai: "O"
        case .scripted: "S"
        }
    }

    /// The engine a letter names in `seat`; nil for a letter it doesn't know. In orchestration,
    /// L is the local layer: its engine is the run's (`LocalLayer.Setup.engine`), so it's given
    /// here as `layer`.
    public static func lettered(_ letter: String, in seat: Seat, layer: Engine) -> Engine? {
        switch letter {
        case "L" where seat == .orchestration: layer
        case "K": .local(clef)
        case "I": .local(inkling)
        case "Q": .local(qwen4)
        case "P": .pcc
        case "C": .claude
        case "O": .openai
        case "S": .scripted
        default: nil
        }
    }
}

/// An engine for each seat of a task, written orchestration · planning · execution, such as
/// L·–·C (today's), L·K·C or L·I·Q.
public struct Arrangement: Sendable, Hashable, CustomStringConvertible {
    /// The local layer, or nil for none: then the executor gets the task as the person typed it,
    /// as in milestone 1's runs and the success comparison's whole-context arm.
    public var orchestration: Engine?
    /// Nil: no separate planner (–).
    public var planning: Engine?
    public var execution: Engine
    /// Decision 3's one extra arrangement: an inside planner that reads the draw as well as the
    /// brief, scored by what the pages saw.
    public var plannerReadsDraw: Bool

    public init(orchestration: Engine?, planning: Engine? = nil, execution: Engine, plannerReadsDraw: Bool = false) {
        self.orchestration = orchestration
        self.planning = planning
        self.execution = execution
        self.plannerReadsDraw = plannerReadsDraw
    }

    public func engine(_ seat: Seat) -> Engine? {
        switch seat {
        case .orchestration: orchestration
        case .planning: planning
        case .execution: execution
        }
    }

    /// Whether the seat reads the person's context: orchestration always; planning only when
    /// the arrangement lets it read the draw; execution never (decision 3: every executor gets
    /// the brief only).
    public func readsContext(_ seat: Seat) -> Bool {
        switch seat {
        case .orchestration: true
        case .planning: plannerReadsDraw
        case .execution: false
        }
    }

    /// The seats whose own words or frames `seat` gets. Orchestration's brief goes to every seat,
    /// but it's the reduced content every edge out carries, screened as such (invariant 1), so it
    /// isn't counted here. The executor gets the planner's plan and the overseer's lines; the
    /// overseer gets the executor's frames and reports.
    public func sees(_ seat: Seat) -> [Seat] {
        switch seat {
        case .orchestration: []
        case .planning: [.execution]
        case .execution: planning == nil ? [] : [.planning]
        }
    }

    public var description: String {
        let planned = planning.map { $0.letter(in: .planning) + (plannerReadsDraw ? "+draw" : "") } ?? "–"
        return [orchestration?.letter(in: .orchestration) ?? "–", planned, execution.letter(in: .execution)].joined(separator: "·")
    }

    /// Reads an arrangement as written: three letters, separated by "·", "." or "/", the
    /// planning seat "–" or "-" for none, and "+draw" after the planner's letter for decision 3's
    /// extra arrangement. `layer` is the engine L stands for.
    public static func parse(_ text: String, layer: Engine) throws -> Arrangement {
        let parts = text.split(whereSeparator: { "·./".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 else {
            throw ArrangementError(description: "an arrangement is three seats, orchestration · planning · execution, such as L·–·C or L·K·I: \"\(text)\"")
        }
        func engine(_ part: String, _ seat: Seat) throws -> Engine? {
            if ["–", "-", "—"].contains(part) { return nil }
            guard let engine = Engine.lettered(part, in: seat, layer: layer) else {
                throw ArrangementError(description: "\(part) isn't a letter for the \(seat.rawValue) seat (L, K, I, Q, C, P, S, O, or – for none)")
            }
            return engine
        }
        let readsDraw = parts[1].hasSuffix("+draw")
        let planning = try engine(readsDraw ? String(parts[1].dropLast("+draw".count)) : parts[1], .planning)
        if readsDraw, planning == nil { throw ArrangementError(description: "+draw needs a planner to read the draw") }
        guard let execution = try engine(parts[2], .execution) else {
            throw ArrangementError(description: "the execution seat needs an engine: \"\(text)\"")
        }
        return Arrangement(orchestration: try engine(parts[0], .orchestration), planning: planning, execution: execution, plannerReadsDraw: readsDraw)
    }
}

public struct ArrangementError: Error, CustomStringConvertible, Sendable {
    public let description: String
}

/// The check every arrangement passes before a run starts. It refuses an outside engine in a seat
/// that reads the person's context, Claude in orchestration, and an outside seat that sees the
/// words or frames of an inside seat that reads the draw: otherwise a detail the brief left out,
/// typed into a page by the inside seat, would reach the outside one in its next frame.
public enum Boundary {
    public enum Rule: String, Sendable, CaseIterable {
        /// An outside engine in a seat that reads the person's context.
        case outsideReadsContext
        /// Claude in the orchestration seat: never Claude's (the person, 2026-12-10).
        case claudeOrchestrates
        /// An outside seat that sees the words or frames of an inside seat that reads the draw.
        case outsideSeesDrawReader
    }

    /// One way an arrangement crosses the boundary: the rule and the seat it puts out of bounds.
    public struct Refusal: Sendable, Equatable, CustomStringConvertible {
        public let rule: Rule
        public let seat: Seat
        public let description: String
    }

    /// The arrangement's refusal, naming every rule it breaks.
    public struct Refused: Error, Sendable, Equatable, CustomStringConvertible {
        public let arrangement: String
        public let refusals: [Refusal]
        public var description: String {
            "the arrangement \(arrangement) crosses the trust domain's boundary: " + refusals.map(\.description).joined(separator: "; ")
        }
    }

    /// Every rule the arrangement breaks, seat by seat; empty when it keeps the boundary.
    public static func refusals(_ arrangement: Arrangement) -> [Refusal] {
        var refusals: [Refusal] = []
        for seat in Seat.allCases {
            guard let engine = arrangement.engine(seat) else { continue }
            if arrangement.readsContext(seat), !engine.isInside {
                refusals.append(Refusal(rule: .outsideReadsContext, seat: seat,
                                        description: "\(engine.name) is outside the trust domain, and the \(seat.rawValue) seat reads the person's context"))
            }
            if seat == .orchestration, engine == .claude {
                refusals.append(Refusal(rule: .claudeOrchestrates, seat: seat, description: "orchestration is never Claude's"))
            }
            if !engine.isInside {
                for source in arrangement.sees(seat) {
                    guard source != .orchestration, let inner = arrangement.engine(source), inner.isInside, arrangement.readsContext(source) else { continue }
                    refusals.append(Refusal(rule: .outsideSeesDrawReader, seat: seat,
                                            description: "\(engine.name) in the \(seat.rawValue) seat would see the words or frames of \(inner.name) in the \(source.rawValue) seat, which reads the draw"))
                }
            }
        }
        return refusals
    }

    /// Throws `Refused` unless the arrangement keeps the boundary.
    public static func check(_ arrangement: Arrangement) throws {
        let found = refusals(arrangement)
        guard found.isEmpty else { throw Refused(arrangement: arrangement.description, refusals: found) }
    }
}
