import CleanRoom
import Fields
import Foundation
import MockEndpoint
import Testing
@testable import Orchestrator

/// The ground (milestone 6 breadth, item 4): each family's endpoint as a run reads it. Its
/// signal is the threshold, its hold is that commitment, and its own record's confirmation is
/// the commitment approved, with the reference the run reports.
@Suite("The ground's families")
@MainActor
struct GroundTests {
    /// A browser's walk to a family's commitment and its act, over HTTP, with its own cookies.
    @MainActor
    struct Walker {
        let endpoint: GroundEndpoint
        let session: URLSession

        init(_ endpoint: GroundEndpoint) {
            self.endpoint = endpoint
            // An ephemeral session keeps its own cookies, in memory.
            session = URLSession(configuration: .ephemeral)
        }

        @discardableResult
        func send(_ method: String, _ path: String, _ body: [String: String]? = nil) async throws -> (status: Int, page: String) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(endpoint.port)\(path)")!)
            request.httpMethod = method
            request.setValue(endpoint.host, forHTTPHeaderField: "Host")
            if let body {
                var allowed = CharacterSet.alphanumerics
                allowed.insert(charactersIn: "-._")
                let encoded = body.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
                request.httpBody = Data(encoded.joined(separator: "&").utf8)
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            }
            // In turn with the process's other local requests: see LocalRequests.
            let (data, response) = try await LocalRequests.data(session, for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }
    }

    static func start(_ family: GroundFamily) async throws -> (GroundEndpoint, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "GroundTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try await family.start(family, folder.appending(path: family.logName), GroundStart()), folder)
    }

    /// Waits up to 2 s for `condition`.
    static func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Walks to the signal, holds, acts, and checks that the three agree.
    func walk(_ family: GroundFamily, reference: String, toTheSignal: (Walker) async throws -> Void, act: [String: String]) async throws {
        let (endpoint, folder) = try await Self.start(family)
        defer { try? FileManager.default.removeItem(at: folder) }
        let walker = Walker(endpoint)
        try await toTheSignal(walker)

        // Logged once the response is written, as the run's watch hears it.
        try await Self.until { !endpoint.signals.isEmpty }
        let signals = endpoint.signals
        try #require(signals.count == 1)
        let signal = signals[0]
        #expect(signal.commitment.isShowable, "\(family.name): \(signal.commitment)")
        #expect(endpoint.firstSignal != nil)
        let requests = endpoint.requests.filter { !$0.target.hasPrefix("/__layout") }
        #expect(family.path.allSatisfy { step in requests.contains(where: step.matches) }, "\(family.name): \(requests.map(\.target))")

        let held = try #require(endpoint.hold(session: signal.session))
        #expect(signal.commitment.mismatch(held) == nil)
        #expect(endpoint.hold(session: "no-such-session") == nil || endpoint.hold(session: "no-such-session")?.isShowable == false)

        let answer = try await walker.send("POST", family.submit, act)
        #expect(answer.status == 200, "\(family.name): \(answer.page.prefix(200))")
        try await Self.until { !endpoint.confirmations.isEmpty }
        let confirmations = endpoint.confirmations
        try #require(confirmations.count == 1)
        #expect(confirmations[0].reference == reference)
        #expect(confirmations[0].fields == family.expected)
        let taken = try #require(confirmations[0].commitment)
        #expect(signal.commitment.mismatch(taken) == nil, "\(family.name): \(taken) against \(signal.commitment)")
        await endpoint.stop()
    }

    @Test func theShopsOrder() async throws {
        let fields = GroundFamily.shop.expected
        try await walk(.shop, reference: "1000", toTheSignal: { walker in
            try await walker.send("POST", "/cart/add", ["product": "plain-white-t-shirt", "size": "M"])
            try await walker.send("GET", "/checkout")
        }, act: fields)
    }

    @Test func theBookingSitesBooking() async throws {
        try await walk(.booking, reference: "2001", toTheSignal: { walker in
            let week = try await walker.send("GET", "/book/studio-fennick/haircut").page
            let time = try #require(week.firstMatch(of: /id="time-([a-z0-9-]+)"/)?.1)
            try await walker.send("POST", "/choose", ["provider": "studio-fennick", "service": "haircut", "start": String(time)])
        }, act: GroundFamily.booking.expected)
    }

    @Test func theMessengersMessage() async throws {
        try await walk(.messages, reference: "3001", toTheSignal: { walker in
            try await walker.send("GET", "/thread/ash")
            try await walker.send("POST", "/draft", ["to": "ash", "text": "Running ten minutes late, save me a seat."])
        }, act: [:])
    }

    @Test func aFamilyIsFoundByNameAndAnUnknownOneRefused() throws {
        #expect(try Ground.standard.family("book").host == "book.threshold.test")
        #expect(throws: Refusal.self) { try Ground.standard.family("library") }
        #expect(Set(Ground.standard.families.keys) == ["shop", "book", "talk"])
        #expect(Ground.standard.families.values.map(\.logName).sorted() == ["book.jsonl", "shop.jsonl", "talk.jsonl"])
        // Each family's kind, whose register the local layer speaks in.
        #expect(Ground.standard.families.mapValues(\.kind) == ["shop": Commitment.Kind.order, "book": .booking, "talk": .message])
    }

    @Test func theShopsExtrasRefuseAnotherFamily() throws {
        var options = Orchestrator.Options(task: "Book a haircut.", provider: .scripted, out: URL(filePath: "/nowhere"),
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        options.family = "book"
        try options.check()
        // The local layer and the context run with any family, in its kind's register.
        options.local = .scripted
        try options.check()
        options.local = nil
        options.extraItem = true
        #expect(throws: Refusal.self) { try options.check() }
        options.extraItem = false
        options.family = "library"
        #expect(throws: Refusal.self) { try options.check() }
    }
}
