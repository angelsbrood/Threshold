import Darwin
import Envelope
import Foundation
import Testing
@testable import CleanRoom

/// The relay's end of a socketpair: reads what the session sends, and answers as a test says.
private final class FakeRelay: @unchecked Sendable {
    let fd: Int32
    private var reassembler = FrameReassembler<DevTools.FrameType>()
    private var received: [RawFrame<DevTools.FrameType>] = []
    private let queue = DispatchQueue(label: "fake-relay")

    init(fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { Darwin.close(fd) }

    /// The next DevTools message the session sent.
    func next(timeout: Duration = .seconds(5)) async throws -> JSONValue {
        let frame = try await nextFrame(timeout: timeout)
        #expect(frame.type == .devtools)
        return try JSONDecoder().decode(JSONValue.self, from: frame.body)
    }

    func nextFrame(timeout: Duration) async throws -> RawFrame<DevTools.FrameType> {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result {
                    let deadline = ContinuousClock.now + timeout
                    var buffer = [UInt8](repeating: 0, count: 1 << 20)
                    while received.isEmpty {
                        guard ContinuousClock.now < deadline else { throw DevToolsError.closed("the fake relay got nothing") }
                        var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                        guard poll(&waiting, 1, 50) > 0 else { continue }
                        let count = Darwin.read(fd, &buffer, buffer.count)
                        guard count > 0 else { throw DevToolsError.closed("the session hung up") }
                        received += try reassembler.feed(Data(buffer[0..<count]))
                    }
                    return received.removeFirst()
                })
            }
        }
    }

    func send(_ message: JSONValue) throws {
        try sendRaw(DevTools.frame(JSONEncoder().encode(message)))
    }

    func sendRaw(_ data: Data) throws {
        let sent = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
        guard sent == data.count else { throw DevToolsError.closed("the fake relay couldn't write") }
    }

    func hangUp() {
        shutdown(fd, SHUT_RDWR)
    }
}

private func pair(firstID: Int? = 100) -> (DevToolsSession, FakeRelay) {
    var fds: [Int32] = [0, 0]
    precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
    let session = firstID.map { DevToolsSession(descriptor: fds[0], firstID: $0) } ?? DevToolsSession(descriptor: fds[0])
    return (session, FakeRelay(fd: fds[1]))
}

/// Waits until `condition` holds, for state the reader thread changes.
private func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
}

private let canary = "Ottoline Quaxby 4242424242424242"

@Suite struct DevToolsSessionTests {
    @Test func answersAreMatchedByIdInAnyOrder() async throws {
        let (session, relay) = pair()
        async let first = session.send("Browser.getVersion")
        let a = try await relay.next()
        async let second = session.send("Runtime.evaluate", ["expression": "1 + 1"], session: "S1")
        let b = try await relay.next()
        #expect(a == ["id": 100, "method": "Browser.getVersion", "params": [:]])
        #expect(b == ["id": 101, "method": "Runtime.evaluate", "params": ["expression": "1 + 1"], "sessionId": "S1"])
        try relay.send(["id": 101, "result": ["result": ["value": 2]], "sessionId": "S1"])
        try relay.send(["id": 100, "result": ["product": "Chrome/156"]])
        #expect(try await second == ["result": ["value": 2]])
        #expect(try await first == ["product": "Chrome/156"])
        #expect(session.log.map(\.method) == ["Runtime.evaluate", "Browser.getVersion"])
        #expect(session.log.map(\.outcome) == [.answered, .answered])
        #expect(session.log.map(\.session) == ["S1", nil])
        session.close()
    }

