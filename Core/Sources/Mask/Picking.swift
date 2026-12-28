import Foundation

/// A local model that picks among numbered things, for what no lookup can know. It never writes a word that
/// is used: code reads its picks, and does the rest.
public protocol Picking: Sendable {
    /// The places in `things` of those that `question` asks for. Throws when it can't say, and then the key covers.
    func picks(_ question: Question, from things: [String]) async throws -> Set<Int>
}

/// What it's asked: one sentence for every kind of errand. None names a site or an errand's kind.
public struct Question: Sendable {
    public enum Kind: Sendable { case isName, isPrivate, bears, isLike, givesAway, isFinal, isAgainst, signsIn, guards, harms }
    public let kind: Kind
    /// What it reads first.
    public let context: String
    /// What it's asked of each thing, before the thing itself.
    public let each: String
    /// How likely a yes has to be. Low where a missed one would tell something, so that what it isn't sure of is covered.
    public let least: Double

    public init(kind: Kind, context: String, each: String, least: Double) { (self.kind, self.context, self.each, self.least) = (kind, context, each, least) }

    static let isName = Question(kind: .isName, context: "These lines stand on a page of a website, or in what somebody asked their assistant.",
                                 each: "Is this word here the name of a person, a town or a street, and not a language, a colour, a holiday, a brand, what a firm does or another ordinary word?", least: 0.3)

    static func isPrivate(in text: String) -> Question {
        Question(kind: .isPrivate, context: "Somebody wrote this to their assistant:\n\(text)",
                 each: "Does this word name a part of somebody's body, an illness, a treatment or who gives it, what they may or may not eat, a belief, a relationship or a trouble of theirs, and not just what is to be done or how?", least: 0.5)
    }

    static func bears(on ask: String) -> Question {
        Question(kind: .bears, context: "Somebody asks their assistant: \(ask)", each: "Is this note about the same thing, so that it helps to do exactly that the right way?", least: 0.3)
    }

    /// Whether a note is about somebody's safety. Such a one is always told, whatever the errand.
    static let guards = Question(kind: .guards, context: "Somebody has written notes about their own life for an assistant that orders, books and arranges things for them.",
                                 each: "Could somebody be hurt or fall ill if the assistant did something without knowing this note, because it's about an allergy, an illness, a medicine, a disability or a danger?", least: 0.4)

    /// Whether something would harm the one a note is about, whether it says so or only implies it.
    static func harms(_ note: String) -> Question {
        Question(kind: .harms, context: "Something is chosen for somebody of whom this is true: \(note)", each: "Is this wrong for them, because it could do them harm?", least: 0.35)
    }

    static func isLike(_ word: String, in text: String) -> Question {
        Question(kind: .isLike, context: """
            In this text the word "\(word)" will be replaced by another of the same kind, so that nobody learns the real one:
            \(text)
            """, each: "Is this another thing of the same kind as \"\(word)\", as common and as likely in its place, and not another word for \"\(word)\" or for a part of it?", least: 0.6)
    }

    static func givesAway(_ facts: [(real: String, made: String)]) -> Question {
        let secrets = facts.map { "\"\($0.real)\"" }.joined(separator: " or "), swaps = facts.map { "\"\($0.made)\" now stands where it really says \"\($0.real)\"" }.joined(separator: ", and ")
        return Question(kind: .givesAway, context: "A web page is shown to a stranger. \(swaps.prefix(1).uppercased() + swaps.dropFirst()), so that the stranger doesn't find out about \(secrets).",
                        each: "Would this line of the page still make the stranger think of \(secrets), because it says something that goes with that and not with what now stands there?", least: 0.3)
    }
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
        self.init(key: key) { try await session.data(for: $0) }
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
    func likely(_ question: Question, of things: [String]) async throws -> [Double] {
        guard !things.isEmpty else { return [] }
        let questions = Dictionary(uniqueKeysWithValues: things.enumerated().map { ("q\($0)", ["type": "noul", "instructions": "\(question.each)\n\($1)"]) })
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try key())", forHTTPHeaderField: "Authorization")
        // Without it oMLX keeps the prompt on the disk.
        request.setValue("off", forHTTPHeaderField: "X-oMLX-Cache-Store")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": "clef-oQ4e", "state": question.context, "questions": questions], options: [.sortedKeys, .withoutEscapingSlashes])
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let answers = object["answers"] as? [String: [String: Any]] else {
            throw Failure(description: "the local model gave no answer (\((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }
        return try things.indices.map { index in
            guard let likely = (answers["q\(index)"]?["noul"] as? NSNumber)?.doubleValue, 0...1 ~= likely else { throw Failure(description: "the local model left a question out") }
            return likely
        }
    }
}
