import Foundation
import Synchronization
@testable import Mask
import Testing

@Suite struct Picks {
    private static func clef(_ answers: String, status: Int = 200, sent: (@Sendable (URLRequest) -> Void)? = nil) -> Clef {
        Clef(key: { "a-key" }) { request in
            sent?(request)
            return (Data(#"{"model":"clef-oQ4e","answers":{\#(answers)}}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func clefPicksWhatIsLikelyEnough() async throws {
        let clef = Self.clef(#""q0":{"type":"noul","noul":0.31},"q1":{"type":"noul","noul":0.02},"q2":{"type":"noul","noul":0.9}"#) { request in
            #expect(request.url?.host() == "127.0.0.1" && request.value(forHTTPHeaderField: "X-oMLX-Cache-Store") == "off")
            #expect(String(decoding: request.httpBody!, as: UTF8.self).contains("my knee"))
            // Text alone: a picture would stay on oMLX's disk, whatever the header says.
            let body = try? JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any], questions = body?["questions"] as? [String: [String: String]]
            #expect(body?.keys.sorted() == ["model", "questions", "state"] && body?["state"] is String && questions?.count == 3 && questions?.values.allSatisfy { $0.keys.sorted() == ["instructions", "type"] } == true)
        }
        #expect(try await clef.picks(.isPrivate(in: "Book it for my knee"), from: ["knee", "book", "surgery"]) == [2])
        #expect(try await clef.picks(.bears(on: "Book it for my knee"), from: ["a", "b", "c"]) == [0, 2])
    }

    @Test func anAnswerThatIsntWholeIsNone() async throws {
        await #expect(throws: Clef.Failure.self) { try await Self.clef(#""q0":{"type":"noul","noul":0.31}"#).picks(.bears(on: ""), from: ["a", "b"]) }
        await #expect(throws: Clef.Failure.self) { try await Self.clef("", status: 507).picks(.bears(on: ""), from: ["a"]) }
    }

    /// A long page is asked about in several goes, and every answer is its own line's.
    @Test(arguments: [1, 48, 49, 154]) func aLongListIsAskedInParts(count: Int) async throws {
        let sent = Mutex<[Int]>([]), clef = Clef(key: { "" }) { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any], questions = body["questions"] as! [String: [String: String]]
            sent.withLock { $0.append(questions.count) }
            // Every seventh thing is a yes.
            let answers = questions.mapValues { ["type": "noul", "noul": Int($0["instructions"]!.split(separator: "\n").last!)! % 7 == 0 ? 0.9 : 0.1] as [String: Any] }
            return (try JSONSerialization.data(withJSONObject: ["answers": answers]), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(try await clef.picks(.bears(on: ""), from: (0..<count).map(String.init)) == Set((0..<count).filter { $0 % 7 == 0 }))
        #expect(sent.withLock { $0.allSatisfy { $0 <= 48 } && $0.reduce(0, +) == count && $0.count == (count + 47) / 48 })
    }

    /// Each note is a choice of its own among its cases and "none", and a close call is nobody's but the person's.
    @Test func whichCaseIsTheLikeliest() async throws {
        let notes = [Note(words: "I can't do stairs", cases: ["wheelchair", "bad knees"]), Note(words: "I collect stamps", cases: ["wheelchair", "bad knees"]), Note(words: "Father tires quickly", cases: ["wheelchair", "bad knees"]), Note(words: "I use a chair", cases: ["wheelchair"])]
        func answer(_ likely: [(String, Double)]) -> String { #"{"type":"choice","probabilities":{\#(likely.map { "\"\($0)\":\($1)" }.joined(separator: ","))}}"# }
        func clef(_ answers: [String]) -> Clef {
            Self.clef(answers.enumerated().map { "\"q\($0)\":\($1)" }.joined(separator: ",")) { request in
                let body = try? JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any], questions = body?["questions"] as? [String: [String: Any]], first = questions?["q0"]
                #expect((body?["state"] as? String)?.contains("Cottage") == true && (first?["instructions"] as? String)?.contains("I can't do stairs") == true && first?["type"] as? String == "choice")
                #expect(first?["criteria"] as? [String: String] == ["line01": "wheelchair", "line02": "bad knees", "none": Question.noCase])
            }
        }
        let some = [answer([("line01", 0.2), ("line02", 0.7), ("none", 0.1)]), answer([("line01", 0.05), ("line02", 0.05), ("none", 0.9)]), answer([("line01", 0.1), ("line02", 0.35), ("none", 0.55)]), answer([("line01", 0.55), ("none", 0.45)])]
        #expect(try await clef(some).cases(.isSo(of: "Cottage", for: "Book it"), in: notes) == [.one(1), .none, .unsure, .one(0)])
        // Two that both fit share it, and it's wrong for them all the same.
        #expect(try await clef([answer([("line01", 0.28), ("line02", 0.3), ("none", 0.42)])]).cases(.isSo(of: "Cottage", for: "Book it"), in: Array(notes.prefix(1))) == [.one(1)])
        await #expect(throws: Clef.Failure.self) { try await clef(some.dropLast() + [answer([("none", 0.45)])]).cases(.isSo(of: "Cottage", for: "Book it"), in: notes) }
    }

    /// A model there was no room for is asked again, the same and only then; and not for ever.
    @Test(arguments: [(507, 2, 3, 200), (507, 9, 5, 507), (500, 9, 1, 500), (200, 0, 1, 200)]) func noRoomIsAskedAgain(status: Int, times: Int, asked: Int, last: Int) async throws {
        let sent = Mutex<[URLRequest]>([]), request = URLRequest(url: URL(string: "http://127.0.0.1:8000/v1/systemone")!)
        let (_, response) = try await askedAgain(request, after: [1, 2, 3, 4].map { .milliseconds($0) }) { request in
            let count = sent.withLock { $0.append(request); return $0.count }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: count <= times ? status : 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(sent.withLock { $0 } == Array(repeating: request, count: asked) && (response as? HTTPURLResponse)?.statusCode == last)
    }
}
