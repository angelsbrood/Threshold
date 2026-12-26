import CommitmentSamples
import CryptoKit
import Envelope
import Fields
import Foundation
import Handoff
import Link
import Synchronization

/// The person's iPhone at the other end of a `LinkDesk`, in memory. It submits one task,
/// hands its run to the test, and answers each ask as it was told to, signing each release
/// with its release key (a software key standing in for the Secure Enclave's).
final class FakePhone: Sendable {
    enum Answer: Sendable {
        case release
        /// A release signed by a key that isn't the paired one.
        case forged
        /// A release from `profile`, whatever the ask named, signed over what it says: the
        /// wrong-profile control.
        case from(UUID)
        /// A release from the profile the person picked, where the ask has a row for it, or changed
        /// to: that row's own fields, with the pick signed.
        case picking(UUID)
        /// A release signed over `order`, whatever the ask named: a phone that showed another order.
        case over(Commitment)
        /// An older phone build's release: it doesn't read the ask's order and signs `/2`.
        case older
        /// One from before the sheet's own lines (milestone 9): it shows none and signs without them.
        case unaware
        case decline(String)
    }

    let desk: LinkDesk
    let releaseKey = P256.Signing.PrivateKey()
    /// The paired release key, as the Mac keeps it.
    var releasePub: Data { releaseKey.publicKey.x963Representation }
    private let answer: Answer
    private let frames = Mutex<[any WireFrame<LinkWire.FrameType>]>([])
    private let runs: AsyncStream<LinkDesk.Run>

    init(answer: Answer) async {
        let (runs, post) = AsyncStream<LinkDesk.Run>.makeStream()
        self.runs = runs
        self.answer = answer
        desk = LinkDesk { run in
            post.yield(run)
            try? await Task.sleep(for: .seconds(60))
        }
        _ = await desk.attach({ [self] frame in received(frame) }, fields: SyntheticProfile.fields.sorted())
    }

    /// Submits a task, and returns its run.
    func run() async throws -> LinkDesk.Run {
        let submit = LinkWire.TaskSubmit(id: UUID(), text: "buy the thing", source: .typed)
        _ = await desk.receive(try Self.raw(submit))
        var runs = runs.makeAsyncIterator()
        guard let run = await runs.next() else { throw CancellationError() }
        return run
    }

    /// A `PhoneAuthorizer` for a new task's run, with `choice` chosen as the Orchestrator
    /// chooses before the room.
    @MainActor
    func authorizer(_ choice: ReleaseChoice = .synthetic) async throws -> PhoneAuthorizer {
        let authorizer = PhoneAuthorizer(run: try await run(), releaseKey: releasePub)
        try authorizer.choose(choice)
        return authorizer
    }

    /// The frames the Mac sent of `type`.
    func sent<T: WireFrame<LinkWire.FrameType>>(_ type: T.Type) -> [T] {
        frames.withLock { $0.compactMap { $0 as? T } }
    }

    private func received(_ frame: any WireFrame<LinkWire.FrameType>) {
        frames.withLock { $0.append(frame) }
        guard let ask = frame as? LinkWire.AuthorizationAsk else { return }
        let reply: any WireFrame<LinkWire.FrameType> = switch answer {
        case .release:
            Self.release(for: ask, signedBy: releaseKey)
        case .forged:
            Self.release(for: ask, signedBy: P256.Signing.PrivateKey())
        case .from(let profile):
            Self.release(for: ask, signedBy: releaseKey, profile: profile)
        case .picking(let profile):
            Self.release(for: ask, signedBy: releaseKey, terms: ask.terms(from: profile))
        case .over(let order):
            Self.release(for: ask, signedBy: releaseKey, commitment: order)
        case .older:
            Self.release(for: ask, signedBy: releaseKey, older: true)
        case .unaware:
            Self.release(for: ask, signedBy: releaseKey, unaware: true)
        case .decline(let reason):
            LinkWire.AuthorizationDecline(request: ask.request, reason: reason)
        }
        guard let raw = try? Self.raw(reply) else { return }
        Task { [desk] in _ = await desk.receive(raw) }
    }

    /// A release answering `ask` with the profile's values, signed by `key` as the phone signs,
    /// naming the ask's profile, split and commitment unless `profile`, `fromDefault` or `commitment` says
    /// otherwise (a phone that released from another profile, the wrong-profile control), and
    /// over `/2` if `older`. `terms` are the person's pick's, as the phone takes them from the ask.
    static func release(for ask: LinkWire.AuthorizationAsk, signedBy key: P256.Signing.PrivateKey, terms: ReleaseTerms? = nil,
                        profile: UUID? = nil, fromDefault: [AutofillField]? = nil, commitment: Commitment? = nil, older: Bool = false, unaware: Bool = false,
                        approvedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> LinkWire.Release {
        let profile = terms?.profile ?? profile ?? ask.profile ?? UUID(), fromDefault = terms?.fromDefault ?? fromDefault ?? ask.fromDefault
        let fields = terms?.fields ?? ask.fields
        let message = older
            ? olderMessage(request: ask.request, profile: profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                           fromDefault: fromDefault, approvedAt: approvedAt)
            : ReleaseProof.message(request: ask.request, profile: profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: fields,
                                   fromDefault: fromDefault, commitment: commitment ?? ask.commitment, pick: terms?.pick, beside: unaware ? nil : ask.beside?.digest, approvedAt: approvedAt)
        return LinkWire.Release(request: ask.request, profile: profile, fromDefault: fromDefault, approvedAt: approvedAt,
                                signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                                values: fields.compactMap { field in SyntheticProfile.values[field].map { .init(field: field, value: $0) } })
    }

    /// The `/2` message an older phone build signs: the current bytes without the commitment (an
    /// empty order is its kind's nine bytes, its lines' count's four, the time's, place's,
    /// recipient's and text's presence bytes and the total's), under `/2`'s context.
    static func olderMessage(request: UUID, profile: UUID, nonce: Data, endpoint: String, fields: [AutofillField],
                             fromDefault: [AutofillField], approvedAt: Date) -> Data {
        let current = ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: endpoint, fields: fields,
                                           fromDefault: fromDefault, commitment: Commitment.order([]), approvedAt: approvedAt)
        let head = Data(ReleaseProof.context.utf8).count
        return Data("threshold-release/2".utf8) + current[head..<(current.count - 8 - 18)] + current.suffix(8)
    }

    static func raw(_ frame: some WireFrame<LinkWire.FrameType>) throws -> RawFrame<LinkWire.FrameType> {
        var reader = FrameReassembler<LinkWire.FrameType>()
        return try reader.feed(FrameCodec.encode(frame))[0]
    }
}

extension Commitment {
    /// The mock shop's white t-shirt in M, one of it, as its checkout signal names it.
    static let shirt = Commitment.order([SampleLine("Plain white t-shirt", "M", each: 1800)], total: 1800)
    /// The same shirt in L: an order that differs from `shirt` only in its size.
    static let shirtInL = Commitment.order([SampleLine("Plain white t-shirt", "L", each: 1800)], total: 1800)
}
