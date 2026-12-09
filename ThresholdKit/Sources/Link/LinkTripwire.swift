import Envelope
import Fields
import Foundation

/// Refuses any frame but `Release` whose bytes hold a value the vault could release, as
/// milestone 2's request log does. Each end checks every frame it sends (one that trips is
/// never sent) and every frame it receives (one that trips is dropped, and answered
/// `ErrorFrame("tripwire")`). Its errors never name the value.
///
/// On the phone it also checks the keyed digest of every profile the vault holds (milestone 5,
/// item 1), so values the person wrote, which can't be read without Face ID, trip it too.
public struct LinkTripwire: Sendable {
    private let needles: [Data]
    private let digest: CheckDigestBox?

    /// Each value as text, and as a JSON string escapes it; and, given a digest, every value it
    /// holds, as the phone's task check finds them.
    public init(_ values: [String], digest: CheckDigestBox? = nil) {
        var forms = Set<Data>()
        for value in values where !value.isEmpty {
            forms.insert(Data(value.utf8))
            if let escaped = try? JSONEncoder().encode(value) {
                forms.insert(escaped.dropFirst().dropLast())
            }
        }
        needles = Array(forms)
        self.digest = digest
    }

    /// The synthetic profile's canaries: the values the vault holds until item 6 seeds it.
    public static let profile = LinkTripwire(SyntheticProfile.canaries)

    /// The phone's: the synthetic profile's canaries, and every profile through `digest`.
    public static func phone(_ digest: CheckDigestBox) -> LinkTripwire {
        LinkTripwire(SyntheticProfile.canaries, digest: digest)
    }

    /// True unless a frame of `type` other than `Release` holds a value in `body`. A card's
    /// footprint briefs (`footprint.agents[].brief`) are left out, as a release is: each end
    /// screens them itself (`screened(_:)`), and drops one that trips without refusing the
    /// frame (milestone 6, item 5). The rest of the card is checked as before.
    public func admits(_ type: LinkWire.FrameType, body: Data) -> Bool {
        switch type {
        case .release: true
        case .card: admits(Self.withoutBriefs(body) ?? body)
        default: admits(body)
        }
    }

    /// `body` with each footprint brief taken out, re-encoded; nil when the body isn't a card
    /// object with a footprint, and the bytes are checked whole.
    static func withoutBriefs(_ body: Data) -> Data? {
        guard var card = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              var footprint = card["footprint"] as? [String: Any],
              let agents = footprint["agents"] as? [Any] else { return nil }
        footprint["agents"] = agents.map { agent -> Any in
            guard var agent = agent as? [String: Any] else { return agent }
            agent.removeValue(forKey: "brief")
            return agent
        }
        card["footprint"] = footprint
        return try? JSONSerialization.data(withJSONObject: card, options: [.sortedKeys])
    }

    /// `card` with each brief that holds a value dropped and marked withheld: what each end
    /// keeps, sends and shows.
    public func screened(_ card: LinkWire.Card) -> LinkWire.Card {
        guard var footprint = card.footprint else { return card }
        for index in footprint.agents.indices {
            guard let brief = footprint.agents[index].brief, !admits(Data(brief.utf8)) else { continue }
            footprint.agents[index].brief = nil
            footprint.agents[index].briefWithheld = true
        }
        var screened = card
        screened.footprint = footprint
        return screened
    }

    /// True unless `bytes` hold a value: for what leaves by another road, such as a push.
    public func admits(_ bytes: Data) -> Bool {
        !needles.contains { bytes.range(of: $0) != nil } && !heldByDigest(bytes)
    }

    /// Whether the digest finds a value in the bytes' text, or in any string a JSON body
    /// holds with its escapes undone.
    private func heldByDigest(_ bytes: Data) -> Bool {
        guard let digest = digest?.current, !digest.entries.isEmpty else { return false }
        var texts = [String(decoding: bytes, as: UTF8.self)]
        if let object = try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed]) {
            Self.strings(in: object, into: &texts)
        }
        return texts.contains { digest.held(in: $0) != nil }
    }

    private static func strings(in object: Any, into texts: inout [String]) {
        switch object {
        case let text as String:
            texts.append(text)
        case let array as [Any]:
            for element in array { strings(in: element, into: &texts) }
        case let dictionary as [String: Any]:
            for (key, value) in dictionary {
                texts.append(key)
                strings(in: value, into: &texts)
            }
        default:
            break
        }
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
