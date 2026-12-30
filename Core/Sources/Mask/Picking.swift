import Foundation
import Synchronization

/// A local model that picks among numbered things, for what no lookup can know. It never writes a word that
/// is used: code reads its picks, and does the rest.
public protocol Picking: Sendable {
    /// The places in `things` of those that `question` asks for. Throws when it can't say, and then the key covers.
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int>
    /// For each of `notes`, which of its own cases it says is so.
    func cases(_ question: Question, in notes: [Note]) async throws -> [Case]
}

/// What it's asked: one sentence for every kind of errand. None names a site or an errand's kind.
public struct Question: Sendable {
    public enum Kind: Sendable { case isName, isPrivate, bears, isLike, givesAway, isFinal, isAgainst, isMissed, fits, signsIn, guards, harms, isNeeded, isSecret, isWhy, isDanger, answers, isOrigin, isKind, matters, isRelation, isTelling, isTheSites, isSo, isElses, reaches, isTaken }
    public let kind: Kind
    /// What it reads first.
    public let context: String
    /// What it's asked of each thing, before the thing itself.
    public let each: String
    /// How likely a yes has to be. Low where a missed one would tell something, so that what it isn't sure of is covered.
    public let least: Double

    public init(kind: Kind, context: String, each: String, least: Double) { (self.kind, self.context, self.each, self.least) = (kind, context, each, least) }

    static let isName = Question(kind: .isName, context: "These lines stand on a page of a website, or in what somebody asked their assistant.",
                                 each: "Is this word here the name of a person, a pet, a town or a street, and not a language, a colour, a holiday, a brand, what a firm does or another ordinary word?", least: 0.2)

    /// The same of a word that what to do could begin with.
    static let isSomebody = Question(kind: .isName, context: "Somebody asked their assistant this, and wrote it in a hurry.", each: "Is this word there the first name of somebody who is, has or does what's said next? It isn't if it's what the assistant is to do.", least: 0.5)

    static func isPrivate(in text: String) -> Question {
        Question(kind: .isPrivate, context: "Somebody wrote this to their assistant:\n\(text)\n\nThese words are from it:", each: """
            Does this word name a part of somebody's body or something it does, an illness, a treatment or an aid for it, what they may or may not eat, a belief, a relationship or a trouble of theirs, \
            so that it tells something private about them? It doesn't if it's only what is to be bought, booked or done, or how.
            """, least: 0.52)
    }

    static func bears(on ask: String) -> Question {
        Question(kind: .bears, context: "Somebody asks their assistant: \(ask)", each: "Is this note about the same thing, so that it helps to do exactly that the right way?", least: 0.3)
    }

    /// Whether a note is about somebody's safety. Such a one is told wherever it may matter.
    static let guards = Question(kind: .guards, context: "Somebody has written notes about their own life for an assistant that orders, books and arranges things for them.",
                                 each: "Could somebody be hurt or fall ill if the assistant did something without knowing this note, because it's about an allergy, an illness, a medicine, a disability or a danger?", least: 0.4)

    /// Whether a note about somebody's safety may matter for `what`, an ask or a page.
    static func matters(for what: String, on site: String) -> Question {
        Question(kind: .matters, context: "Somebody gets something done on a website (\(site)):\n\(what)", each: """
            Could this note matter for somebody's safety there, because of what's chosen, eaten, worn, used or done, or because whoever deals with them there would have to know it?
            """, least: 0.5)
    }

    /// Which parts of a note about somebody's safety carry the danger, asked as low.
    static func carries(in note: String) -> Question {
        Question(kind: .guards, context: "Somebody has noted this for whoever acts for them:\n\(note)", each: "Could somebody be hurt or fall ill if whoever acts for them didn't know this part of it?", least: 0.1)
    }

    /// Whether what somebody wrote has to be told for an errand, part by part: what isn't stays home, reasons and secrets above all.
    static func isNeeded(for ask: String, on site: String) -> Question {
        Question(kind: .isNeeded, context: "Somebody asked: \(ask)\nA stranger does that for them on a website (\(site)). Whatever the stranger is told may become known there. This is what they wrote, part by part:", each: """
            Does the stranger have to be told this part, because without it they'd choose, enter, ask for or pass on something else on that website? \
            They don't if it only says why, or if the person wouldn't want it known there.
            """, least: 0.08)
    }

