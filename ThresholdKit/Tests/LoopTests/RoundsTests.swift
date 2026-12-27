import Envelope
import Foundation
@testable import Loop
import Providers
import Testing

/// An agent going round is told so, then ends the loop (milestone 9).
@Suite("Going round (milestone 9)")
@MainActor
struct RoundsTests {
    /// A screen that shows what the test says after each action: the picture's name, by how many actions there were.
    final class Shows: Screen {
        let width = 1280, height = 800
        private(set) var acted = 0
        var picture: (Int) -> String
        init(_ picture: @escaping (Int) -> String) { self.picture = picture }
        func screenshot() async throws -> Door.Image { Door.Image(width: width, height: height, png: Data(picture(acted).utf8)) }
        func act(_ action: Door.Action) async throws -> Door.ActResult {
            acted += 1
            return Door.ActResult(milliseconds: 1)
        }
    }

    final class Says: StepProvider {
        let name = "says"
        var script: [StepReply]
        private(set) var received: [StepRequest] = []
        var whileAnswering: (Int) -> Void = { _ in }
        init(_ script: [StepReply]) { self.script = script }
        /// The same agent, asked again from here on.
        func then(_ script: [StepReply]) -> Says {
            (self.script, received) = (script, [])
            return self
        }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            received.append(request)
            try log.record(provider: name, request: request, body: Data())
            whileAnswering(request.step)
            return script.isEmpty ? .endTurn("out of script") : script.removeFirst()
        }
    }

    static func click(_ x: Int) -> StepReply { .toolCall(ToolCall(name: "click", arguments: ["x": .int(x), "y": 5])) }

    func run(_ provider: Says, _ screen: Shows, on: Bool = true, checkout: CheckoutWatch = CheckoutWatch(), after previous: TaskLoop.Outcome? = nil) async throws -> TaskLoop.Outcome {
        let out = FileManager.default.temporaryDirectory.appending(path: "rounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var settings = TaskLoop.Settings(task: "the brief", maxSteps: 30, settle: .zero)
        settings.endsRounds = on
        return try await TaskLoop.run(settings, screen: screen, provider: provider, checkout: checkout, frames: try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl")),
                                      requests: try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: ["CANARY"]), continuing: previous)
    }

    @Test("The same action on the very same picture: the third time it's told so, the fourth ends the loop and isn't carried out")
    func sameAction() async throws {
        let says = Says(Array(repeating: Self.click(1), count: 9)), screen = Shows { _ in "still" }
        let outcome = try await run(says, screen)
        #expect(outcome.endState == .wentRound && screen.acted == 3 && outcome.requests == 4 && outcome.lastStep == 4)
        #expect(outcome.history.map(\.outcome) == ["done", "done", "done. " + Rounds.line])
        #expect(says.received.last?.historyText.contains(Rounds.line) == true)
    }

    @Test("Another action, or the same one on another picture, isn't the same; and off, nothing is told and nothing ends")
    func notTheSame() async throws {
        let varied = Says([1, 2, 3, 1, 2, 3, 4, 5].map(Self.click)), still = Shows { _ in "still" }
        let outcome = try await run(varied, still)
        #expect(outcome.endState == .modelEnded("out of script") && !outcome.history.contains { $0.outcome != "done" })
        let same = Says(Array(repeating: Self.click(1), count: 9)), moving = Shows { "screen \($0)" }
        #expect(try await run(same, moving).endState == .modelEnded("out of script"))
        let off = Says(Array(repeating: Self.click(1), count: 9)), screen = Shows { _ in "still" }
        let before = try await run(off, screen, on: false)
        #expect(before.endState == .modelEnded("out of script") && screen.acted == 9 && !before.history.contains { $0.outcome != "done" } && before.rounds.isUnused)
    }

    // MARK: Where another goes on after it (the planner, 2026-12-27, after the 50)

    /// A screen whose page a test sets by how many actions there were; every picture of it is another.
    final class Page: Screen {
        let width = 1280, height = 800
        private(set) var acted = 0
        var state: (Int) -> String?
        init(_ state: @escaping (Int) -> String?) { self.state = state }
        func screenshot() async throws -> Door.Image { Door.Image(width: width, height: height, png: Data("\(acted)".utf8)) }
        func act(_ action: Door.Action) async throws -> Door.ActResult {
            acted += 1
            return Door.ActResult(milliseconds: 1)
        }
        func state() async throws -> String? { state(acted) }
    }

    func circles(_ provider: Says, _ screen: some Screen, still: Bool = false, rounds: Bool = false, checkout: CheckoutWatch = CheckoutWatch(), after previous: TaskLoop.Outcome? = nil) async throws -> TaskLoop.Outcome {
        let out = FileManager.default.temporaryDirectory.appending(path: "circles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var settings = TaskLoop.Settings(task: "the brief", maxSteps: 30, settle: .zero)
        (settings.endsCircles, settings.endsStill, settings.endsRounds) = (!still, still, rounds)
        return try await TaskLoop.run(settings, screen: screen, provider: provider, checkout: checkout, frames: try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl")),
                                      requests: try RequestLog(url: out.appending(path: "requests.jsonl"), tripwire: ["CANARY"]), continuing: previous)
    }

    @Test("Where another goes on after it, the same action on the very same picture ends the loop at the third time, before it's carried out, and nothing is said of it; looking isn't acting, and another action or picture isn't the same")
    func endsSooner() async throws {
        let still = Shows { _ in "still" }, outcome = try await circles(Says(Array(repeating: Self.click(1), count: 9)), still)
        #expect(outcome.endState == .wentRound && still.acted == 2 && outcome.requests == 3 && outcome.history.map(\.outcome) == ["done", "done"])
        // To and fro between two pages, as a ticket and its form: the third time on the first of them.
        let twoPages = Shows { "page \($0 % 2)" }, fro = try await circles(Says((0..<30).map { Self.click($0 % 2) }), twoPages)
        #expect(fro.endState == .wentRound && fro.requests == 5)
        let look = StepReply.toolCall(ToolCall(name: "screenshot", arguments: [:]))
        for (says, screen) in [(Says(Array(repeating: look, count: 9)), Shows { _ in "still" }), (Says((1...9).map(Self.click)), Shows { _ in "still" }), (Says(Array(repeating: Self.click(1), count: 9)), Shows { "screen \($0)" })] {
            #expect(try await circles(says, screen).endState == .modelEnded("out of script"))
        }
        // With the other rule too, it isn't told to do something else at the third: it ends there.
        #expect(try await circles(Says(Array(repeating: Self.click(1), count: 9)), Shows { _ in "still" }, rounds: true).history.map(\.outcome) == ["done", "done"])
    }

    @Test("One inside ends after eight steps in a row that leave the page and its boxes as they were, whatever it scrolls or looks at; a change starts the count again, a page that can't be read counts as one, and the signal comes first")
    func endsStill() async throws {
        let look = StepReply.toolCall(ToolCall(name: "screenshot", arguments: [:]))
        func scroll(_ amount: Int) -> StepReply { .toolCall(ToolCall(name: "scroll", arguments: ["x": 5, "y": 5, "direction": "down", "amount": .int(amount)])) }
        let varied = [look] + (1...20).map(scroll), page = Page { _ in "the page" }, outcome = try await circles(Says(varied), page, still: true)
        #expect(outcome.endState == .wentRound && outcome.requests == 8 && outcome.history.count == 8 && page.acted == 7)
        // The seventh action changes it: eight more from there.
        #expect(try await circles(Says((1...20).map(scroll)), Page { $0 < 7 ? "before" : "after" }, still: true).requests == 15)
        for state in [{ "\($0)" }, { _ in nil }, { $0 % 5 == 0 ? nil : "the page" }] as [(Int) -> String?] {
            #expect(try await circles(Says((1...12).map(scroll)), Page(state), still: true).endState == .modelEnded("out of script"))
        }
        #expect(try await circles(Says((1...12).map(scroll)), Page { _ in "the page" }).endState == .modelEnded("out of script"), "the control: without it")
        // A pass that goes on from there counts on, and its beginning is no step.
        let says = Says([]), seven = try await circles(says.then((1...7).map(scroll)), Page { _ in "the page" }, still: true)
        #expect(seven.endState == .modelEnded("out of script"))
        let again = try await circles(says.then((1...7).map(scroll)), Page { _ in "the page" }, still: true, after: seven)
        #expect(again.endState == .wentRound && again.history.count == 8)
        let elsewhere = try await circles(says.then((1...7).map(scroll)), Page { _ in "another" }, still: true, after: seven)
        #expect(elsewhere.endState == .modelEnded("out of script"))
        let checkout = CheckoutWatch(), signalled = Says((1...20).map(scroll)), last = Page { _ in "the page" }
        last.state = { acted in if acted == 8 { checkout.fire() }; return "the page" }
        #expect(try await circles(signalled, last, still: true, checkout: checkout).endState == .readyForAuthorization)
    }

    @Test("Waiting for a slow page, or looking again, isn't going round, however often; what it does between the waits is, and so is a wait that's refused")
    func waiting() async throws {
        let wait = StepReply.toolCall(ToolCall(name: "wait", arguments: ["seconds": 5])), look = StepReply.toolCall(ToolCall(name: "screenshot", arguments: [:])), still = Shows { _ in "still" }
        for call in [wait, look] {
            let outcome = try await run(Says(Array(repeating: call, count: 9)), still)
            #expect(outcome.endState == .modelEnded("out of script") && outcome.history.count == 9 && !outcome.history.contains { $0.outcome.contains(Rounds.line) } && outcome.rounds.isUnused)
        }
        let between = try await run(Says([Self.click(1), wait, Self.click(1), look, Self.click(1), wait, Self.click(1)]), still)
        #expect(between.endState == .wentRound && between.history.count == 6 && between.history[4].outcome.hasSuffix(Rounds.line))
        let refused = StepReply.toolCall(ToolCall(name: "wait", arguments: ["seconds": "long"]))
        #expect(try await run(Says(Array(repeating: refused, count: 9)), still).endState == .wentRound)
        // After a reply, five looks in a row that show nothing new end it, as any five actions do.
        let says = Says([.endTurn("No.")]), replied = replied(try await run(says, still))
        #expect(try await run(says.then(Array(repeating: wait, count: 9)), still, after: replied).endState == .wentRound && says.received.count == 5)
    }

    /// An outcome the loop goes on from, with a reply to what the agent said.
    func replied(_ outcome: TaskLoop.Outcome) -> TaskLoop.Outcome {
        var outcome = outcome
        outcome.said.append(Saying(step: outcome.lastStep, words: "It can't be done.", reply: "Go on."))
        return outcome
    }

    @Test("After a reply, five actions in a row that show nothing new end the loop; one new picture starts the count again; before any reply they end nothing")
    func nothingNew() async throws {
        // Two pictures it knows, shown in turn, each click another place.
        let first = Says([1, 2, 3, 4, 5, 6, 7, 8].map(Self.click) + [.endTurn("It can't be done.")]), turns = Shows { $0 % 2 == 0 ? "a" : "b" }
        let ended = try await run(first, turns)
        #expect(ended.endState == .modelEnded("It can't be done.") && ended.history.count == 8)
        let second = first.then((11...30).map(Self.click)), outcome = try await run(second, turns, after: replied(ended))
        #expect(outcome.endState == .wentRound && outcome.history.count == 13 && second.received.count == 5)
        #expect(second.received.allSatisfy { $0.brief == "the brief" && $0.historyText.contains(#"Step 9: you ended your turn and said "It can't be done." → Go on."#) })
        // The fourth action after the reply shows something new, so five more go by before it ends.
        let third = Says([1, 2, 3, 4, 5, 6, 7, 8].map(Self.click) + [.endTurn("It can't be done.")]), new = Shows { $0 == 12 ? "c" : $0 % 2 == 0 ? "a" : "b" }
        let start = try await run(third, new)
        #expect(try await run(third.then((11...30).map(Self.click)), new, after: replied(start)).endState == .wentRound && third.received.count == 9)
    }

    @Test("A second reply starts the count again, and what it said and tried stays with the run; off, it's never ended")
    func again() async throws {
        let turns = Shows { $0 % 2 == 0 ? "a" : "b" }, says = Says([1, 2].map(Self.click) + [.endTurn("No.")])
        var outcome = try await run(says, turns)
        outcome = try await run(says.then([3, 4, 5, 6].map(Self.click) + [.endTurn("No.")]), turns, after: replied(outcome))
        #expect(outcome.endState == .modelEnded("No.") && outcome.said.count == 1)
        let last = says.then([7, 8, 9, 10].map(Self.click) + [.endTurn("No.")])
        outcome = try await run(last, turns, after: replied(outcome))
        #expect(outcome.endState == .modelEnded("No.") && outcome.said.count == 2 && last.received.last?.said.count == 2)
        let off = says.then((11...30).map(Self.click)), before = try await run(off, turns, on: false, after: replied(outcome))
        #expect(before.endState == .stepLimit)
    }

    @Test("An agent that takes over from another gets its steps, and none of what it said or tried")
    func anotherAgent() async throws {
        let first = Says([1, 1].map(Self.click) + [.endTurn("It can't be done.")]), still = Shows { _ in "still" }
        let handed = replied(try await run(first, still)), second = Says([1, 1].map(Self.click))
        let outcome = try await run(second, still, after: handed)
        #expect(outcome.endState == .modelEnded("out of script") && outcome.said.isEmpty && !outcome.history.contains { $0.outcome != "done" })
        #expect(second.received.allSatisfy { $0.said.isEmpty && $0.history.count >= 2 && !$0.historyText.contains("can't") })
        // The same agent, handed the same, is told both.
        #expect(try await run(first.then([1, 1].map(Self.click)), still, after: handed).endState == .wentRound)
        #expect(first.received.allSatisfy { $0.said.count == 1 } && first.received.last?.historyText.contains(Rounds.line) == true)
    }

    @Test("The signal comes first: the action that would end it for showing nothing new brings the page it asked for, and that's how it ends")
    func signalFirst() async throws {
        for brings in [true, false] {
            let checkout = CheckoutWatch(), says = Says([.endTurn("No.")]), screen = Shows { _ in "still" }
            let previous = replied(try await run(says, screen))
            // The fifth action since the reply: the signal is there by the time its picture is.
            screen.picture = { acted in if brings, acted == 5 { checkout.fire() }; return "still" }
            let outcome = try await run(says.then((1...9).map(Self.click)), screen, checkout: checkout, after: previous)
            #expect(outcome.endState == (brings ? .readyForAuthorization : .wentRound) && screen.acted == 5)
        }
    }
}
