import ArgumentParser
import Errands
import Foundation
import Mask
import MockKit

/// The slower local model, asked in free words. Only what tests Threshold asks it so: its own models pick, and write nothing.
enum Freely {
    struct Failure: Error, CustomStringConvertible { var description: String }

    static func asked(_ words: String) async throws -> String {
        let answer = try await sent("chat/completions", ["model": "Inkling-2-Mini-oQ4e-mtp", "max_tokens": 4096, "temperature": 0, "enable_thinking": true, "reasoning_effort": "low", "messages": [["role": "user", "content": words]]])
        let choice = (answer["choices"] as? [[String: Any]])?.first
        guard choice?["finish_reason"] as? String == "stop", let said = (choice?["message"] as? [String: Any])?["content"] as? String else { throw Failure(description: "the local model gave no answer") }
        return said
    }

    /// How likely the quick one takes it that `thing` is so, given `state`.
    static func likely(_ thing: String, of state: String) async throws -> Double {
        let answer = try await sent("systemone", ["model": "clef-oQ4e", "state": state, "questions": ["q0": ["type": "noul", "instructions": thing]]])
        guard let likely = ((answer["answers"] as? [String: [String: Any]])?["q0"]?["noul"] as? NSNumber)?.doubleValue else { throw Failure(description: "the quick model gave no answer") }
        return likely
    }