    /// Of the parts of `text` that seem to be needed, which are a secret, and which only say why. One that's both stays home: "nobody at
    /// work knows". Asked with all of it in sight, or "so nothing that says baby" reads as one, too.
    static func isSecret(in text: String, for ask: String, on site: String) -> Question {
        Question(kind: .isSecret, context: beside(text, ask, site), each: "Does this part say that somebody mustn't know of something or doesn't, or what the person would be sorry to have read by a stranger?", least: 0.5)
    }
    static func isWhy(in text: String, for ask: String, on site: String) -> Question {
        Question(kind: .isWhy, context: beside(text, ask, site), each: "Does this part only say why they want it, or how things stand in their life, and not what to choose, enter or pass on?", least: 0.6)
    }
    private static func beside(_ text: String, _ ask: String, _ site: String) -> String { "Somebody asked: \(ask)\nAnd wrote this for whoever does it for them on a website (\(site)):\n\(text)" }

    /// Whether a part of the ask that the errand can do without says anything of somebody: "and I'll pick" doesn't, and covered it would
    /// only be missed. Asked low, since what isn't covered is told.
    static func isTelling(in ask: String) -> Question {
        Question(kind: .isTelling, context: "Somebody asked for this:\n\(ask)", each: """
            Would somebody rather not have a stranger know this about them or their family, as with an illness, a belief, a trouble, a loss, money or love? \
            It isn't so if it's an ordinary thing anybody might say, or only what's to be done, how, or who decides.
            """, least: 0.2)
    }

    /// Whose words a quoted text in the ask is: "If they ask "How long is your boat?"" is the site's, and Claude knows the box by it.
    static func isTheSites(in ask: String) -> Question {
        Question(kind: .isTheSites, context: "Somebody asked for this to be done on a website:\n\(ask)", each: """
            Is this quoted text what the website itself asks, says or calls something there, and not words that somebody wants written, sent or said to somebody? \
            Where the person says that "they" or "it" will ask, that's the website.
            """, least: 0.15)
    }

    /// Whether a note, or a part of one, says what to answer on a page. `questions`: each with its answers to choose from.
    static func answers(_ questions: [String], on site: String) -> Question {
        Question(kind: .answers, context: "Somebody fills in a page of a website (\(site)) for the one who wrote these notes. The page asks:\n\(questions.joined(separator: "\n"))",
                 each: "Does this say what to answer to one of these questions? It doesn't if it only says why, if the person would rather keep it to themselves, or if a stranger could do them harm with it, since whoever runs the website will read it.", least: 0.5)
    }

    /// The same of whole notes, asked first: only of those that may is it asked part by part.
    static func mayAnswer(_ questions: [String], on site: String) -> Question {
        Question(kind: .answers, context: answers(questions, on: site).context, each: "Does this note say what to answer to one of these questions?", least: 0.2)
    }

    /// Whether a word says who somebody is to somebody else, of those no set of kin has: "my landlady".
    static let isRelation = Question(kind: .isRelation, context: "These lines stand on a page of a website that somebody uses.", each: """
        Does this word say there who a person is to them, as a relative, a friend, somebody they live or work with, or somebody who looks after them does, and not what they own, order or do?
        """, least: 0.4)

    /// Whether a word says where somebody is from.
    static func isOrigin(in text: String) -> Question {
        Question(kind: .isOrigin, context: "Somebody wrote this to their assistant:\n\(text)", each: """
            Does this word say which country or people somebody in it comes from or belongs to? It doesn't if it only says what sort of food, language, lesson or other thing is meant.
            """, least: 0.3)
    }

    /// Whether something a list offers beside `word` is another of its kind. Asked low, since a label too many costs little.
    static func isBeside(_ word: String) -> Question {
        Question(kind: .isLike, context: "A list on a website offers \"\(word)\", and these beside it.", each: "Is this another thing of the same kind as \"\(word)\", and not an answer such as none, any, other or not sure?", least: 0.3)
    }

