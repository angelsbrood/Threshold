import Foundation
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
        #expect(try await clef.picks(.isPrivate(in: "Book it for my knee"), from: ["knee", "book", "surgery"]) == [0, 2])
        #expect(try await clef.picks(.bears(on: "Book it for my knee"), from: ["a", "b", "c"]) == [0, 2])
    }

    @Test func anAnswerThatIsntWholeIsNone() async throws {
        await #expect(throws: Clef.Failure.self) { try await Self.clef(#""q0":{"type":"noul","noul":0.31}"#).picks(.bears(on: ""), from: ["a", "b"]) }
        await #expect(throws: Clef.Failure.self) { try await Self.clef("", status: 507).picks(.bears(on: ""), from: ["a"]) }
    }
}
