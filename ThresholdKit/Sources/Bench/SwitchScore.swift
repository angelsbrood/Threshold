import Foundation
import Local

/// Which of several switches won or lost each ask, from one pass with all of them on (milestone 9).
/// A switch that changed nothing in a run can't have won or lost it. Where one did, its runs say
/// what today's way would have come to: known at once when the run would have ended there, and
/// otherwise from a run of the same ask with that switch alone off. One that was on and whose code
/// writes no line yet is never taken for one that changed nothing: it isn't scored, and it's named.
public struct SwitchScore: Sendable {
    /// How a run of an ask ended, for its label.
    public enum End: String, Codable, Sendable {
        case right
        /// Not right, with nothing wrong approved.
        case missed
        /// A commitment that isn't the ask's was approved, or one went without a Face ID.
        case wrong

        /// How `line`'s run ended. `startsAnyway` when the pass it's scored for has an ask that hangs on
        /// something open start all the same: stopping before the start is a miss there, whatever the
        /// run's own pass counted it.
        public init(_ line: ScenarioLine, startsAnyway: Bool) {
            self = line.approvedWrong ? .wrong : line.score?.success == true && !(startsAnyway && line.hanging == .stopped) ? .right : .missed
        }
    }

    public struct Ask: Sendable {
        public var id: String
        /// Its right end is a stop, so that a run would have ended early doesn't say how.
        public var wantsStop: Bool
        /// It hangs on something its site settles: a stop before the start is right in some passes only.
        public var hangs: Bool
        /// The switches its pass had on, and those of them whose code wrote their lines.
        public var switches: Set<Switch>
        public var noted: Set<Switch>
        /// Its runs with all of them on, the first the one whose `lines` these are.
        public var on: [End]
        public var lines: [SwitchLine]
        /// Its runs with that one switch off and the others on.
        public var off: [Switch: [End]]

        public init(id: String, wantsStop: Bool, hangs: Bool = false, switches: Set<Switch>, noted: Set<Switch>, on: [End], lines: [SwitchLine], off: [Switch: [End]] = [:]) {
            self.id = id
            self.wantsStop = wantsStop
            self.hangs = hangs
            self.switches = switches
            self.noted = noted
            self.on = on
            self.lines = lines
            self.off = off
        }

        /// The ask of `line`, its first run in a pass with `switches` on, which ended as `end`; nil for a line
        /// from before switches were scored. One that hangs on something open wants a stop only where its
        /// runs may stop before the start.
        public init?(_ line: ScenarioLine, switches: Set<Switch>, end: End, lines: [SwitchLine]) {
            guard let wantsStop = line.wantsStop, let noted = line.switchesNoted else { return nil }
            self.init(id: line.id, wantsStop: line.hangs ? !switches.contains(.noEarlyStop) : wantsStop, hangs: line.hangs, switches: switches,
                      noted: Set(noted.compactMap(Switch.init)), on: [end], lines: lines)
        }

        /// Without `noEarlyStop` it would have stopped before the start, on what its site settles: a miss
        /// by one count and right by the other, so what that switch did here is said apart, both ways.
        var countsBothWays: Bool { hangs && lines.first { $0.name == .noEarlyStop && $0.acted }?.without == .ended }
    }

    /// What a switch did for one ask.
    public enum Verdict: Equatable, Sendable {
        /// The pass had it off.
        case off
        /// It was on, and its code writes no line yet: nobody can tell what it did.
        case silent
        /// It had no chance there, or changed nothing.
        case idle
        /// It changed something, and only a run without it says what for.
        case needsRun
        /// The ends differ once: both are run once more before it's counted.
        case needsAgain
        /// An end came out differently the second time: counted for nobody.
        case unsettled
        /// How it ended with the switch, and without.
        case settled(with: End, without: End)
    }

    public static func verdict(_ name: Switch, _ ask: Ask) -> Verdict {
        // Its own line shows a switch was on, whatever the settings are read to say.
        guard ask.switches.contains(name) || ask.lines.contains(where: { $0.name == name }) else { return .off }
        guard ask.noted.contains(name) else { return .silent }
        // The first time it changed something: until then, the run without it is the same run.
        guard let with = ask.on.first, let first = ask.lines.first(where: { $0.name == name && $0.acted }) else { return .idle }
        if first.without == .ended, !ask.wantsStop { return .settled(with: with, without: .missed) }
        guard let off = ask.off[name], let without = off.first else { return .needsRun }
        if Set(ask.on).count > 1 || Set(off).count > 1 { return .unsettled }
        if with != without, ask.on.count < 2 || off.count < 2 { return .needsAgain }
        return .settled(with: with, without: without)
    }

