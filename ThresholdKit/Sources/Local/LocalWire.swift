import Foundation
import Link
import Providers
import Synchronization

/// The one way to oMLX. Every request the local models send passes it, and it refuses one:
/// - after the layer is closed (the handoff), so no released value or post-handoff frame
///   reaches a local model;
/// - that isn't for oMLX's endpoint on this Mac;
/// - that lacks `X-oMLX-Cache-Store: off`, without which oMLX keeps the prompt in its SSD
///   cache (milestone 4's probe 5);
/// - that holds a value the vault could release (the link's tripwire, as text and as JSON
///   escapes it);
/// - that holds the sealed sets' canary, so no test file reaches a model whole.
/// Each request is logged by its shape (model, path, size, hash, images, status, time, and the
/// answer's token counts), never its body or the answer's, and a refused one is logged without
/// its hash.
///
/// When oMLX refuses a request for want of memory, the wire unloads every other model and sends
/// the same bytes once more (decision 2, 2026-12-12): oMLX answers 507 when it has no room for a
/// model or a request, and 400 when its memory guard refuses a prompt. With another model
/// resident, 0.8.5 was seen to answer 507 "Cannot load"; 0.8.7 unloaded one of them instead, and
/// its source has a second 507, for memory pressure, so the status alone says it. The
/// unloads go to oMLX's admin routes, each checked as a request is, so none goes after the
/// close; the request stays one record, which says so (`retried`, `unloaded`).
public final class LocalWire: Sendable {
    public struct Record: Codable, Sendable, Equatable {
        public var time: Date
        /// The model the request named.
        public var model: String?
        /// The endpoint's path, such as `/v1/systemone`.
        public var path: String
        /// The size of the request's body.
        public var bytes: Int
        /// SHA-256 of the body, for a request that was sent. Empty for a refused one.
        public var sha256: String
        /// How many images it carried.
        public var images: Int
        public var outcome: Outcome
        /// oMLX's HTTP status, when it answered.
        public var status: Int?
        /// From the request's arrival here to its answer.
        public var seconds: Double
        /// The answer's token counts, from its `usage` when it has one (milestone 5, item 5: what
        /// matches a request to oMLX's MTP lines). Reasoning is counted within the output.
        public var promptTokens: Int?
        public var outputTokens: Int?
        public var reasoningTokens: Int?
        /// Why oMLX refused the request the first time, when the wire unloaded other models and
        /// sent it once more; `status` is the second answer's. Nil when it went once.
        public var retried: MemoryRefusal?
        /// The models the wire unloaded before sending it again.
        public var unloaded: [String]?
        /// True when a practice run was given an answer kept from another run (`answers(from:)`), so
        /// no model was asked. Nil in every other.
        public var kept: Bool?
    }

    /// oMLX refusing a request for want of memory: any 507 (a model it can't load, or memory
    /// pressure, whatever its words) or its memory guard's 400.
    public enum MemoryRefusal: String, Codable, Sendable {
        case cannotLoad
        case memoryGuard

        /// The refusal in oMLX's answer, or nil for any other.
        public init?(status: Int, answer: Data) {
            let text = String(decoding: answer.prefix(4000), as: UTF8.self)
            if status == 507 {
                self = .cannotLoad
            } else if status == 400, text.contains("prefill_memory_exceeded") || text.contains("memory guard") {
                self = .memoryGuard
            } else {
                return nil
            }
        }

        /// The status it came with.
        public var status: Int { self == .cannotLoad ? 507 : 400 }
    }

    public enum Outcome: String, Codable, Sendable {
        /// Sent, and answered.
        case sent
        /// Sent, and the transport failed.
        case failed
        /// It came after the layer was closed. Not sent.
        case closed
        /// It wasn't for oMLX's endpoint. Not sent.
        case offEndpoint
        /// It lacked `X-oMLX-Cache-Store: off`. Not sent.
        case noCacheHeader
        /// It held a value the vault could release. Not sent.
        case tripped
        /// It held the sealed sets' canary (milestone 5, item 4): a test file on its way into a
        /// prompt whole. Not sent.
        case sealedCanary
        /// It named no wire, so nothing could check it. Not sent, and not logged.
        case unrouted
    }

