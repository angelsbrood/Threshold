// Milestone 2 probes: the test site a room reaches as probe.threshold.test.
// Diagnostics only, removed when the milestone lands.

import CleanRoom
import Foundation
import Network

/// A small HTTP server on the Mac's loopback. It serves the probe pages and logs
/// every request with its body, including the pages' own reports.
final class ProbeSite: @unchecked Sendable {
    static let host = "probe.threshold.test"

    struct Entry {
        let time: Date
        let method: String
        let target: String
        let body: String
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "threshold.probe.site")
    private let lock = NSLock()
    private var entries: [Entry] = []
    let port: UInt16

    var log: [Entry] { lock.withLock { entries } }

    /// The values of `key` in the reports (`GET /report?key=…&value=…`) so far.
    func reports() -> [(key: String, value: String)] {
        log.compactMap { entry in
            guard entry.target.hasPrefix("/report?"), let items = URLComponents(string: entry.target)?.queryItems else { return nil }
            let fields = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
            return (fields["key"] ?? "?", fields["value"] ?? "")
        }
    }

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start(port: UInt16) async throws -> ProbeSite {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        parameters.allowLocalEndpointReuse = true
        let site = ProbeSite(listener: try NWListener(using: parameters), port: port)
        site.listener.newConnectionHandler = { [site] connection in
            connection.start(queue: site.queue)
            site.receive(connection, buffer: Data())
        }
        site.listener.start(queue: site.queue)
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            switch site.listener.state {
            case .ready: return site
            case .failed(let error): throw error
            default: try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw FileDescriptorIO.Failure(description: "probe site not ready: \(site.listener.state)")
    }

    func stop() {
        listener.cancel()
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete || error != nil { connection.cancel() } else { receive(connection, buffer: buffer) }
                return
            }
            let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).split(separator: "\r\n").map(String.init)
            let length = head.dropFirst().first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
            let body = buffer[end.upperBound...]
            if body.count < length, !isComplete, error == nil {
                receive(connection, buffer: buffer)
                return
            }
            let words = (head.first ?? "").split(separator: " ").map(String.init)
            let method = words.first ?? "?"
            let target = words.count > 1 ? words[1] : "?"
            lock.withLock { entries.append(Entry(time: Date(), method: method, target: target, body: String(decoding: body, as: UTF8.self))) }
            let (status, page) = respond(method: method, target: target)
            let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n" + page
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func respond(method: String, target: String) -> (String, String) {
        let path = String(target.split(separator: "?", maxSplits: 1).first ?? "")
        switch (method, path) {
        case ("GET", "/report"): return ("204 No Content", "")
        case ("GET", "/routes"): return ("200 OK", ProbePages.routes)
        case ("GET", "/navigate"): return ("200 OK", ProbePages.navigate)
        case ("GET", "/fill"): return ("200 OK", ProbePages.fill)
        case ("POST", "/fill-submit"): return ("200 OK", "<!doctype html><title>Received</title><h1 id=received>Received</h1>")
        case ("GET", "/"): return ("200 OK", "<!doctype html><title>Probe site</title><h1>PROBE SITE</h1>")
        default: return ("404 Not Found", "<!doctype html><title>Not found</title>")
        }
    }
}

