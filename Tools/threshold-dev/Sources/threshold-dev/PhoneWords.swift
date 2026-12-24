import ArgumentParser
import Bench
import Fields
import Foundation
import MockKit
import Orchestrator
import Wording

extension PhoneCommand {
    /// P2's measure (milestone 9, C1): the phone's words for every development site's commitment,
    /// written by Apple's on-device model on this Mac and checked by code.
    struct Words: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Measure the phone's text on every development commitment (milestone 9, C1).",
            discussion: """
                Walks each development site's asks that end at a commitment (Eval/scenarios, originals and outlined) \
                to their signal in process, keeps the commitment's facts and the site's words for the act, and has \
                Apple's on-device model word them \
                as the approval sheet would, through FoundationModels on this Mac. Each text is checked by code \
                (every fact shown once, in order, nothing invented); a failing one is replaced by the facts' \
                "label: value" lines. --facts adds commitments written as facts (a JSON list of lists), such as the \
                probe's bid. Prints counts, seconds and the checks' problems by kind, never a text or a value; --titles \
                writes each title beside the site's own act to a file, to be read by eye.
                """
        )

        @Option(help: "A JSON file: a list of commitments, each a list of facts, worded beside the sites'.") var facts: [String] = []
        @Option(help: "The site's name for the --facts commitments, as its record would hold it.") var site: String?
        @Option(help: "Word only the first N commitments (all by default).") var limit: Int?
        @Option(help: "The moment: approve, done, found or stopped.") var moment = "approve"
        @Option(help: "Write each commitment's title beside the site's own act to this file, as tab-separated lines.") var titles: String?

        struct Item {
            var name: String
            var site: String?
            var action: String?
            var facts: [Fact]
            var today: Date
        }

        func run() async throws {
            guard let moment = WordingRequest.Moment(rawValue: moment) else { throw ValidationError("no moment \(moment)") }
            let writer = ModelWording()
            if let reason = await writer.unavailable() { throw ValidationError("Apple's on-device model is unavailable here: \(reason)") }
            var items = try await Self.siteItems()
            print("[words] \(items.count) commitment(s) from the development sites")
            for path in facts {
                let lists = try JSONDecoder().decode([[Fact]].self, from: Data(contentsOf: URL(filePath: path)))
                items += lists.enumerated().map { Item(name: "\(URL(filePath: path).lastPathComponent) #\($0.offset + 1)", site: site, facts: $0.element, today: Date()) }
                print("[words] \(lists.count) commitment(s) from \(URL(filePath: path).lastPathComponent)")
            }
            if let limit { items = Array(items.prefix(limit)) }

            var written = 0, failed = 0, unwritten = 0
            var seconds: [Double] = []
            var problems: [String: Int] = [:]
            var failedBy: [String: Int] = [:]
            var doubled: [String: Int] = [:]
            var missing: [String: Int] = [:]
            // A measure, never a check on what's shown (C2): lines of passing texts that are one
            // fact's value alone, which no one can read ("14", "$60.00"), by the value's type.
            var lines = 0
            var titled = ["ask\tsite\tact\tshown\ttitle\tnot shown"]
            var alone: [String: Int] = [:]
            for (index, item) in items.enumerated() {
                let rendering = Rendering(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!, now: item.today)
                let request = WordingRequest(moment: moment, site: item.site, action: item.action, facts: rendering.shown(item.facts))
                // The sheet's own title, as the app words it: the site's words for the act, and the site.
                let act = request.act ?? "Approve this"
                let worded = await PhoneWords.word(request, writer: writer, fallbackTitle: { $0.map { "\(act) at \($0)?" } ?? "\(act)?" }, locale: rendering.locale, keepRejected: true)
                seconds.append(worded.seconds)
                titled.append([item.name, item.site ?? "", item.action ?? "", worded.source.rawValue, worded.wording.title, worded.rejected?.title ?? ""].joined(separator: "\t"))
                switch worded.source {
                case .written:
                    written += 1
                    lines += worded.wording.lines.count
                    for line in worded.wording.lines { if let type = Self.alone(line, request.checked) { alone[type, default: 0] += 1 } }
                case .failedCheck:
                    failed += 1
                    failedBy[item.name, default: 0] += 1
                    for problem in worded.problems {
                        problems[Self.kind(problem), default: 0] += 1
                        if case .shownAgain(let fact) = problem, let text = worded.rejected { doubled[Self.doubled(fact, request.checked, text), default: 0] += 1 }
                        if case .notShown(let fact) = problem, let text = worded.rejected { missing[Self.missing(fact, request.checked, text), default: 0] += 1 }
                    }
                case .noWriter: unwritten += 1
                }
                if (index + 1) % 25 == 0 { print("[words] \(index + 1) of \(items.count): \(written) passed so far") }
            }
            if let titles { try titled.joined(separator: "\n").write(toFile: titles, atomically: true, encoding: .utf8) }
            seconds.sort()
            func at(_ q: Double) -> String { seconds.isEmpty ? "-" : String(format: "%.2f", seconds[min(seconds.count - 1, Int(Double(seconds.count) * q))]) }
            print("[words] \(items.count) commitment(s): \(written) passed the check, \(failed) failed it and showed the fallback, \(unwritten) had no text from the model")
            print("[words] seconds a text: median \(at(0.5)), 90th percentile \(at(0.9)), longest \(at(1.0))")
            for (kind, count) in problems.sorted(by: { $0.value > $1.value }) { print("[words] problem \(kind): \(count)") }
            for (where_, count) in doubled.sorted(by: { $0.value > $1.value }) { print("[words] shown again, \(where_): \(count)") }
            for (where_, count) in missing.sorted(by: { $0.value > $1.value }) { print("[words] not shown, \(where_): \(count)") }
            let lone = alone.values.reduce(0, +)
            print("[words] lines that are a value alone, in the texts that passed: \(lone) of \(lines)\(lone == 0 ? "" : " (" + alone.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + ")")")
            for (name, _) in failedBy.sorted(by: { $0.key < $1.key }) { print("[words] fell back: \(name)") }
        }

        /// The type of the fact whose value `line` is alone, by its renderings, ignoring case and a
        /// last full stop; nil when the line says more. Its words are never printed.
        static func alone(_ line: String, _ facts: [ShownFact]) -> String? {
            func bare(_ text: String) -> String {
                var text = WordingCheck.normalized(text).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasSuffix(".") { text.removeLast() }
                return text
            }
            let shown = bare(line)
            return facts.first { $0.renderings.contains { bare($0) == shown } }.map { $0.label.isEmpty ? "the site" : "\($0.kind)" }
        }

        /// A fact not shown, by its type alone, never its words: in the title all the same (its
        /// place went to another fact), or nowhere; and whether another fact shares its value.
        static func missing(_ fact: Int, _ facts: [ShownFact], _ text: Wording) -> String {
            let forms = facts[fact].renderings.map { $0.lowercased() }
            let inTitle = forms.contains { text.title.lowercased().contains($0) }
            let shared = facts.indices.contains { $0 != fact && facts[$0].renderings.contains { forms.contains($0.lowercased()) } }
            let which = facts[fact].label.isEmpty && fact == 0 ? "the site" : "a \(facts[fact].kind) fact"
            return "\(which), \(inTitle ? "its value in the title" : "its value nowhere")\(shared ? ", another fact's value the same" : "")\(text.lines.count == WordingCheck.maxLines ? ", four lines" : "")"
        }

        /// Where a fact shown again was, by place and the fact's type alone, never its words:
        /// the title and a line, or lines only; the site or another fact.
        static func doubled(_ fact: Int, _ facts: [ShownFact], _ text: Wording) -> String {
            let forms = facts[fact].renderings.map { $0.lowercased() }
            func holds(_ piece: String) -> Bool { forms.contains { piece.lowercased().contains($0) } }
            let inTitle = holds(text.title), lines = text.lines.filter(holds).count
            let place = inTitle ? (lines > 0 ? "title and a line" : "twice in the title") : "\(lines) lines"
            let which = facts[fact].label.isEmpty && fact == 0 ? "the site" : "a \(facts[fact].kind) fact"
            let inside = facts.indices.contains { $0 != fact && facts[$0].renderings.contains { other in forms.contains { other.lowercased().contains($0) && other.lowercased() != $0 } } }
            return "\(which), \(place)\(inside ? ", inside another fact's value" : "")"
        }

        /// A problem's kind, without the fact it names.
        static func kind(_ problem: WordingCheck.Problem) -> String {
            switch problem {
            case .notShown: "a fact not shown"
            case .shownAgain: "a fact shown again"
            case .outOfOrder: "facts out of order"
            case .invented(let what): "an invented \(what.rawValue)"
            case .shape(let shape): "the shape, \(shape.rawValue)"
            }
        }

        /// Every development site's asks that end at a commitment (`DevelopmentCommitments`).
        static func siteItems() async throws -> [Item] {
            try await DevelopmentCommitments.all().map { Item(name: $0.name, site: $0.site.name, action: $0.commitment.action, facts: $0.commitment.facts, today: $0.today) }
        }
    }
}

