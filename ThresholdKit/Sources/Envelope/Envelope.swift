// Envelope: framing for Threshold's channels. These are the narrow door and the DevTools
// relay (the virtio socket between Threshold and a clean room), and, from milestone 3, the
// link between the Mac and the iPhone.
//
// Frames follow Reach's envelope shape (ReachWire, angelsbrood/Reach b36e9e2):
// [u32 big-endian length][u8 type][JSON body], where the length counts the type
// byte plus the body. Frames are capped at 16 MiB, and an unknown type is an
// error, never skipped. This target stays Foundation-only because the guest
// helper builds it for Linux, and the iPhone app builds it for iOS.

import Foundation

/// One channel's frame types. Each channel reads with its own vocabulary, so a frame
/// from another channel's band is an unknown type there, and ends the connection. Bands
/// leave gaps, so each vocabulary can grow without renumbering.
public protocol FrameVocabulary: RawRepresentable, CaseIterable, Hashable, Sendable where RawValue == UInt8 {
    /// The channel, for errors: "the door", "the DevTools relay".
    static var channel: String { get }
}

/// A frame that can cross one channel. Its body is JSON.
public protocol WireFrame<Vocabulary>: Codable, Sendable {
    associatedtype Vocabulary: FrameVocabulary
    static var frameType: Vocabulary { get }
}

/// A frame as read off the socket, before its body is decoded.
public struct RawFrame<Vocabulary: FrameVocabulary>: Sendable, Equatable {
    public let type: Vocabulary
    public let body: Data

    public init(type: Vocabulary, body: Data) {
        self.type = type
        self.body = body
    }

    public func decode<F: WireFrame>(_ as: F.Type = F.self) throws -> F where F.Vocabulary == Vocabulary {
        guard F.frameType == type else { throw EnvelopeError.unexpectedFrame("\(type)") }
        do {
            return try JSONDecoder().decode(F.self, from: body)
        } catch {
            throw EnvelopeError.malformedFrame("\(type): \(error)")
        }
    }
}

public enum EnvelopeError: Error, Sendable, Equatable, CustomStringConvertible {
    case frameTooLarge(UInt32)
    /// A type byte outside the reading channel's vocabulary, and that channel.
    case unknownFrameType(UInt8, channel: String)
    case malformedFrame(String)
    /// The frame type that arrived where the exchange expected another.
    case unexpectedFrame(String)

    public var description: String {
        switch self {
        case .frameTooLarge(let bytes): "a frame declared \(bytes) bytes, past its channel's cap"
        case .unknownFrameType(let type, let channel): "frame type \(type) isn't in \(channel)'s vocabulary"
        case .malformedFrame(let detail): "a frame didn't decode: \(detail)"
        case .unexpectedFrame(let type): "received \(type) where the exchange expected something else"
        }
    }
}

public enum FrameCodec {
    /// The largest frame, type byte included: far beyond a screenshot, and a hard stop
    /// against nonsense lengths from a broken peer.
    public static let maxFrameLength: UInt32 = 16 * 1024 * 1024

    public static func encode(_ frame: some WireFrame) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encode(type: type(of: frame).frameType, body: encoder.encode(frame))
    }

    /// Frames a body that's already JSON.
    public static func encode<Vocabulary: FrameVocabulary>(type: Vocabulary, body: Data) throws -> Data {
        let frameLength = body.count + 1
        guard frameLength <= Int(maxFrameLength) else { throw EnvelopeError.frameTooLarge(UInt32(clamping: frameLength)) }
        var out = Data(capacity: 4 + frameLength)
        var length = UInt32(frameLength).bigEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(type.rawValue)
        out.append(body)
        return out
    }
}

/// Feed it whatever the socket delivers, and whole frames of one vocabulary come out. One
/// per direction. A type outside the vocabulary throws as soon as its header arrives.
public struct FrameReassembler<Vocabulary: FrameVocabulary>: Sendable {
    private var buffer = Data()
    /// This channel's cap, at most `FrameCodec.maxFrameLength`.
    public let maxFrameLength: UInt32

    /// `maxFrameLength` lowers the cap for a channel whose frames are small (the link's).
    public init(maxFrameLength: UInt32 = FrameCodec.maxFrameLength) {
        self.maxFrameLength = min(maxFrameLength, FrameCodec.maxFrameLength)
    }

    /// Bytes received but not yet part of a whole frame.
    public var pendingByteCount: Int { buffer.count }

    public mutating func feed(_ data: Data) throws -> [RawFrame<Vocabulary>] {
        buffer.append(data)
        var frames: [RawFrame<Vocabulary>] = []
        while buffer.count >= 5 {
            let length = buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard length >= 1 else { throw EnvelopeError.malformedFrame("zero-length frame") }
            guard length <= maxFrameLength else { throw EnvelopeError.frameTooLarge(length) }
            let typeByte = buffer[buffer.index(buffer.startIndex, offsetBy: 4)]
            guard let type = Vocabulary(rawValue: typeByte) else {
                throw EnvelopeError.unknownFrameType(typeByte, channel: Vocabulary.channel)
            }
            guard buffer.count >= 4 + Int(length) else { break }
            let bodyStart = buffer.index(buffer.startIndex, offsetBy: 5)
            let bodyEnd = buffer.index(buffer.startIndex, offsetBy: 4 + Int(length))
            frames.append(RawFrame(type: type, body: Data(buffer[bodyStart..<bodyEnd])))
            buffer = Data(buffer[bodyEnd...])
        }
        return frames
    }
}