    @Test func aRefusalThrowsWithItsCodeAndMessageButNeverItsData() async throws {
        let (session, relay) = pair()
        let attach = Task { try await session.attach(to: "T1") }
        let sent = try await relay.next()
        #expect(sent["params"] == ["targetId": "T1", "flatten": true])
        try relay.send(["id": sent["id"]!, "error": ["code": -32000, "message": "Not allowed", "data": .string(canary)]])
        await #expect(throws: DevToolsError.protocolError(method: "Target.attachToTarget", code: -32000, message: "Not allowed")) {
            _ = try await attach.value
        }
        #expect(session.log.map(\.outcome) == [.refused(code: -32000, message: "Not allowed")])
        #expect(!String(decoding: try JSONEncoder().encode(session.log), as: UTF8.self).contains("Quaxby"))
        #expect(session.closedReason == nil)
        session.close()
    }

    @Test func aTimeoutFailsOnlyItsCommandAndItsLateAnswerIsDropped() async throws {
        let (session, relay) = pair()
        await #expect(throws: DevToolsError.timedOut(method: "DOM.getDocument", after: .milliseconds(200))) {
            try await session.send("DOM.getDocument", timeout: .milliseconds(200))
        }
        let late = try await relay.next()
        async let next = session.send("Browser.getVersion")
        let answered = try await relay.next()
        try relay.send(["id": late["id"]!, "result": ["root": .string(canary)]])
        try relay.send(["id": answered["id"]!, "result": ["product": "Chrome/156"]])
        #expect(try await next == ["product": "Chrome/156"])
        try await eventually { session.strayAnswers == 1 }
        #expect(session.strayAnswers == 1)
        #expect(session.log.map(\.outcome) == [.timedOut, .answered])
        #expect(session.closedReason == nil)
        session.close()
    }

    @Test func closingFailsWhatIsPendingAndEverythingAfter() async throws {
        let (session, relay) = pair()
        let events = session.events()
        let pending = Task { try await session.send("Page.navigate", ["url": "http://shop.threshold.test/"]) }
        _ = try await relay.next()
        session.close()
        await #expect(throws: DevToolsError.closed("closed by the host")) { _ = try await pending.value }
        await #expect(throws: DevToolsError.closed("closed by the host")) { try await session.send("Browser.getVersion") }
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == nil)
        #expect(session.log.map(\.outcome) == [.closed])
    }

    @Test func theRelayHangingUpFailsWhatIsPending() async throws {
        let (session, relay) = pair()
        let pending = Task { try await session.send("Browser.getVersion") }
        _ = try await relay.next()
        relay.hangUp()
        await #expect(throws: DevToolsError.closed("the relay closed the connection")) { _ = try await pending.value }
    }

    @Test func theRelaysErrorFrameClosesTheSession() async throws {
        let (session, relay) = pair()
        let pending = Task { try await session.send("Browser.getVersion") }
        _ = try await relay.next()
        try relay.sendRaw(FrameCodec.encode(DevTools.ErrorFrame("another host connection is open")))
        await #expect(throws: DevToolsError.closed("the relay: another host connection is open")) { _ = try await pending.value }
    }

    @Test(arguments: ["door frame", "unknown type", "not JSON", "not an object"])
    func aBrokenRelayClosesTheSession(_ breakage: String) async throws {
        let (session, relay) = pair()
        let pending = Task { try await session.send("Browser.getVersion") }
        _ = try await relay.next()
        switch breakage {
        case "door frame": try relay.sendRaw(FrameCodec.encode(Door.Ready(window: "1", width: 1, height: 1)))
        case "unknown type": try relay.sendRaw(Data([0, 0, 0, 3, 99, 0x7B, 0x7D]))
        case "not JSON": try relay.sendRaw(FrameCodec.encode(type: DevTools.FrameType.devtools, body: Data("{\"id\":".utf8)))
        default: try relay.sendRaw(FrameCodec.encode(type: DevTools.FrameType.devtools, body: Data("[1]".utf8)))
        }
        await #expect(throws: DevToolsError.self) { _ = try await pending.value }
        #expect(session.closedReason != nil)
        await #expect(throws: DevToolsError.self) { try await session.send("Browser.getVersion") }
    }

    @Test func eventsReachSubscribersAndAnExpectationTakesTheFirstMatch() async throws {
        let (session, relay) = pair()
        let all = session.events()
        let load = session.expect("Page.loadEventFired", session: "S1")
        try relay.send(["method": "Page.loadEventFired", "params": ["timestamp": 1.5], "sessionId": "S2"])
        try relay.send(["method": "Page.frameNavigated", "params": [:], "sessionId": "S1"])
        try relay.send(["method": "Page.loadEventFired", "params": ["timestamp": 2.5], "sessionId": "S1"])
        let event = try await load.wait(timeout: .seconds(5))
        #expect(event.session == "S1" && event.params == ["timestamp": 2.5])
        var iterator = all.makeAsyncIterator()
        var seen: [String] = []
        for _ in 0..<3 { seen.append(await iterator.next()?.method ?? "none") }
        #expect(seen == ["Page.loadEventFired", "Page.frameNavigated", "Page.loadEventFired"])
        #expect(session.eventCount == 3)
        #expect(session.log.isEmpty)
        session.close()
    }

    @Test func anExpectationTimesOut() async throws {
        let (session, relay) = pair()
        await #expect(throws: DevToolsError.timedOut(method: "Page.loadEventFired", after: .milliseconds(100))) {
            _ = try await session.expect("Page.loadEventFired").wait(timeout: .milliseconds(100))
        }
        session.close()
        withExtendedLifetime(relay) {}
    }

    @Test func theLogNeverHoldsParametersOrResults() async throws {
        let (session, relay) = pair()
        async let typed = session.send("Input.insertText", ["text": .string(canary)], session: "S1")
        let sent = try await relay.next()
        #expect(sent["params"]?["text"]?.string == canary)
        try relay.send(["id": sent["id"]!, "result": ["echo": .string(canary)]])
        _ = try await typed
        // Times as words: as a number of seconds one of them has "4242" among its digits now and then (a landing turn, 2026-12-27).
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let log = String(decoding: try encoder.encode(session.log), as: UTF8.self)
        #expect(log.contains("Input.insertText"))
        #expect(!log.contains("Quaxby") && !log.contains("4242"))
        #expect(!"\(session.log)".contains("Quaxby"))
        session.close()
    }

    @Test func aCancelledCommandFailsAloneAndTheSessionStaysOpen() async throws {
        let (session, relay) = pair()
        let waiting = Task { try await session.send("Page.navigate") }
        _ = try await relay.next()
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        async let next = session.send("Browser.getVersion")
        let sent = try await relay.next()
        try relay.send(["id": sent["id"]!, "result": [:]])
        #expect(try await next == [:])
        #expect(session.log.map(\.outcome) == [.cancelled, .answered])
        session.close()
    }

    @Test func aCommandTooLargeToFrameIsNotSent() async throws {
        let (session, relay) = pair()
        defer { withExtendedLifetime(relay) {} }
        let huge = String(repeating: "x", count: Int(FrameCodec.maxFrameLength))
        await #expect(throws: EnvelopeError.self) { try await session.send("Input.insertText", ["text": .string(huge)]) }
        #expect(session.log.map(\.outcome) == [.notSent])
        #expect(session.closedReason == nil)
        session.close()
    }

    @Test func eachSessionsIdsStartAtARandomPoint() async throws {
        var firsts: [Int] = []
        for _ in 0..<3 {
            let (session, relay) = pair(firstID: nil)
            let command = Task { try await session.send("Browser.getVersion", timeout: .seconds(1)) }
            firsts.append(try await relay.next()["id"]?.int ?? 0)
            command.cancel()
            session.close()
        }
        // An answer meant for an earlier connection's command can't match a new session's.
        #expect(Set(firsts).count == 3)
        #expect(firsts.allSatisfy { $0 >= 1 && $0 <= 1 << 30 })
    }

    @Test func targetsAreListed() async throws {
        let (session, relay) = pair()
        async let targets = session.targets()
        let sent = try await relay.next()
        // Whatever the session's target discovery was told to leave out, the list says what it wants itself.
        #expect(sent["method"] == "Target.getTargets" && sent["params"] == ["filter": [["type": "browser", "exclude": true], ["type": "tab", "exclude": true], [:]]])
        try relay.send(["id": sent["id"]!, "result": ["targetInfos": [
            ["targetId": "T1", "type": "page", "url": "http://shop.threshold.test/checkout", "title": "Checkout", "attached": false],
            ["targetId": "T2", "type": "service_worker", "url": "", "title": "", "attached": true],
        ]]])
        #expect(try await targets == [
            DevToolsSession.Target(id: "T1", type: "page", url: "http://shop.threshold.test/checkout", title: "Checkout", attached: false),
            DevToolsSession.Target(id: "T2", type: "service_worker", url: "", title: "", attached: true),
        ])
        session.close()
    }
}

@Suite struct JSONValueTests {
    @Test func valuesKeepTheirKinds() throws {
        let text = #"{"a":1,"b":1.5,"c":true,"d":null,"e":"x","f":[1,false],"g":{},"h":-7,"i":0}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value == ["a": 1, "b": 1.5, "c": true, "d": nil, "e": "x", "f": [1, false], "g": [:], "h": -7, "i": 0])
        #expect(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)) == value)
        #expect(value["a"]?.int == 1 && value["c"]?.bool == true && value["e"]?.string == "x")
        #expect(value["f"]?[1] == false && value["f"]?[2] == nil && value["a"]?["x"] == nil)
    }
}
