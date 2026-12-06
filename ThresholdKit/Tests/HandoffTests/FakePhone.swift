import CryptoKit
import Envelope
import Fields
import Foundation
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

    /// The frames the Mac sent of `type`.
    func sent<T: WireFrame<LinkWire.FrameType>>(_ type: T.Type) -> [T] {
        frames.withLock { $0.compactMap { $0 as? T } }
    }

    private func received(_ frame: any WireFrame<LinkWire.FrameType>) {
        frames.withLock { $0.append(frame) }
        guard let ask = frame as? LinkWire.AuthorizationAsk else { return }
        let reply: any WireFrame<LinkWire.FrameType> = switch answer {
        case .release, .forged:
            Self.release(for: ask, signedBy: { if case .forged = answer { P256.Signing.PrivateKey() } else { releaseKey } }())
        case .decline(let reason):
            LinkWire.AuthorizationDecline(request: ask.request, reason: reason)
        }
        guard let raw = try? Self.raw(reply) else { return }
        Task { [desk] in _ = await desk.receive(raw) }
    }

    /// A release answering `ask` with the profile's values, signed by `key` as the phone signs.
    static func release(for ask: LinkWire.AuthorizationAsk, signedBy key: P256.Signing.PrivateKey,
                        approvedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> LinkWire.Release {
        let message = ReleaseProof.message(request: ask.request, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields, approvedAt: approvedAt)
        return LinkWire.Release(request: ask.request, approvedAt: approvedAt, signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                                values: ask.fields.compactMap { field in SyntheticProfile.values[field].map { .init(field: field, value: $0) } })
    }

    static func raw(_ frame: some WireFrame<LinkWire.FrameType>) throws -> RawFrame<LinkWire.FrameType> {
        var reader = FrameReassembler<LinkWire.FrameType>()
        return try reader.feed(FrameCodec.encode(frame))[0]
    }
}
