import Envelope
import Foundation
import Network
import Synchronization

/// A listener, the tunnels it accepted, and each stream's reads, sends and refusals, logged.
/// The session host and the pairing ceremony's host each serve their streams through one.
final class LinkServer: Sendable {
    let log: LinkLog
    /// How long a refused stream has to read its `ErrorFrame` before it's cancelled.
    private let grace: Duration

    private struct State {
        var listener: LinkListener?
        var accepting: Task<Void, Never>?
        var tunnels: [ObjectIdentifier: LinkTunnel] = [:]
        var port: UInt16 = 0
    }

    private let state = Mutex(State())

    init(log: LinkLog, grace: Duration) {
        self.log = log
        self.grace = grace
    }

    /// Binds `port` (0: any free port) with `options`, waits until it's bound, advertises it,
    /// and hands each stream to `serve`. Returns the bound port. `prohibitTunnels` keeps it
    /// off VPN interfaces.
    func start(
        _ options: NWProtocolQUIC.Options,
        port: UInt16,
        prohibitTunnels: Bool,
        advertise: (name: String, type: String, txt: [String: String])?,
        serve: @escaping @Sendable (LinkStream, LinkTunnel) async -> Void
    ) async throws -> UInt16 {
        let listener = try LinkListener(port: port, parameters: LinkTLS.parameters(options, prohibitTunnels: prohibitTunnels))
        try await listener.waitUntilReady()
        let bound = listener.port ?? port
        if let advertise {
            listener.advertise(name: advertise.name, type: advertise.type, txt: advertise.txt)
        }
        let accepting = Task { [self] in
            do {
                for try await tunnel in listener.tunnels {
                    accept(tunnel, serve)
                }
            } catch {}
        }
        state.withLock { state in
            state.listener = listener
            state.accepting = accepting
            state.port = bound
        }
        return bound
    }

    /// Stops listening and ends every tunnel.
    func stop() {
        let (listener, accepting, tunnels) = state.withLock { state in
            defer {
                state.listener = nil
                state.accepting = nil
                state.tunnels = [:]
            }
            return (state.listener, state.accepting, Array(state.tunnels.values))
        }
        listener?.cancel()
        accepting?.cancel()
        tunnels.forEach { $0.cancel() }
    }

    /// Ends every tunnel, and goes on listening.
    func endTunnels() {
        state.withLock { Array($0.tunnels.values) }.forEach { $0.cancel() }
    }

    var tunnelCount: Int {
        state.withLock { $0.tunnels.count }
    }

    var port: UInt16 {
        state.withLock { $0.port }
    }

    private func accept(_ tunnel: LinkTunnel, _ serve: @escaping @Sendable (LinkStream, LinkTunnel) async -> Void) {
        let id = ObjectIdentifier(tunnel)
        state.withLock { $0.tunnels[id] = tunnel }
        Task { [self] in
            for await stream in tunnel.streams {
                Task { await serve(stream, tunnel) }
            }
            _ = state.withLock { $0.tunnels.removeValue(forKey: id) }
        }
    }

    // MARK: - One stream

    /// The next frame, logged. Any other ending is logged and ends the stream; a protocol
    /// violation (a type outside the vocabulary, an over-cap length) ends the tunnel too.
    func read(
        _ frames: inout AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator,
        _ session: Int, _ stream: LinkStream, _ tunnel: LinkTunnel
    ) async -> FrameEnding {
        let ending = await FrameEnding.next(from: &frames)
        switch ending {
        case .frame(let raw):
            log.frame(session, .in, raw.type, bodySize: raw.body.count)
        case .closed:
            log.event(session, .ended, code: "closed")
            stream.cancel()
        case .broke(let error):
            switch error as? EnvelopeError {
            case .unknownFrameType?:
                log.event(session, .ended, code: "unknown-frame-type")
                tunnel.cancel()
            case .frameTooLarge?:
                log.event(session, .ended, code: "frame-too-large")
                tunnel.cancel()
            case .malformedFrame?:
                log.event(session, .ended, code: "malformed-frame")
                tunnel.cancel()
            default:
                log.event(session, .ended, code: "broke")
            }
            stream.cancel()
        }
        return ending
    }

    func send(_ frame: some WireFrame<LinkWire.FrameType>, on stream: LinkStream, _ session: Int) async throws {
        let size = try await stream.send(frame)
        log.frame(session, .out, type(of: frame).frameType, size: size)
    }

    /// Sends `ErrorFrame`, finishes sending, and after the grace cancels the stream, and the
    /// tunnel if one is given.
    func refuse(_ stream: LinkStream, _ tunnel: LinkTunnel?, _ session: Int, code: String, _ message: String) async {
        try? await send(LinkWire.ErrorFrame(code: code, message: message), on: stream, session)
        stream.finishSending()
        log.event(session, .refused, code: code)
        try? await Task.sleep(for: grace)
        stream.cancel()
        tunnel?.cancel()
    }
}