enum ProbePages {
    /// Probe 1: every route a page might take to Chromium's DevTools on the guest's loopback.
    /// `?ws=` carries the browser's DevTools WebSocket URL, as if it had leaked to the page.
    static let routes = """
        <!doctype html><title>Routes probe</title>
        <style>body{font:22px sans-serif;margin:32px} li{margin:6px 0}</style>
        <h1>DEVTOOLS ROUTES</h1><ol id=out></ol>
        <script>
        const out = document.getElementById('out');
        const report = (key, value) => {
          const li = document.createElement('li'); li.textContent = key + ': ' + value; out.appendChild(li);
          return fetch('/report?key=' + encodeURIComponent(key) + '&value=' + encodeURIComponent(value)).catch(() => {});
        };
        const within = (ms, promise) => Promise.race([promise, new Promise(r => setTimeout(() => r('timeout after ' + ms + ' ms'), ms))]);
        const attempt = async (key, make) => {
          let value;
          try { value = await within(6000, make()); } catch (e) { value = 'error: ' + e.name + ': ' + e.message; }
          await report(key, String(value).slice(0, 300));
        };
        const ws = new URLSearchParams(location.search).get('ws');
        (async () => {
          await attempt('fetch-cors-127', async () => { const r = await fetch('http://127.0.0.1:9222/json/version'); return 'read ' + r.status + ': ' + (await r.text()).slice(0, 120); });
          await attempt('fetch-nocors-127', async () => { const r = await fetch('http://127.0.0.1:9222/json/version', {mode: 'no-cors'}); return 'resolved, type ' + r.type; });
          await attempt('fetch-cors-localhost', async () => { const r = await fetch('http://localhost:9222/json/version'); return 'read ' + r.status + ': ' + (await r.text()).slice(0, 120); });
          await attempt('fetch-nocors-localhost', async () => { const r = await fetch('http://localhost:9222/json/list', {mode: 'no-cors'}); return 'resolved, type ' + r.type; });
          await attempt('websocket', () => new Promise((resolve) => {
            if (!ws) { resolve('no ws URL given'); return; }
            const socket = new WebSocket(ws);
            socket.onopen = () => { socket.send(JSON.stringify({id: 1, method: 'Browser.getVersion'})); };
            socket.onmessage = (m) => { resolve('OPEN, and it answered: ' + String(m.data).slice(0, 160)); socket.close(); };
            socket.onerror = () => resolve('error event');
            socket.onclose = (c) => resolve('closed, code ' + c.code + (c.reason ? ' ' + c.reason : ''));
          }));
          await report('done', 'yes');
        })();
        </script>
        """

    /// Probe 1: a page that navigates itself, top-level, to DevTools' HTTP endpoint.
    static let navigate = """
        <!doctype html><title>Navigating</title><script>location.href = 'http://127.0.0.1:9222/json/version';</script>
        """

    /// Probe 4: a form like the shop's, with an event recorder, a field below the fold, a
    /// "controlled" field that behaves like React's (it ignores an input event when the
    /// value matches what its own setter last saw), and a decoy without a token.
    static let fill = """
        <!doctype html><title>Fill probe</title>
        <style>body{font:18px sans-serif;margin:24px} label{display:block;margin:10px 0} input,select{font:18px sans-serif;padding:5px 8px;border:2px solid #888;border-radius:5px;margin-left:8px}</style>
        <h1>FILL PROBE</h1>
        <form id=form method=post action=/fill-submit>
        <label>Full name<input id=name name=name autocomplete="name"></label>
        <label>Email (controlled)<input id=ctl autocomplete="email"></label>
        <input type=hidden id=ctl-state name=ctl_state>
        <label>Phone<input id=tel name=tel type=tel autocomplete="tel"></label>
        <label>Street address<input id=street name=street autocomplete="shipping street-address"></label>
        <label>Country<select id=country name=country autocomplete="shipping country"><option value="">Choose…</option><option value=US>United States</option><option value=GB>United Kingdom</option><option value=DE>Germany</option></select></label>
        <label>Card number<input id=cc name=cc autocomplete="cc-number" inputmode=numeric></label>
        <label>Promo code<input id=promo name=promo></label>
        <div style="height:900px"></div>
        <label>Postal code (below the fold)<input id=postal name=postal autocomplete="shipping postal-code"></label>
        <button id=submit type=submit>Send</button>
        </form>
        <script>
        window.__log = [];
        const t0 = performance.now();
        const record = (e) => window.__log.push({id: e.target.id || e.target.tagName, type: e.type, trusted: e.isTrusted, t: Math.round(performance.now() - t0)});
        for (const el of document.querySelectorAll('input, select, form')) {
          for (const type of ['focus', 'keydown', 'keypress', 'beforeinput', 'input', 'change', 'blur', 'submit']) el.addEventListener(type, record);
        }
        const ctl = document.getElementById('ctl'), state = document.getElementById('ctl-state');
        const native = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
        let tracked = '';
        Object.defineProperty(ctl, 'value', {configurable: true, get() { return native.get.call(this); }, set(v) { tracked = String(v); native.set.call(this, v); }});
        ctl.addEventListener('input', () => { const v = native.get.call(ctl); if (v === tracked) return; tracked = v; state.value = v; });
        </script>
        """
}
