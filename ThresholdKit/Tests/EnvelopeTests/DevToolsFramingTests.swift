import Foundation
import Testing
@testable import Envelope

@Suite struct DevToolsFramingTests {
    @Test func aMessageCrossesInADevToolsFrameUnchanged() throws {
        let message = Data(#"{"id":7,"method":"Browser.getVersion","params":{}}"#.utf8)
        var reassembler = FrameReassembler<DevTools.FrameType>()
        let frames = try reassembler.feed(DevTools.frame(message))
        #expect(frames == [RawFrame(type: .devtools, body: message)])
        #expect(DevTools.FrameType.devtools.rawValue == 20)
    }

    @Test func aMessageWithANulByteIsRefused() {
        #expect(throws: EnvelopeError.self) { try DevTools.frame(Data([0x7B, 0, 0x7D])) }
    }

    @Test func theRelayAndTheDoorHaveSeparatePorts() {
        #expect(Set([DevTools.port, DevTools.liftPort, 6000]).count == 3)
    }

    @Test func thePipeSplitsAtEachNulHoweverTheReadsFall() {
        let wire = Data("{\"a\":1}\0{\"b\":2}\0{\"c\":3}\0".utf8)
        for split in 0...wire.count {
            var splitter = PipeSplitter()
            let pieces = splitter.feed(wire.prefix(split)) + splitter.feed(wire.dropFirst(split))
            #expect(pieces == ["{\"a\":1}", "{\"b\":2}", "{\"c\":3}"].map { .message(Data($0.utf8)) })
            #expect(splitter.pendingByteCount == 0)
        }
    }

    @Test func aMessageWithoutItsNulWaits() {
        var splitter = PipeSplitter()
        #expect(splitter.feed(Data("{\"a\":".utf8)).isEmpty)
        #expect(splitter.pendingByteCount == 5)
        #expect(splitter.feed(Data("1}\0".utf8)) == [.message(Data("{\"a\":1}".utf8))])
    }

    @Test func aMessageTooLongIsDroppedAndTheNextComesThrough() {
        var splitter = PipeSplitter(limit: 8)
        var pieces = splitter.feed(Data("12345".utf8))
        pieces += splitter.feed(Data("6789".utf8))
        #expect(splitter.pendingByteCount == 0)
        pieces += splitter.feed(Data("abc".utf8))
        #expect(splitter.pendingByteCount == 0)
        pieces += splitter.feed(Data("\0ok\0".utf8))
        #expect(pieces == [.tooLong(12), .message(Data("ok".utf8))])
    }

    @Test func aMessageExactlyAtTheLimitPasses() {
        var splitter = PipeSplitter(limit: 4)
        #expect(splitter.feed(Data("1234\012345\0".utf8)) == [.message(Data("1234".utf8)), .tooLong(5)])
    }

    @Test func theDefaultLimitIsWhatAFrameHolds() throws {
        #expect(DevTools.maxMessageLength == Int(FrameCodec.maxFrameLength) - 1)
        let largest = Data(repeating: 0x20, count: DevTools.maxMessageLength)
        #expect(try DevTools.frame(largest).count == 4 + Int(FrameCodec.maxFrameLength))
        #expect(throws: EnvelopeError.self) { try DevTools.frame(largest + Data([0x20])) }
    }
}