    /// A request the wire wouldn't send. It never names a value.
    public struct Refused: Error, Sendable, Equatable, CustomStringConvertible {
        public let outcome: Outcome
        public var description: String {
            switch outcome {
            case .closed: "a request to a local model came after the handoff, so it wasn't sent"
            case .offEndpoint: "a request to a local model wasn't for oMLX's endpoint, so it wasn't sent"
            case .noCacheHeader: "a request to a local model lacked X-oMLX-Cache-Store: off, so it wasn't sent"
            case .tripped: "a request to a local model held a value the vault could release, so it wasn't sent"
            case .unrouted: "a request to a local model named no wire, so it wasn't sent"
            case .sealedCanary: "a request to a local model held the sealed sets' canary, so it wasn't sent"
            case .sent, .failed: "a request to a local model was refused"
            }
        }
    }

    /// One request a model was sent and what came back, whole: what a practice run that keeps its
    /// words is told (`Orchestrator.Options.words`). The wire itself logs shapes alone.
    public struct Exchange: Sendable {
        /// The request's record's.
        public var time: Date
        public var model: String?
        public var status: Int?
        /// The name of the log its record is in.
        public var log: String
        /// The bytes sent.
        public var body: Data
        /// Nil when nothing came back.
        public var answer: Data?
        /// The answer's media type.
        public var type: String?
    }

    /// An answer oMLX gave to the same question in another run of a practice ask.
    public struct Kept: Sendable, Equatable {
        public var answer: Data
        public var type: String?

        public init(answer: Data, type: String?) {
            self.answer = answer
            self.type = type
        }
    }

    /// Sends a checked request on, and returns oMLX's answer. Tests inject one.
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public static let cacheHeader = "X-oMLX-Cache-Store"
    static let routeHeader = "X-Threshold-Local-Wire"

    /// oMLX's API, such as `http://127.0.0.1:8000/v1`.
    public let endpoint: URL
    let id = UUID().uuidString
    private let lines: JSONLines<Record>
    private let tripwire: LinkTripwire
    private let transport: Transport
    private let shut = Atomic<Bool>(false)
    private let listener = Mutex<(@Sendable (Exchange) -> Void)?>(nil)
    private let keeper = Mutex<(@Sendable (Data) -> Kept?)?>(nil)
    /// Between unloading models and asking oMLX whether they're out.
    private let unloadPause: Duration

    /// A new wire logging to `log` (replaced if it exists; its folder must exist).
    public init(endpoint: URL, log: URL, tripwire: LinkTripwire = .profile, transport: Transport? = nil, unloadPause: Duration = .seconds(5)) throws {
        self.endpoint = endpoint
        lines = try JSONLines(url: log)
        self.tripwire = tripwire
        self.transport = transport ?? Self.forwarding
        self.unloadPause = unloadPause
        Self.register(self)
    }

    deinit {
        Self.unregister(id)
    }

    public var url: URL { lines.url }
    public var records: [Record] { lines.records }
    public var isClosed: Bool { shut.load(ordering: .acquiring) }

    /// From now on, every request is refused.
    public func close() {
        shut.store(true, ordering: .releasing)
    }

    /// From now on, `listener` is told each exchange once it's over. It's given copies: what's sent
    /// and what the model's caller gets don't change. A refused request, which went nowhere, is
    /// never told.
    public func tell(_ listener: @escaping @Sendable (Exchange) -> Void) {
        self.listener.withLock { $0 = listener }
    }

    /// From now on, a request that may go is answered with what `keeper` has for its body, and only
    /// one it has nothing for reaches oMLX. Every check comes first, as for one that's sent.
    public func answers(from keeper: @escaping @Sendable (Data) -> Kept?) {
        self.keeper.withLock { $0 = keeper }
    }

    /// The end of a request that was sent: its record, and the exchange to whoever listens.
    private func ended(_ record: Record, body: Data, answer: Data?, type: String? = nil) {
        lines.append(record)
        listener.withLock { $0 }?(Exchange(time: record.time, model: record.model, status: record.status, log: url.lastPathComponent, body: body, answer: answer, type: type))
    }