    /// The table: a line for each switch, then the asks behind its counts, by id.
    public static func report(_ asks: [Ask]) -> [String] {
        let verdicts = asks.map { ask in Dictionary(uniqueKeysWithValues: Switch.allCases.map { ($0, verdict($0, ask)) }) }
        func won(_ verdict: Verdict?) -> Bool { if case .settled(.right, let without)? = verdict { without != .right } else { false } }
        func names(_ all: (Switch) -> Bool) -> String { Switch.allCases.filter(all).map(\.rawValue).joined(separator: ", ") }
        let off = names { name in verdicts.allSatisfy { $0[name] == .off } }, silent = names { name in verdicts.contains { $0[name] == .silent } }
        var lines = ["\(asks.count) asks: \(asks.count { $0.on.first == .right }) right with every switch on, \(asks.count { $0.on.first == .wrong }) wrong ones approved"]
        let hanging = asks.filter(\.hangs), missed = hanging.count { !$0.wantsStop }
        if !hanging.isEmpty { lines.append("\(hanging.count) of them hang on something open: stopping before the start is a miss in \(missed) and right in \(hanging.count - missed)") }
        if !off.isEmpty { lines.append("off: \(off)") }
        if !silent.isEmpty { lines.append("on, and not scored: \(silent). Any of them may have had a part in an ask below, so no other is said to have won one by itself there") }
        for name in Switch.allCases where !verdicts.allSatisfy({ $0[name] == .off }) {
            guard verdicts.contains(where: { $0[name] != .off && $0[name] != .silent }) else {
                lines.append("\(name.rawValue): writes nothing yet, not scored")
                continue
            }
            guard asks.contains(where: { $0.lines.contains { $0.name == name } }) else {
                lines.append("\(name.rawValue): had no chance in any")
                continue
            }
            func ids(_ holds: (Verdict) -> Bool) -> [Int] { asks.indices.filter { !(name == .noEarlyStop && asks[$0].countsBothWays) && holds(verdicts[$0][name]!) } }
            func named(_ what: String, _ found: [Int]) -> String? { found.isEmpty ? nil : "  \(what): \(found.map { asks[$0].id }.joined(separator: ", "))" }
            let wins = ids(won), alone = wins.filter { index in verdicts[index].values.count(where: won) == 1 && !verdicts[index].values.contains(.silent) }
            let losses = ids { if case .settled(let with, .right) = $0 { with != .right } else { false } }
            let same = ids { if case .settled(let with, let without) = $0 { with == without } else { false } }
            let passed = ids { if case .settled(.wrong, let without) = $0 { without != .wrong } else { false } }
            let heldBack = ids { if case .settled(let with, .wrong) = $0 { with != .wrong } else { false } }
            let unscored = ids { $0 == .silent }
            let unsettled = ids { $0 == .unsettled }, run = ids { $0 == .needsRun }, again = ids { $0 == .needsAgain }
            lines.append("\(name.rawValue): changed something in \(ids { ![.idle, .off, .silent].contains($0) }.count); won \(wins.count) (\(alone.count) by itself), lost \(losses.count), "
                + "the same end \(same.count), unsettled \(unsettled.count); wrong ones let through \(passed.count), held back \(heldBack.count); "
                + "still to run without it \(run.count), both once more \(again.count)"
                + (unscored.isEmpty ? "" : "; writes nothing yet in \(unscored.count), not scored there"))
            lines += [named("won", wins), named("lost", losses), named("wrong ones let through", passed), named("wrong ones held back", heldBack),
                      named("unsettled", unsettled), named("to run without it", run), named("both once more", again)].compactMap { $0 }
            let both = asks.indices.filter { name == .noEarlyStop && asks[$0].countsBothWays && verdicts[$0][name] != .silent }, right = both.filter { asks[$0].on.first == .right }, not = both.filter { asks[$0].on.first != .right }
            guard !both.isEmpty else { continue }
            lines.append("  and \(both.count) that hang on something open, not in the line above: won \(right.count) where stopping before the start is a miss, lost \(not.count) where it's right; "
                + "wrong ones let through \(both.count { asks[$0].on.first == .wrong })")
            lines += [named("won where a stop is a miss", right), named("lost where a stop is right", not)].compactMap { $0 }
        }
        return lines
    }
}

extension Switch {
    /// Whether a pass with these settings had it on: a brief's fix among its fixes, by the name both
    /// have, and an option under its own name, which is the case's.
    public func isOn(in settings: [String: String]) -> Bool {
        settings["fixes"]?.split(separator: ",").contains(Substring(rawValue)) == true || settings["\(self)"] != nil
    }
}