/// Every development site's asks that end at a commitment, walked in process to their signal,
/// as the kit path makes the commitment (`CommitmentFactsTests`' walk): P2's measure (milestone
/// 9, C1) and auth-sim's every-site round (C2).
enum DevelopmentCommitments {
    struct Item {
        /// The ask's id.
        var name: String
        var site: KitSpec
        var commitment: Commitment
        /// What its sheet marks as chosen for the person when nothing was decided (C3).
        var undecided: [Int]
        var today: Date
    }

    /// `firstPerSite`: each site's first ask that reaches its signal, alone.
    static func all(firstPerSite: Bool = false) async throws -> [Item] {
        let eval = Repository.root.appending(path: "Eval")
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-words-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var items: [Item] = []
        for name in ["scenarios", "originals", "outlined"] {
            for file in try ScenarioFolder.load(eval.appending(path: name)) {
                guard let today = ScenarioCheck.today(file) else { continue }
                for ask in file.asks {
                    guard let expects = ask.expects else { continue }
                    let run = try await KitSelfCheck.run(file.site, variant: ask.variant, expect: expects, commit: false,
                                                         folder: folder.appending(path: ask.id), today: today, timeZone: TimeZone(identifier: "UTC")!)
                    guard let signalled = run.signalled else { continue }
                    // Through A2's converter, as a run's signal reaches the phone.
                    let commitment = ThresholdSignal(kit: signalled, site: file.site).commitment
                    let undecided = Undecided.places(in: commitment.facts, pairs: [], decided: [], byRole: true, spec: file.site, calendar: KitCalendar(today: today, timeZone: TimeZone(identifier: "UTC")!))
                    items.append(Item(name: ask.id, site: file.site, commitment: commitment, undecided: undecided, today: today))
                    if firstPerSite { break }
                }
            }
        }
        return items
    }
}
