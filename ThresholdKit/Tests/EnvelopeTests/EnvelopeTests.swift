import Foundation
import Testing
@testable import Envelope

@Suite struct FramingTests {
    @Test func everyMessageRoundTrips() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 1, 2, 255])
        var reassembler = FrameReassembler<Door.FrameType>()
        let frames: [any WireFrame<Door.FrameType>] = [
            Door.Ready(window: "4194306", width: 1280, height: 800),
            Door.Screenshot(),
            Door.Image(width: 1280, height: 800, png: png),
            Door.Act(.click(x: 10, y: 20, button: .right, count: 2)),
            Door.ActResult(milliseconds: 42),
            Door.ErrorFrame("no"),
        ]
        let wire = try frames.reduce(Data()) { $0 + (try FrameCodec.encode($1)) }
        let raw = try reassembler.feed(wire)
        #expect(raw.map(\.type) == [.ready, .screenshot, .image, .act, .actResult, .errorFrame])
        #expect(try raw[0].decode(Door.Ready.self) == Door.Ready(window: "4194306", width: 1280, height: 800))
        #expect(try raw[2].decode(Door.Image.self).png == png)
        #expect(try raw[3].decode(Door.Act.self).action == .click(x: 10, y: 20, button: .right, count: 2))
        #expect(try raw[4].decode(Door.ActResult.self).milliseconds == 42)
        #expect(try raw[5].decode(Door.ErrorFrame.self).message == "no")
        #expect(reassembler.pendingByteCount == 0)
    }

    @Test func everyActionRoundTrips() throws {
        let actions: [Door.Action] = [
            .move(x: 1, y: 2), .click(x: 3, y: 4, button: .middle, count: 3), .drag(fromX: 1, fromY: 2, toX: 3, toY: 4),
            .scroll(x: 5, y: 6, direction: .left, amount: 7), .type(text: "blue socks café 東京\n"), .key(combination: "ctrl+shift+Tab"),
            .wait(milliseconds: 250),
        ]
        var reassembler = FrameReassembler<Door.FrameType>()
        for action in actions {
            let raw = try reassembler.feed(try FrameCodec.encode(Door.Act(action)))
            #expect(try raw.single().decode(Door.Act.self).action == action)
        }
    }

    @Test func theLengthCountsTheTypeByteAndTheBody() throws {
        let wire = try FrameCodec.encode(Door.ErrorFrame("x"))
        let body = Data(#"{"message":"x"}"#.utf8)
        #expect(wire.prefix(4) == Data([0, 0, 0, UInt8(body.count + 1)]))
        #expect(wire[4] == Door.FrameType.errorFrame.rawValue)
        #expect(wire.dropFirst(5) == body)
    }

    @Test func aBodyIsJSONWithSortedKeys() throws {
        // The same frame is the same bytes, whichever end or platform encodes it.
        let wire = try FrameCodec.encode(Door.Ready(window: "1", width: 2, height: 3))
        #expect(wire.dropFirst(5) == Data(#"{"height":3,"width":2,"window":"1"}"#.utf8))
    }

    @Test func chunksSplitAnywhereReassemble() throws {
        let wire = try FrameCodec.encode(Door.Ready(window: "1", width: 2, height: 3)) + FrameCodec.encode(Door.ActResult(milliseconds: 4))
        for split in 0...wire.count {
            var reassembler = FrameReassembler<Door.FrameType>()
            let first = try reassembler.feed(wire.prefix(split))
            let second = try reassembler.feed(wire.dropFirst(split))
            #expect((first + second).map(\.type) == [.ready, .actResult])
        }
    }

    @Test func aFrameOverTheCapIsRefused() {
        var reassembler = FrameReassembler<Door.FrameType>()
        let length = FrameCodec.maxFrameLength + 1
        let header = Data([UInt8(length >> 24), UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF), 1])
        #expect(throws: EnvelopeError.frameTooLarge(length)) { try reassembler.feed(header) }
    }

    @Test func anOversizedFrameIsNotEncoded() {
        let png = Data(count: Int(FrameCodec.maxFrameLength))
        #expect(throws: EnvelopeError.self) { try FrameCodec.encode(Door.Image(width: 1, height: 1, png: png)) }
    }

    @Test func aZeroLengthFrameIsMalformed() {
        var reassembler = FrameReassembler<Door.FrameType>()
        #expect(throws: EnvelopeError.malformedFrame("zero-length frame")) { try reassembler.feed(Data([0, 0, 0, 0, 1])) }
    }

    @Test func anUnknownTypeIsAnErrorNotSkipped() {
        var reassembler = FrameReassembler<Door.FrameType>()
        #expect(throws: EnvelopeError.unknownFrameType(99, channel: "the door")) { try reassembler.feed(Data([0, 0, 0, 3, 99, 0x7B, 0x7D])) }
    }

    @Test func decodingAsTheWrongTypeFails() throws {
        var reassembler = FrameReassembler<Door.FrameType>()
        let raw = try reassembler.feed(try FrameCodec.encode(Door.Screenshot())).single()
        #expect(throws: EnvelopeError.unexpectedFrame("screenshot")) { try raw.decode(Door.Ready.self) }
    }

    @Test func aBodyThatDoesNotMatchItsTypeIsMalformed() throws {
        var reassembler = FrameReassembler<Door.FrameType>()
        let raw = try reassembler.feed(Data([0, 0, 0, 3, Door.FrameType.ready.rawValue, 0x7B, 0x7D])).single()
        #expect(throws: EnvelopeError.self) { try raw.decode(Door.Ready.self) }
    }
}

