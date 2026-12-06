import Foundation
import Testing
@testable import Envelope

/// A vocabulary that exists only here, to show the codec serves any channel: it takes
/// one frame in the door's band and one in the relay's, and neither channel's types.
private enum TestLink: UInt8, FrameVocabulary {
    case hello = 1
    case ping = 20
    static let channel = "the test link"
}

private struct Ping: WireFrame, Equatable {
    static let frameType = TestLink.ping
    var nonce: String
}

@Suite struct VocabularyTests {
    @Test func eachChannelHasItsOwnTypes() {
        #expect(Door.FrameType.allCases.map(\.rawValue) == [1, 2, 3, 4, 5, 6])
        #expect(DevTools.FrameType.allCases.map(\.rawValue) == [6, 20])
        #expect(Door.FrameType.channel == "the door")
        #expect(DevTools.FrameType.channel == "the DevTools relay")
    }

    @Test(arguments: Door.FrameType.allCases.filter { $0 != .errorFrame })
    func theRelayRefusesEachDoorFrame(_ type: Door.FrameType) throws {
        var relay = FrameReassembler<DevTools.FrameType>()
        let wire = try FrameCodec.encode(type: type, body: Data("{}".utf8))
        #expect(throws: EnvelopeError.unknownFrameType(type.rawValue, channel: "the DevTools relay")) { try relay.feed(wire) }
    }

    @Test func theDoorRefusesTheRelaysFrame() throws {
        var door = FrameReassembler<Door.FrameType>()
        let wire = try DevTools.frame(Data(#"{"id":1,"method":"Browser.getVersion"}"#.utf8))
        #expect(throws: EnvelopeError.unknownFrameType(20, channel: "the door")) { try door.feed(wire) }
    }

    @Test func aForeignTypeIsRefusedAsSoonAsItsHeaderArrives() throws {
        // The header alone: the body hasn't come yet, and isn't waited for.
        var door = FrameReassembler<Door.FrameType>()
        #expect(throws: EnvelopeError.unknownFrameType(20, channel: "the door")) { try door.feed(Data([0, 0, 0, 100, 20])) }
        var relay = FrameReassembler<DevTools.FrameType>()
        #expect(throws: EnvelopeError.unknownFrameType(2, channel: "the DevTools relay")) { try relay.feed(Data([0, 0, 0, 100, 2])) }
    }

    @Test func theErrorNamesTheChannel() {
        #expect("\(EnvelopeError.unknownFrameType(20, channel: Door.FrameType.channel))" == "frame type 20 isn't in the door's vocabulary")
        #expect("\(EnvelopeError.unknownFrameType(2, channel: DevTools.FrameType.channel))" == "frame type 2 isn't in the DevTools relay's vocabulary")
    }

    @Test func theRelaysErrorFrameIsTheDoorsOnTheWire() throws {
        // Helpers built before the split send the door's ErrorFrame on the relay.
        #expect(try FrameCodec.encode(DevTools.ErrorFrame("x")) == FrameCodec.encode(Door.ErrorFrame("x")))
        var relay = FrameReassembler<DevTools.FrameType>()
        let raw = try relay.feed(FrameCodec.encode(Door.ErrorFrame("another host connection is open")))
        #expect(try raw.map { try $0.decode(DevTools.ErrorFrame.self) } == [DevTools.ErrorFrame("another host connection is open")])
    }

    @Test func aThirdVocabularyUsesTheSameCodec() throws {
        var link = FrameReassembler<TestLink>()
        let wire = try FrameCodec.encode(Ping(nonce: "n1")) + FrameCodec.encode(type: TestLink.hello, body: Data("{}".utf8))
        let frames = try link.feed(wire)
        #expect(frames.map(\.type) == [.ping, .hello])
        #expect(try frames[0].decode(Ping.self) == Ping(nonce: "n1"))
        #expect(link.pendingByteCount == 0)

        // The relay's devtools number is the test link's ping: the vocabulary, not the
        // number, decides. Types in neither are refused.
        var otherLink = FrameReassembler<TestLink>()
        #expect(throws: EnvelopeError.unknownFrameType(2, channel: "the test link")) {
            try otherLink.feed(FrameCodec.encode(Door.Screenshot()))
        }
        var door = FrameReassembler<Door.FrameType>()
        #expect(throws: EnvelopeError.unknownFrameType(20, channel: "the door")) { try door.feed(FrameCodec.encode(Ping(nonce: "n2"))) }
    }
}
