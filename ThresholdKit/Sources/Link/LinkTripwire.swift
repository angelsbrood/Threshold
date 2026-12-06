import Envelope
import Fields
import Foundation

/// Refuses any frame but `Release` whose bytes hold a value the vault could release, as
/// milestone 2's request log does. Each end checks every frame it sends (one that trips is
/// never sent) and every frame it receives (one that trips is dropped, and answered
/// `ErrorFrame("tripwire")`). Its errors never name the value.
public struct LinkTripwire: Sendable {
    private let needles: [Data]

    /// Each value as text, and as a JSON string escapes it.
    public init(_ values: [String]) {
        var forms = Set<Data>()
        for value in values where !value.isEmpty {
            forms.insert(Data(value.utf8))
            if let escaped = try? JSONEncoder().encode(value) {
                forms.insert(escaped.dropFirst().dropLast())
            }
        }
        needles = Array(forms)
    }

    /// The synthetic profile's canaries: the values the vault holds until item 6 seeds it.
    public static let profile = LinkTripwire(SyntheticProfile.canaries)

    /// True unless a frame of `type` other than `Release` holds a value in `body`.
    public func admits(_ type: LinkWire.FrameType, body: Data) -> Bool {
        type == .release || admits(body)
    }

    /// True unless `bytes` hold a value: for what leaves by another road, such as a push.
    public func admits(_ bytes: Data) -> Bool {
        !needles.contains { bytes.range(of: $0) != nil }
    }

    /// True unless `frame` isn't a `Release` and holds a value. One that doesn't encode
    /// isn't admitted: it couldn't be sent anyway.
    public func admits(_ frame: some WireFrame<LinkWire.FrameType>) -> Bool {
        guard let body = try? JSONEncoder().encode(frame) else { return false }
        return admits(type(of: frame).frameType, body: body)
    }

    /// Throws `Tripped` unless the frame may be sent.
    public func check(_ frame: some WireFrame<LinkWire.FrameType>) throws {
        guard admits(frame) else { throw Tripped(type: type(of: frame).frameType) }
    }

    /// A frame held a value. It names the frame's type, never the value.
    public struct Tripped: Error, Sendable, Equatable, CustomStringConvertible {
        public let type: LinkWire.FrameType

        public var description: String {
            "a \(type) frame held a value the vault could release, so it was refused"
        }
    }
}
