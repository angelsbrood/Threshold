import Envelope
import Foundation
import Grants
@testable import Link
import Testing

/// Milestone 8, C6: the cinema's showtimes on the choice, up to twelve rows each with the
/// cinema's typed facts, and the pick going back alone.
struct ShowtimeChoiceTests {
    static let tonight = Date(timeIntervalSince1970: 1_800_050_000)

    static func showing(_ index: Int, advisories: [ShowingAdvisory] = []) -> ChoiceOption {
        ChoiceOption(id: "showing-\(index)", name: "The Lantern Keepers", host: "ostlemere.threshold.test",
                     showing: ChoiceShowing(site: index < 6 ? "Harbour Street" : "Millpond Lane", startsAt: tonight.addingTimeInterval(Double(index) * 1_800),
                                            format: index % 3 == 0 ? "3D" : "2D", genre: "Adventure", advisories: advisories))
    }

    @Test("Twelve showings go, each with its site, time, format, genre and advisories; a thirteenth is left out")
    func twelveRows() throws {
        let options = (0..<13).map { Self.showing($0, advisories: $0 == 2 ? [.flashingLights, .threeD] : []) }
        let ask = LinkWire.ChoiceAsk(task: UUID(), options: options, expires: .distantFuture)
        #expect(ask.options.count == 12)
        let decoded = try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: try FrameCodec.encode(ask).dropFirst(5))
        #expect(decoded == ask)
        #expect(decoded.options[2].showing?.advisories == [.flashingLights, .threeD])
        #expect(Set(decoded.options.compactMap(\.showing?.site)) == ["Harbour Street", "Millpond Lane"])
    }

    @Test("Three options or fewer keep their texts as before; past three, what a row shows is cut and its id kept")
    func cutPastThree() {
        let long = String(repeating: "a", count: 200)
        let option = ChoiceOption(id: "id-" + long, name: long, host: "shop.threshold.test", detail: long)
        let three = LinkWire.ChoiceAsk(task: UUID(), options: [option, option, option].enumerated().map { var o = $1; o.id += "\($0)"; return o }, expires: .distantFuture)
        #expect(three.options.allSatisfy { $0.name == long && $0.detail == long }, "a researcher's three are byte for byte as before")
        let four = LinkWire.ChoiceAsk(task: UUID(), options: (0..<4).map { var o = option; o.id += "\($0)"; return o }, expires: .distantFuture)
        #expect(four.options.allSatisfy { $0.name.utf8.count == LinkWire.ChoiceAsk.manyTextLimit && $0.detail?.utf8.count == LinkWire.ChoiceAsk.manyTextLimit })
        #expect(four.options.map(\.id) == (0..<4).map { "id-" + long + "\($0)" }, "the ids stay whole, so a pick names its row")
    }

    @Test("The pick goes back alone: an answer with a mark, or any key beside its three, is refused")
    func thePickAlone() throws {
        let answer = LinkWire.ChoiceAnswer(request: UUID(), pick: "showing-3", dropped: 1)
        let body = try FrameCodec.encode(answer).dropFirst(5)
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: body) == answer)
        let text = String(decoding: body, as: UTF8.self)
        #expect(!text.contains("mark") && !text.contains("trigger") && !text.contains("advis"))
        // The control: the same answer with a mark planted beside the pick.
        for planted in [#""marks":[{"basis":"journal","trigger":"light","count":4}]"#, #""marked":2"#, #""trigger":"light""#] {
            let tampered = Data(text.dropLast().appending(",\(planted)}").utf8)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: tampered) }
        }
    }
}
