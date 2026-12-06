import Foundation

/// The DevTools relay. Chromium runs with `--remote-debugging-pipe`, which carries the
/// DevTools Protocol on its file descriptors 3 and 4: one JSON message, then a NUL byte.
/// The guest helper is Chromium's parent and holds the pipe. It relays the pipe on its own
/// vsock port, separate from the door, because the protocol is asynchronous: events arrive
/// unasked, while the door is one request and one answer.
///
/// On the relay's port each message crosses in a `devtools` frame whose body is the
/// message's JSON, unchanged. The helper sends `errorFrame` when the host breaks the
/// protocol, and then closes. It serves one host connection at a time.
public enum DevTools {
    /// The relay's vocabulary: `devtools` in its band from 20, and `errorFrame` at the
    /// door's number, with the same body, so the wire is as it was when both shared one.
    public enum FrameType: UInt8, FrameVocabulary, Codable {
        case errorFrame = 6
        case devtools = 20

        public static let channel = "the DevTools relay"
    }

    /// Either way: the peer broke the protocol, and the connection closes.
    public struct ErrorFrame: WireFrame, Equatable {
        public static let frameType = FrameType.errorFrame
        public var message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    /// The relay's vsock port.
    public static let port: UInt32 = 6001
    /// The lockdown's lift, on its own port (`threshold-guest lift`). A connection there lifts
    /// the DevTools lockdown and gets one line back.
    public static let liftPort: UInt32 = 6002

    /// The longest message that fits in a frame.
    public static let maxMessageLength = Int(FrameCodec.maxFrameLength) - 1

    /// Frames one message for the relay. A message can't hold a NUL byte: the pipe would read
    /// it as the message's end. (JSON writes a NUL in a string as `\u0000`.)
    public static func frame(_ message: Data) throws -> Data {
        guard !message.contains(0) else {
            throw EnvelopeError.malformedFrame("a DevTools message holds a NUL byte, which the pipe reads as its end")
        }
        return try FrameCodec.encode(type: FrameType.devtools, body: message)
    }
}

/// Splits what Chromium writes to the pipe into messages. Feed it whatever a read returns.
/// A message too long to frame is skipped up to its NUL, and reported with its length, so
/// the buffer never grows past the frame cap.
public struct PipeSplitter: Sendable {
    public enum Piece: Sendable, Equatable {
        case message(Data)
        /// A message longer than `DevTools.maxMessageLength`, dropped. Its length in bytes.
        case tooLong(Int)
    }

    private let limit: Int
    private var buffer = Data()
    /// Bytes dropped so far of a message that's too long, or nil.
    private var dropped: Int?

    public init(limit: Int = DevTools.maxMessageLength) {
        self.limit = limit
    }

    /// Bytes held for a message whose NUL hasn't arrived.
    public var pendingByteCount: Int { buffer.count }

    public mutating func feed(_ data: Data) -> [Piece] {
        var pieces: [Piece] = []
        var rest = data[...]
        while !rest.isEmpty {
            let end = rest.firstIndex(of: 0)
            let chunk = rest[..<(end ?? rest.endIndex)]
            if let count = dropped {
                dropped = count + chunk.count
            } else if buffer.count + chunk.count > limit {
                dropped = buffer.count + chunk.count
                buffer = Data()
            } else {
                buffer.append(chunk)
            }
            guard let end else { break }
            if let count = dropped {
                pieces.append(.tooLong(count))
                dropped = nil
            } else {
                pieces.append(.message(buffer))
                buffer = Data()
            }
            rest = rest[rest.index(after: end)...]
        }
        return pieces
    }
}