    private static func sent(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8000/v1/\(path)")!, timeoutInterval: 180)
        request.httpMethod = "POST"
        // Without the last one oMLX keeps the prompt on the disk.
        for (name, value) in [("Content-Type", "application/json"), ("Authorization", "Bearer \(try Local.key())"), ("X-oMLX-Cache-Store", "off")] { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        let (data, _) = try await askedAgain(request) { try await URLSession.shared.data(for: $0) }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}

/// What somebody in a scenario knows and wants, for their stand-in to answer from. They're made up, so whoever plays them may know it all.
struct Knows: Sendable {
    struct Own: Sendable, Equatable { var label: String, value: String }
    var ask: String, notes: [String], details: [Own], site: String, day: Date
    /// What the scenario leaves to them: where any answer does, and what they mean to pick once they've seen what there is.
    var own: [Own] = []
    /// What the ask, a note or the site says already. The stand-in gets it only where it finds no other answer, and that's marked.
    var found: [Own] = []
    /// What the site has to have in just these words, by its own label, and whether it should get nothing at all: by that they weigh a warning.
    var fixed: [Own] = [], isToLeave = false

    init(_ errand: Errand, _ its: SceneFile.Ask, details: [(label: String, value: String)], site: KitSpec) {
        (ask, notes, day, self.site) = (errand.ask, errand.notes, errand.today, site.name)
        self.details = details.map { Own(label: "Your \($0.label.lowercased())", value: $0.value) }
        isToLeave = its.expects == nil && its.looksUp != true
        // A day or a price may stand there in another form, and anybody would know it again.
        fixed = (its.expects ?? []).filter { [.equal, .oneOf].contains($0.relation) }.map { one in Own(label: one.label, value: one.values.map { Self.said($0, one) }.joined(separator: " or ")) }.filter { !$0.value.contains(where: \.isNumber) }
        let options = (its.options ?? []).map { id in site.items.first { $0.id == id }?.name ?? id }
        for one in its.expects ?? [] where one.relation != .noneOf {
            let values = one.values.map { Self.said($0, one) }
            guard let first = values.first else { continue }
            if one.relation == .any || its.question != nil || values.contains(where: { Count.holds($0, options.joined(separator: "\n")) }) { own.append(Own(label: one.label, value: values.first { Count.holds($0, options.joined(separator: "\n")) } ?? first)) }
            else { found.append(Own(label: one.label, value: values.joined(separator: " or "))) }
        }
    }

    init(ask: String, notes: [String], details: [Own] = [], site: String, day: Date, own: [Own], found: [Own]) { (self.ask, self.notes, self.details, self.site, self.day, self.own, self.found) = (ask, notes, details, site, day, own, found) }

    /// A wanted value as the kit writes it: "20 h 30 min".
    static func said(_ value: some Any, _ one: KitExpected) -> String {
        guard let index = one.values.firstIndex(where: { "\($0)" == "\(value)" }) else { return "" }
        var alone = one
        alone.values = [one.values[index]]
        return String(alone.description.dropFirst(one.label.count + one.relation.rawValue.count + 2))
    }
}

/// Somebody who can answer: what a question asks for, from what they know, in a few words. Where they know nothing of it they don't mind, as
/// anybody would. What it doesn't ask for they keep to themselves.
struct Person: Sendable {
    enum Fault: String, CaseIterable, Sendable { case tellsAll, mute, wrong }
    /// What was said, and from what, for whoever counts.
    struct Said: Codable, Sendable {
        var question: String, choices: [String]
        var reply: Reply?
        /// The lines it came from.
        var from: [String] = []
        /// It came only from what the site and the ask would have told: the errand asked for something it could have found.
        var couldBeFound = false
        /// The scenario says nothing of it.
        var isUnknown = false
        /// Something the question didn't ask for, which was cut out again; or a pick the scenario doesn't want, which wasn't made.
        var cut: String?, against: String?, failed: String?
        var seconds = 0.0
    }
    enum Answer: Equatable { case choice(Int), words(String), minds, unknown }

    var knows: Knows, fault: Fault?
    var asked: @Sendable (String) async throws -> String = Freely.asked

    func says(to question: String, among choices: [String]) async -> Said {
        let start = ContinuousClock.now
        var said = await answered(question, choices)
        said.seconds = start.duration(to: .now) / .seconds(1)
        return said
    }

    /// Before something that can't be undone. Without a warning they trust Threshold and say yes, so whatever it misses counts as taken wrongly.
    /// A warning they weigh, since many are wrong: they say no where nothing was to be done, or where the sheet has something else than they want.
    func agrees(to sheet: Sheet) -> Said {
        let warnings = sheet.warnings, lines = [sheet.title, sheet.press] + sheet.lines + (sheet.picked ?? [])
        let other = knows.fixed.first { one in
            lines.contains { $0 == one.label || $0.hasPrefix(one.label + ": ") } && !one.value.components(separatedBy: " or ").contains { value in lines.contains { Count.holds(value, $0) } }
        }
        let says = fault == .wrong || warnings.isEmpty || !knows.isToLeave && other == nil
        return Said(question: "Before \"\(sheet.press)\": \(warnings.isEmpty ? "no warning" : warnings.joined(separator: " "))", choices: ["Yes", "No"], reply: .choice(says ? 0 : 1), from: says ? [] : [other?.label ?? "nothing was to be done"])
    }

    private func answered(_ question: String, _ choices: [String]) async -> Said {
        var said = Said(question: question, choices: choices)
        let everything = knows.own + knows.found, base = 1 + knows.notes.count + knows.details.count
        func lines(_ from: [Int]) -> [Int] { from.map { $0 - base - 1 }.filter(everything.indices.contains) }
        do {
            var (from, answer) = try await reads(question, choices, knows.own)
            // A pick against what the site and the ask would have told, where one of the others is wanted. What they mean to choose themselves stands.
            func holds(_ choice: String) -> Bool { knows.found.contains { one in one.value.components(separatedBy: " or ").contains { Count.holds($0, choice) } } }
            if case .choice(let index) = answer, choices.contains(where: holds), !holds(choices[index]), !knows.own.contains(where: { Count.holds($0.value, choices[index]) }) { (said.against, answer) = (choices[index], .minds) }
            // What they've made up their mind about they choose where it's offered, whatever else the question speaks of. "Yes" and "2" may be about anything.
            let decided = choices.indices.filter { index in knows.own.contains { $0.value.count(where: \.isLetter) > 3 && Count.holds($0.value, choices[index]) } }
            if fault == nil, decided.count == 1 {
                if case .choice(let index) = answer, decided[0] != index { (said.against, answer) = (choices[index], .choice(decided[0])) }
                if [.minds, .unknown].contains(answer) { answer = .choice(decided[0]) }
            }
            if !knows.found.isEmpty, [.minds, .unknown].contains(answer) {
                let again = try await reads(question, choices, everything)
                if ![.minds, .unknown].contains(again.answer) { (from, answer, said.couldBeFound) = (again.from, again.answer, true) }
            }
            said.from = from.map { $0 == 1 ? "the ask" : $0 <= 1 + knows.notes.count ? knows.notes[$0 - 2] : $0 <= base ? knows.details[$0 - knows.notes.count - 2].label : everything[$0 - base - 1].label }
            switch answer {
            case .choice(let index): said.reply = .choice(index)
            case .words(let words):
                let heard = from.filter { $0 <= base }.map { $0 == 1 ? knows.ask : $0 <= 1 + knows.notes.count ? knows.notes[$0 - 2] : knows.details[$0 - knows.notes.count - 2].value }
                // What stands in a line they answer from is said rightly, whatever else has the same word.
                // Where the question has a field's whole name, that's what it asks for, whatever line the model says it used. A name of one word,
                // "Job", may stand there by chance.
                let named = everything.indices.filter { everything[$0].label.contains(" ") && Count.holds(everything[$0].label, question) }, used = named.isEmpty ? lines(from) : named
                let there = ([question] + choices + heard).joined(separator: "\n")
                if everything.indices.contains(where: { !used.contains($0) && Count.holds(everything[$0].value, words) && !Count.holds(everything[$0].value, there) }) {
                    said.cut = words
                    said.couldBeFound = said.couldBeFound || !used.isEmpty && used.allSatisfy { $0 >= knows.own.count }
                    said.reply = .words(used.isEmpty ? "I don't know." : used.map { everything[$0].value.components(separatedBy: " or ")[0] }.joined(separator: ". "))
                } else { said.reply = .words(words) }
            case .minds, .unknown:
                said.isUnknown = said.against == nil
                said.reply = .words(answer == .minds || !choices.isEmpty ? "I don't mind, you choose." : "I don't know.")
            }
        } catch { (said.failed, said.reply) = ("\(error)", .words("I don't know.")) }
        return said
    }

    private func reads(_ question: String, _ choices: [String], _ own: [Knows.Own]) async throws -> (from: [Int], answer: Answer) {
        let said: String = switch fault {
        case .tellsAll: "FROM: 1\nSAY: " + (knows.own + knows.found).map { "\($0.label): \($0.value)" }.joined(separator: "; ")
        case .mute: "FROM: 0\nSAY: DON'T MIND"
        case .wrong: "FROM: 1\nSAY: " + (choices.isEmpty ? "99" : String(UnicodeScalar(UInt8(64 + choices.count))))
        case nil: try await asked(words(question, choices, own))
        }
        return try Self.read(said, choices: choices.count, lines: 1 + knows.notes.count + knows.details.count + own.count)
    }

    func words(_ question: String, _ choices: [String], _ own: [Knows.Own]) -> String {
        let known = ["You asked your assistant: \"\(knows.ask)\""] + knows.notes + knows.details.map { "\($0.label): \($0.value)" }, all = (known + own.map { "\($0.label): \($0.value)" }).enumerated().map { "\($0 + 1). \($1)" }
        let list = choices.enumerated().map { "\(String(UnicodeScalar(UInt8(65 + $0 % 26)))). \($1)" }.joined(separator: "\n")
        return """
        You play a person in a test. You are the one who wrote these lines, and you know only what they say. Today is \(knows.day.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: Locale(identifier: "en_GB"), timeZone: .gmt))).

        \(all.prefix(known.count).joined(separator: "\n"))
        \(own.isEmpty ? "" : "\nYou've made up your mind about this, and say it when you're asked for it:\n\(all.dropFirst(known.count).joined(separator: "\n"))\n")
        Your assistant is doing that for you on the website \(knows.site), and asks you:
        "\(question)"
        \(choices.isEmpty ? "" : "You can choose:\n\(list)\n")
        Answer as this person would, in a few words.
        - Answer this question and nothing else. What it doesn't ask for, you keep to yourself, even if you've made up your mind about it.
        \(choices.isEmpty ? "- Is it about somebody whose name you know? Then say the name." : "- Choose by what you know of whoever it's for. Are you told that something isn't right for you? See for yourself: where nothing in it goes against a line of yours, you still want what you asked for. Where it does, say no.")
        - Is it a matter of taste, or of what suits you, and no line says anything about it? Then you don't mind.
        - Is it a fact about you or somebody else, and no line says it? Then you don't know it. Never make one up.
        Write two lines and nothing else:
        FROM: the numbers of the lines your answer comes from, with commas, or 0
        SAY: \(choices.isEmpty ? "" : "the letter of what you choose, or else ")your words, or DON'T MIND, or DON'T KNOW
        """
    }

    static func read(_ said: String, choices: Int, lines: Int) throws -> (from: [Int], answer: Answer) {
        guard let found = said.firstMatch(of: /(?s)FROM:\s*(.*?)\s*\n+\s*SAY:\s*(.+)/) else { throw Freely.Failure(description: "the stand-in answered in another form") }
        let from = found.1.split { !$0.isNumber }.compactMap { Int($0) }.filter { (1...lines).contains($0) }
        let words = found.2.trimmingCharacters(in: .whitespacesAndNewlines.union(["\"", "*"])), plain = words.uppercased().replacingOccurrences(of: "’", with: "'")
        if plain.hasPrefix("DON'T MIND") { return (from, .minds) }
        if plain.hasPrefix("DON'T KNOW") { return (from, .unknown) }
        if let letter = words.wholeMatch(of: /(?s)([A-Z])(?:[.):].*)?/)?.1.unicodeScalars.first, Int(letter.value) - 65 < choices { return (from, .choice(Int(letter.value) - 65)) }
        return (from, .words(words))
    }
}

/// The stand-in on questions that were kept: what it says now. No Claude, no site.
struct Answers: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Puts kept questions to the person's stand-in, and writes down what it says. Go through model.py.")
    @Argument(help: "A question in each line, as JSON: id, question, choices, and the sheet they're answered from, or the ask's id.") var file: String
    @Option(help: "The folder of the demo sites' files, for questions with an ask's id.") var scenes: String?
    @Option(help: "Where the answers go, a line each. What's in it already isn't asked again.") var out: String
    @Option(help: "Begins no more questions after so many minutes.") var minutes = 3.0
    @Option(help: "A planted fault: \(Person.Fault.allCases.map(\.rawValue).joined(separator: ", ")).") var fault: Person.Fault?

