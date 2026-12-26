import CleanRoom
import Fields
import Foundation
import Handoff
import Link
import MockEndpoint
@testable import Orchestrator
import Testing

/// How far a run that didn't complete got with its site, which its card says after why it stopped
/// (milestone 9): from the handoff's own record and the site's log, by one rule.
@Suite("The last step", .serialized)
@MainActor
struct LastStepTests {
    typealias Sent = (method: String, target: String, status: Int)
    static let pages: [Sent] = [("GET", "/", 200), ("GET", "/__layout?w=1", 204), ("HEAD", "/review", 200)]

    /// How far a run got whose site logged `sent` and whose handoff wrote `stages`.
    static func reached(_ sent: [Sent], _ stages: [HandoffLog.Entry.Stage]?, lastStep: String? = "/order", gave: Bool = false) -> Footprint.Reached? {
        EndpointLog.reached(sent.enumerated().map { EndpointLogChecksTests.request($0 + 1, $1.method, $1.target, $1.status) }, lastStep: lastStep,
                            handoff: stages?.map { HandoffLog.Entry(stage: $0, time: Date(timeIntervalSince1970: 0)) }, gave: gave)
    }

    @Test("The handoff's record tells whether the last button was pressed, with a site's log or none; one that can't be read tells nothing")
    func theRecord() {
        let posted = Self.pages + [("POST", "/choose", 303)]
        for sent in [[], posted] {
            #expect(Self.reached(sent, []) == .beforeTheLastStep, "no handoff at all")
            #expect(Self.reached(sent, [.signal, .checked, .end]) == .beforeTheLastStep)
            #expect(Self.reached(sent, [.signal, .checked, .submitted]) == .lastStep && Self.reached(sent, [.submitted, .answer, .end]) == .lastStep)
            #expect(Self.reached(sent, nil) == nil)
            // A site that commits to nothing has no last step to speak of.
            #expect(Self.reached(sent, [], lastStep: nil) == nil)
        }
    }

    @Test("Only a site's log says that nothing was sent: pages asked for and no post, taken or turned down; and one that holds the last step's post is never said to be without it")
    func theLog() {
        #expect(Self.reached(Self.pages, []) == .pages && Self.reached(Self.pages, nil) == .pages && Self.reached(Self.pages, [], lastStep: nil) == .pages)
        // A page at the last step's address that was only asked for is no last step.
        #expect(Self.reached(Self.pages + [("GET", "/order", 405)], []) == .pages)
        for status in [303, 400] {
            #expect(Self.reached(Self.pages + [("POST", "/choose", status)], []) == .beforeTheLastStep, "\(status)")
            #expect(Self.reached(Self.pages + [("POST", "/order?from=review", status)], []) == .lastStep, "\(status)")
        }
        // Anything but asking for a page is sent, by whatever method.
        #expect(Self.reached(Self.pages + [("PUT", "/choose", 200)], []) == .beforeTheLastStep && Self.reached(Self.pages + [("PUT", "/order", 200)], []) == .lastStep)
    }

    @Test("A run sent nothing only where the site's log shows pages asked for and no post, a sign-in's among them, and nothing went from home or on a yes, whatever the log calls that; a site with no log never shows it")
    func sentNothing() {
        func nothing(_ more: [Sent], gave: Bool = false) -> Bool {
            EndpointLog.sentNothing((Self.pages + more).enumerated().map { EndpointLogChecksTests.request($0 + 1, $1.method, $1.target, $1.status) }, gave: gave)
        }
        #expect(nothing([]) && nothing([("GET", "/order", 405)]) && !nothing([], gave: true) && !EndpointLog.sentNothing([], gave: false))
        for (method, target, status) in [("POST", "/choose", 303), ("POST", "/choose", 400), ("PUT", "/choose", 200), ("DELETE", "/choose", 204), ("POST", "/sign-in", 303)] {
            #expect(!nothing([(method, target, status)]), "\(method) \(target) \(status)")
        }
        // Then no card says that nothing was sent either: how far it got rests on the same question.
        #expect(Self.reached(Self.pages, [], gave: true) == .beforeTheLastStep && Self.reached(Self.pages, [], lastStep: nil, gave: true) == nil)
        // A box home filled on an outline counts, whichever way its form sends it; a link it marked only leads to a page.
        for (place, counts) in [(HandEntries.Entry.Place.field(form: "/answers", name: "a"), true), (.query(form: "/find", name: "q"), true), (.link, false)] {
            #expect(EndpointLog.gave(nil, entered: [HandEntries.Entry(place: place, value: "x", by: .localLayer, at: Date())]) == counts, "\(place)")
        }
        #expect(!EndpointLog.gave(nil, entered: []))
    }

