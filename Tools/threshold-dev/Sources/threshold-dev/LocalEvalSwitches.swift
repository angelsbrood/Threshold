import ArgumentParser
import Bench
import Foundation
import Local
import Providers

extension LocalCommand.Eval {
    /// Which switch won or lost each ask (milestone 9). Asks no model and starts no room.
    struct Switches: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "What each switch won or lost, from scenarios passes with all of them on and passes with one off.",
            discussion: """
                Reads each pass's results.jsonl and each run's switches.jsonl. A switch that changed nothing in a run did \
                nothing for its ask, and one whose code writes no line yet is named and not scored. One that kept a run from ending there has its other end known. For any other it says \
                which asks to run again with that switch alone off, their local layer's answers given again (--again), and \
                reads those passes with --without. Where the two ends differ, both are run once more before they're counted.
                """
        )
        @Argument(help: "The passes with every switch on, the first run of each ask the one whose lines are read.") var folders: [String]
        @Option(help: "A pass with one switch off and the others on, as act-again=FOLDER. Repeatable.") var without: [String] = []
        @Option(help: "Ends read by hand, which stand over the tool's: a JSON object from PASS'S FOLDER/ask to right, missed or wrong.") var read: String?

        func run() async throws {
            let byHand = try read.map { try JSONDecoder().decode([String: SwitchScore.End].self, from: Data(contentsOf: URL(filePath: $0))) } ?? [:]
            var asks: [String: SwitchScore.Ask] = [:], order: [String] = [], used: Set<String> = []
            func runs(_ path: String, without: Switch? = nil) throws -> [(line: ScenarioLine, end: SwitchScore.End, lines: [SwitchLine], on: Set<Switch>)] {
                let folder = URL(filePath: path)
                let (header, lines) = try ResultsLog<ScenarioLine>.read(folder)
                guard header.configuration.kind == "scenarios" else { throw ValidationError("\(path) is a \(header.configuration.kind) pass, not a scenarios one") }
                let on = Set(Switch.allCases.filter { $0.isOn(in: header.configuration.options) })
                if let without {
                    guard header.configuration.local == EvalLocal.scripted.rawValue || header.configuration.options["again"] != nil else {
                        throw ValidationError("\(path) wasn't run with --again: its local layer drew anew, and \(without.rawValue) would be scored by that too")
                    }
                    let asked = try lines.flatMap { line -> [LocalWire.Record] in
                        let log = folder.appending(path: line.folder).appending(path: "local.jsonl")
                        return FileManager.default.fileExists(atPath: log.path) ? try JSONLines<LocalWire.Record>.read(log) : []
                    }
                    print("[switches] \(folder.lastPathComponent), without \(without.rawValue): \(asked.count { $0.kept == true }) of the local layer's \(asked.count) questions had a kept answer")
                }
                return try lines.filter { !$0.withheld }.map { line in
                    if let error = line.error { throw ValidationError("\(path): \(line.id) ended with an error (\(error)): run it again first") }
                    let key = "\(folder.lastPathComponent)/\(line.id)"
                    if byHand[key] != nil { used.insert(key) }
                    let end = byHand[key] ?? SwitchScore.End(line, startsAnyway: on.contains(.noEarlyStop) || without == .noEarlyStop)
                    return (line, end, try SwitchLog.read(folder.appending(path: line.folder)), on)
                }
            }
            for path in folders {
                for run in try runs(path) {
                    if let ask = asks[run.line.id] {
                        guard ask.switches == run.on else { throw ValidationError("\(path): \(run.line.id) had other switches on than in its first run") }
                        asks[run.line.id]!.on.append(run.end)
                        continue
                    }
                    guard let ask = SwitchScore.Ask(run.line, switches: run.on, end: run.end, lines: run.lines) else { throw ValidationError("\(path) is from before switches were scored") }
                    order.append(run.line.id)
                    asks[run.line.id] = ask
                }
            }
            for text in without {
                let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, let name = Switch(rawValue: parts[0]) else {
                    throw ValidationError("--without \(text): give SWITCH=FOLDER, SWITCH one of \(Switch.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                for run in try runs(parts[1], without: name) {
                    guard let ask = asks[run.line.id] else { throw ValidationError("\(parts[1]): \(run.line.id) has no run with every switch on") }
                    guard ask.noted.contains(name) else { throw ValidationError("\(name.rawValue) writes nothing yet: nobody can tell where it acted, so a run without it isn't scored") }
                    guard !run.on.contains(name), !run.lines.contains(where: { $0.name == name }) else { throw ValidationError("\(parts[1]): \(name.rawValue) was on in \(run.line.id)") }
                    guard run.on == ask.switches.subtracting([name]) else { throw ValidationError("\(parts[1]): \(run.line.id) differs in other switches than \(name.rawValue)") }
                    asks[run.line.id]!.off[name, default: []].append(run.end)
                }
            }
            let unread = Set(byHand.keys).subtracting(used)
            guard unread.isEmpty else { throw ValidationError("--read names \(unread.count) runs none of these passes hold, such as \(unread.sorted()[0])") }
            for line in SwitchScore.report(order.map { asks[$0]! }) { print("[switches] \(line)") }
        }
    }
}
