import Foundation
import Mask

/// The local model that reasons before it answers: slower than Clef, and only for what's asked once in an errand. It too only picks by number.
public struct Inkling: Picking {
    public struct Failure: Error, CustomStringConvertible { public let description: String }

    private static let endpoint = URL(string: "http://127.0.0.1:8000/v1/chat/completions")!
    private let effort: String
    private let key: @Sendable () throws -> String
    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// `key`: Threshold's own for oMLX, read when it's needed.
    public init(effort: String = "low", key: @escaping @Sendable () throws -> String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        self.init(effort: effort, key: key) { try await session.data(for: $0) }
    }

    init(effort: String, key: @escaping @Sendable () throws -> String, send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)) { (self.effort, self.key, self.send) = (effort, key, send) }

    /// A list this long it still reasons through in the room it has: on one of 50 it ran out before it answered.
    static let most = 16
    /// Two at once are a quarter faster than one after another, and three no faster at all; so never more, whoever asks.
    private static let turns = Turns(2)

    public func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        let parts = (things.count + Self.most - 1) / Self.most, size = parts > 0 ? (things.count + parts - 1) / parts : 1
        return try await withThrowingTaskGroup(of: Set<Int>.self) { group in
            for start in stride(from: 0, to: things.count, by: size) {
                group.addTask { Set(try await Self.turns.taking { try await ask(question, Array(things[start..<min(start + size, things.count)])) }.map { $0 + start }) }
            }
            return try await group.reduce(into: []) { $0.formUnion($1) }
        }
    }

    private func ask(_ question: Question, _ things: [String]) async throws -> Set<Int> {
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try key())", forHTTPHeaderField: "Authorization")
        // Without it oMLX keeps the prompt on the disk.
        request.setValue("off", forHTTPHeaderField: "X-oMLX-Cache-Store")
        let body: [String: Any] = ["model": "Inkling-2-Mini-oQ4e-mtp", "max_tokens": 4096, "temperature": 0, "enable_thinking": true, "reasoning_effort": effort, "messages": [["role": "user", "content": Self.words(question, things)]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        let (data, response) = try await send(request)
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], choice = (object?["choices"] as? [[String: Any]])?.first
        if choice?["finish_reason"] as? String == "length" { throw Failure(description: "the local model ran out of room before it answered") }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let choice, choice["finish_reason"] as? String == "stop", let said = (choice["message"] as? [String: Any])?["content"] as? String else { throw Failure(description: "the local model gave no answer (\((response as? HTTPURLResponse)?.statusCode ?? 0))") }
        return try Self.picks(in: said, of: things.count)
    }

    static func words(_ question: Question, _ things: [String]) -> String {
        """
        \(question.context)

        \(things.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n"))

        Ask yourself of each numbered line: \(question.each)
        Answer with the numbers of the lines where it's yes, with commas between them, and nothing else. Answer 0 if there's none.
        """
    }

    /// Numbers and nothing else, each of them one of the things, or a lone 0.
    static func picks(in said: String, of count: Int) throws -> Set<Int> {
        let numbers = said.split { $0 == "," || $0.isWhitespace }.map { Int($0) }
        guard !numbers.isEmpty, numbers == [0] || numbers.allSatisfy({ $0.map { (1...count).contains($0) } == true }) else { throw Failure(description: "the local model answered with something else than numbers") }
        return Set(numbers.compactMap(\.self).filter { $0 > 0 }.map { $0 - 1 })
    }
}

/// So many at once, and the others wait in line.
actor Turns {
    private var free: Int, line: [CheckedContinuation<Void, Never>] = []
    init(_ many: Int) { free = many }

    func taking<Result: Sendable>(_ work: @Sendable () async throws -> Result) async throws -> Result {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { line.append($0) } }
        defer { if line.isEmpty { free += 1 } else { line.removeFirst().resume() } }
        return try await work()
    }
}