    /// The person's own no, or none in time, at the last page's Face ID.
    final class Unanswered: Authorizer {
        let stub = StubAuthorizer()
        let error: AuthorizationError
        init(_ error: AuthorizationError) { self.error = error }
        var choices: ReleaseChoices? { stub.choices }
        func choose(_ choices: ReleaseChoices) throws { try stub.choose(choices) }
        func authorize(_ request: AuthorizationRequest) async throws -> Release { throw error }
    }

    /// A run that ends at the shop's last page in a way of its own.
    enum Way: String, CaseIterable {
        case checked, declined, expired, noBrowser, answers500, cancelled, completed

        var stop: StopReason? {
            switch self {
            case .checked: .judged
            case .declined: .declined
            case .expired: .noFaceID
            case .noBrowser, .answers500: .handoffFailed
            // The loop's own end stands: the handoff ended with no end of its own.
            case .cancelled: .stoppedAtTheSignal
            case .completed: nil
            }
        }

        var reached: Footprint.Reached? {
            switch self {
            case .checked, .declined, .expired, .noBrowser: .beforeTheLastStep
            case .answers500, .cancelled: .lastStep
            case .completed: nil
            }
        }
    }

    /// Holds the handoff's record against the site's own log, of a run in `out`: the last button was
    /// pressed exactly where the site was sent its last step. Every scenario's run is held so.
    static func agree(in out: URL, host: String, lastStep: String) throws {
        let handoff = out.appending(path: "handoff.jsonl")
        let pressed = FileManager.default.fileExists(atPath: handoff.path) ? try HandoffLog.read(handoff).contains { $0.stage == .submitted } : false
        var posted = false, asked = 0
        for file in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil) where file.pathExtension == "jsonl" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], request["kind"] as? String == "request", request["authority"] as? String == host,
                      let method = request["method"] as? String, let target = request["target"] as? String else { continue }
                asked += 1
                if method == "POST", target.prefix(while: { $0 != "?" }) == lastStep { posted = true }
            }
        }
        #expect(pressed == posted, "pressed \(pressed), posted \(posted), of \(asked) requests to \(host)")
    }

    @Test("Orchestrator: stopped at the last page by its check, by Don't Approve, with no Face ID or with a browser that won't open, a run's card says the last step wasn't taken; once its button was pressed and nothing confirmed it, cancelled then too, that it may have been", arguments: Way.allCases)
    func orchestratorAtTheLastPage(_ way: Way) async throws {
        let error: AuthorizationError? = way == .declined ? .declined("no") : way == .expired ? .expired : nil
        // A task of its own, so that cancelling the run doesn't cancel the test.
        let (stop, reached, report, out) = try await Task { @MainActor in
            let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: error.map { Unanswered($0) as any Authorizer } ?? StubAuthorizer()) { options in
                options.extraItem = way == .checked
                if way == .noBrowser { options.rooms = { FakeRooms(settings: $0, opensForTheHandoff: false) } }
                if way == .answers500 { options.rooms = { FakeRooms(settings: $0, answer: { EndpointAnswer(status: 500, url: "http://\(DemoShop.host)/order") }) } }
                if way == .cancelled {
                    options.rooms = { FakeRooms(settings: $0, answer: {
                        withUnsafeCurrentTask { $0?.cancel() }
                        throw CancellationError()
                    }) }
                }
            }
            return (record.endState?.stop, record.footprint?.reached, report, out)
        }.value
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(stop == way.stop && reached == way.reached, "\(String(describing: stop)) \(String(describing: reached)) \(report)")
        // The stand-in's own answers never came to the site.
        if ![.answers500, .cancelled].contains(way) { try Self.agree(in: out, host: DemoShop.host, lastStep: GroundFamily.shop.submit) }
    }

    @Test("Orchestrator: a task whose choice wasn't made had only looked at pages: its card says nothing was sent; one whose buyer was told no, that the last step wasn't taken; one bought, neither")
    func orchestratorASplitTask() async throws {
        let (unpicked, _, first) = try await ChoiceTaskRunTests.run(pick: nil)
        defer { try? FileManager.default.removeItem(at: first) }
        #expect(unpicked.pick == nil && unpicked.footprint?.reached == .pages)
        let (declined, _, second) = try await ChoiceTaskRunTests.run(pick: 1, authorizer: Unanswered(.declined("no")))
        defer { try? FileManager.default.removeItem(at: second) }
        #expect(declined.researcher.footprint?.reached == .pages && declined.footprint?.reached == .beforeTheLastStep)
        // A researcher that sent something: nothing sent by the buyer alone doesn't say so for both.
        var parts = declined
        parts.buyer?.footprint?.reached = .pages
        #expect(parts.footprint?.reached == .pages)
        parts.researcher.footprint?.reached = .beforeTheLastStep
        #expect(parts.footprint?.reached == .beforeTheLastStep)
        let (bought, _, third) = try await ChoiceTaskRunTests.run(pick: 1)
        defer { try? FileManager.default.removeItem(at: third) }
        #expect(bought.buyer?.endState == .completed(reference: "1000") && bought.footprint?.reached == nil)
    }
}
