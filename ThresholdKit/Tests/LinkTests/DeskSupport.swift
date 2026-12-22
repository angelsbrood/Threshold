import Envelope
import Fields
import Foundation
@testable import Link
import Synchronization

/// A frame as the other end reads it off the wire.
func raw(_ frame: some WireFrame<LinkWire.FrameType>) throws -> RawFrame<LinkWire.FrameType> {
    var reader = FrameReassembler<LinkWire.FrameType>(maxFrameLength: LinkWire.maxFrameLength)
    return try reader.feed(FrameCodec.encode(frame))[0]
}

/// A desk's other end, in memory: every frame it was sent, in order.
final class Wire: Sendable {
    private let frames = Mutex<[any WireFrame<LinkWire.FrameType>]>([])

    var send: LinkSend {
        { [self] frame in frames.withLock { $0.append(frame) } }
    }

    var all: [any WireFrame<LinkWire.FrameType>] {
        frames.withLock { $0 }
    }

    var types: [LinkWire.FrameType] {
        all.map { type(of: $0).frameType }
    }

    func of<T: WireFrame<LinkWire.FrameType>>(_ type: T.Type) -> [T] {
        all.compactMap { $0 as? T }
    }
}

/// Waits up to `seconds` for `condition`.
func until(_ seconds: Double = 5, _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// An async sequence's next element, or nil after `seconds`.
final class Next<Element: Sendable>: @unchecked Sendable {
    private var iterator: AsyncStream<Element>.AsyncIterator

    init(_ stream: AsyncStream<Element>) {
        iterator = stream.makeAsyncIterator()
    }

    func callAsFunction(_ seconds: Double = 5) async -> Element? {
        await bounded(seconds) { await self.iterator.next() } ?? nil
    }

    /// The next element that `match` takes, skipping the rest.
    func first<T>(_ seconds: Double = 5, _ match: (Element) -> T?) async -> T? {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            guard let element = await self(max(0.01, (deadline - ContinuousClock.now) / .seconds(1))) else { return nil }
            if let found = match(element) { return found }
        }
        return nil
    }
}

/// A clock a test moves by hand.
final class HandClock: Sendable {
    private let date = Mutex(Date(timeIntervalSinceReferenceDate: 800_000_000))
    var now: Date { date.withLock { $0 } }
    func advance(_ seconds: Double) { date.withLock { $0.addTimeInterval(seconds) } }
}

enum Desks {
    static let endpoint = "http://shop.threshold.test"
    static let fields = SyntheticProfile.fields.sorted()
    /// A value the vault could release: the tripwire's to catch. Never printed.
    static var canary: String { SyntheticProfile.canaries[0] }

    static func released(_ fields: [AutofillField]) -> [LinkWire.ReleasedValue] {
        fields.compactMap { field in SyntheticProfile.values[field].map { LinkWire.ReleasedValue(field: field, value: $0) } }
    }

    static func release(_ request: UUID, fields: [AutofillField] = [.name]) -> LinkWire.Release {
        LinkWire.Release(request: request, profile: SyntheticProfile.id, fromDefault: [], approvedAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
                         signature: Data([1, 2, 3]), values: released(fields))
    }
}

// Milestone 3's tests, written before profiles and orders: their asks and releases name the
// synthetic profile alone, as every one did then, and the one shirt the mock shop's walk buys.

extension Commitment {
    /// The scripted walk's commitment: one plain white t-shirt in M, $18.00.
    static let shirt = shirt("M")

    /// The shirt in `size`, as facts: a line under one group, and the total.
    static func shirt(_ size: String) -> Commitment {
        let price = Fact.Value.money(Money(minorUnits: 1800, currency: "USD"))
        return Commitment(facts: [
            Fact("Item", .text("Plain white t-shirt"), origin: .chosen, group: 1),
            Fact("Detail", .text(size), origin: .chosen, group: 1),
            Fact("Quantity", .count(1), origin: .chosen, group: 1),
            Fact("Price each", price, origin: .site, group: 1),
            Fact("Total", price, origin: .site),
        ])
    }
}

extension LinkDesk.Run {
    func ask(endpoint: String, fields: [AutofillField]) async throws -> LinkDesk.Answer {
        try await ask(endpoint: endpoint, fields: fields, choice: .synthetic, fromDefault: [], commitment: .shirt)
    }
}

extension LinkWire.AuthorizationAsk {
    init(request: UUID, task: UUID, endpoint: String, fields: [AutofillField], nonce: Data, expires: Date) {
        self.init(request: request, task: task, endpoint: endpoint, fields: fields, profile: SyntheticProfile.id, label: SyntheticProfile.label,
                  fromDefault: [], commitment: .shirt, nonce: nonce, expires: expires)
    }
}

extension PhoneDesk {
    func release(_ request: UUID, approvedAt: Date, signature: Data, values: [LinkWire.ReleasedValue]) throws {
        try release(request, profile: SyntheticProfile.id, fromDefault: [], approvedAt: approvedAt, signature: signature, values: values)
    }
}
