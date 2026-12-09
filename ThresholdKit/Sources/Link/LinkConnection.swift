import Fields
import Foundation
import Grants
import Network
import Synchronization

/// The phone's standing connection to the Mac. It races every candidate at once (the
/// Bonjour service, and the roads the last `HelloAck` gave, loopback dropped), keeps the
/// winner with a `Ping` every 10 s, and races again when a `Pong` is 5 s late, the stream
/// ends, or the network path changes. There's no relay.
public final class LinkConnection: Sendable {
    public enum Event: Sendable {
        case connected(LinkSession)
        case lost(LinkSession.Ending)
        case failed(String)
    }

    public let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let candidates: @Sendable () async -> [NWEndpoint]
    private let parameters: @Sendable () -> NWParameters
    private let client: String
    private let fields: [AutofillField]
    private let push: Data?
    private let sources: [GrantSource]
    private let tripwire: LinkTripwire
    private let keepEvery: Double
    private let pongTimeout: Double
    private let retry: Double
    private let dialTimeout: Double
    private let watchPath: Bool

    private struct State {
        var task: Task<Void, Never>?
        var current: LinkSession?
        var monitor: NWPathMonitor?
    }

    private let state = Mutex(State())

    public init(
        candidates: @escaping @Sendable () async -> [NWEndpoint],
        parameters: @escaping @Sendable () -> NWParameters,
        client: String,
        fields: [AutofillField] = [],
        push: Data? = nil,
        sources: [GrantSource] = [],
        tripwire: LinkTripwire = .profile,
        keepEvery: Double = 10,
        pongTimeout: Double = 5,
        retry: Double = 2,
        dialTimeout: Double = 5,
        watchPath: Bool = true
    ) {
        (events, continuation) = AsyncStream<Event>.makeStream()
        self.candidates = candidates
        self.parameters = parameters
        self.client = client
        self.fields = fields
        self.push = push
        self.sources = sources
        self.tripwire = tripwire
        self.keepEvery = keepEvery
        self.pongTimeout = pongTimeout
        self.retry = retry
        self.dialTimeout = dialTimeout
        self.watchPath = watchPath
    }

    public func start() {
        let task = Task { [self] in
            var roads: [NWEndpoint] = []
            while !Task.isCancelled {
                var seen = Set<String>()
                let all = (await candidates() + roads).filter { seen.insert("\($0)").inserted }
                let session: LinkSession
                do {
                    // A road that no longer answers holds a failing race for its whole timeout.
                    session = try await LinkSession.race(all, parameters: parameters, client: client, fields: fields, push: push,
                                                         sources: sources, tripwire: tripwire, timeout: dialTimeout)
                } catch {
                    continuation.yield(.failed("\(error)"))
                    try? await Task.sleep(for: .seconds(retry))
                    continue
                }
                roads = Roads.dialable(session.ack.roads).compactMap { road in
                    NWEndpoint.Port(rawValue: road.port).map { .hostPort(host: .init(road.host), port: $0) }
                }
                state.withLock { $0.current = session }
                continuation.yield(.connected(session))
                let ending = await session.keep(every: keepEvery, pongTimeout: pongTimeout)
                state.withLock { $0.current = nil }
                continuation.yield(.lost(ending))
            }
        }
        var monitor: NWPathMonitor?
        if watchPath {
            let path = NWPathMonitor()
            let first = Mutex(true)
            path.pathUpdateHandler = { [weak self] _ in
                // The first callback is the path as it already is, not a change.
                guard !first.withLock({ defer { $0 = false }; return $0 }) else { return }
                self?.reconnect()
            }
            path.start(queue: linkQueue)
            monitor = path
        }
        state.withLock { state in
            state.task = task
            state.monitor = monitor
        }
    }

    /// Ends the current session, so the connection races again.
    public func reconnect() {
        state.withLock { $0.current }?.close()
    }

    public func stop() {
        let (task, current, monitor) = state.withLock { state in
            defer { state = State() }
            return (state.task, state.current, state.monitor)
        }
        task?.cancel()
        current?.close()
        monitor?.cancel()
        continuation.finish()
    }
}
