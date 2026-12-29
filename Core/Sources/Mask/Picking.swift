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
    public enum Kind: Sendable { case isName, isPrivate, bears, isLike, givesAway, isFinal, isAgainst, isMissed, fits, signsIn, guards, harms, isNeeded, isDanger, answers, isOrigin, isKind, matters, isRelation, isTelling, isTheSites, isSo, isElses }
    public let kind: Kind
    /// What it reads first.
    public let context: String
    /// What it's asked of each thing, before the thing itself.
    public let each: String
    /// How likely a yes has to be. Low where a missed one would tell something, so that what it isn't sure of is covered.
    public let least: Double
    /// What the quick model is asked first, so that only what it suspects gets to the careful one, or nil where all does.
    var sifting: Question? { sift.map { Question(kind: kind, context: $0.context, each: $0.each, least: $0.least) } }
    private let sift: (context: String, each: String, least: Double)?

    public init(kind: Kind, context: String, each: String, least: Double) { self.init(kind: kind, context: context, each: each, least: least, sift: nil) }
    private init(kind: Kind, context: String, each: String, least: Double, sift: (context: String, each: String, least: Double)?) { (self.kind, self.context, self.each, self.least, self.sift) = (kind, context, each, least, sift) }

    /// The same, sifted by the same question where `each` is nil, and else by a plainer one.
    private func sifted(at least: Double, context: String? = nil, each: String? = nil) -> Question {
        Question(kind: kind, context: self.context, each: self.each, least: self.least, sift: (context ?? self.context, each ?? self.each, least))
    }

    static let isName = Question(kind: .isName, context: "These lines stand on a page of a website, or in what somebody asked their assistant.",
                                 each: "Is this word here the name of a person, a pet, a town or a street, and not a language, a colour, a holiday, a brand, what a firm does or another ordinary word?", least: 0.3)

    /// The same of a word that what to do could begin with.
    static let isSomebody = Question(kind: .isName, context: "Somebody asked their assistant this, and wrote it in a hurry.", each: "Is this word there the first name of somebody who is, has or does what's said next? It isn't if it's what the assistant is to do.", least: 0.5)

    static func isPrivate(in text: String) -> Question {
        Question(kind: .isPrivate, context: "Somebody wrote this to their assistant:\n\(text)\n\nThese words are from it:", each: """
            Does this word name a part of somebody's body or something it does, an illness, a treatment or an aid for it, what they may or may not eat, a belief, a relationship or a trouble of theirs, \
            so that it tells something private about them? It doesn't if it's only what is to be bought, booked or done, or how.
            """, least: 0.52).sifted(at: 0.1)
    }

    static func bears(on ask: String) -> Question {
        Question(kind: .bears, context: "Somebody asks their assistant: \(ask)", each: "Is this note about the same thing, so that it helps to do exactly that the right way?", least: 0.3)
    }

    /// Whether a note is about somebody's safety. Such a one is told wherever it may matter.
    static let guards = Question(kind: .guards, context: "Somebody has written notes about their own life for an assistant that orders, books and arranges things for them.",
                                 each: "Could somebody be hurt or fall ill if the assistant did something without knowing this note, because it's about an allergy, an illness, a medicine, a disability or a danger?", least: 0.4)

    /// Whether a note about somebody's safety may matter for `what`, an ask or a page. The quick model is asked low, as nothing else is:
    /// only its clear no keeps a danger home by itself.
    static func matters(for what: String, on site: String) -> Question {
        Question(kind: .matters, context: "Somebody gets something done on a website (\(site)):\n\(what)", each: """
            Could this note matter for somebody's safety there, because of what's chosen, eaten, worn, used or done, or because whoever deals with them there would have to know it?
            """, least: 0.5)
            .sifted(at: 0.1, context: "Somebody gets something done on a website (\(site)):\n\(what)", each: "Could what's done there hurt the person or animal this note is about, unless somebody thinks of the note?")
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
            .sifted(at: 0.2, each: "Does this note say what to answer to one of these questions?")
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

    /// Which of the cases Claude wrote a note says is so. `least`: by how much the likeliest has to lead for the quick model to be sure, where
    /// a careful one can be asked.
    static func isSo(of thing: String, for ask: String) -> Question {
        Question(kind: .isSo, context: "Somebody asked their assistant: \(ask)\nThey're about to get this: \(thing)",
                 each: "Which one of these cases does their note say is so, for whoever this is for? None of them if the note is about somebody or something else, or says nothing of the kind.", least: 0.4)
    }
    /// The same with the note it's asked of.
    func with(_ note: String) -> Question { Question(kind: kind, context: context + "\n" + Self.noted(note), each: each, least: least) }
    static func noted(_ note: String) -> String { "Earlier they had noted this: \(note)" }
    static let noCase = "None of these: their note says nothing of the kind, or it's about somebody or something else."

    /// Whether a note is only about somebody the ask has nothing to do with.
    static func isElses(than ask: String) -> Question {
        Question(kind: .isElses, context: "Somebody asked their assistant: \(ask)\nThese are notes they had written earlier, about their own life and other people's.",
                 each: "Is this note only about somebody else than whoever this is for, such as a relative, a neighbour or a friend?", least: 0.8)
    }

    /// `site`: what it's for, which everybody knows.
    static func givesAway(_ facts: [(real: String, label: String)], on site: String) -> Question {
        let secrets = facts.map { "\"\($0.real)\"" }.joined(separator: " or "), instead = facts.map { "\"\($0.label)\"" }.joined(separator: " or ")
        return Question(kind: .givesAway, context: """
            This is a page of a website (\(site)). \(facts.map { "Where it really says \"\($0.real)\", it now says \"\($0.label)\"." }.joined(separator: " ")) That's so that a stranger who reads it \
            doesn't find out that somebody here has to do with \(secrets). Everything else on the page is the same for every visitor.
            """, each: "Does this line still give \(secrets) away, because it only makes sense with \(secrets) and not with \(instead)? It doesn't if it could stand on this website anyway.", least: 0.4)
            // What stands there instead only muddles the quick one: to it, any odd word gives something away.
            .sifted(at: 0.15, context: "These lines stand on a page of a website (\(site)).", each: "Has this line to do with \(secrets): does it speak of it, of who has it, or of what's good or bad for it?")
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
public struct Clef: Picking {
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

    /// How likely each thing is a yes. oMLX takes some fifty at once, and refuses a hundred and fifty (413).
    func likely(_ question: Question, of things: [String]) async throws -> [Double] {
        guard things.count > Self.most else { return try await answers(to: question, of: things) }
        var likely: [Double] = []
        for start in stride(from: 0, to: things.count, by: Self.most) { likely += try await answers(to: question, of: Array(things[start..<min(start + Self.most, things.count)])) }
        return likely
    }
    private static let most = 48

    private func answers(to question: Question, of things: [String]) async throws -> [Double] {
        try await asked(question.context, things.map { ["type": "noul", "instructions": "\(question.each)\n\($0)"] }).map { answer in
            guard let likely = (answer["noul"] as? NSNumber)?.doubleValue, 0...1 ~= likely else { throw Failure(description: "the local model left a question out") }
            return likely
        }
    }

    /// One choice for each note among its cases, and "none of these".
    public func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
        let answers = try await asked(question.context, notes.map { note in
            ["type": "choice", "instructions": Question.noted(note.words) + "\n" + question.each,
             "criteria": Dictionary(uniqueKeysWithValues: note.cases.enumerated().map { (Self.line($0), $1) } + [("none", Question.noCase)])]
        })
        return try zip(notes, answers).map { note, answer in
            guard let likely = answer["probabilities"] as? [String: NSNumber], let none = likely["none"]?.doubleValue, case let own = note.cases.indices.compactMap({ likely[Self.line($0)]?.doubleValue }), own.count == note.cases.count else { throw Failure(description: "the local model left a question out") }
            guard let most = own.max(), most > none else { return .none }
            return .one(own.firstIndex(of: most)!)
        }
    }
    /// Two digits, so that they're read in their order.
    private static func line(_ index: Int) -> String { "line" + (index < 9 ? "0" : "") + "\(index + 1)" }

    private func asked(_ state: String, _ questions: [[String: Any]]) async throws -> [[String: Any]] {
        guard !questions.isEmpty else { return [] }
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

    func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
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
