// Milestone 2 probes: a minimal DevTools Protocol client over a virtio socket.
// Diagnostics only, removed when the milestone lands. The guest side is socat
// joining a vsock port to Chromium's --remote-debugging-pipe (file descriptors 3
// and 4), so the framing is the pipe's: one JSON message, then a NUL byte.

import CleanRoom
import Darwin
import Foundation
import Virtualization

@MainActor
final class ProbeCDP {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    struct Event {
        let time: Date
        let method: String
        let params: [String: Any]
        let session: String?
    }

    /// What the reader thread fills in, behind a lock.
    private final class Inbox: @unchecked Sendable {
        let lock = NSLock()
        var replies: [Int: [String: Any]] = [:]
        var events: [Event] = []
        var closed: String?
    }

    private let connection: VZVirtioSocketConnection
    private let fd: Int32
    private let inbox = Inbox()
    private var nextID = 1

    init(_ connection: VZVirtioSocketConnection) {
        self.connection = connection
        fd = connection.fileDescriptor
        let (fd, inbox) = (fd, inbox)
        Thread.detachNewThread { ProbeCDP.readLoop(fd, inbox) }
    }

    func close() {
        connection.close()
    }

    private nonisolated static func readLoop(_ fd: Int32, _ inbox: Inbox) {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count <= 0 {
                let reason = count == 0 ? "the pipe closed" : "read failed: \(String(cString: strerror(errno)))"
                inbox.lock.withLock { inbox.closed = reason }
                return
            }
            pending.append(contentsOf: buffer[0..<count])
            while let end = pending.firstIndex(of: 0) {
                let message = pending[pending.startIndex..<end]
                pending = Data(pending[pending.index(after: end)...])
                guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any] else { continue }
                inbox.lock.withLock {
                    if let id = object["id"] as? Int {
                        inbox.replies[id] = object
                    } else if let method = object["method"] as? String {
                        inbox.events.append(Event(time: Date(), method: method, params: object["params"] as? [String: Any] ?? [:], session: object["sessionId"] as? String))
                    }
                }
            }
        }
    }

    /// Sends one command and waits for its reply. A protocol error throws.
    @discardableResult
    func send(_ method: String, _ params: [String: Any] = [:], session: String? = nil, timeout: Duration = .seconds(15)) async throws -> [String: Any] {
        let id = nextID
        nextID += 1
        var message: [String: Any] = ["id": id, "method": method, "params": params]
        if let session { message["sessionId"] = session }
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0)
        let fd = fd
        try await Task.detached { try FileDescriptorIO.write(data, to: fd) }.value
        let deadline = ContinuousClock.now + timeout
        while true {
            let (reply, gone) = inbox.lock.withLock { (inbox.replies.removeValue(forKey: id), inbox.closed) }
            if let reply {
                if let error = reply["error"] as? [String: Any] {
                    throw Failure(description: "\(method): \(error["message"] ?? error)")
                }
                return reply["result"] as? [String: Any] ?? [:]
            }
            if let gone { throw Failure(description: "\(method): \(gone)") }
            guard ContinuousClock.now < deadline else { throw Failure(description: "\(method): no reply in \(timeout)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Events since `index`, and the index to read from next.
    func events(since index: Int) -> ([Event], Int) {
        inbox.lock.withLock { (Array(inbox.events.dropFirst(index)), inbox.events.count) }
    }

    var eventCount: Int { inbox.lock.withLock { inbox.events.count } }

    /// Waits for an event named `method` that arrives after `index`.
    func wait(for method: String, after index: Int, session: String? = nil, timeout: Duration = .seconds(20)) async throws -> Event {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            let (seen, _) = events(since: index)
            if let event = seen.first(where: { $0.method == method && (session == nil || $0.session == session) }) { return event }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure(description: "no \(method) within \(timeout)")
    }
}

/// One attached page: the flattened session, and the calls the probes make on it.
@MainActor
struct ProbePage {
    let cdp: ProbeCDP
    let session: String

    /// Attaches to the first page target, enabling Page and Runtime.
    static func attach(_ cdp: ProbeCDP) async throws -> ProbePage {
        let targets = try await cdp.send("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []
        guard let page = targets.first(where: { $0["type"] as? String == "page" }), let id = page["targetId"] as? String else {
            throw ProbeCDP.Failure(description: "no page target among \(targets.count)")
        }
        let attached = try await cdp.send("Target.attachToTarget", ["targetId": id, "flatten": true])
        guard let session = attached["sessionId"] as? String else { throw ProbeCDP.Failure(description: "no session") }
        let probe = ProbePage(cdp: cdp, session: session)
        try await probe.send("Page.enable")
        try await probe.send("Runtime.enable")
        return probe
    }

    @discardableResult
    func send(_ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        try await cdp.send(method, params, session: session)
    }

    /// Navigates and waits for the load event.
    func navigate(_ url: String) async throws {
        let mark = cdp.eventCount
        try await send("Page.navigate", ["url": url])
        _ = try await cdp.wait(for: "Page.loadEventFired", after: mark, session: session)
    }

    /// Evaluates an expression and returns its value.
    @discardableResult
    func evaluate(_ expression: String, awaitPromise: Bool = false) async throws -> Any? {
        let result = try await send("Runtime.evaluate", ["expression": expression, "returnByValue": true, "awaitPromise": awaitPromise])
        if let exception = result["exceptionDetails"] as? [String: Any] {
            throw ProbeCDP.Failure(description: "evaluate threw: \((exception["exception"] as? [String: Any])?["description"] ?? exception["text"] ?? "?")")
        }
        return (result["result"] as? [String: Any])?["value"]
    }

    func json(_ expression: String) async throws -> Any? {
        guard let text = try await evaluate("JSON.stringify(\(expression))") as? String else { return nil }
        return try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    /// A remote object for the first element matching `selector`.
    func element(_ selector: String) async throws -> String {
        let result = try await send("Runtime.evaluate", ["expression": "document.querySelector(\(quoted(selector)))"])
        guard let id = (result["result"] as? [String: Any])?["objectId"] as? String else {
            throw ProbeCDP.Failure(description: "no element \(selector)")
        }
        return id
    }

    @discardableResult
    func call(_ objectID: String, _ function: String, _ arguments: [Any] = []) async throws -> Any? {
        let result = try await send("Runtime.callFunctionOn", [
            "objectId": objectID, "functionDeclaration": function,
            "arguments": arguments.map { ["value": $0] }, "returnByValue": true, "awaitPromise": true,
        ])
        if let exception = result["exceptionDetails"] as? [String: Any] {
            throw ProbeCDP.Failure(description: "call threw: \((exception["exception"] as? [String: Any])?["description"] ?? exception["text"] ?? "?")")
        }
        return (result["result"] as? [String: Any])?["value"]
    }
}

func quoted(_ text: String) -> String {
    let data = try! JSONSerialization.data(withJSONObject: [text])
    return String(decoding: data.dropFirst().dropLast(), as: UTF8.self)
}
