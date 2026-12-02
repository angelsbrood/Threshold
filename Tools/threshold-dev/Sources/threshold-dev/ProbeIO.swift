import Darwin
import Foundation
import Network

/// Blocking I/O on a virtio socket connection's file descriptor. Called off the main actor.
enum FileDescriptorIO {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func write(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard written > 0 else { throw Failure(description: "write failed: \(String(cString: strerror(errno)))") }
                offset += written
            }
        }
    }

    /// Reads until the peer closes. When `allowTimeout` is set, a timeout returns what arrived so far.
    static func readToEnd(_ fd: Int32, timeout: Duration, allowTimeout: Bool = false) throws -> Data {
        let deadline = ContinuousClock.now + timeout
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else {
                if allowTimeout { return result }
                throw Failure(description: "timed out after \(result.count) bytes")
            }
            var pollfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let milliseconds = Int32(min(remaining.components.seconds * 1000 + 1, 1000))
            let ready = poll(&pollfd, 1, milliseconds)
            if ready < 0 { throw Failure(description: "poll failed: \(String(cString: strerror(errno)))") }
            if ready == 0 { continue }
            let count = read(fd, &buffer, buffer.count)
            if count < 0 { throw Failure(description: "read failed: \(String(cString: strerror(errno)))") }
            if count == 0 { return result }
            result.append(contentsOf: buffer[0..<count])
        }
    }
}

/// A one-page HTTP server bound to the host's VM-network address, logging who fetched what.
final class GatewayPage: @unchecked Sendable {
    /// A search box, a button, and a tall page to scroll: enough for every action the probes test.
    static let body = """
        <!doctype html><title>Threshold probe</title>
        <style>body{font:28px sans-serif;margin:48px} input,button{font:28px sans-serif;padding:12px}</style>
        <h1>THRESHOLD PROBE PAGE</h1>
        <p><input id=q placeholder="Search the shop" size=22> <button id=go>Search</button></p>
        <p id=out>Nothing searched yet.</p>
        <div style="height:3000px;background:linear-gradient(#fff,#36c)"></div>
        <script>
        const q = document.getElementById('q'), out = document.getElementById('out');
        const search = () => { out.textContent = 'Searched for: ' + q.value; };
        document.getElementById('go').onclick = search;
        q.onkeydown = (e) => { if (e.key === 'Enter') search(); };
        </script>
        """

    private let listener: NWListener
    private let queue = DispatchQueue(label: "threshold.probe.gateway-page")
    private let lock = NSLock()
    private var entries: [String] = []

    var log: [String] { lock.withLock { entries } }

    private init(listener: NWListener) {
        self.listener = listener
    }