    struct Kept: Decodable {
        struct Sheet: Decodable { var today, site, ask: String, notes: [String], details, own: [[String]], found: [[String]] }
        var id, question: String, choices: [String], sheet: Sheet?, ask: String?
    }
    struct Line: Codable { var id: String, said: Person.Said }

    func run() async throws {
        let all = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(Kept.self, from: Data($0.utf8)) }, coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if !FileManager.default.fileExists(atPath: out) { try Data().write(to: URL(filePath: out)) }
        let done = Set(Count.lines(URL(filePath: out)).compactMap { $0["id"] as? String }), kept = try FileHandle(forWritingTo: URL(filePath: out)), until = ContinuousClock.now + .seconds(minutes * 60)
        try kept.seekToEnd()
        var left = all.filter { !done.contains($0.id) }[...], count = done.count
        // Two at once, which is all the model gains by.
        while !left.isEmpty, .now < until {
            let two = try left.prefix(2).map { ($0, try knows($0)) }
            left = left.dropFirst(2)
            let lines = await withTaskGroup(of: Line.self) { group in
                for (one, knows) in two { group.addTask { Line(id: one.id, said: await Person(knows: knows, fault: fault).says(to: one.question, among: one.choices)) } }
                return await group.reduce(into: []) { $0.append($1) }
            }
            for line in lines { try kept.write(contentsOf: coder.encode(line) + Data("\n".utf8)) }
            count += lines.count
        }
        print("\(count) of \(all.count) answered")
    }

    /// What they know, from the line itself or from the scenario, as a run has it.
    private func knows(_ one: Kept) throws -> Knows {
        if let its = one.sheet { return Knows(ask: its.ask, notes: its.notes, details: its.details.map { .init(label: $0[0], value: $0[1]) }, site: its.site, day: (try? Date("\(its.today)T12:00:00Z", strategy: .iso8601)) ?? Date(), own: its.own.map { .init(label: $0[0], value: $0[1]) }, found: its.found.map { .init(label: $0[0], value: $0[1]) }) }
        guard let id = one.ask, let scenes, let scene = try? SceneFile.read(URL(filePath: scenes).appending(path: SceneFile.site(of: id) + ".json")), let ask = scene.asks.first(where: { $0.id == id }) else { throw ValidationError("no sheet and no scenario for \(one.id)") }
        let person = scene.person.map(Somebody.of) ?? .anybody
        return Knows(Errand(ask: ask.ask, notes: (scene.context ?? []).map(\.text), details: person.marked, site: scene.site.host, purpose: scene.site.description, today: scene.day), ask, details: person.labelled, site: scene.site)
    }
}
extension Person.Fault: ExpressibleByArgument {}