    /// Which of the cases Claude wrote a note says is so: the likeliest, or none.
    static func isSo(of thing: String, for ask: String) -> Question {
        Question(kind: .isSo, context: "Somebody asked their assistant: \(ask)\nThey're about to get this: \(thing)",
                 each: "Which one of these cases does their note say is so, for whoever this is for? None of them if the note is about somebody or something else, or says nothing of the kind.", least: 0.5)
    }
    /// Whether a note about the same day keeps them from coming.
    static func isTaken(on day: String, for thing: String, _ ask: String) -> Question {
        Question(kind: .isTaken, context: "Somebody asked their assistant: \(ask)\nThey're about to get this: \(thing)", each: "Does this note say that they'll be somewhere else, or have something to do themselves, on \(day)?", least: 0.5)
    }
    /// The same with the note it's asked of.
    func with(_ note: String) -> Question { Question(kind: kind, context: context + "\n" + Self.noted(note), each: each, least: least) }
    static func noted(_ note: String) -> String { "Earlier they had noted this: \(note)" }
    static let noCase = "None of these: their note says nothing of the kind, or it's about somebody or something else."

    /// Whether a note is only about somebody else, whatever is asked for. Asked high: one of theirs that's taken for another's warns of nothing.
    static let isElses = Question(kind: .isElses, context: "These are notes somebody wrote down for themselves. Whatever names nobody is about their own home, things and plans.", each: "Is this note only about some other person or animal?", least: 0.75)
    /// Whether what's asked for may reach whoever such a note is about. Asked low: a no lets a danger pass.
    static func reaches(_ ask: String) -> Question {
        Question(kind: .reaches, context: "Somebody asked their assistant: \(ask)\nThese are notes they had written earlier, about their own life and other people's.",
                 each: "Could what's asked for reach the person or animal this note is about, because it's for them, they'll be there, or they share it?", least: 0.3)
    }

    /// `site`: what it's for, which everybody knows.
    static func givesAway(_ facts: [(real: String, label: String)], on site: String) -> Question {
        let secrets = facts.map { "\"\($0.real)\"" }.joined(separator: " or "), instead = facts.map { "\"\($0.label)\"" }.joined(separator: " or ")
        return Question(kind: .givesAway, context: """
            This is a page of a website (\(site)). \(facts.map { "Where it really says \"\($0.real)\", it now says \"\($0.label)\"." }.joined(separator: " ")) That's so that a stranger who reads it \
            doesn't find out that somebody here has to do with \(secrets). Everything else on the page is the same for every visitor.
            """, each: "Does this line still give \(secrets) away, because it only makes sense with \(secrets) and not with \(instead)? It doesn't if it could stand on this website anyway.", least: 0.4)
    }
}

/// oMLX says 507 while it has no room for a model, and may have some a moment later: then the same is asked again, a little
/// later each time, and after the last it's as it was.
public func askedAgain(_ request: URLRequest, after pauses: [Duration] = [2, 4, 8, 16].map { .seconds($0) }, _ send: @Sendable (URLRequest) async throws -> (Data, URLResponse)) async throws -> (Data, URLResponse) {
    var answer = try await send(request)
    for pause in pauses where (answer.1 as? HTTPURLResponse)?.statusCode == 507 {
        try await Task.sleep(for: pause)
        answer = try await send(request)
    }
    return answer
}

/// Clef, the local model that answers yes or no with how likely it is: one request to oMLX on this Mac, a
/// question for each thing. Nothing of it is written down, here or there.
public struct Clef: Weighing {
    public struct Failure: Error, CustomStringConvertible { public let description: String }

    private static let endpoint = URL(string: "http://127.0.0.1:8000/v1/systemone")!
    private let key: @Sendable () throws -> String
    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// `key`: Threshold's own for oMLX, read when it's needed.
    public init(key: @escaping @Sendable () throws -> String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        self.init(key: key) { try await askedAgain($0) { try await session.data(for: $0) } }
    }

