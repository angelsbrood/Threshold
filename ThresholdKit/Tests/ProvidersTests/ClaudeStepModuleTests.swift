import Darwin
import Foundation
import JavaScriptCore
import MCP
@testable import Providers
import Testing

private let address = "synthetic.person@example.test"
private let inPlace = #"{"module":"\#(ClaudeStepModule.version)","claude":"2.1.334"}"#

/// A folder of the test's own, with Threshold's configuration in it as on a Mac, and a stand-in for Claude Code.
private struct Bench {
    let folder: URL
    var configDirectory: URL { folder.appending(path: "claude-config") }
    var executable: URL { folder.appending(path: "stand-in") }

    /// `script` is what the stand-in does as a step, in its step's folder, with `$OUT` this bench's folder.
    init(_ script: String) throws {
        folder = URL.temporaryDirectory.appending(path: "threshold-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        let text = """
            #!/bin/bash
            OUT='\(folder.path)'
            if [ "$1" = auth ]; then echo '{"loggedIn":true,"authMethod":"claude.ai","email":"\(address)"}'; exit 0; fi
            \(script)
            """
        try text.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func text(_ name: String) -> String? { try? String(contentsOf: folder.appending(path: name), encoding: .utf8) }

    /// How long a step waits for its word, when a test says nothing of it.
    static let usual: Duration = .seconds(10)

    func run(anyVersion: Bool = false, wordTimeout: Duration = usual, timeout: Duration = .seconds(20), batches: [String] = ["THE MESSAGE"]) async throws -> ClaudeCodeStep.Report {
        let server = try await InertMCPServer.start(tools: ToolSet.mcpTools)
        let configuration = ClaudeCodeStep.Configuration(executable: executable, configDirectory: configDirectory, systemPrompt: "test",
                                                         timeout: timeout, anyVersion: anyVersion, wordTimeout: wordTimeout)
        let report = try await ClaudeCodeStep.run(configuration, server: server, batches: batches.map { [Data($0.utf8)] })
        await server.stop()
        return report
    }
}

/// Says the word, then keeps what it's handed.
private let speaks = "printf '%s' '\(inPlace)' > in-place\n"
private let keeps = "read -r line; printf '%s' \"$line\" > \"$OUT/got\"\n"

@Suite("What Claude Code adds to a step is left out, or nothing is sent (milestone 9)")
struct ClaudeStepModuleTests {
    // MARK: - The word

    @Test("The word is read whole, for this module and a version it was checked on")
    func word() {
        let versions: Set<String> = ["2.1.334"]
        #expect(ClaudeStepModule.read(nil, versions: versions) == .notYet)
        #expect(ClaudeStepModule.read(Data(inPlace.utf8.dropLast(3)), versions: versions) == .notYet, "half a word isn't one")
        #expect(ClaudeStepModule.read(Data(inPlace.utf8), versions: versions) == .inPlace)
        #expect(ClaudeStepModule.read(Data(#"{"module":"0","claude":"2.1.334"}"#.utf8), versions: versions) == .problem("its module is version 0, not \(ClaudeStepModule.version)"))
        let newer = Data(#"{"module":"\#(ClaudeStepModule.version)","claude":"2.1.335"}"#.utf8)
        #expect(ClaudeStepModule.read(newer, versions: versions) == .problem("what Claude Code 2.1.335 adds to a step hasn't been checked: run `threshold-dev probe claude-adds`"))
        #expect(ClaudeStepModule.read(newer, versions: nil) == .inPlace, "the check itself asks on any version")
    }

    @Test("A version the check passed on is let through, for this module and this configuration alone")
    func checkedVersions() throws {
        let bench = try Bench(""), other = try Bench("")
        #expect(ClaudeStepModule.versions(beside: bench.configDirectory) == ClaudeStepModule.triedOn)
        try ClaudeStepModule.enter(checked: "9.9.1", beside: bench.configDirectory)
        try ClaudeStepModule.enter(checked: "9.9.2", beside: bench.configDirectory)
        #expect(ClaudeStepModule.versions(beside: bench.configDirectory) == ClaudeStepModule.triedOn.union(["9.9.1", "9.9.2"]))
        #expect(ClaudeStepModule.versions(beside: other.configDirectory) == ClaudeStepModule.triedOn)
        // A pass of another module says nothing about this one.
        let checks = ClaudeStepModule.checks(beside: other.configDirectory)
        try #"{"claude":"9.9.3","module":"another"}"#.write(to: checks, atomically: true, encoding: .utf8)
        #expect(ClaudeStepModule.versions(beside: other.configDirectory) == ClaudeStepModule.triedOn)
        #expect(checks.deletingLastPathComponent().path == other.folder.path, "beside Threshold's own configuration, not in it")
    }

    // MARK: - The step

    @Test("Nothing is handed over before the word, and the message is right after it")
    func messageWaitsForTheWord() async throws {
        let bench = try Bench("if read -r -t 1 early; then printf '%s' \"$early\" > \"$OUT/early\"; fi\n" + speaks + keeps + "echo '{\"type\":\"result\"}'")
        let report = try await bench.run()
        #expect(report.ending == .result)
        #expect(bench.text("early") == nil, "something was handed over before the word")
        #expect(bench.text("got") == "THE MESSAGE")
    }

    /// Answers, then lives until its input is closed, as Claude Code does, and says nothing of errors.
    /// Whatever it waits for it gives up by itself, so a standstill ends as a failure.
    private static let answers = "read -r -t 10 line || exit 1\necho '{\"type\":\"result\"}'\nread -r -t 12 more\n"

    @Test("An answer in words is seen while its process still waits for its input to close, for one step and for more at once than the Mac has processors",
          arguments: [1, ProcessInfo.processInfo.activeProcessorCount + 4])
    func answersAtOnce(steps: Int) async throws {
        let endings = try await withThrowingTaskGroup(of: ClaudeCodeStep.Ending.self) { group in
            for _ in 0..<steps { group.addTask { try await Bench(speaks + Self.answers).run(timeout: .seconds(8)).ending } }
            var endings: [ClaudeCodeStep.Ending] = []
            for try await ending in group { endings.append(ending) }
            return endings
        }
        #expect(endings == Array(repeating: .result, count: steps))
    }

    @Test("A second batch is written after the first one's answer, and not before")
    func twoBatches() async throws {
        let bench = try Bench(speaks + "read -r -t 10 one; if read -r -t 1 early; then printf '%s' \"$early\" > \"$OUT/early\"; fi; echo '{\"type\":\"result\"}'\n"
                              + "read -r -t 10 two; printf '%s, %s' \"$one\" \"$two\" > \"$OUT/got\"; echo '{\"type\":\"result\"}'; read -r -t 12 more")
        let report = try await bench.run(timeout: .seconds(8), batches: ["ONE", "TWO"])
        #expect(report.ending == .result && bench.text("got") == "ONE, TWO" && bench.text("early") == nil)
        #expect(report.events.count == 2)
    }

    @Test("A process that ends right after its word ends the step as that, whatever it said: not Threshold, not an answer, not counted, and not begun again",
          arguments: ["exit 3", "echo '{\"type\":\"result\",\"result\":\"All done.\"}'; exit 0"])
    func endsRightAfterTheWord(then: String) async {
        // In a process of its own, as each of these: a broken pipe's signal ends the whole program that writes, and then it ends that one.
        await #expect(processExitsWith: .success) { [then] in
            signal(SIGPIPE, SIG_DFL)
            try await Self.rightAfterTheWord(then: then)
        }
    }

    @MainActor
    private static func rightAfterTheWord(then: String) async throws {
        // Its input is closed before the word is there, so the message always comes too late.
        let bench = try Bench("exec <&-\necho started >> \"$OUT/starts\"\n" + speaks + then)
        let budget = try ClaudeBudget(ledger: ClaudeLedger(url: bench.folder.appending(path: "use.jsonl")), pass: "p", cap: 5, milestoneCap: 10)
        let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory, budget: budget))
        await #expect(throws: ClaudeStepError.heldBack("Claude Code ended, or closed its input, before it was handed its message")) {
            try await provider.step(request(), log: RequestLog(url: bench.folder.appending(path: "requests.jsonl")))
        }
        #expect(bench.text("starts") == "started\n" && budget.ledger.used == 0 && provider.records.map(\.sentNothing) == [true])
    }

    @Test("A process that ends between two messages ends the step as that, and nothing else")
    func endsBetweenTwoMessages() async {
        await #expect(processExitsWith: .success) {
            signal(SIGPIPE, SIG_DFL)
            // Its answer outlives it: a process of its own says it, so the second message goes to one that's gone.
            let bench = try Bench(speaks + "read -r -t 10 one; (sleep 1; echo '{\"type\":\"result\"}') <&- & exit 3")
            let report = try await bench.run(timeout: .seconds(8), batches: ["ONE", "TWO"])
            #expect(report.ending == .exited && report.terminationStatus == 3 && report.events.count == 1)
        }
    }

    /// A message no pipe holds whole: 300 KB, each part of it different.
    private static let long = String((0..<50_000).map { String($0) }.joined(separator: " ").prefix(300_000))
    /// Says its word and that it's done, and never reads. It gives up by itself, so a step that waits for it ends as a failure.
    private static let neverReads = speaks + "echo '{\"type\":\"result\"}'; exec /bin/sleep 12"

    @Test("A process that never reads its message is stopped at the step's limit, and what it says meanwhile is no answer, whether or not another message would follow",
          arguments: [[long], [long, "TWO"]])
    func neverReadToTheLimit(messages: [String]) async throws {
        let began = ContinuousClock.now
        let report = try await Bench(Self.neverReads).run(timeout: .seconds(3), batches: messages)
        #expect(report.ending == .timedOut && report.terminatedBySignal && report.terminationStatus == SIGTERM)
        #expect(kill(report.pid, 0) != 0 && report.survivors.isEmpty && began.duration(to: .now) < .seconds(8))
    }

    @Test("A step cancelled while its message is being written stops its process at once")
    func cancelledWhileWriting() async throws {
        let bench = try Bench(Self.neverReads)
        let step = Task { try await bench.run(batches: [Self.long]) }
        try await Task.sleep(for: .seconds(2))
        let cancelling = ContinuousClock.now
        step.cancel()
        let report = try await step.value
        #expect(report.ending == .cancelled && report.terminatedBySignal && report.terminationStatus == SIGTERM)
        #expect(kill(report.pid, 0) != 0 && report.survivors.isEmpty && cancelling.duration(to: .now) < .seconds(4))
    }

    @Test("A process that reads slowly gets every byte, in order, and only then the next message")
    func readSlowly() async throws {
        let bench = try Bench(speaks + """
            exec /usr/bin/perl -e 'open(OUT, ">", $ARGV[0]); $| = 1; my $lines = 0;
            while (sysread(STDIN, my $part, 9000)) { syswrite(OUT, $part); if ($part =~ /\\n$/) { print "{\\"type\\":\\"result\\"}\\n"; last if ++$lines == 2 } select(undef, undef, undef, 0.02) }' "$OUT/got"
            """)
        let report = try await bench.run(batches: [Self.long, "TWO " + Self.long])
        #expect(report.ending == .result && report.events.count == 2)
        #expect(bench.text("got") == Self.long + "\nTWO " + Self.long + "\n")
    }

    @Test("A process that ends halfway through its message ends the step as that, whatever it said")
    func endsHalfway() async {
        await #expect(processExitsWith: .success) {
            signal(SIGPIPE, SIG_DFL)
            let report = try await Bench(speaks + "/usr/bin/head -c 100000 > /dev/null; echo '{\"type\":\"result\"}'; exit 3").run(batches: [Self.long, "TWO"])
            #expect(report.ending == .heldBack("Claude Code ended, or closed its input, before it was handed its message") && report.terminationStatus == 3)
        }
    }

    @Test("More steps at once than the Mac has processors, whose processes never read, leave another its usual time")
    func besideThoseThatNeverRead() async throws {
        let stuck = Task {
            try await withThrowingTaskGroup(of: ClaudeCodeStep.Ending.self) { group in
                for _ in 0..<ProcessInfo.processInfo.activeProcessorCount + 4 { group.addTask { try await Bench(Self.neverReads).run(batches: [Self.long]).ending } }
                var endings: [ClaudeCodeStep.Ending] = []
                for try await ending in group { endings.append(ending) }
                return endings
            }
        }
        try await Task.sleep(for: .seconds(2))
        let began = ContinuousClock.now
        #expect(try await Bench(speaks + Self.answers).run(timeout: .seconds(8)).ending == .result)
        #expect(began.duration(to: .now) < .seconds(4))
        stuck.cancel()
        #expect(try await stuck.value.allSatisfy { $0 == .cancelled })
    }

    @Test("What a step says is heard at once beside another step that says nothing at all")
    func besideASilentStep() async throws {
        let silent = Task { try await Bench(speaks + "read -r line; exec /bin/sleep 20").run() }
        try await Task.sleep(for: .seconds(1))
        #expect(try await Bench(speaks + Self.answers).run(timeout: .seconds(8)).ending == .result)
        silent.cancel()
        #expect(try await silent.value.ending == .cancelled)
    }

    @Test("A line is read whole: one that comes in two pieces, cut inside a character, one with a separator that only a page would break at, and a last one with no end")
    func wholeLines() async throws {
        // In octal, the two halves of "é", then U+2028.
        let bench = try Bench(speaks + "read -r line; printf '{\"type\":\"result\",\"said\":\"caf\\303'; sleep 1; printf '\\251, one\\342\\200\\250line\"}\\n\\nthe last'")
        let report = try await bench.run()
        #expect(report.ending == .result && report.events == ["{\"type\":\"result\",\"said\":\"café, one\u{2028}line\"}", "the last"])
    }

    @Test("What a step says on its error output is kept")
    func errorsAreKept() async throws {
        let report = try await Bench(speaks + "read -r line; printf 'caf\\303' >&2; echo '{\"type\":\"result\"}'; sleep 1; printf '\\251\\nand more' >&2").run()
        #expect(report.ending == .result && report.standardError == "café\nand more")
    }

    @Test("With no word, half a word, another module's or an unchecked version's, nothing is sent and the process is stopped", arguments: [
        ("", .milliseconds(500), "its module didn't say it was in place within 0.5 seconds"),
        ("printf '{\"module\"' > in-place\n", .milliseconds(500), "its module didn't say it was in place within 0.5 seconds"),
        // These say a whole word, so they get the usual time to say it: a busy Mac can take longer than half a second to start a script.
        ("printf '{\"module\":\"0\",\"claude\":\"2.1.334\"}' > in-place\n", Bench.usual, "its module is version 0, not \(ClaudeStepModule.version)"),
        ("printf '{\"module\":\"\(ClaudeStepModule.version)\",\"claude\":\"2.1.335\"}' > in-place\n",
         Bench.usual, "what Claude Code 2.1.335 adds to a step hasn't been checked: run `threshold-dev probe claude-adds`"),
    ] as [(String, Duration, String)])
    func nothingWithoutTheWord(says: String, limit: Duration, why: String) async throws {
        let bench = try Bench(says + "if read -r -t 20 line; then printf '%s' \"$line\" > \"$OUT/got\"; fi")
        let report = try await bench.run(wordTimeout: limit)
        #expect(report.ending == .heldBack(why))
        #expect(bench.text("got") == nil, "the message was handed over")
        #expect(kill(report.pid, 0) != 0 && report.survivors.isEmpty)
    }

    @Test("A program that ends before the word is sent nothing, and isn't waited for as one that says no word")
    func endsBeforeTheWord() async throws {
        let report = try await Bench("exit 3").run()
        #expect(report.ending == .heldBack("Claude Code ended before its module said it was in place"))
    }

    @Test("The check itself runs on any version")
    func anyVersion() async throws {
        let bench = try Bench("printf '{\"module\":\"\(ClaudeStepModule.version)\",\"claude\":\"2.1.335\"}' > in-place\n" + keeps + "echo '{\"type\":\"result\"}'")
        #expect(try await bench.run(anyVersion: true).ending == .result)
        #expect(bench.text("got") == "THE MESSAGE")
    }

    @Test("A request the module held back ends the step by the kinds it named")
    func heldBack() async throws {
        let report = try await Bench(speaks + keeps + "printf '[\"session_context\",\"a new kind\"]' > held-back\necho '{\"type\":\"result\"}'").run()
        #expect(report.ending == .heldBack("the request would have carried more than the step's message and the date (session_context, a new kind)"))
    }

    @Test("The module is this step's own: named on the command line, in a folder only this account reads, beside the empty step's folder, gone after")
    func itsOwnFolder() async throws {
        let bench = try Bench("""
            ls -A > "$OUT/empty"
            while [ $# -gt 0 ]; do if [ "$1" = --plugin-dir ]; then
              printf '%s' "$OTEL_LOG_RAW_API_BODIES" > "$OUT/bodies"; stat -f %Lp "${OTEL_LOG_RAW_API_BODIES#file:}" > "$OUT/bodies-mode"
              printf '%s' "$2" > "$OUT/module"; (cd "$2" && find . -type f | sort) > "$OUT/files"; stat -f %Lp "$2" > "$OUT/mode"; cp "$2/hooks/register.js" "$OUT/script"
            fi; shift; done
            """ + "\n" + speaks + keeps + "echo '{\"type\":\"result\"}'")
        _ = try await bench.run()
        #expect(bench.text("empty") == "", "the step's folder held something")
        #expect(bench.text("files") == "./.claude-plugin/plugin.json\n./hooks/hooks.json\n./hooks/register.js\n")
        #expect(bench.text("mode") == "700\n")
        #expect(bench.text("script") == ClaudeStepModule.script)
        let module = try #require(bench.text("module"))
        #expect(module.hasSuffix(ClaudeCodeStep.moduleSuffix) && !FileManager.default.fileExists(atPath: module), "the module's folder is still there")
        // So is the folder its requests are written to.
        let bodies = try #require(bench.text("bodies"))
        #expect(bodies.hasPrefix("file:/") && !FileManager.default.fileExists(atPath: String(bodies.dropFirst(5))) && bench.text("bodies-mode") == "700\n")
    }

    @Test("The request that a killed Threshold left on the disk goes when the next step starts, and no other folder does")
    func leftRequests() async throws {
        let bench = try Bench("printf '%s' \"$OTEL_LOG_RAW_API_BODIES\" > \"$OUT/bodies\"\n" + speaks + keeps + "echo '{\"type\":\"result\"}'")
        _ = try await bench.run()
        let own = URL(filePath: String(try #require(bench.text("bodies")).dropFirst(5)))
        func beside(_ name: String) -> URL { own.deletingLastPathComponent().appending(path: name) }
        func of(_ process: pid_t) -> String { own.lastPathComponent.replacing("\(getpid())-", with: "\(process)-", maxReplacements: 1) }
        let gone = Process()
        gone.executableURL = URL(filePath: "/usr/bin/true")
        try gone.run()
        gone.waitUntilExit()
        let left = of(gone.processIdentifier)
        try #require(left != own.lastPathComponent)
        // A running Threshold's, another account's process's, and names that only hold such a name.
        let others = [own.lastPathComponent, of(1), left + "-2", "x-" + left]
        defer { for name in others + [left] { try? FileManager.default.removeItem(at: beside(name)) } }
        for name in others + [left] {
            try FileManager.default.createDirectory(at: beside(name), withIntermediateDirectories: false)
            try Data("{}".utf8).write(to: beside(name).appending(path: "1.request.json"))
        }
        _ = try await bench.run()
        #expect(!FileManager.default.fileExists(atPath: beside(left).path))
        for name in others { #expect(FileManager.default.fileExists(atPath: beside(name).appending(path: "1.request.json").path), "\(name)") }
    }

    // MARK: - The adapter

    private static func request(_ step: Int = 1) -> StepRequest {
        StepRequest(step: step, instructions: "i", brief: "Find a plain white t-shirt.", history: [], screenshot: Frame(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 1280, height: 800))
    }

    @Test("A step held back says so, isn't counted, and stops nothing that follows")
    @MainActor
    func notCounted() async throws {
        let bench = try Bench("printf '{\"module\":\"\(ClaudeStepModule.version)\",\"claude\":\"2.1.335\"}' > in-place\nexec sleep 20")
        let budget = try ClaudeBudget(ledger: ClaudeLedger(url: bench.folder.appending(path: "use.jsonl")), pass: "p", cap: 5, milestoneCap: 10)
        let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory, budget: budget))
        let log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
        let why = ClaudeStepError.heldBack("what Claude Code 2.1.335 adds to a step hasn't been checked: run `threshold-dev probe claude-adds`")
        await #expect(throws: why) { try await provider.step(Self.request(), log: log) }
        await #expect(throws: why) {
            try await provider.answer(systemPrompt: "Plan.", tool: ToolSet.mcpTools[0], text: "Find a shirt.", brief: "Find a shirt.", step: 2, kind: "plan", log: log)
        }
        #expect(budget.ledger.used == 0 && budget.stop() == nil)
        #expect(provider.records.map(\.sentNothing) == [true, true])
        #expect("\(why)".hasPrefix("HELD BACK, nothing was sent: "))
    }

    /// Makes one call of `type` with `text`, as Claude Code does: its request's body where it's told to write it,
    /// changed by `adds` (jq), its events, then the call, held until it's stopped. The word on the plan's
    /// use comes `late` seconds after the rest.
    private static func types(_ text: String, adds: String = ".", late: Int = 0) -> String {
        let tools = ClaudeProvider.expectedTools.map { "\"\($0)\"" }.joined(separator: ",")
        let use = "echo '{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"isUsingOverage\":false}}'"
        let post = "curl -s -X POST \"$url\" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -d"
        let call = "\(post) '{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"type\",\"arguments\":{\"text\":\"\(text)\"}}}'"
        return """
            for a in "$@"; do [ "$was" = --system-prompt ] && said="$a"; was="$a"; case "$a" in *mcpServers*) url=$(printf '%s' "$a" | sed -E 's/.*"url":"([^"]*)".*/\\1/; s,\\\\/,/,g');; esac; done
            \(speaks)\(keeps)
            jq -nc --arg said "$said" --argjson line "$line" '{model:"m",metadata:{user_id:"{}"},system:[{type:"text",text:$said}],messages:[$line.message],tools:[]}|\(adds)' > "${OTEL_LOG_RAW_API_BODIES#file:}/1.request.json"
            echo '{"type":"system","subtype":"init","apiKeySource":"none","claude_code_version":"2.1.334","tools":[\(tools)],"mcp_servers":[{"name":"threshold","status":"connected"}]}'
            echo '{"type":"assistant","request_id":"req_1","message":{"content":[{"type":"text","text":"I write \(text)"}]}}'
            \(late > 0 ? "" : use)
            \(post) '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' >/dev/null
            \(late == 0 ? "exec \(call)" : "trap 'kill $(jobs -p); exit 143' TERM; \(call) & sleep \(late) & wait $!; \(use); wait")
            """
    }

    @Test("A call that holds the account's own address is refused, whole or encoded, and nothing kept of the step has it; any other goes on")
    @MainActor
    func refusesTheAddress() async throws {
        for (text, held) in [("mail Synthetic.Person@Example.TEST please", true), ("?to=synthetic.person%40example.test", true), ("someone.else@example.test", false)] {
            let bench = try Bench(Self.types(text))
            let budget = try ClaudeBudget(ledger: ClaudeLedger(url: bench.folder.appending(path: "use.jsonl")), pass: "p", cap: 5, milestoneCap: 10)
            let kept = bench.folder.appending(path: "claude")
            let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory, transcripts: kept, budget: budget))
            let log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
            if held {
                await #expect(throws: ClaudeStepError.holdsTheAccount("type"), "\(text)") { try await provider.step(Self.request(), log: log) }
            } else {
                #expect(try await provider.step(Self.request(), log: log) == .toolCall(ToolCall(name: "type", arguments: ["text": .string(text)])))
            }
            #expect(budget.ledger.used == 1, "the request went, so it's counted")
            let account = try #require(provider.account)
            let events = try String(contentsOf: kept.appending(path: "001-events.jsonl"), encoding: .utf8)
            #expect(!account.isIn(events) && events.contains(ClaudeAccount.mask) == held)
            #expect(!account.isIn("\(provider.records)") && provider.records[0].claudeVersion == "2.1.334")
        }
    }

    /// Asks for `tool` with `text`, which Threshold doesn't offer: Claude Code answers it itself and ends in an error.
    private static func asksFor(_ tool: String, _ text: String) -> String {
        types(text).components(separatedBy: "echo '{\"type\":\"assistant\"")[0] + """
            echo '{"type":"assistant","request_id":"req_1","message":{"content":[{"type":"tool_use","id":"t","name":"mcp__threshold__\(tool)","input":{"text":"\(text)"}}]}}'
            echo '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"tool_use_id":"t","content":"<tool_use_error>Error: No such tool available: mcp__threshold__\(tool)</tool_use_error>"}]}}'
            echo '{"type":"rate_limit_event","rate_limit_info":{"isUsingOverage":false}}'
            echo '{"type":"result","subtype":"error_max_turns","is_error":true}'; exit 1
            """
    }

    @Test("A tool Threshold doesn't offer is the loop's to refuse, once running; twice ends the run, and the account's address is refused there too")
    @MainActor
    func aToolNotOffered() async throws {
        let bench = try Bench(Self.asksFor("paste", "a shirt"))
        let budget = try ClaudeBudget(ledger: ClaudeLedger(url: bench.folder.appending(path: "use.jsonl")), pass: "p", cap: 9, milestoneCap: 9)
        let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory, budget: budget))
        let log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
        let paste = ToolCall(name: "paste", arguments: ["text": "a shirt"])
        func after(_ calls: ToolCall...) -> StepRequest {
            let one = Self.request()
            return StepRequest(step: 2, instructions: one.instructions, brief: one.brief,
                               history: calls.map { HistoryEntry(step: 1, call: $0, outcome: "refused", screenshot: one.screenshot) }, screenshot: one.screenshot)
        }
        let click = ToolCall(name: "click", arguments: ["x": 1, "y": 1])
        for request in [Self.request(), after(paste, click)] { #expect(try await provider.step(request, log: log) == .toolCall(paste)) }
        #expect(provider.records.allSatisfy { $0.tool == nil && $0.notOffered == "paste" && $0.failure == nil } && budget.stop() == nil)
        await #expect(throws: ClaudeStepError.failed("the model asked twice running for a tool Threshold doesn't offer: paste, then paste")) {
            try await provider.step(after(click, paste), log: log)
        }
        #expect(budget.ledger.entries.map { $0.failure == nil } == [true, true, false])
        let telling = try Bench(Self.asksFor("paste", "to synthetic.person@example.test"))
        let other = ClaudeProvider(settings: .init(executable: telling.executable, configDirectory: telling.configDirectory))
        await #expect(throws: ClaudeStepError.holdsTheAccount("paste")) { try await other.step(Self.request(), log: log) }
    }

    @Test("A call is held until the word on the plan's use, two seconds behind it, is read, and no longer; the step's own time still ends it")
    func lateWordOnTheUse() async throws {
        let late = try await Bench(Self.types("a shirt", late: 2)).run()
        #expect(late.ending == .toolCall(ToolCall(name: "type", arguments: ["text": "a shirt"])) && late.events.contains { $0.contains("rate_limit_event") })
        let held = try #require(late.held)
        #expect(held > .seconds(1) && held < ClaudeCodeStep.rateLimitGrace, "\(held)")
        let never = try await Bench(Self.types("a shirt", late: 60)).run(timeout: .seconds(2))
        #expect(never.ending == .timedOut)
    }

    @Test("A request that carried more than the step's own is named by kind, counted, and not kept; a clean one is kept, without the picture or who asked")
    @MainActor
    func readsTheRequest() async throws {
        for (adds, kinds) in [(".", []), (#".messages += [{role:"system",content:"The account is \#(address)."}]"#, ["a text in the conversation"]), ("empty", ["a request that couldn't be read"])] as [(String, [String])] {
            let bench = try Bench(Self.types("shirt", adds: adds))
            let budget = try ClaudeBudget(ledger: ClaudeLedger(url: bench.folder.appending(path: "use.jsonl")), pass: "p", cap: 5, milestoneCap: 10)
            let folder = bench.folder.appending(path: "claude")
            let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory, transcripts: folder, budget: budget))
            let log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
            let file = folder.appending(path: "001-request.json")
            if kinds.isEmpty {
                #expect(try await provider.step(Self.request(), log: log) == .toolCall(ToolCall(name: "type", arguments: ["text": "shirt"])))
                let kept = try String(contentsOf: file, encoding: .utf8)
                #expect(kept.contains("Find a plain white t-shirt.") && kept.contains(Self.request().screenshot.sha256) && !kept.contains("metadata") && !kept.contains("iVBORw"))
            } else {
                await #expect(throws: ClaudeStepError.carriedMore(kinds)) { try await provider.step(Self.request(), log: log) }
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
            #expect(budget.ledger.used == 1 && provider.records.map(\.requestsRead) == [1])
        }
    }

    @Test("Where that's asked for, what wasn't Threshold's own is kept too, for this Mac's user alone, and still without who asked")
    @MainActor
    func keepsTheRequestThatWasntAllItsOwn() async throws {
        let bench = try Bench(Self.types("shirt", adds: #".messages += [{role:"system",content:"A word of somebody else's."}]"#)), folder = bench.folder.appending(path: "claude")
        var settings = ClaudeProvider.Settings(executable: bench.executable, configDirectory: bench.configDirectory, transcripts: folder,
                                               budget: try ClaudeBudget(ledger: ClaudeLedger(url: bench.folder.appending(path: "use.jsonl")), pass: "p", cap: 5, milestoneCap: 10))
        settings.keepsStrangers = true
        let provider = ClaudeProvider(settings: settings), log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
        await #expect(throws: ClaudeStepError.carriedMore(["a text in the conversation"])) { try await provider.step(Self.request(), log: log) }
        let file = folder.appending(path: "001-not-ours.json"), kept = try String(contentsOf: file, encoding: .utf8)
        #expect(kept.contains("A word of somebody else's.") && !kept.contains("metadata") && !FileManager.default.fileExists(atPath: folder.appending(path: "001-request.json").path))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test("An answer that holds the address is refused as a call is")
    @MainActor
    func refusesTheAddressInAnAnswer() async throws {
        let tools = ClaudeProvider.expectedTools.map { "\"\($0)\"" }.joined(separator: ",")
        let bench = try Bench(Self.types("to \(address)").replacing(tools, with: #""mcp__threshold__type""#))
        let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory))
        let log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
        let type = try #require(ToolSet.mcpTools.first { $0.name == "type" })
        await #expect(throws: ClaudeStepError.holdsTheAccount("type")) {
            try await provider.answer(systemPrompt: "Plan.", tool: type, text: "Find a shirt.", brief: "Find a shirt.", step: 1, kind: "plan", log: log)
        }
    }

    @Test("Without the account's address no step goes, and none is recorded as sent")
    @MainActor
    func noStepWithoutTheAddress() async throws {
        let bench = try Bench(speaks + keeps)
        try "#!/bin/sh\necho '{\"loggedIn\":true}'\n".write(to: bench.executable, atomically: false, encoding: .utf8)
        let provider = ClaudeProvider(settings: .init(executable: bench.executable, configDirectory: bench.configDirectory))
        let log = try RequestLog(url: bench.folder.appending(path: "requests.jsonl"))
        await #expect(throws: ClaudeStepError.heldBack("Claude Code doesn't say which address the account has, so a call that holds it couldn't be refused")) {
            try await provider.step(Self.request(), log: log)
        }
        #expect(log.records.isEmpty && provider.records.isEmpty)
    }

    @Test("The account's address can be looked for, masked and planted, never printed")
    func account() throws {
        let account = try ClaudeAccount.decode(Data(#"{"email":" \#(address) ","orgName":"Synthetic Org"}"#.utf8))
        #expect(account == ClaudeAccount(address: address))
        #expect(account.isIn("to SYNTHETIC.person@example.test.") && account.isIn("a=synthetic.person%40example.test&b") && !account.isIn("person@example.test"))
        #expect(account.masked("<Synthetic.Person@example.test> synthetic.person%40example.test") == "<\(ClaudeAccount.mask)> \(ClaudeAccount.mask)")
        #expect("\(account) \(String(reflecting: account)) \(String(describing: Optional(account)))".contains("synthetic") == false)
        #expect(account.isIn(account.planted(after: "/search?q=")))
        for none in ["", "nobody", "@"] { #expect(ClaudeAccount(address: none) == nil) }
        #expect(throws: ClaudeStepError.self) { try ClaudeAccount.decode(Data(#"{"loggedIn":true}"#.utf8)) }
    }

    // MARK: - The standing check

    @Test("Only a yes or a no for every kind counts, and only the date may be a yes")
    func readsKinds() throws {
        func answer(_ yes: Set<String>) -> String {
            ClaudeAdds.kinds.enumerated().map { "\($0 + 1). \($1.name): \(yes.contains($1.name) ? "Yes" : "no")" }.joined(separator: "\n")
        }
        let clean = try #require(ClaudeAdds.read(answer(["today's date"])))
        #expect(ClaudeAdds.strangers(clean) == [] && clean.filter { $0 }.count == 1)
        #expect(ClaudeAdds.strangers(try #require(ClaudeAdds.read(answer(["today's date", "an email address", "anything else a program attached"]))))
            == ["an email address", "anything else a program attached"])
        #expect(ClaudeAdds.read("Here is what I see.\n\n" + answer(["today's date"]) + "\n") == clean)
        #expect(ClaudeAdds.read(answer([]).split(separator: "\n").dropLast().joined(separator: "\n")) == nil, "a kind without an answer")
        #expect(ClaudeAdds.read(answer([]) + "\n1. an email address: yes") == nil, "a kind answered twice")
        #expect(ClaudeAdds.read(answer(["an email address"]) + "\n1. an email address: no") == nil, "a yes taken back")
        #expect(ClaudeAdds.read(answer([]).replacing("1. an email address: no", with: "1. an email address: \(address)")) == nil, "a value for an answer")
        #expect(ClaudeAdds.kinds.filter(\.isKept).map(\.name) == ["today's date"])
        #expect(ClaudeAdds.question.contains("\n11. anything else a program attached"))
    }

    // MARK: - The module's script

    /// One step as Claude Code drives the module: the context's blocks, the attachments, what enters the conversation, then the request.
    private func drive(blocks: [String] = ["claudeMd", "userEmail", "attachedProject", "currentDate"], attachments: [String] = ["environment", "model", "session_context", "date"],
                       appended: String = "attachments.filter((n) => n.text !== null).map((n) => ({ type: 'attachment', name: n.type, content: ['x'] }))",
                       context: Bool = true, breaking: String = "") throws -> (sent: Bool, blocks: [String], kept: [String], files: [String: String]) {
        let engine = try #require(JSContext())
        var thrown: String?
        engine.exceptionHandler = { thrown = $1?.toString() }
        engine.evaluateScript(ClaudeStepModule.script.replacing("export function register", with: "function register"))
        engine.evaluateScript("""
            const hooks = {}, caught = {}, files = {}; let sent = false, given = [], attachments = []
            const $ = { fs: { write: async (name, text) => { files[name] = text } }, session: { version: async () => ({ version: '9.9.9' }) } }
            register((name, hook) => { hooks[name] = hook; return { catch: (c) => { caught[name] = c } } })
            \(breaking)
            const call = async (name, e, next) => { try { return await hooks[name]($, e, next) } catch (x) { return caught[name] ? caught[name]($, e, next) : next(e) } }
            const drain = async (steps) => { let r = await steps.next(); while (!r.done) r = await steps.next(); return r.value }
            async function step() {
              await call('session.start', {}, async () => ({}))
              if (\(context)) given = (await call('prompt.context', { blocks: \(json(blocks)).map((name) => ({ name })) }, async (e) => e)).blocks.map((b) => b.name)
              for (const type of \(json(attachments))) attachments.push({ type, text: (await call('prompt.attachment', { type }, async () => ({ text: 'x' }))).text })
              for (const message of \(appended)) await call('session.append', { message }, async (e) => e)
              const next = async function* (e) { next.called = true; sent = true; return { answer: 'x' } }
              try { await drain(hooks['turn.step']($, { turnId: 't', index: 0 }, next)) } catch (x) { await drain(caught['turn.step']($, { turnId: 't', index: 0 }, next)) }
            }
            let done = false; step().then(() => { done = true }, (x) => { done = String(x) })
            """)
        #expect(thrown == nil && engine.evaluateScript("done")?.toBool() == true && engine.evaluateScript("done === true")?.toBool() == true,
                "\(thrown ?? "") \(engine.evaluateScript("String(done)")?.toString() ?? "")")
        return (engine.evaluateScript("sent").toBool(), engine.evaluateScript("given").toArray() as? [String] ?? [],
                engine.evaluateScript("attachments.filter((n) => n.text !== null).map((n) => n.type)").toArray() as? [String] ?? [],
                engine.evaluateScript("files").toDictionary() as? [String: String] ?? [:])
    }

    private func json(_ names: [String]) -> String { "[" + names.map { "'\($0)'" }.joined(separator: ",") + "]" }

    @Test("The module keeps the date alone, says its word with Claude Code's version, and lets that request go")
    func keepsTheDate() throws {
        let step = try drive()
        #expect(step.sent && step.blocks == ["currentDate"] && step.kept == ["date"])
        #expect(step.files.keys.sorted() == ["in-place"])
        #expect(ClaudeStepModule.read(Data(try #require(step.files["in-place"]).utf8), versions: ["9.9.9"]) == .inPlace)
        // A kind nobody knows is left out like the rest.
        let new = try drive(blocks: ["currentDate", "somethingNew"], attachments: ["something_new", "date"])
        #expect(new.sent && new.blocks == ["currentDate"] && new.kept == ["date"])
    }

    @Test("The module lets no request go that would carry anything else, or that it can't read, and names the kinds")
    func holdsBack() throws {
        func held(_ step: (sent: Bool, blocks: [String], kept: [String], files: [String: String])) throws -> [String] {
            #expect(!step.sent)
            return try JSONDecoder().decode([String].self, from: Data(try #require(step.files["held-back"]).utf8))
        }
        // An attachment that enters though it was refused, or without being asked about.
        #expect(try held(drive(appended: "[{ type: 'attachment', name: 'session_context', content: ['x'] }]")) == ["session_context"])
        // An empty one carries nothing, and the message itself isn't an attachment.
        #expect(try drive(appended: "[{ type: 'attachment', name: 'model', content: [] }, { type: 'user', content: ['x'] }, { type: 'attachment', name: 'date', content: ['x'] }]").sent)
        // The context never came by, so nobody knows what it held.
        #expect(try held(drive(context: false)) == ["the context was never offered"])
        // One that can't be read counts against it.
        #expect(try held(drive(appended: "[undefined]")) == ["a kind that could not be read"])
        // A block put back after the module took it out.
        let back = "const own = hooks['prompt.context']; hooks['prompt.context'] = ($, e, next) => own($, e, async () => ({ blocks: [{ name: 'currentDate' }, { name: 'userEmail' }] }))"
        #expect(try held(drive(breaking: back)) == ["the context was never offered"])
        // The first write fails: the request still doesn't go.
        let fails = "const write = $.fs.write; let first = true; $.fs.write = async (n, t) => { if (n === 'held-back' && first) { first = false; throw new Error('x') } return write(n, t) }"
        #expect(try held(drive(context: false, breaking: fails)) == ["the context was never offered", "the module failed"])
    }
}
