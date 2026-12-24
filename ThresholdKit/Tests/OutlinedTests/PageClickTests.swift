@testable import CleanRoom
import Darwin
import Envelope
import Foundation
import Outline
@testable import Outlined
import Testing
import WebKit

/// Milestone 9 (the stop hunt, cause 5): where a click on an element of the real page lands. It went
/// to the middle of the box round all of it, which for a link on two lines is the gap between them:
/// nothing was clicked, and nobody was told.
@MainActor
struct PageClickTests {
    /// What lies at the click's point for the element with the id `it`, and at the middle of the box
    /// round it, where the click used to go: each the id of the nearest element that has one.
    static func lands(_ body: String, style: String = "") async throws -> [String] {
        let view = try await PageReaderTests.page(body, style: "body { margin: 0; font: 16px/40px Helvetica } " + style)
        let script = """
            const it = document.getElementById('it'), named = at => at ? document.elementFromPoint(...at)?.closest('[id]')?.id ?? 'nothing' : 'no point';
            const box = it.getBoundingClientRect();
            return [named((\(DevToolsOutlineSite.clickPoint)).call(it)), named([box.left + box.width / 2, box.top + box.height / 2])];
            """
        return try #require(try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? [String])
    }

    @Test("A link on one line is clicked in its middle, as before; one that wraps onto two, on its first line, where the box's middle misses it", .timeLimit(.minutes(1)))
    func wraps() async throws {
        #expect(try await Self.lands(#"<p id="p">See <a id="it" href="/a">Quillon</a></p>"#) == ["it", "it"])
        let wrapped = #"<p id="p" style="width: 300px"><span style="display: inline-block; width: 220px">Rooms</span><a id="it" href="/a">Quillon Merrow</a></p>"#
        #expect(try await Self.lands(wrapped) == ["it", "p"])
        // A card that is one link round its blocks, whose middle can be the gap between them too.
        #expect(try await Self.lands(#"<a id="it" href="/a"><h3>Quillon</h3><p>Merrow</p></a>"#)[0] == "it")
    }

    @Test("Partly covered, an element is clicked where it shows; wholly covered, where it would be", .timeLimit(.minutes(1)))
    func covered() async throws {
        let button = #"<button id="it" style="position: absolute; left: 0; top: 0; width: 200px; height: 40px">Go</button>"#
        func cover(_ width: Int, _ height: Int = 40) -> String { button + #"<div id="over" style="position: fixed; left: 0; top: 0; width: \#(width)px; height: \#(height)px"></div>"# }
        #expect(try await Self.lands(cover(120)) == ["it", "over"])
        #expect(try await Self.lands(cover(200, 25)) == ["it", "over"])
        #expect(try await Self.lands(cover(200)) == ["over", "over"])
        // The first line of two is under a bar that stays at the top: the second is clicked.
        let bar = #"<div id="over" style="position: fixed; left: 0; top: 0; width: 300px; height: 40px"></div>"#
        #expect(try await Self.lands(bar + #"<div style="width: 60px"><a id="it" href="/a">Quillon Merrow</a></div>"#)[0] == "it")
    }

    @Test("A choice the site hides behind its own drawing is clicked on its label, off any link in it; an element with no box has no point", .timeLimit(.minutes(1)))
    func labels() async throws {
        let hidden = "input { position: absolute; width: 1px; height: 1px; clip: rect(0 0 0 0); margin: -1px }"
        #expect(try await Self.lands(#"<div id="row"><input id="it" type="radio"><label id="label" for="it">Quillon</label></div>"#, style: hidden)[0] == "label")
        let terms = #"<label id="label" style="display: block; width: 200px"><input id="it" type="checkbox"><a id="terms" href="/t" style="display: inline-block; width: 160px">Merrow</a></label>"#
        #expect(try await Self.lands(terms, style: hidden)[0] == "label")
        #expect(try await Self.lands(#"<button id="it" style="display: none">Go</button>"#)[0] == "no point")
    }

    // MARK: - Over the pipe

    /// The room's end of the pipe: answers each command by its method, and keeps what was sent.
    final class Room: @unchecked Sendable {
        let session: DevToolsSession
        private let fd: Int32
        private let lock = NSLock()
        private var kept: [(method: String, params: JSONValue)] = []
        var sent: [(method: String, params: JSONValue)] { lock.withLock { kept } }

        /// `answer`: a command's result; nil for an empty one.
        init(_ answer: @escaping @Sendable (String, JSONValue) -> JSONValue?) {
            var fds: [Int32] = [0, 0]
            precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
            (session, fd) = (DevToolsSession(descriptor: fds[0]), fds[1])
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [weak self, fd] in
                var reassembler = FrameReassembler<DevTools.FrameType>(), buffer = [UInt8](repeating: 0, count: 1 << 16)
                while true {
                    let count = Darwin.read(fd, &buffer, buffer.count)
                    guard count > 0, let frames = try? reassembler.feed(Data(buffer[0..<count])), let self else { return }
                    for frame in frames {
                        guard let command = try? JSONDecoder().decode(JSONValue.self, from: frame.body), let id = command["id"], let method = command["method"]?.string else { continue }
                        let params = command["params"] ?? [:]
                        lock.withLock { kept.append((method, params)) }
                        send(["id": id, "result": answer(method, params) ?? [:], "sessionId": "S"])
                    }
                }
            }
        }

        deinit { session.close(); Darwin.close(fd) }

        func send(_ message: JSONValue) {
            guard let data = try? DevTools.frame(JSONEncoder().encode(message)) else { return }
            _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
        }

        func event(_ method: String, _ params: JSONValue = [:]) { send(["method": .string(method), "params": params, "sessionId": "S"]) }
    }

