import Hummingbird
import HummingbirdCore
import Logging
import NIOCore
import NIOHTTP1
import NIOWebSocket
import ServiceLifecycle

/// A site's own WebSocket (milestone 9; the planner, 2026-12-25): some real pages send what they commit to as a message
/// over a connection opened long before, and no request leaves as the button is pressed.
public struct EndpointSocket: Sendable {
    /// What a site's log calls a message, where a request's method stands.
    public static let message = "SOCKET"

    /// Where a page opens it. Everything else on the listener is answered as ever.
    public var path: String
    /// What the site says to a message, or as the connection opens, where there's none; with the page's cookie.
    public var answer: @Sendable (_ said: String?, _ cookie: String?) async -> String?

    public init(path: String, answer: @escaping @Sendable (_ said: String?, _ cookie: String?) async -> String?) {
        self.path = path
        self.answer = answer
    }
}

/// A connection to a listener with a WebSocket: which it is shows in its first request, as a page opens one on a
/// connection of its own. Every other goes to Hummingbird's own channel, with what it sent.
struct SocketOrHTTP: ServerChildChannel {
    let http: HTTP1Channel
    let socket: EndpointSocket

    enum Went: Sendable {
        case http(HTTP1Channel.Value)
        case socket(NIOAsyncChannel<WebSocketFrame, WebSocketFrame>, cookie: String?)
    }

    struct Value: ServerChildChannelValue {
        let channel: any Channel
        let went: EventLoopFuture<Went>
    }

    func setup(channel: any Channel, logger: Logger) -> EventLoopFuture<Value> {
        channel.eventLoop.makeCompletedFuture {
            let went = channel.eventLoop.makePromise(of: Went.self)
            try channel.pipeline.syncOperations.addHandler(FirstRequest(http: http, path: socket.path, went: went, logger: logger))
            return Value(channel: channel, went: went.futureResult)
        }
    }

    func handle(value: Value, logger: Logger) async {
        // A connection that never asks for anything is closed with the listener.
        let went = try? await withTaskCancellationOrGracefulShutdownHandler {
            try await value.went.get()
        } onCancelOrGracefulShutdown: {
            value.channel.close(promise: nil)
        }
        switch went {
        case .http(let channel)?: await http.handle(value: channel, logger: logger)
        case .socket(let channel, let cookie)?: try? await talk(on: channel, cookie: cookie)
        case nil: break
        }
    }

    /// Answers each message until either side closes.
    private func talk(on channel: NIOAsyncChannel<WebSocketFrame, WebSocketFrame>, cookie: String?) async throws {
        try await channel.executeThenClose { inbound, outbound in
            _ = await socket.answer(nil, cookie)
            for try await frame in inbound.cancelOnGracefulShutdown() {
                switch frame.opcode {
                case .text:
                    guard let said = await socket.answer(String(buffer: frame.unmaskedData), cookie) else { continue }
                    try await outbound.write(WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: said)))
                case .ping:
                    try await outbound.write(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData))
                case .connectionClose:
                    try await outbound.write(WebSocketFrame(fin: true, opcode: .connectionClose, data: frame.unmaskedData))
                    return
                default:
                    break
                }
            }
        }
    }
}

/// Holds a connection's first bytes until its first request's head is whole, then sets the connection up for what it
/// asks, hands the bytes on, and is gone.
private final class FirstRequest: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer

    private let http: HTTP1Channel
    private let path: String
    private let went: EventLoopPromise<SocketOrHTTP.Went>
    private let logger: Logger
    private var held = ByteBuffer()
    private var isSet = false

    init(http: HTTP1Channel, path: String, went: EventLoopPromise<SocketOrHTTP.Went>, logger: Logger) {
        self.http = http
        self.path = path
        self.went = went
        self.logger = logger
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var bytes = unwrapInboundIn(data)
        held.writeBuffer(&bytes)
        let head = String(buffer: held)
        // Longer than any head a page sends: not one of ours to read.
        guard head.contains("\r\n\r\n") || held.readableBytes > 1 << 16 else { return }
        let opens = head.hasPrefix("GET \(path) ") && head.lowercased().contains("\r\nupgrade: websocket\r\n")
        do {
            if opens { try upgrade(context) } else { http.setup(channel: context.channel, logger: logger).map { .http($0) }.cascade(to: went) }
        } catch {
            went.fail(error)
            context.close(promise: nil)
            return
        }
        isSet = true
        context.fireChannelRead(wrapInboundOut(held))
        context.fireChannelReadComplete()
        context.pipeline.syncOperations.removeHandler(self, promise: nil)
    }

    /// The handshake, and then a message at a time, whole.
    private func upgrade(_ context: ChannelHandlerContext) throws {
        let went = went
        let upgrader = NIOWebSocketServerUpgrader(
            shouldUpgrade: { channel, _ in channel.eventLoop.makeSucceededFuture(HTTPHeaders()) },
            upgradePipelineHandler: { channel, head in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(NIOWebSocketFrameAggregator(minNonFinalFragmentSize: 0, maxAccumulatedFrameCount: 64, maxAccumulatedFrameSize: Form.maxBody))
                    went.succeed(.socket(try NIOAsyncChannel(wrappingChannelSynchronously: channel), cookie: head.headers.first(name: "Cookie")))
                }
            }
        )
        try context.pipeline.syncOperations.configureHTTPServerPipeline(withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
    }

    func channelInactive(context: ChannelHandlerContext) {
        if !isSet { went.fail(ChannelError.ioOnClosedChannel) }
        context.fireChannelInactive()
    }
}