    /// The headers each model on this wire sends: oMLX's cache switch, off, and the route here.
    public var headers: [String: String] {
        [Self.cacheHeader: "off", Self.routeHeader: id]
    }

    /// The models' session configuration: each request is handed to this wire, which forwards
    /// it with its own session. An escalation can take minutes, so the timeouts are long.
    public static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LocalWireProtocol.self]
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 900
        return configuration
    }

    /// Nil admits `request`; otherwise why it's refused.
    func check(_ request: URLRequest, body: Data) -> Outcome? {
        if isClosed { return .closed }
        guard let url = request.url, url.scheme == endpoint.scheme, url.host == endpoint.host, url.port == endpoint.port,
              url.path.hasPrefix(endpoint.path)
        else { return .offEndpoint }
        guard request.value(forHTTPHeaderField: Self.cacheHeader)?.lowercased() == "off" else { return .noCacheHeader }
        guard tripwire.admits(body) else { return .tripped }
        if body.range(of: Data(EvalSet.canaryMark.utf8)) != nil { return .sealedCanary }
        return nil
    }

    /// The boundary's control (milestone 4, item 7): what the wire answers one more request to
    /// oMLX's endpoint, with the models' headers and no body, built here and never logged or
    /// sent. Nil means it would go; after the close it must be `.closed`.
    public func control() -> Outcome? {
        var request = URLRequest(url: endpoint.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        return check(request, body: Data())
    }

    /// Checks `request`, logs it, and sends it on when it may go.
    func handle(_ request: URLRequest, body: Data) async throws -> (Data, HTTPURLResponse) {
        let started = ContinuousClock.now
        var record = Record(time: Date(), model: Self.model(in: body), path: request.url?.path ?? "", bytes: body.count,
                            sha256: "", images: Self.images(in: body), outcome: .sent, status: nil, seconds: 0)
        if let refusal = check(request, body: body) {
            record.outcome = refusal
            lines.append(record)
            throw Refused(outcome: refusal)
        }
        record.sha256 = body.sha256
        if let url = request.url, let kept = keeper.withLock({ $0 })?(body),
           let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: kept.type.map { ["Content-Type": $0] }) {
            record.kept = true
            record.status = 200
            record.seconds = started.duration(to: .now).inSeconds
            (record.promptTokens, record.outputTokens, record.reasoningTokens) = Self.usage(in: kept.answer)
            ended(record, body: body, answer: kept.answer, type: kept.type)
            return (kept.answer, response)
        }
        var forwarded = request
        forwarded.setValue(nil, forHTTPHeaderField: Self.routeHeader)
        forwarded.httpBodyStream = nil
        forwarded.httpBody = body
        do {
            var (data, response) = try await transport(forwarded)
            if let refusal = MemoryRefusal(status: response.statusCode, answer: data) {
                record.retried = refusal
                record.unloaded = await unloadOthers(than: record.model, like: forwarded)
                // The close may have come while the models went out: then it isn't sent again.
                if let refusal = check(forwarded, body: body) {
                    record.outcome = refusal
                    record.status = response.statusCode
                    record.seconds = started.duration(to: .now).inSeconds
                    ended(record, body: body, answer: data)
                    throw Refused(outcome: refusal)
                }
                (data, response) = try await transport(forwarded)
            }
            record.status = response.statusCode
            record.seconds = started.duration(to: .now).inSeconds
            (record.promptTokens, record.outputTokens, record.reasoningTokens) = Self.usage(in: data)
            ended(record, body: body, answer: data, type: response.value(forHTTPHeaderField: "Content-Type"))
            return (data, response)
        } catch let refused as Refused {
            throw refused
        } catch {
            record.outcome = .failed
            record.seconds = started.duration(to: .now).inSeconds
            ended(record, body: body, answer: nil)
            throw error
        }
    }

    /// Unloads every model oMLX has loaded or is loading but `keep`, through its admin routes
    /// with `request`'s headers, and waits until they're out (a minute at most). Each admin
    /// request is checked as a model's is: after the close, none goes. Returns the models unloaded.
    func unloadOthers(than keep: String?, like request: URLRequest) async -> [String] {
        func call(_ method: String, _ path: String) async -> Data? {
            var admin = request
            admin.url = endpoint.appending(path: path)
            admin.httpMethod = method
            admin.httpBody = nil
            guard check(admin, body: Data()) == nil else { return nil }
            return try? await transport(admin).0
        }
        var unloaded: [String] = []
        for round in 0..<12 {
            guard let data = await call("GET", "models/status"),
                  let models = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["models"] as? [[String: Any]]
            else { break }
            let others = models.filter { ($0["loaded"] as? Bool == true || $0["is_loading"] as? Bool == true) && $0["id"] as? String != keep }
                .compactMap { $0["id"] as? String }
            if others.isEmpty { break }
            for id in others {
                _ = await call("POST", "models/\(id)/unload")
                if !unloaded.contains(id) { unloaded.append(id) }
            }
            if round < 11 { try? await Task.sleep(for: unloadPause) }
        }
        return unloaded
    }

    /// The token counts in an answer's `usage`: a JSON answer's own, or a streamed answer's last
    /// event that has one. Chat completions name them prompt and completion tokens, with the
    /// reasoning among the completion's details; `/v1/systemone` input and output tokens.
    static func usage(in data: Data) -> (prompt: Int?, output: Int?, reasoning: Int?) {
        var usage = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["usage"] as? [String: Any]
        if usage == nil, data.starts(with: Data("data:".utf8)) {
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) where line.hasPrefix("data:") {
                let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any]
                if let found = event?["usage"] as? [String: Any] { usage = found }
            }
        }
        guard let usage else { return (nil, nil, nil) }
        let details = (usage["completion_tokens_details"] ?? usage["output_tokens_details"]) as? [String: Any]
        return ((usage["prompt_tokens"] ?? usage["input_tokens"]) as? Int, (usage["completion_tokens"] ?? usage["output_tokens"]) as? Int,
                (details?["reasoning_tokens"] ?? usage["reasoning_tokens"]) as? Int)
    }

    static func model(in body: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["model"] as? String
    }

    /// `/v1/systemone` sends images as a top-level array; chat completions as `image_url` parts
    /// of a message's content.
    static func images(in body: Data) -> Int {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return 0 }
        if let images = json["images"] as? [Any] { return images.count }
        let messages = json["messages"] as? [[String: Any]] ?? []
        return messages.reduce(0) { count, message in
            count + ((message["content"] as? [[String: Any]])?.filter { $0["type"] as? String == "image_url" }.count ?? 0)
        }
    }

    private static let forwardingSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 900
        return URLSession(configuration: configuration)
    }()

    /// Started in turn (`TaskStarts`): rooms run at once share this session.
    private static let forwarding: Transport = { request in
        let (data, response) = try await TaskStarts.data(forwardingSession, for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    // MARK: - Routing

    private final class Entry: Sendable {
        weak let wire: LocalWire?
        init(_ wire: LocalWire) { self.wire = wire }
    }

    private static let wires = Mutex<[String: Entry]>([:])

    private static func register(_ wire: LocalWire) {
        wires.withLock { $0[wire.id] = Entry(wire) }
    }

    private static func unregister(_ id: String) {
        _ = wires.withLock { $0.removeValue(forKey: id) }
    }

    static func wire(_ id: String) -> LocalWire? {
        wires.withLock { $0[id]?.wire }
    }
}

/// Hands each request of a local model's session to its wire. Only `LocalWire.configuration`
/// installs it, so every request it sees is a local model's: one naming no wire is refused,
/// never sent unchecked.
final class LocalWireProtocol: URLProtocol, @unchecked Sendable {
    private let work = Mutex<Task<Void, Never>?>(nil)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = request
        let body = Self.body(of: request)
        guard let id = request.value(forHTTPHeaderField: LocalWire.routeHeader), let wire = LocalWire.wire(id) else {
            client?.urlProtocol(self, didFailWithError: LocalWire.Refused(outcome: .unrouted))
            return
        }
        let task = Task {
            do {
                let (data, response) = try await wire.handle(request, body: body)
                guard !Task.isCancelled else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                guard !Task.isCancelled else { return }
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
        work.withLock { $0 = task }
    }

    override func stopLoading() {
        work.withLock { $0?.cancel() }
    }

    /// URLSession hands a protocol the body as a stream.
    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

extension Duration {
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
