// Envelope: framing for the narrow door, the virtio socket between Threshold
// and a clean room.
//
// Frames follow Reach's envelope shape (ReachWire, angelsbrood/Reach b36e9e2):
// [u32 big-endian length][u8 type][JSON body], where the length counts the type
// byte plus the body. Frames are capped at 16 MiB, and an unknown type is an
// error, never skipped. This target stays Foundation-only because the guest
// helper builds it for Linux.

import Foundation

/// The frame types. The door's band is 1–19 and the DevTools relay's starts at 20, so
/// each can grow without renumbering. Each port takes only its own band, plus
/// `errorFrame`, which both use.
public enum FrameType: UInt8, Codable, Sendable, CaseIterable {
    case ready = 1
    case screenshot = 2
    case image = 3
    case act = 4
    case actResult = 5
    case errorFrame = 6
    /// One DevTools Protocol message, either way (DevTools.swift).
    case devtools = 20
}

/// A frame that can cross the door. Its body is JSON.
public protocol DoorFrame: Codable, Sendable {
    static var frameType: FrameType { get }
}

/// A frame as read off the socket, before its body is decoded.
public struct RawFrame: Sendable, Equatable {
    public let type: FrameType
    public let body: Data

    public init(type: FrameType, body: Data) {
        self.type = type
        self.body = body
    }

    public func decode<F: DoorFrame>(_ as: F.Type = F.self) throws -> F {
        guard F.frameType == type else { throw EnvelopeError.unexpectedFrame(type) }
        do {
            return try JSONDecoder().decode(F.self, from: body)
        } catch {
            throw EnvelopeError.malformedFrame("\(type): \(error)")
        }
    }
}

public enum EnvelopeError: Error, Sendable, Equatable, CustomStringConvertible {
    case frameTooLarge(UInt32)
    case unknownFrameType(UInt8)
    case malformedFrame(String)
    case unexpectedFrame(FrameType)

    public var description: String {
        switch self {
        case .frameTooLarge(let bytes): "a frame declared \(bytes) bytes, past the 16 MiB cap"
        case .unknownFrameType(let type): "frame type \(type) isn't in the door's vocabulary"
        case .malformedFrame(let detail): "a frame didn't decode: \(detail)"
        case .unexpectedFrame(let type): "received \(type) where the exchange expected something else"
        }
    }
}

public enum FrameCodec {
    /// The largest frame, type byte included: far beyond a screenshot, and a hard stop
    /// against nonsense lengths from a broken peer.
    public static let maxFrameLength: UInt32 = 16 * 1024 * 1024

    public static func encode(_ frame: some DoorFrame) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encode(type: type(of: frame).frameType, body: encoder.encode(frame))
    }

    /// Frames a body that's already JSON.
    public static func encode(type: FrameType, body: Data) throws -> Data {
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

/// Feed it whatever the socket delivers, and whole frames come out. One per direction.
public struct FrameReassembler: Sendable {
    private var buffer = Data()

    public init() {}

    /// Bytes received but not yet part of a whole frame.
    public var pendingByteCount: Int { buffer.count }

    public mutating func feed(_ data: Data) throws -> [RawFrame] {
        buffer.append(data)
        var frames: [RawFrame] = []
        while buffer.count >= 5 {
            let length = buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            guard length >= 1 else { throw EnvelopeError.malformedFrame("zero-length frame") }
            guard length <= FrameCodec.maxFrameLength else { throw EnvelopeError.frameTooLarge(length) }
            let typeByte = buffer[buffer.index(buffer.startIndex, offsetBy: 4)]
            guard let type = FrameType(rawValue: typeByte) else { throw EnvelopeError.unknownFrameType(typeByte) }
            guard buffer.count >= 4 + Int(length) else { break }
            let bodyStart = buffer.index(buffer.startIndex, offsetBy: 5)
            let bodyEnd = buffer.index(buffer.startIndex, offsetBy: 4 + Int(length))
            frames.append(RawFrame(type: type, body: Data(buffer[bodyStart..<bodyEnd])))
            buffer = Data(buffer[bodyEnd...])
        }
        return frames
    }
}