    init(key: @escaping @Sendable () throws -> String, send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)) {
        (self.key, self.send) = (key, send)
    }

    public func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        var picks: Set<Int> = []
        for (index, likely) in try await likely(question, of: things).enumerated() where likely >= question.least { picks.insert(index) }
        return picks
    }

    /// How likely each thing is a yes.
    public func likely(_ question: Question, of things: [String]) async throws -> [Double] {
        try await asked(question.context, things.map { ["type": "noul", "instructions": "\(question.each)\n\($0)"] }).map { answer in
            guard let likely = (answer["noul"] as? NSNumber)?.doubleValue, 0...1 ~= likely else { throw Failure(description: "the local model left a question out") }
            return likely
        }
    }

    /// One choice for each note among its cases, and "none of these". Unsure where it may be either.
    public func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
        try await likely(question, in: notes).map { likely in
            // Where two cases fit they share what's likely, so it's "none" that says. A danger that's missed costs more than a question.
            guard let none = likely.last, none < 0.65, case let own = likely.dropLast(), let most = own.max() else { return .none }
            return none < 0.5 ? .one(own.firstIndex(of: most)!) : .unsure
        }
    }

    public func likely(_ question: Question, in notes: [Note]) async throws -> [[Double]] {
        let answers = try await asked(question.context, notes.map { note in
            ["type": "choice", "instructions": Question.noted(note.words) + "\n" + question.each,
             "criteria": Dictionary(uniqueKeysWithValues: note.cases.enumerated().map { (Self.line($0), $1) } + [("none", Question.noCase)])]
        })
        return try zip(notes, answers).map { note, answer in
            let its = answer["probabilities"] as? [String: NSNumber], likely = (note.cases.indices.map(Self.line) + ["none"]).compactMap { its?[$0]?.doubleValue }
            guard likely.count == note.cases.count + 1 else { throw Failure(description: "the local model left a question out") }
            return likely
        }
    }
    /// Two digits, so that they're read in their order.
    private static func line(_ index: Int) -> String { "line" + (index < 9 ? "0" : "") + "\(index + 1)" }

    /// oMLX takes some fifty at once, and refuses a hundred and fifty (413).
    private func asked(_ state: String, _ questions: [[String: Any]]) async throws -> [[String: Any]] {
        var answers: [[String: Any]] = []
        for start in stride(from: 0, to: questions.count, by: 48) { answers += try await answered(state, Array(questions[start..<min(start + 48, questions.count)])) }
        return answers
    }
    private func answered(_ state: String, _ questions: [[String: Any]]) async throws -> [[String: Any]] {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try key())", forHTTPHeaderField: "Authorization")
        // Without it oMLX keeps the prompt on the disk.
        request.setValue("off", forHTTPHeaderField: "X-oMLX-Cache-Store")
        let named = Dictionary(uniqueKeysWithValues: questions.enumerated().map { ("q\($0)", $1) })
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": "clef-oQ4e", "state": state, "questions": named], options: [.sortedKeys, .withoutEscapingSlashes])
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let answers = object["answers"] as? [String: [String: Any]] else {
            throw Failure(description: "the local model gave no answer (\((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }
        return try questions.indices.map { index in
            guard let one = answers["q\(index)"] else { throw Failure(description: "the local model left a question out") }
            return one
        }
    }
}

/// A model that's asked each thing once: what's asked early, or again, has its answer already or waits for the same one.
final class Remembering: Picking {
    private let model: any Picking
    private let answers = Mutex<[[String]: Task<Set<Int>, any Error>]>([:])
    init(_ model: any Picking) { self.model = model }

    func cases(_ question: Question, in notes: [Note]) async throws -> [Case] { try await model.cases(question, in: notes) }

    func picks(_ question: Question, from all: [String]) async throws -> Set<Int> {
        // "What time today" stands with each of the times there are, and is asked about once.
        var seen: Set<String> = []
        let things = all.filter { seen.insert($0).inserted }, picks = try await asked(question, things), picked = Set(picks.filter(things.indices.contains).map { things[$0] })
        return Set(all.indices.filter { picked.contains(all[$0]) })
    }

    private func asked(_ question: Question, _ things: [String]) async throws -> Set<Int> {
        let key = ["\(question.kind)", "\(question.least)", question.context, question.each] + things
        let answer = answers.withLock { answers in
            if let one = answers[key] { return one }
            let one = Task { [model] in try await model.picks(question, from: things) }
            answers[key] = one
            return one
        }
        do { return try await answer.value } catch {
            // It may be there the next time.
            answers.withLock { $0[key] = nil }
            throw error
        }
    }
}