@Suite struct ActionValidationTests {
    let width = 1280, height = 800

    private func refused(_ action: Door.Action) -> Bool {
        (try? action.validate(width: width, height: height)) == nil
    }

    @Test func actionsOnTheScreenPass() throws {
        for action: Door.Action in [
            .move(x: 0, y: 0), .move(x: 1279, y: 799), .click(x: 640, y: 400, button: .left, count: 1),
            .click(x: 1, y: 1, button: .right, count: 3), .drag(fromX: 0, fromY: 0, toX: 1279, toY: 799),
            .scroll(x: 640, y: 400, direction: .down, amount: 20), .type(text: "a\tb\nc café 東京"),
            .key(combination: "Return"), .key(combination: "ctrl+shift+Tab"), .key(combination: "KP_Enter"),
            .wait(milliseconds: 0), .wait(milliseconds: 30_000),
        ] {
            try action.validate(width: width, height: height)
        }
    }

    @Test func offScreenCoordinatesAreRefused() {
        #expect(refused(.move(x: 1280, y: 0)))
        #expect(refused(.move(x: 0, y: 800)))
        #expect(refused(.click(x: -1, y: 0, button: .left, count: 1)))
        #expect(refused(.drag(fromX: 0, fromY: 0, toX: 0, toY: 9000)))
        #expect(refused(.scroll(x: 5000, y: 0, direction: .up, amount: 1)))
    }

    @Test func clickCountsAreOneToThree() {
        #expect(refused(.click(x: 1, y: 1, button: .left, count: 0)))
        #expect(refused(.click(x: 1, y: 1, button: .left, count: 4)))
    }

    @Test func scrollAmountsAreBounded() {
        #expect(refused(.scroll(x: 1, y: 1, direction: .down, amount: 0)))
        #expect(refused(.scroll(x: 1, y: 1, direction: .down, amount: 21)))
    }

    @Test func aKeyIsOneCombination() {
        #expect(refused(.key(combination: "ctrl+l Return")))
        #expect(refused(.key(combination: "a;rm")))
        #expect(refused(.key(combination: "")))
        #expect(refused(.key(combination: "ctrl+")))
        #expect(refused(.key(combination: "+a")))
        #expect(refused(.key(combination: "--help")))
    }

    @Test func textHasNoControlCharactersAndALimit() {
        #expect(refused(.type(text: "")))
        #expect(refused(.type(text: "a\u{1B}[2J")))
        #expect(refused(.type(text: "a\rb")))
        #expect(refused(.type(text: String(repeating: "x", count: Door.Action.maxTextLength + 1))))
    }

    @Test func waitsAreBounded() {
        #expect(refused(.wait(milliseconds: -1)))
        #expect(refused(.wait(milliseconds: 30_001)))
    }
}

private extension Array {
    func single() throws -> Element {
        guard count == 1, let only = first else { throw EnvelopeError.malformedFrame("expected one frame, got \(count)") }
        return only
    }
}