    static func start(host: String, port: UInt16) async throws -> GatewayPage {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        let page = GatewayPage(listener: try NWListener(using: parameters))
        page.listener.newConnectionHandler = { [page] connection in page.serve(connection) }
        page.listener.start(queue: page.queue)
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            switch page.listener.state {
            case .ready: return page
            case .failed(let error): throw error
            default: try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw FileDescriptorIO.Failure(description: "listener not ready: \(page.listener.state)")
    }

    func stop() {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, _, _ in
            let requestLine = data.flatMap { String(data: $0, encoding: .utf8) }?
                .split(separator: "\r\n").first.map(String.init) ?? "(no request)"
            lock.withLock { entries.append("\(connection.endpoint) \(requestLine)") }
            let body = Self.body
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// An HTTPS CONNECT proxy on the host's VM-network address, for image builds only.
///
/// It dials out through the host's own network stack, so the guest's package
/// downloads follow the host's routes, a VPN included, where the VM's NAT may be
/// blocked. Only the allowed hosts on port 443 get through; anything else is refused.
final class BuildProxy: @unchecked Sendable {
    private let listener: NWListener
    private let allowed: Set<String>
    private let queue = DispatchQueue(label: "threshold.probe.build-proxy")
    private let lock = NSLock()
    private var entries: [String] = []

    var log: [String] { lock.withLock { entries } }

    private init(listener: NWListener, allowed: Set<String>) {
        self.listener = listener
        self.allowed = allowed
    }

    static func start(host: String, port: UInt16, allowing allowed: Set<String>) async throws -> BuildProxy {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        let proxy = BuildProxy(listener: try NWListener(using: parameters), allowed: allowed)
        proxy.listener.newConnectionHandler = { [proxy] connection in
            connection.start(queue: proxy.queue)
            proxy.receiveHead(connection, buffer: Data())
        }
        proxy.listener.start(queue: proxy.queue)
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            switch proxy.listener.state {
            case .ready: return proxy
            case .failed(let error): throw error
            default: try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw FileDescriptorIO.Failure(description: "build proxy not ready: \(proxy.listener.state)")
    }

    func stop() {
        listener.cancel()
    }

    private func record(_ line: String) {
        lock.withLock { entries.append(line) }
    }

    /// Reads the request head, then either refuses it or opens the tunnel.
    private func receiveHead(_ client: NWConnection, buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [self] data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete || error != nil || buffer.count > 16384 { client.cancel() } else { receiveHead(client, buffer: buffer) }
                return
            }
            let requestLine = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                .split(separator: "\r\n").first.map(String.init) ?? ""
            let words = requestLine.split(separator: " ").map(String.init)
            let authority = words.count == 3 && words[0] == "CONNECT" ? words[1] : ""
            let target = authority.hasSuffix(":443") ? String(authority.dropLast(4)) : ""
            guard allowed.contains(target) else {
                record("refused \(requestLine) from \(client.endpoint)")
                let refusal = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                client.send(content: Data(refusal.utf8), completion: .contentProcessed { _ in client.cancel() })
                return
            }
            record("CONNECT \(target):443 from \(client.endpoint)")
            let upstream = NWConnection(host: NWEndpoint.Host(target), port: 443, using: .tcp)
            let early = Data(buffer[end.upperBound...])
            let opened = Flag()  // touched only on the proxy's serial queue
            upstream.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    opened.value = true
                    let tunnel = Tunnel(client: client, upstream: upstream)
                    client.send(content: Data("HTTP/1.1 200 Connection established\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                    if !early.isEmpty { upstream.send(content: early, completion: .contentProcessed { _ in }) }
                    tunnel.pipe(from: client, to: upstream)
                    tunnel.pipe(from: upstream, to: client)
                case .waiting(let reason) where !opened.value, .failed(let reason):
                    // Before the tunnel opens, waiting means no path: fail now and let apt retry.
                    // Afterwards only a failure ends it; a path change alone (a VM network
                    // going away, say) doesn't.
                    record("upstream \(target) \(opened.value ? "failed" : "unreachable"): \(reason)")
                    upstream.cancel()
                    client.cancel()
                default:
                    break
                }
            }
            upstream.start(queue: queue)
        }
    }

    private final class Flag: @unchecked Sendable {
        var value = false
    }

    /// Copies bytes both ways, passes each half-close on, and closes both once both halves are done.
    private final class Tunnel: @unchecked Sendable {
        let client: NWConnection
        let upstream: NWConnection
        private var finished = 0

        init(client: NWConnection, upstream: NWConnection) {
            self.client = client
            self.upstream = upstream
        }

        func pipe(from source: NWConnection, to destination: NWConnection) {
            source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, isComplete, error in
                if error != nil {
                    client.cancel()
                    upstream.cancel()
                    return
                }
                destination.send(content: data, contentContext: isComplete ? .finalMessage : .defaultMessage, isComplete: isComplete,
                                 completion: .contentProcessed { [self] sendError in
                    if sendError != nil {
                        client.cancel()
                        upstream.cancel()
                    } else if isComplete {
                        finished += 1
                        if finished == 2 {
                            client.cancel()
                            upstream.cancel()
                        }
                    } else {
                        pipe(from: source, to: destination)
                    }
                })
            }
        }
    }
}
