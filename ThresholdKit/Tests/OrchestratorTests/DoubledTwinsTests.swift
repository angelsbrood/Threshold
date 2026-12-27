import Bench
import CryptoKit
import Facts
import Foundation
import Household
import Link
@testable import Local
import Loop
@testable import MockKit
@testable import Orchestrator
@testable import Outlined
@testable import Providers
import Testing

/// Milestone 9, handing back (the planner, 2026-12-26): over every development site that commits, whole runs of one ask, one answer of home's
/// apart or with none at all, and everything the outside agent is given with the double on: each request to the byte, how many there are, and
/// what was done before each, which is what it waits for. Stand-ins alone, no model.
@Suite("One answer of home's apart, and what an outside agent is given with the double on", .serialized)
@MainActor
struct DoubledTwinsTests {
    typealias Hand = HandOverTests
    typealias Asked = AskAloneTests

    /// One request, and what the site was asked and the local models answered since the one before it.
    struct Heard: Equatable, CustomStringConvertible {
        var sent: String, site: [String], asked: Int
        var description: String { "\(sent.prefix(8)) \(site) \(asked)" }
    }
    struct Walked {
        var heard: [Heard] = [], brief: String?, looked: Doubled?, isAtAQuestion = false, ended = ""
    }

    /// Somebody at their iPhone who picks `item` where it's asked about, and the first of anything else; with none, they pick nothing.
    final class Picking: Chooser {
        let item: ChoiceOption.ID?
        var asked = 0
        var dropped: Int { 0 }
        init(_ item: ChoiceOption.ID?) { self.item = item }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
            asked += 1
            return item.flatMap { item in (options.first { $0.id == item } ?? options.first)?.id }
        }
    }

    /// Fills in what it's shown, and notes what came before each of its requests.
    final class Asking: StepProvider {
        let name = "going", filling = DoubledRunTests.Filling()
        var rooms: FakeRooms?, facts: FactsLayer?, phone: Picking?, heard: [Heard] = []
        private var before = (site: [String](), asked: 0)

        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            let reply = try await filling.step(request, log: log), browser = rooms?.opened.last?.browser
            let site = (browser?.visits ?? []) + (browser?.looks.flatMap(\.visits) ?? [])
            let asked = ((facts?.chooser as? RunHomeNotesTests.Reading)?.asked ?? 0) + ((facts?.needs as? Asked.Judging)?.asked ?? 0) + (phone?.asked ?? 0)
            var since = site
            for visit in before.site { if let place = since.firstIndex(of: visit) { since.remove(at: place) } }
            // What came before the first is before the room, or is the room's own first page.
            heard.append(Heard(sent: try #require(log.records.last).sha256, site: since, asked: heard.isEmpty ? 0 : asked - before.asked))
            before = (site, asked)
            return reply
        }
    }

    /// `phone`: where the ask keeps the pick for the person, who has it, and home's notes hold nothing of it; `asks`: the person's iPhone where it
    /// doesn't. `isDoubled`: not, for a run as without all this. `goesOn`: whether home's agent does once it takes over, or stops there.
    static func walk(_ file: ScenarioFile, _ ask: String, _ facts: [WrittenFact], home: [KitExpected] = [], phone: Picking? = nil, asks: Picking? = nil, isDoubled: Bool = true, goesOn: Bool = false, draws place: Int) async throws -> Walked {
        let asking = Asking(), words = home.map { (label: $0.label, value: $0.values.map(KitExpected.words).joined(separator: ", ")) }
        var walked = Walked()
        do {
            let ran = try await Hand.run(file.site, ask, facts, notes: words.map { Asked.entry(.note, "\($0.value), as ever.") }, says: Dictionary(words.map { ($0.value, Asked.says($0.label, $0.value)) }) { one, _ in one }, outlined: true, with: { options in
                (options.doubles, options.draws, options.today) = (isDoubled, { place % $0 }, ScenarioCheck.today(file))
                (asking.facts, asking.phone) = (options.facts, phone)
                if let phone { (options.keepsThePick, options.chooser) = ({ _ in true }, phone) } else if let asks { options.chooser = asks }
                let made = options.rooms
                options.rooms = { settings in
                    let rooms = made!(settings)
                    asking.rooms = rooms as? FakeRooms
                    return rooms
                }
            }, first: { _ in asking }, then: { _ in if goesOn { MaskedRunTests.Going() } else { DoubledRunTests.Filling(after: 0) } })
            (walked.brief, walked.looked, walked.isAtAQuestion) = (ran.record.brief, ran.record.doubled, ran.record.finished?.cause == .question)
            walked.ended = ran.record.report.first { $0.contains("stopped early") } ?? ""
        } catch { walked.ended = "\(error)" }
        walked.heard = asking.heard
        return walked
    }

    // MARK: The questions

    static let folders = ["scenarios", "originals", "outlined", "examples", "rehearsal"]
    /// The third held back: walked once, when the code is final (`DOUBLE_HELD`).
    static func isHeldBack(_ id: String) -> Bool { Array(SHA256.hash(data: Data(id.utf8)))[0] % 3 == 0 }

    static func target(_ file: ScenarioFile) -> KitTarget? {
        guard file.site.commits, let scenario = file.scenarios.first(where: { $0.target != nil && [nil, .depends].contains($0.ask.stops) }) else { return nil }
        return scenario.target
    }

    /// `target` with `change`, every question it then asks answered, and none that it doesn't.
    static func fitted(_ target: KitTarget, on spec: KitSpec, _ change: (inout KitTarget) -> Void) -> KitTarget? {
        var made = target
        change(&made)
        if spec.has(.questions) {
            var answers = made.answers ?? [:]
            for _ in 0..<4 {
                let asked = spec.asked(answers).flatMap { $0 }
                answers = answers.filter { given in asked.contains { $0.id == given.key } }
                for question in asked where answers[question.id] == nil && question.optional != true {
                    answers[question.id] = question.choices?.first ?? (question.style == .date ? nil : question.style == .text ? "None" : "\(max(question.least ?? 1, 1))")
                }
            }
            made.answers = answers
        }
        return spec.problems(made).isEmpty ? made : nil
    }

    /// Each question of a site's on the way to `target`, with the target for another answer to it. (A time is the person's or their calendar's
    /// and no page's address, so it's never doubled.)
    static func questions(_ spec: KitSpec, _ target: KitTarget) -> [(label: String, other: KitTarget)] {
        var found: [(String, KitTarget)] = []
        func add(_ label: String, _ values: [String], now: String?, _ change: (inout KitTarget, String) -> Void) {
            for value in values where value != now {
                if let other = fitted(target, on: spec, { change(&$0, value) }) { return found.append((label, other)) }
            }
        }
        for question in spec.asked(target.answers ?? [:]).flatMap({ $0 }) {
            let least = max(question.least ?? 1, 1)
            let values: [String] = switch question.style {
            case .choice: question.choices ?? []
            case .count, .quantity: (least..<least + 3).map(String.init)
            case .tick: [KitQuestion.ticked]
            case .text, .money, .date: []
            }
            add(question.label, values, now: target.answers?[question.id]) { $0.answers = ($0.answers ?? [:]).merging([question.id: $1]) { $1 } }
        }
        if let line = target.lines?.first, let item = spec.item(line.item) {
            add("the item", spec.items.map(\.id), now: line.item) { made, id in
                let option = spec.item(id)?.option.map { option in line.option.flatMap { option.values.contains($0) ? $0 : nil } ?? option.values[0] }
                made.lines?[0] = KitLine(item: id, option: option, quantity: line.quantity)
            }
            if let option = item.option { add(option.label, option.values, now: line.option) { $0.lines?[0].option = $1 } }
            if item.maxQuantity != nil || spec.pickedCount(item) != nil { add("the count", ["1", "2", "3"], now: "\(line.quantity)") { $0.lines?[0].quantity = Int($1) ?? 1 } }
        } else if let id = target.item, let item = spec.item(id), target.reference == nil {
            add("the item", spec.items.map(\.id), now: id) { made, id in
                made.item = id
                if let service = made.service, spec.item(id)?.service(service) == nil { made.service = spec.item(id)?.services?.first?.id }
            }
            if target.service != nil { add("the service", (item.services ?? []).map(\.id), now: target.service) { $0.service = $1 } }
        }
        return found
    }

    // MARK: The count

    /// Many minutes long, so it's run by name, with `DOUBLE_TWINS` set to a file for its rows, and `DOUBLE_PART` to "0/2" for half of them.
    @Test("Nothing the outside agent is given, and nothing it waits for, differs by home's answer", .enabled(if: ProcessInfo.processInfo.environment["DOUBLE_TWINS"] != nil))
    func twins() async throws {
        let environment = ProcessInfo.processInfo.environment, held = environment["DOUBLE_HELD"] != nil, part = (environment["DOUBLE_PART"] ?? "0/1").split(separator: "/").compactMap { Int($0) }
        var files: [ScenarioFile] = []
        for folder in Self.folders { files += try OutlinedWalkTests.files(folder).filter { Self.target($0) != nil } }
        let its = files.filter { Self.isHeldBack($0.id) == held }.sorted { $0.id < $1.id }.enumerated().filter { $0.offset % part[1] == part[0] }.map(\.element)
        var rows: [String] = [], differs: [String] = [], questions = 0, asked = 0, looked = 0, worked = 0, filled = 0, thePick = 0, controls = (run: 0, apart: 0), more: [String] = [], fewer: [String] = [], compared = 0
        for file in its {
            let spec = file.site, target = try #require(Self.target(file)), facts = spec.expected(target, on: file.calendar)
            for (place, (label, other)) in Self.questions(spec, target).enumerated() {
                let theirs = spec.expected(other, on: file.calendar), known = facts.filter(theirs.contains)
                // The ask says all but the answer in question, so the brief settles what comes before it, if a stand-in can.
                let said = known.map { WrittenFact(label: $0.label, relation: .equal, type: .text, value: $0.values.map(KitExpected.words).joined(separator: ", "), source: "ask") }
                let ask = "\(spec.name), please: " + said.map { "\($0.label) \($0.value)" }.joined(separator: "; "), draw = Int(Array(SHA256.hash(data: Data("\(file.id) \(place)".utf8)))[1])
                func item(_ target: KitTarget) -> String? { target.lines?.first?.item ?? target.item }
                // An item is asked about twice: once home's notes have it, and once the ask keeps it for the person.
                for isKept in label == "the item" ? [false, true] : [false] {
                    questions += 1
                    func walk(_ arm: Int, draws place: Int = draw) async throws -> Walked {
                        if isKept { return try await Self.walk(file, ask, said, phone: Picking([item(target), item(other), nil][arm]), draws: place) }
                        return try await Self.walk(file, ask, said, home: [facts, theirs, []][arm].filter { !known.contains($0) }, draws: place)
                    }
                    var walks: [Walked] = []
                    for arm in 0..<3 { walks.append(try await walk(arm)) }
                    let first = walks[0], name = "\(file.id) · \(label)\(isKept ? ", the person's" : "")"
                    if !first.heard.isEmpty { asked += 1 }
                    if let its = walks.compactMap(\.looked).first {
                        looked += 1
                        if its.steps > 0 { worked += 1 }
                        if !its.filled.isEmpty { filled += 1 }
                    }
                    if walks.contains(where: { $0.looked?.isThePick == true }) { thePick += 1 }
                    // The control: another one drawn is another page, which tells.
                    if let its = first.looked, its.steps > 0, controls.run < 10 {
                        controls.run += 1
                        if try await walk(0, draws: draw + 1).heard != first.heard { controls.apart += 1 }
                    }
                    // Where nobody at home has the answer, the person is asked nothing that they weren't without the double. Home's agent goes on from
                    // a list as the outside one would have, so the same questions come up either way.
                    if first.looked != nil {
                        var asked: [Int] = [], ended: [String] = []
                        for isDoubled in [true, false] {
                            let person = Picking(item(target))
                            let its = try await Self.walk(file, ask, said, phone: isKept ? person : nil, asks: isKept ? nil : person, isDoubled: isDoubled, goesOn: true, draws: draw)
                            asked.append(person.asked)
                            ended.append(its.ended)
                        }
                        compared += 1
                        let told = "\(name) · the person asked \(asked[0]) times, \(asked[1]) without the double · \(ended[0]) | \(ended[1])"
                        if asked[0] < asked[1] { fewer.append(told) }
                        if asked[0] > asked[1] { more.append(told) }
                    }
                    for (arm, walk) in walks.enumerated().dropFirst() where walk.heard != first.heard {
                        let at = zip(first.heard, walk.heard).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(first.heard.count, walk.heard.count)
                        differs.append("\(name) · \(arm == 1 ? "another answer" : "no answer") · request \(at + 1) of \(first.heard.count) and \(walk.heard.count): \(first.heard.dropFirst(at).first?.description ?? "none") | \(walk.heard.dropFirst(at).first?.description ?? "none")")
                    }
                    let double = walks.compactMap(\.looked).first.map(\.said) ?? (first.isAtAQuestion ? "no double, the gate shut at a question" : "no double, and no question")
                    rows.append("\(name) · \(walks.map(\.heard.count)) requests · \(double) · \(walks.map(\.ended).filter { !$0.isEmpty }.joined(separator: " | "))")
                }
            }
        }
        let line = "\(its.count) sites\(held ? ", held back until now" : ""), \(questions) questions, three runs each: the outside agent was asked something in \(asked), shown the double in \(looked) (the very pick in one of its runs in \(thePick)), "
            + "took a step on it in \(worked) and filled something in there in \(filled). What it was given or waited for differs in \(differs.count). The control, another one drawn: \(controls.apart) of \(controls.run) differ. "
            + "The person was asked more often than without the double in \(more.count) of \(compared), less often in \(fewer.count)."
        print(line)
        if let out = environment["DOUBLE_TWINS"] { try ([line, ""] + differs + more + [""] + rows + [""] + fewer).joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8) }
        #expect(differs.isEmpty && more.isEmpty && (controls.run == 0 || controls.apart > 0))
    }
}