    /// A room whose page is one link, whose click point is `at`.
    static func room(at: JSONValue) -> Room {
        Room { method, params in
            switch method {
            case "Runtime.evaluate": params["returnByValue"]?.bool == true ? ["result": ["value": ["origin": "http://portal.test", "path": "/"]]] : ["result": ["objectId": "list"]]
            case "Runtime.getProperties": ["result": [["name": "0", "value": ["objectId": "link"]]]]
            case "Runtime.callFunctionOn":
                switch params["functionDeclaration"]?.string {
                case DevToolsOutlineSite.describe?: ["result": ["value": [["kind": "link", "text": "Quillon"]]]]
                case DevToolsOutlineSite.clickPoint?: ["result": ["value": at]]
                default: ["result": ["value": false]]
                }
            default: nil
            }
        }
    }

    @Test("The mouse goes to the point the page gives, once it's in view; with none, the click is a failure and no mouse moves", .timeLimit(.minutes(1)))
    func theMouse() async throws {
        let room = Self.room(at: [120.5, 40.25]), site = DevToolsOutlineSite(session: room.session, target: "S", mainFrame: "F")
        #expect(try await site.read().elements.map(\.text) == ["Quillon"])
        try await site.click(0)
        let after = room.sent.drop { $0.method != "DOM.scrollIntoViewIfNeeded" }
        #expect(after.map(\.method) == ["DOM.scrollIntoViewIfNeeded", "Runtime.callFunctionOn"] + Array(repeating: "Input.dispatchMouseEvent", count: 3))
        #expect(after.suffix(3).map { $0.params["type"]?.string } == ["mouseMoved", "mousePressed", "mouseReleased"])
        #expect(after.suffix(3).allSatisfy { $0.params["x"] == 120.5 && $0.params["y"] == 40.25 })

        let none = Self.room(at: nil), bare = DevToolsOutlineSite(session: none.session, target: "S", mainFrame: "F")
        _ = try await bare.read()
        await #expect(throws: DevToolsOutlineSite.Failure.self) { try await bare.click(0) }
        #expect(!none.sent.contains { $0.method == "Input.dispatchMouseEvent" })
    }

    // MARK: - A page that's slow to load

    @Test("A page is waited for until it loads, and how long it took is kept; one that never does ends the run, saying how long it was given; no page going, nothing is kept", .timeLimit(.minutes(1)))
    func slow() async throws {
        let room = Self.room(at: [1, 1])
        let site = DevToolsOutlineSite(session: room.session, target: "S", mainFrame: "F", loads: [.seconds(1)], patience: .seconds(2))
        try await site.press(.returnKey)
        room.event("Page.frameStartedLoading", ["frameId": "F"])
        Task.detached {
            try await Task.sleep(for: .milliseconds(900))
            room.event("Page.loadEventFired")
        }
        #expect(try await site.settle())
        let took = try #require(site.loads.last)
        #expect(site.loads.count == 2 && took > .milliseconds(700) && took < .seconds(2))

        try await site.press(.returnKey)
        room.event("Page.frameStartedLoading", ["frameId": "F"])
        let ended = await #expect(throws: DevToolsOutlineSite.Failure.self) { try await site.settle() }
        #expect(ended?.description == "the page didn't load in 2 s")
        try await site.press(.tab)
        #expect(try await site.settle() == false)
        #expect(site.loads.count == 2)
        // What a run gives a page: long enough for one that takes more than 5 s.
        #expect(DevToolsOutlineSite.mostLoad == .seconds(30))
    }
}
