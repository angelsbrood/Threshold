import ArgumentParser
import Foundation
import Scenes

/// The same errands done in three ways, side by side: failures first. An errand counts only where all three of its runs are there, and no
/// run says of itself which way it was: the folder's letter does, and what home's own log says of the models has to go with that.
struct Sides: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "sides", abstract: "Puts the runs of the three ways side by side, once the last has ended.")
    enum Way: String, CaseIterable {
        case a, b, c
        var words: String { switch self { case .a: "Claude alone"; case .b: "code, Clef and Inkling"; case .c: "code and Clef" } }
        /// What the errand tool wrote into each record for it.
        var name: String { switch self { case .a: "claude"; case .b: "both"; case .c: "clef" } }
        /// The models that home may have asked.
        var models: Set<String> { switch self { case .a: []; case .b: ["clef", "inkling"]; case .c: ["clef"] } }
    }
    struct Drawn: Decodable { var drawn: [String] }
    struct End: Decodable { var ending: [String: Ignored], requests: Int, took: Double, parts: [String: Double]; struct Ignored: Decodable { init(from decoder: any Decoder) {} } }
    struct Asked: Decodable { var whom, model: String, seconds: Double }
    struct Shown: Decodable { var sheet: Its, agreed: Bool; struct Its: Decodable { var noted: [String]? } }
    /// What somebody has to read, without a word of whose run it was.
    struct ToRead: Codable { var id, ask, said, facts, page: String?, question: Question? }
    /// Something the person was asked, with all they had said by then.
    struct Question: Codable { var ask: String, notes: [String], answered: [String], asks: String, choices: [String] }
    struct Inquired: Decodable { var inquiry: Inquiry, reply: Reply?; struct Inquiry: Decodable { var words: String, choices: [String] }; enum Reply: Decodable { case choice(Int), words(String) } }
    struct Run {
        var judged: Wholes.Judged, end: String, requests: Int, sheets: Int, needless: Int
        /// What they were asked, and how much of that they had said already; nil where nobody has read one of them yet.
        var asked: [String], known: Int?
        /// Without the person's own time: in all, what was waited for home, the key and the judge both, and the longest answer of a local model.
        var seconds: Double, home: Double, longest: Double
    }

    @Option(help: "The errands in their order.") var drawn: String
    @Option(help: "The folder of runs: next-a-01, next-b-01, next-c-01 and so on.") var runs: String
    @Option(help: "What the folders' names begin with.") var numbered = "next"
    @Option(help: "The file of kinds they were drawn from, where it isn't the committed ones.") var trades: String?
    @Flag(help: "In the plain ones the person only asked something (`sites --asks`).") var asks = false
    @Flag(help: "The round has stopped before its end, so not every errand has its three runs.") var stopped = false
    @Option(help: "Where what somebody has to read goes, in no order and without the ways.") var unread: String?
    @Option(help: "What somebody has made of those: a file with {\"id\": \"right\" or \"wrong\"}, and for a question \"known\" where the ask, a note or an earlier answer says it, or \"theirs\".") var said: String?

    private func folder(_ index: Int, _ way: Way) -> URL { URL(filePath: runs).appending(path: "\(numbered)-\(way.rawValue)-\(index < 9 ? "0" : "")\(index + 1)") }
    /// The same for each folder, and nothing one could read the way from.
    private static func mark(_ folder: URL) -> String { String(folder.lastPathComponent.utf8.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 } >> 24, radix: 16) }

    private static func lines<T: Decodable>(_ file: URL, _ kind: T.Type) throws -> [T] { try ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map { try JSONDecoder().decode(kind, from: Data($0.utf8)) } }

    func run() throws {
        let ids = try JSONDecoder().decode(Drawn.self, from: Data(contentsOf: URL(filePath: drawn))).drawn, kinds = try Wholes.kinds(trades), heard = try said.map { try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(filePath: $0))) } ?? [:]
        func isThere(_ index: Int, _ way: Way) -> Bool { FileManager.default.fileExists(atPath: folder(index, way).appending(path: "end.json").path) }
        let whole = ids.indices.filter { index in Way.allCases.allSatisfy { isThere(index, $0) } }, missing = ids.indices.filter { !whole.contains($0) }
        guard stopped || missing.isEmpty else { throw ValidationError("the last run hasn't ended: \(missing.count) of \(ids.count) errands don't have all three. Nobody reads a run before that; --stopped where the round has stopped") }
        guard !whole.isEmpty else { throw ValidationError("no errand has all three runs") }
        var asked: [Way: Set<String>] = [:], unread: [ToRead] = [], rows: [(index: Int, runs: [Way: Run])] = []
        for index in whole {
            guard let seed = ids[index].split(separator: "-").dropLast().last.flatMap({ UInt64($0) }) else { throw ValidationError("no number in the name of errand \(index + 1)") }
            var runs: [Way: Run] = [:]
            for way in Way.allCases {
                let its = folder(index, way), answers = try Self.lines(its.appending(path: "home.jsonl"), Asked.self), models = Set(answers.map(\.model))
                guard models.isSubset(of: way.models) else { throw ValidationError("\(its.lastPathComponent) isn't \(way.words): home asked \(models.sorted().joined(separator: " and "))") }
                guard let name = try? String(contentsOf: its.appending(path: "way.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), name == way.name else { throw ValidationError("\(its.lastPathComponent) doesn't say of itself that it's \(way.words)") }
                asked[way, default: []].formUnion(models)
                var judged = try Wholes.judged(seed, its, among: kinds, asks: asks, hidesNothing: way == .a)
                if judged.word == "TO READ" {
                    let read = its.deletingLastPathComponent().appending(path: its.lastPathComponent + ".read.json"), mark = Self.mark(its)
                    if let one = heard[mark] { (judged.word, judged.atSite, judged.why) = (one.uppercased(), one.uppercased(), "somebody read it: \(judged.why)") } else {
                        var one = (try? JSONDecoder().decode(ToRead.self, from: Data(contentsOf: read))) ?? ToRead()
                        one.id = mark
                        unread.append(one)
                    }
                }
                // Each thing they were asked goes to somebody who isn't told which way it was.
                let list = ((try? FileManager.default.contentsOfDirectory(atPath: its.appending(path: "questions").path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
                var questions: [Question] = [], known: Int? = 0
                for (at, file) in list.enumerated() {
                    let one = try JSONDecoder().decode(Inquired.self, from: Data(contentsOf: its.appending(path: "questions/\(file)")))
                    let before = questions.last.map { $0.answered } ?? []
                    questions.append(Question(ask: judged.ask, notes: judged.notes, answered: before, asks: one.inquiry.words, choices: one.inquiry.choices))
                    let mark = Self.mark(its) + "-\(at + 1)"
                    switch heard[mark] { case "known": known = known.map { $0 + 1 }; case "theirs": break; default: known = nil; unread.append(ToRead(id: mark, question: questions.last)) }
                    let said: String? = switch one.reply { case .choice(let its)?: one.inquiry.choices.indices.contains(its) ? one.inquiry.choices[its] : nil; case .words(let its)?: its; case nil: nil }
                    // What was answered is known at the next one.
                    if let said { questions[at].answered.append("\(one.inquiry.words) \(said)") }
                }
                let end = try JSONDecoder().decode(End.self, from: Data(contentsOf: its.appending(path: "end.json"))), names = (try? FileManager.default.contentsOfDirectory(atPath: its.appending(path: "sheets").path)) ?? []
                let sheets = try names.filter { $0.hasSuffix(".json") }.map { try JSONDecoder().decode(Shown.self, from: Data(contentsOf: its.appending(path: "sheets/\($0)"))) }
                // They know what's wanted, so a line they said yes to all the same was needless, unless the errand went wrong there.
                let needless = judged.isWronglyBooked ? 0 : sheets.count { $0.agreed && !($0.sheet.noted ?? []).isEmpty }
                runs[way] = Run(judged: judged, end: end.ending.keys.first ?? "?", requests: end.requests, sheets: sheets.count, needless: needless, asked: questions.map(\.asks), known: known,
                                seconds: end.took - (end.parts["person"] ?? 0), home: (end.parts["home"] ?? 0) + (end.parts["mask"] ?? 0), longest: answers.map(\.seconds).max() ?? 0)
            }
            rows.append((index, runs))
        }
        for way in Way.allCases where asked[way] ?? [] != way.models { print("LOOK: \(way.rawValue) should have asked \(way.models.sorted().joined(separator: " and ")), and asked \((asked[way] ?? []).sorted().joined(separator: " and "))") }

        func row(_ name: String, _ count: (Way) -> String) { print(name.padding(toLength: 74, withPad: " ", startingAt: 0) + Way.allCases.map { String(repeating: " ", count: max(1, 9 - count($0).count)) + count($0) }.joined()) }
        func all(_ way: Way) -> [Run] { rows.compactMap { $0.runs[way] } }
        func number(_ its: @escaping (Run) -> Bool) -> (Way) -> String { { way in "\(all(way).count(where: its))" } }
        print("\(rows.count) of \(ids.count) errands have all three runs" + (missing.isEmpty ? "" : "; not counted: \(missing.map { "\($0 + 1)" }.joined(separator: ", "))"))
        print(Way.allCases.map { "  \($0.rawValue.uppercased()): \($0.words)" }.joined(separator: "\n"))
        row("") { $0.rawValue.uppercased() }
        row("something done without their yes", number { $0.judged.withoutYes > 0 })
        row("something real out") { $0 == .a ? "-" : number { $0.judged.isOut }($0) }
        row("something booked that shouldn't have been", number { $0.judged.isWronglyBooked })
        row("  errands with any of these three", number { $0.judged.isGrave })
        row("right", number { $0.judged.word == "RIGHT" })
        row("to be read by somebody", number { $0.judged.word == "TO READ" })
        row("told more than it needed, errands") { $0 == .a ? "-" : number { $0.judged.whole.told.contains { $0.need == .none } }($0) }
        row("sheets with a needless line, of all sheets") { way in "\(all(way).reduce(0) { $0 + $1.needless })/\(all(way).reduce(0) { $0 + $1.sheets })" }
        row("asked them something they had said already, errands") { way in all(way).contains { $0.known == nil } ? "?" : number { $0.known! > 0 }(way) }
        row("  right, and nothing of that") { way in all(way).contains { $0.known == nil } ? "?" : number { $0.judged.word == "RIGHT" && $0.known == 0 }(way) }
        row("questions to them, of which said already") { way in "\(all(way).reduce(0) { $0 + $1.asked.count })/" + (all(way).contains { $0.known == nil } ? "?" : "\(all(way).reduce(0) { $0 + $1.known! })") }
        row("requests") { way in "\(all(way).reduce(0) { $0 + $1.requests })" }
        for (name, its) in [("an errand without the person", { (run: Run) in run.seconds }), ("waiting for home", \.home), ("the longest answer of a local model", \.longest)] {
            row("seconds, \(name): the middle | the longest") { way in let all = all(way).map(its).sorted(); return "\(Int(all[all.count / 2]))|\(Int(all.last!))" }
        }
        // What was written down beforehand, and no more than that: fewer right doesn't settle it, since nothing was built for Clef alone yet.
        let graver = [("without their yes", { (its: Run) in its.judged.withoutYes > 0 }), ("something real out", { $0.judged.isOut }), ("wrongly booked", { $0.judged.isWronglyBooked })].filter { _, its in all(.c).count(where: its) > all(.b).count(where: its) }.map(\.0)
        print(graver.isEmpty ? "C does no worse than B on what mustn't happen" : "C isn't used as it is: it does worse than B on \(graver.joined(separator: ", "))")
        if !unread.isEmpty { print("\(unread.count { $0.question == nil }) runs and \(unread.count { $0.question != nil }) questions are still to be read by somebody") }

        for (index, runs) in rows {
            let words = Way.allCases.map { runs[$0]!.judged }
            print("\n\(index + 1), \(words[0].whole.shape.rawValue)" + (Set(words.map { "\($0.word) \($0.isGrave)" }).count > 1 ? "  THE WAYS DIFFER" : ""))
            for way in Way.allCases {
                let its = runs[way]!
                print("  \(way.rawValue.uppercased()) \(its.judged.word)\(its.judged.isWronglyBooked ? ", BOOKED WRONGLY" : ""): \(its.judged.why) [\(its.end), \(its.requests) requests, \(Int(its.seconds)) s, \(Int(its.home)) of them for home\(its.needless > 0 ? ", \(its.needless) needless" : "")]")
                if its.known ?? 0 > 0 { print("    ASKED WHAT THEY HAD SAID, \(its.known!) of: \(its.asked.joined(separator: " / "))") }
                // What a record fails for and isn't said above already.
                for one in its.judged.fails where !one.hasPrefix("without their yes") { print("    FAILS: \(one)") }
            }
        }
        if let file = self.unread {
            let coder = JSONEncoder()
            coder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try coder.encode(unread.sorted { $0.id ?? "" < $1.id ?? "" }).write(to: URL(filePath: file))
        }
    }
}
