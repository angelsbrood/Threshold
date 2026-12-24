@testable import Bench
import Foundation
@testable import Local
import Providers
import Testing

/// The file a practice run keeps Inkling's words in (milestone 9): whose they are, who can read
/// it, what each line holds, and the request it gives back byte for byte.
@Suite("Inkling's words, kept (milestone 9)")
struct KeptWordsTests {
    static func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "threshold-words-\(UUID().uuidString)") }

    static func exchange(_ body: String = #"{"messages":[]}"#, answer: String?, model: String? = Engine.inkling, status: Int? = 200) -> LocalWire.Exchange {
        LocalWire.Exchange(time: Date(timeIntervalSince1970: 1_800_000_000), model: model, status: status, log: "executor-omlx.jsonl", body: Data(body.utf8), answer: answer.map { Data($0.utf8) })
    }

    static func kept(_ exchanges: LocalWire.Exchange...) throws -> [KeptWords.Line] {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let words = try KeptWords(in: folder)
        for exchange in exchanges { words.keep(exchange) }
        return try KeptWords.read(words.url)
    }

    /// A PNG's stand-in whose base64 holds slashes.
    static let picture = Data([0x89, 0xff, 0xff, 0xfe, 0xff, 0xff, 0x3f])

    @Test("The file is in the run's own folder and its owner's alone to read, whatever was there before")
    func ownersAlone() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        let words = try KeptWords(in: folder)
        #expect(words.url.deletingLastPathComponent().path == folder.path && words.url.lastPathComponent == "words.jsonl")
        #expect(try mode(words.url) == 0o600)
        // One left by a run cut short, which others could read.
        try FileManager.default.removeItem(at: words.url)
        #expect(FileManager.default.createFile(atPath: words.url.path, contents: Data("old".utf8), attributes: [.posixPermissions: 0o644]))
        let again = try KeptWords(in: folder)
        again.keep(Self.exchange(answer: nil))
        #expect(try mode(again.url) == 0o600 && KeptWords.read(again.url).count == 1)
    }

    @Test("Inkling's exchanges are kept and no one else's")
    func inklingsAlone() throws {
        let lines = try Self.kept(Self.exchange(answer: nil, model: Engine.clef), Self.exchange(answer: nil), Self.exchange(answer: nil, model: nil))
        #expect(lines.count == 1)
    }

    @Test("An agent's answer: its thinking, its words, its call and why it ended")
    func wholeAnswer() throws {
        let answer = #"{"choices":[{"index":0,"finish_reason":"tool_calls","message":{"role":"assistant","content":"On to the form.","reasoning_content":"The button is lower.","tool_calls":[{"id":"c","type":"function","function":{"name":"click","arguments":"{\"x\":4}"}}]}}]}"#
        let line = try #require(try Self.kept(Self.exchange(answer: answer)).first)
        #expect(line.thinking == "The button is lower." && line.answer == "On to the form." && line.finish == "tool_calls" && line.other == nil)
        #expect(line.calls == #"[{"function":{"arguments":"{\"x\":4}","name":"click"},"id":"c","type":"function"}]"#)
        #expect(line.status == 200 && line.log == "executor-omlx.jsonl" && line.sha256 == Data(#"{"messages":[]}"#.utf8).sha256)
    }

    @Test("The writer's streamed answer reads as one, its pieces joined in order")
    func streamedAnswer() throws {
        func piece(_ delta: String, _ rest: String = "") -> String { #"data: {"choices":[{"index":0,"delta":"# + delta + rest + "}]}\n\n" }
        let pieces: [String] = [
            ": keep-alive\n\n", piece(#"{"role":"assistant","content":""}"#), piece(#"{"reasoning_content":"Which day "}"#), piece(#"{"reasoning_content":"is it?"}"#),
            piece(#"{"content":"{\"action\":"}"#), piece(#"{"content":"\"book\"}"}"#), piece("{}", #","finish_reason":"length""#),
            "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":5}}\n\n", "data: [DONE]\n\n",
        ]
        let line = try #require(try Self.kept(Self.exchange(answer: pieces.joined())).first)
        #expect(line.thinking == "Which day is it?" && line.answer == #"{"action":"book"}"# && line.finish == "length" && line.calls == nil && line.other == nil)
    }

    @Test("What held no message, broke off with an error, or called a tool in pieces is kept as it came; nothing back is nothing kept")
    func anythingElseAsItCame() throws {
        let refusal = #"{"error":{"message":"no room","code":"prefill_memory_exceeded"}}"#
        let broken = "data: {\"choices\":[{\"delta\":{\"content\":\"Bo\"}}]}\n\ndata: {\"error\":{\"message\":\"gone\"}}\n\n"
        let pieces = "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0}]}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n\n"
        for answer in [refusal, broken, pieces, "not JSON", ""] {
            let line = try #require(try Self.kept(Self.exchange(answer: answer, status: 400)).first)
            #expect(line.other == answer && line.thinking == nil && line.answer == nil && line.status == 400)
        }
        let nothing = try #require(try Self.kept(Self.exchange(answer: nil, status: nil)).first)
        #expect(nothing.other == nil && nothing.answer == nil && nothing.status == nil && nothing.request == #"{"messages":[]}"#)
    }

    @Test("A request comes back byte for byte: its pictures are named by their hash, their slashes escaped or not, and put back from the run's frames")
    func byteForByte() throws {
        let other = Data([0x89, 0x01]), plain = Self.picture.base64EncodedString(), escaped = plain.replacing("/", with: #"\/"#)
        #expect(plain != escaped, "the picture's text holds a slash")
        for text in [
            #"{"a":[{"url":"data:image/png;base64,\#(plain)"},{"text":"é \"quoted\" ;base64, words"},{"url":"data:image/png;base64,\#(other.base64EncodedString())"}],"b":1}"#,
            #"{"a":[{"url":"data:image\/png;base64,\#(escaped)"}],"path":"a\/b"}"#,
            #"{"no":"picture"}"#,
            // A value that isn't a picture's exact text stays as it is.
            #"{"url":"data:image/png;base64,not base64!"}"#, #"{"url":"data:image/png;base64,\#(escaped)"}"#, #"{"url":"data:image/png;base64,cut"#,
        ] {
            let line = try #require(try Self.kept(Self.exchange(text, answer: nil)).first)
            let frames = Dictionary(uniqueKeysWithValues: [Self.picture, other].map { ($0.sha256, $0) })
            let body = try #require(KeptWords.body(of: line, frames: frames))
            #expect(body == Data(text.utf8) && body.sha256 == line.sha256)
            #expect(line.request.contains(Self.picture.sha256) == (text.contains("image/png;base64,\(plain)\"") || text.contains(#"image\/png;base64,\#(escaped)""#)), "\(line.request)")
            #expect((KeptWords.body(of: line, frames: [:]) == nil) == line.request.contains(";sha256,"), "a picture that isn't there gives no request")
        }
    }
}
