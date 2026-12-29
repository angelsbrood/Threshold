import Darwin
import Foundation
import MCP

/// The Claude adapter: each step is one fresh `claude -p` on the person's own Claude
/// plan (`ClaudeCodeStep`), offered Threshold's tool set by an `InertMCPServer` that
/// executes nothing, and stopped at its first tool call. Its history arrives as one
/// documented stream-json user message: the brief and the history as text, and the
/// latest screenshot as an image.
///
/// Every step's stream is checked before its reply is used: Threshold's tools and
/// server only, no API key, one model request, no overage, a stop by SIGTERM at the
/// tool call, and no Claude Code process of Threshold's left running. Any failure
/// ends the run.
@MainActor
public final class ClaudeProvider: StepProvider {
    public struct Settings: Sendable {
        /// The versioned Claude Code binary, not the symlink that moves on update.
        public var executable: URL
        /// Threshold's own Claude Code configuration directory, signed in through Anthropic's flow.
        public var configDirectory: URL
        public var model: String
        public var timeout: Duration
        /// Where each step's stream and stderr are kept, as local debug artifacts. Nil keeps none.
        public var transcripts: URL?
        /// Whether a request that carried anything of anyone else's is kept among them too (milestone 10), so that somebody can say what it was. It
        /// may hold what's the person's own, so nobody else may read that file, and it goes nowhere from there.
        public var keepsStrangers = false
        /// The milestone's ledger, checked before each step and given each one (milestone 5,
        /// decision 5). Nil checks only that a step drew on no extra usage.
        public var budget: ClaudeBudget?
        /// The seat the adapter fills, which each ledger line names (milestone 7, A2).
        public var seat: Seat?
        /// The tools each step's MCP server offers: the standard set, or a researcher's (A5).
        public var tools: ToolSet.Role = .standard
        /// The account's own address, when it's known already; otherwise it's asked for before the first step.
        public var account: ClaudeAccount?
        /// See `ClaudeCodeStep.Configuration.anyVersion`: for `probe claude-adds` alone.
        public var anyVersion = false

        public init(executable: URL, configDirectory: URL, model: String = "claude-opus-5-5", timeout: Duration = .seconds(180), transcripts: URL? = nil,
                    budget: ClaudeBudget? = nil, seat: Seat? = nil, account: ClaudeAccount? = nil) {
            self.executable = executable
            self.configDirectory = configDirectory
            self.model = model
            self.timeout = timeout
            self.transcripts = transcripts
            self.budget = budget
            self.seat = seat
            self.account = account
        }
    }

    public let name = "claude"
    public let settings: Settings
    /// What each step's process did, in order, including a step that failed its checks.
    public private(set) var records: [ClaudeStepRecord] = []
    /// The account's own address, had before the first step and never printed: no call that holds it is done.
    public private(set) var account: ClaudeAccount?
    /// Each step's process and the descendants it had when it was stopped (milestone 7, A2):
    /// this adapter's own processes, which its checks follow instead of every Claude Code
    /// process of Threshold's, so two Claude agents, or Claude rooms side by side, don't
    /// fail each other's checks.
    private var trees: [(group: pid_t, descendants: [pid_t])] = []

    public init(settings: Settings) {
        self.settings = settings
        account = settings.account
    }

    /// The account's address, asked for once; without it no step goes.
    private func knownAccount() async throws -> ClaudeAccount {
        if let account { return account }
        let known = try await ClaudeCodeStep.account(executable: settings.executable, configDirectory: settings.configDirectory)
        account = known
        return known
    }

    public func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        if let why = settings.budget?.stop() { throw ClaudeStepError.stopped(why) }
        let account = try await knownAccount()
        let line = try Self.message(for: request)
        let server = try await InertMCPServer.start(tools: ToolSet.mcpTools(settings.tools.definitions))
        let configuration = ClaudeCodeStep.Configuration(
            executable: settings.executable,
            configDirectory: settings.configDirectory,
            model: settings.model,
            systemPrompt: request.instructions,
            timeout: settings.timeout,
            anyVersion: settings.anyVersion
        )
        let started = ContinuousClock.now
        let report: ClaudeCodeStep.Report
        do {
            try log.record(provider: name, request: request, body: line, aside: [try Self.message(for: request.blank)])
            report = account.masked(try await ClaudeCodeStep.run(configuration, server: server, batches: [[line]]))
        } catch {
            await server.stop()
            // A request may have gone: the ledger counts it, and with no rate-limit event the next step stops.
            if let budget = settings.budget {
                try budget.enter(ClaudeLedger.Entry(pass: budget.pass, kind: "run step", step: request.step, rateLimitSeen: false, overage: false,
                                                    failure: "\(error)", seat: settings.seat?.rawValue))
            }
            throw error
        }
        let took = started.duration(to: .now)
        await server.stop()

        let stream = ClaudeStream(lines: report.events)
        trees.append((report.pid, report.descendants))
        let leftover = Self.processTree(group: report.pid, descendants: report.descendants)
        let expected = Self.expectedTools(settings.tools.definitions)
        let offered = { (call: ToolCall) in expected.contains(Self.toolPrefix + call.name) }
        var record = ClaudeStepRecord(step: request.step, report: report, stream: stream, took: took, leftover: leftover, expectedTools: expected)
        let reply = Result<StepReply, ClaudeStepError> { () throws(ClaudeStepError) in
            let reply = try Self.reply(to: report, stream: stream, leftover: leftover, expectedTools: expected)
            guard case .toolCall(let call) = reply else { return reply }
            // A call read from the stream has the mask where the address was.
            if account.isIn(call) || call.description.contains(ClaudeAccount.mask) { throw .holdsTheAccount(call.name) }
            // The history says which tools there are after the first one. A second one running ends the run.
            if !offered(call), let last = request.history.last?.call, !offered(last) {
                throw .failed("the model asked twice running for a tool Threshold doesn't offer: \(last.name), then \(call.name)")
            }
            return reply
        }
        switch reply {
        case .success(.toolCall(let call)): if offered(call) { record.tool = call.description } else { record.notOffered = call.name }
        case .success: break
        case .failure(let error): record.failure = "\(error)"
        }
        records.append(record)
        // The ledger first: the request went, whatever the transcript's write does. One held back never did.
        if let budget = settings.budget, !record.sentNothing { try budget.enter(ClaudeLedger.Entry(record, pass: budget.pass, kind: "run step", seat: settings.seat)) }
        try Self.keepTranscript(in: settings.transcripts, withStrangers: settings.keepsStrangers, executable: settings.executable, step: request.step, report: report, serverURL: server.url)
        return try reply.get()
    }

    // MARK: - The request

    /// The step's one stdin line: a stream-json user message carrying the brief and the
    /// history as text, then the latest screenshot as an image.
    nonisolated public static func message(for request: StepRequest) throws -> Data {
        let text = """
            \(request.brief)

            What you've done so far:
            \(request.historyText)

            The screenshot shows the screen now. Take the next action.
            """
        let object: [String: Any] = [
            "type": "user",
            "message": [
                "role": "user",
                "content": [
                    ["type": "text", "text": text],
                    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": request.screenshot.png.base64EncodedString()]],
                ],
            ],
            "parent_tool_use_id": NSNull(),
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Threshold's tool names as Claude Code lists them.
    nonisolated public static var expectedTools: [String] { expectedTools(ToolSet.definitions) }

    /// `tools`' names as Claude Code lists them.
    nonisolated public static func expectedTools(_ tools: [ToolDefinition]) -> [String] {
        tools.map { toolPrefix + $0.name }
    }

    // MARK: - The verdict

    /// The step's reply, once its stream and process have passed every check. `expectedTools`
    /// is what the init event must list: the tool set's, or an answer's one tool (item 5).
    nonisolated static func reply(to report: ClaudeCodeStep.Report, stream: ClaudeStream, leftover: [pid_t],
                                  expectedTools: [String] = ClaudeProvider.expectedTools) throws(ClaudeStepError) -> StepReply {
        if case .overage(let line) = report.ending { throw .overage(line) }
        if stream.overage { throw .overage("a rate-limit event shows the step drawing on extra usage") }
        guard report.strangers.isEmpty else { throw .carriedMore(report.strangers) }
        guard report.requests.count >= stream.requestIDs.count else { throw .failed("the step's model request couldn't be read, so nobody can say what it carried") }
        if report.ending == .cancelled {
            let left = leftover + report.survivors
            guard left.isEmpty else { throw .leftover(left) }
            throw .cancelled
        }
        // Held back before the init event, or with it: why nothing went is the reason, not what's missing.
        if case .heldBack(let why) = report.ending {
            let left = leftover + report.survivors
            guard left.isEmpty else { throw .leftover(left) }
            throw .heldBack(why)
        }
        let problems = stream.initProblems(expectedTools: expectedTools)
        guard problems.isEmpty else { throw .initEvent(problems) }
        guard stream.requestIDs.count <= 1 else { throw .modelRequests(stream.requestIDs) }
        guard leftover.isEmpty else { throw .leftover(leftover) }

        switch report.ending {
        case .toolCall(let call):
            let stoppedByTerm = report.terminatedBySignal ? report.terminationStatus == SIGTERM : report.terminationStatus == 128 + SIGTERM
            guard stoppedByTerm else { throw .notStopped(status: report.terminationStatus, bySignal: report.terminatedBySignal) }
            guard report.survivors.isEmpty else { throw .leftover(report.survivors) }
            guard stream.requestIDs.count == 1 else { throw .modelRequests(stream.requestIDs) }
            return .toolCall(call)
        case .result:
            // A call to a tool that isn't offered never reaches Threshold: Claude Code answers it itself, and the
            // step's one turn is over. The loop gets it, as it gets any agent's: it does nothing and says which tools there are.
            if stream.result?.subtype == "error_max_turns", stream.requestIDs.count == 1,
               let call = stream.calls.first(where: { !expectedTools.contains(toolPrefix + $0.name) }) { return .toolCall(call) }
            guard let result = stream.result, !result.isError else {
                throw .failed("the step ended with an error result: \(stream.result?.subtype ?? "none") \(stream.result?.text ?? "")")
            }
            // An end of turn nobody asked the model for would read as the model's own.
            guard stream.requestIDs.count == 1 else { throw .failed("the step ended with a result but no model request") }
            return .endTurn(result.text ?? "")
        case .unexpectedTool(let name):
            throw .failed("the model asked for \(name), which isn't one of Threshold's tools")
        case .timedOut:
            throw .failed("the step timed out")
        case .exited:
            throw .failed("Claude Code exited (\(report.terminatedBySignal ? "signal" : "status") \(report.terminationStatus)) before a tool call or a result: \(report.standardError.suffix(500))")
        case .overage(let line):
            throw .overage(line)
        case .cancelled:
            throw .cancelled
        case .heldBack(let why):
            throw .heldBack(why)
        }
    }

    // MARK: - One answer (milestone 4, item 5)

    /// One Claude Code step whose only tool is `tool`, an answer's schema: the baseline's
    /// brief or judgment, on the synthetic evaluation set. It runs as a provider's step does
    /// (held for the rate-limit event, stopped at the call) and is checked as one is: the init
    /// event lists `tool` alone, one model request, no extra usage, a stop by SIGTERM, nothing
    /// left running. The user message is `text`, then `png` as an image when there is one.
    /// The record comes back whatever happened; the arguments only when every check passed and
    /// the model called `tool`.
    nonisolated public static func answer(settings: Settings, systemPrompt: String, tool: Tool, text: String, png: Data? = nil,
                                          step: Int) async throws -> (record: ClaudeStepRecord, arguments: Result<[String: Value], ClaudeStepError>) {
        let line = try answerLine(text: text, png: png)
        let server = try await InertMCPServer.start(tools: [tool])
        let configuration = ClaudeCodeStep.Configuration(executable: settings.executable, configDirectory: settings.configDirectory,
                                                         model: settings.model, systemPrompt: systemPrompt, timeout: settings.timeout)
        let started = ContinuousClock.now
        let report: ClaudeCodeStep.Report
        do {
            report = try await ClaudeCodeStep.run(configuration, server: server, batches: [[line]])
        } catch {
            await server.stop()
            throw error
        }
        let took = started.duration(to: .now)
        await server.stop()
        try keepTranscript(in: settings.transcripts, withStrangers: settings.keepsStrangers, executable: settings.executable, step: step, report: report, serverURL: server.url)
        let stream = ClaudeStream(lines: report.events)
        let leftover = processTree(group: report.pid, descendants: report.descendants)
        var record = ClaudeStepRecord(step: step, report: report, stream: stream, took: took, leftover: leftover,
                                      expectedTools: [Self.toolPrefix + tool.name])
        let arguments = Result<[String: Value], ClaudeStepError> { () throws(ClaudeStepError) in
            try answerArguments(to: report, stream: stream, leftover: leftover, tool: tool.name)
        }
        switch arguments {
        case .success: record.tool = tool.name
        case .failure(let error): record.failure = "\(error)"
        }
        return (record, arguments)
    }

    /// An answer's one stdin line: the text, then the image when there is one.
    nonisolated static func answerLine(text: String, png: Data?) throws -> Data {
        var content: [[String: Any]] = [["type": "text", "text": text]]
        if let png {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()]])
        }
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": content], "parent_tool_use_id": NSNull()]
        return try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// One answer by `tool`, as a seat's request (milestone 7, A4: Claude's plan): the budget
    /// first, the request recorded in `log` before it goes (its brief `brief`, the screen reading
    /// `text`), its process tree followed as a step's, its record kept for Claude's report, and
    /// the ledger's line, of `kind`, naming the seat.
    public func answer(systemPrompt: String, tool: Tool, text: String, frame: Frame? = nil, brief: String, step: Int, kind: String, log: RequestLog) async throws -> [String: Value] {
        if let why = settings.budget?.stop() { throw ClaudeStepError.stopped(why) }
        let account = try await knownAccount()
        let line = try Self.answerLine(text: text, png: frame?.png)
        try log.record(provider: name, step: step, brief: brief, text: text, frames: frame.map { [$0.sha256] } ?? [], body: line, aside: [try Self.answerLine(text: "", png: frame.map { _ in Data() })])
        let server = try await InertMCPServer.start(tools: [tool])
        let configuration = ClaudeCodeStep.Configuration(executable: settings.executable, configDirectory: settings.configDirectory,
                                                         model: settings.model, systemPrompt: systemPrompt, timeout: settings.timeout)
        let started = ContinuousClock.now
        let report: ClaudeCodeStep.Report
        do {
            report = account.masked(try await ClaudeCodeStep.run(configuration, server: server, batches: [[line]]))
        } catch {
            await server.stop()
            if let budget = settings.budget {
                try budget.enter(ClaudeLedger.Entry(pass: budget.pass, kind: kind, step: step, rateLimitSeen: false, overage: false,
                                                    failure: "\(error)", seat: settings.seat?.rawValue))
            }
            throw error
        }
        let took = started.duration(to: .now)
        await server.stop()
        let stream = ClaudeStream(lines: report.events)
        trees.append((report.pid, report.descendants))
        let leftover = Self.processTree(group: report.pid, descendants: report.descendants)
        var record = ClaudeStepRecord(step: step, report: report, stream: stream, took: took, leftover: leftover,
                                      expectedTools: [Self.toolPrefix + tool.name])
        let arguments = Result<[String: Value], ClaudeStepError> { () throws(ClaudeStepError) in
            let arguments = try Self.answerArguments(to: report, stream: stream, leftover: leftover, tool: tool.name)
            if account.isIn(ToolCall(name: tool.name, arguments: arguments)) { throw .holdsTheAccount(tool.name) }
            return arguments
        }
        switch arguments {
        case .success: record.tool = tool.name
        case .failure(let error): record.failure = "\(error)"
        }
        records.append(record)
        if let budget = settings.budget, !record.sentNothing { try budget.enter(ClaudeLedger.Entry(record, pass: budget.pass, kind: kind, seat: settings.seat)) }
        try Self.keepTranscript(in: settings.transcripts, withStrangers: settings.keepsStrangers, executable: settings.executable, step: step, report: report, serverURL: server.url)
        return try arguments.get()
    }

    /// How Claude Code names a tool of Threshold's server: this, then its name.
    nonisolated static let toolPrefix = "mcp__threshold__"

    /// An answer step's arguments, once it has passed every check a provider's step does,
    /// with `tool` as the only tool, and the model called it.
    nonisolated static func answerArguments(to report: ClaudeCodeStep.Report, stream: ClaudeStream, leftover: [pid_t], tool: String) throws(ClaudeStepError) -> [String: Value] {
        switch try reply(to: report, stream: stream, leftover: leftover, expectedTools: [toolPrefix + tool]) {
        case .toolCall(let call) where call.name == tool:
            return call.arguments
        case .toolCall(let call):
            throw .failed("the model asked for \(call.name), not \(tool)")
        case .endTurn:
            throw .failed("the model answered in words, without calling \(tool)")
        }
    }

    // MARK: - Processes

    /// One step's process tree: the process, which Foundation starts as the leader of its own
    /// process group, and the descendants it had when it was stopped.
    public struct ProcessTree: Sendable, Equatable {
        public var group: pid_t
        public var descendants: [pid_t]

        public init(group: pid_t, descendants: [pid_t] = []) {
            self.group = group
            self.descendants = descendants
        }
    }

    /// Every step's process tree so far.
    public var processTrees: [ProcessTree] { trees.map { ProcessTree(group: $0.group, descendants: $0.descendants) } }

    /// This adapter's own processes still running: any in a step's process group (its children
    /// stay in it after it's gone, even reparented), and any descendant it had when it was
    /// stopped. Another agent's or another run's Claude Code processes aren't among them.
    public func ownProcesses() -> [pid_t] {
        Self.processes(in: processTrees)
    }

    /// The processes of `trees` still running.
    nonisolated public static func processes(in trees: [ProcessTree]) -> [pid_t] {
        Set(trees.flatMap { processTree(group: $0.group, descendants: $0.descendants) }).sorted()
    }

    /// One step's processes still running: those in its process group, and those of
    /// `descendants` still alive.
    nonisolated public static func processTree(group: pid_t, descendants: [pid_t] = []) -> [pid_t] {
        var found = Set(processes(inGroup: group))
        for pid in descendants where kill(pid, 0) == 0 { found.insert(pid) }
        return found.sorted()
    }

    /// The processes whose process group is `group`, from libproc.
    nonisolated static func processes(inGroup group: pid_t) -> [pid_t] {
        guard group > 0 else { return [] }
        let estimate = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
        guard estimate > 0 else { return [] }
        var buffer = [pid_t](repeating: 0, count: Int(estimate) / MemoryLayout<pid_t>.stride + 16)
        let bytes = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), &buffer, Int32(buffer.count * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [] }
        return buffer.prefix(Int(bytes) / MemoryLayout<pid_t>.stride).filter { $0 > 0 }
    }

    /// Every Claude Code process Threshold started that's still running, whichever run or agent
    /// started it: processes of
    /// `executable` whose arguments carry `mcp__threshold__`, which every step's
    /// `--allowedTools` does and the person's own Claude Code sessions don't. Found with
    /// pgrep, then kept only if libproc says they run `executable`, so a process that
    /// merely mentions the tag, such as someone's `pgrep -f mcp__threshold__`, isn't one.
    /// [-1] if pgrep can't run.
    nonisolated public static func thresholdProcesses(executable: URL) -> [pid_t] {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/pgrep")
        process.arguments = ["-f", "mcp__threshold__"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [-1] }
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        let target = executable.resolvingSymlinksInPath().path
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }.filter {
            executablePath(of: $0) == target
        }
    }

    /// The file a process is running, from libproc; nil once it has gone.
    nonisolated static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: - Transcripts

    nonisolated private static func keepTranscript(in folder: URL?, withStrangers: Bool, executable: URL, step: Int, report: ClaudeCodeStep.Report, serverURL: URL) throws {
        guard let folder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = String(format: "%03d", step)
        try report.events.joined(separator: "\n").appending("\n").write(to: folder.appending(path: "\(stem)-events.jsonl"), atomically: true, encoding: .utf8)
        if !report.standardError.isEmpty {
            try report.standardError.write(to: folder.appending(path: "\(stem)-stderr.txt"), atomically: true, encoding: .utf8)
        }
        // What the model was given, read from the request itself: one file, or one an attempt. One that
        // held anything of anyone else's isn't kept but where that's asked for, and then apart: its kinds are in the step's failure.
        let isOurs = report.strangers.isEmpty
        for (index, request) in report.requests.enumerated() where isOurs || withStrangers && !request.isEmpty {
            let file = folder.appending(path: "\(stem)-\(isOurs ? "request" : "not-ours")\(index == 0 ? "" : "-\(index + 1)").json")
            if !isOurs, !FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) { throw CocoaError(.fileWriteUnknown) }
            try request.write(to: file, atomically: isOurs, encoding: .utf8)
        }
        let command = folder.appending(path: "command.txt")
        if !FileManager.default.fileExists(atPath: command.path) {
            // The MCP address is new every step; it's shown masked.
            let masked = report.arguments.map {
                $0.replacingOccurrences(of: serverURL.absoluteString, with: "http://127.0.0.1:<port>/mcp-<32 random hex>")
            }
            let text = ([executable.path] + masked).map { "'\($0.replacingOccurrences(of: "'", with: "'\\''"))'" }.joined(separator: " \\\n  ")
            try (text + "\n").write(to: command, atomically: true, encoding: .utf8)
        }
    }
}

/// What one step's process did, for the run's report.
public struct ClaudeStepRecord: Sendable {
    public var step: Int
    public var pid: pid_t
    /// "SIGTERM (143)", "status 0" and so on.
    public var exit: String
    public var took: Duration
    /// The model requests the stream shows: the distinct `request_id`s of its assistant events.
    public var requestIDs: [String]
    public var initProblems: [String]
    /// The plan's use of its five-hour and seven-day windows, from the step's rate-limit event, 0 to 1.
    public var fiveHour: Double?
    public var sevenDay: Double?
    /// Whether the step's stream had a rate-limit event, the only place Claude Code
    /// says whether a step drew on extra usage.
    public var rateLimitSeen: Bool
    public var overage: Bool
    /// How long the tool call was held for the rate-limit event before the stop.
    public var held: Duration?
    /// Threshold's Claude Code processes still running after the step.
    public var leftover: [pid_t]
    /// The tool call, as the model made it.
    public var tool: String?
    /// The tool the model asked for that Threshold doesn't offer, so nothing was done.
    public var notOffered: String?
    /// Why the step failed its checks, if it did.
    public var failure: String?
    /// The names of the environment variables the step's process was given.
    public var environment: [String]
    /// The step was held back, and its stream shows no request: it isn't counted.
    public var sentNothing: Bool
    /// Claude Code's own version, as its init event names it.
    public var claudeVersion: String?
    /// The model requests read as they were made, and the kinds in them that Threshold doesn't allow.
    public var requestsRead: Int
    public var strangers: [String]

    init(step: Int, report: ClaudeCodeStep.Report, stream: ClaudeStream, took: Duration, leftover: [pid_t],
         expectedTools: [String] = ClaudeProvider.expectedTools) {
        self.step = step
        pid = report.pid
        environment = report.environment
        if report.terminatedBySignal {
            exit = report.terminationStatus == SIGTERM ? "SIGTERM" : "signal \(report.terminationStatus)"
        } else {
            exit = report.terminationStatus == 128 + SIGTERM ? "SIGTERM (143)" : "status \(report.terminationStatus)"
        }
        self.took = took
        requestIDs = stream.requestIDs
        initProblems = stream.initProblems(expectedTools: expectedTools)
        claudeVersion = stream.version
        requestsRead = report.requests.count
        strangers = report.strangers
        fiveHour = stream.fiveHour
        sevenDay = stream.sevenDay
        rateLimitSeen = stream.sawRateLimit
        overage = stream.overage
        held = report.held
        self.leftover = leftover + report.survivors
        if case .heldBack = report.ending { sentNothing = stream.requestIDs.isEmpty && !stream.sawRateLimit && report.requests.isEmpty } else { sentNothing = false }
    }
}

/// Why a Claude step was refused. Each one ends the run.
public enum ClaudeStepError: Error, Equatable, CustomStringConvertible {
    case initEvent([String])
    case modelRequests([String])
    case overage(String)
    case notStopped(status: Int32, bySignal: Bool)
    case leftover([pid_t])
    case cancelled
    case failed(String)
    /// The plan's use stopped the run before this step (milestone 5, decision 5); nothing was sent.
    case stopped(String)
    /// The step's module wasn't in place, or held the request back (milestone 9); nothing was sent.
    case heldBack(String)
    /// The step's request held something Threshold neither put there nor allows, named by kind
    /// (milestone 9). It has gone; nothing more does.
    case carriedMore([String])
    /// The call named held the account's own address, so it's refused (milestone 9).
    case holdsTheAccount(String)

    public var description: String {
        switch self {
        case .initEvent(let problems): "the step's init event isn't Threshold's alone: \(problems.joined(separator: "; "))"
        case .modelRequests(let ids): "the step made \(ids.count) model requests, not one: \(ids.joined(separator: ", "))"
        case .overage(let detail): "STOPPED: Claude Code reports the step drawing on extra usage, beyond the plan. Nothing more is sent. \(detail)"
        case .notStopped(let status, let bySignal): "the step asked for a tool but its process ended with \(bySignal ? "signal" : "status") \(status), not SIGTERM"
        case .leftover(let pids): "Claude Code processes of Threshold's still running after the step: \(pids)"
        case .cancelled: "the step was cancelled, and its Claude Code process stopped by SIGTERM"
        case .failed(let detail): detail
        case .stopped(let why): "STOPPED before the step, for the plan's use: \(why). Nothing was sent, and nothing is retried."
        case .heldBack(let why): "HELD BACK, nothing was sent: \(why)"
        case .carriedMore(let kinds): "STOPPED: the step's request carried more than Threshold's own and the date: \(kinds.joined(separator: "; ")). Nothing more is sent."
        case .holdsTheAccount(let tool): "the model's call of \(tool) held the Claude account's own address, so it was refused and never done"
        }
    }
}

/// One step's stream-json output, read for the checks.
struct ClaudeStream {
    var tools: [String]?
    var servers: [(name: String, status: String)] = []
    var apiKeySource: String?
    /// Claude Code's own version, from the init event.
    var version: String?
    var sawInit = false
    /// Distinct `request_id`s of the assistant events, in order.
    var requestIDs: [String] = []
    /// The calls to Threshold's server, in order, whether it offers the tool or not.
    var calls: [ToolCall] = []
    var result: (subtype: String?, isError: Bool, text: String?)?
    var fiveHour: Double?
    var sevenDay: Double?
    var sawRateLimit = false
    var overage = false

    init(lines: [String]) {
        for line in lines {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            switch (event["type"] as? String, event["subtype"] as? String) {
            case ("system", "init"):
                sawInit = true
                tools = event["tools"] as? [String]
                servers = (event["mcp_servers"] as? [[String: Any]] ?? []).map {
                    ($0["name"] as? String ?? "?", $0["status"] as? String ?? "?")
                }
                apiKeySource = event["apiKeySource"] as? String
                version = event["claude_code_version"] as? String
            case ("assistant", _):
                let id = event["request_id"] as? String ?? (event["message"] as? [String: Any])?["id"] as? String ?? "unknown"
                if !requestIDs.contains(id) { requestIDs.append(id) }
                for block in (event["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] {
                    guard block["type"] as? String == "tool_use", let name = block["name"] as? String, name.hasPrefix(ClaudeProvider.toolPrefix),
                          let input = try? JSONSerialization.data(withJSONObject: block["input"] ?? [:]),
                          let arguments = try? JSONDecoder().decode([String: Value].self, from: input) else { continue }
                    calls.append(ToolCall(name: String(name.dropFirst(ClaudeProvider.toolPrefix.count)), arguments: arguments))
                }
            case ("result", let subtype):
                result = (subtype, event["is_error"] as? Bool ?? false, event["result"] as? String)
            case ("rate_limit_event", _):
                sawRateLimit = true
                let info = event["rate_limit_info"] as? [String: Any] ?? [:]
                if info["isUsingOverage"] as? Bool == true { overage = true }
                let windows = info["unifiedWindows"] as? [String: Any] ?? [:]
                fiveHour = (windows["five_hour"] as? [String: Any])?["utilization"] as? Double ?? fiveHour
                sevenDay = (windows["seven_day"] as? [String: Any])?["utilization"] as? Double ?? sevenDay
            default:
                break
            }
        }
    }

    /// What's wrong with the init event, if anything: it must list exactly Threshold's
    /// tools, only Threshold's server (connected), and no API key.
    func initProblems(expectedTools: [String]) -> [String] {
        guard sawInit else { return ["there's no init event"] }
        var problems: [String] = []
        let listed = tools ?? []
        let extra = listed.filter { !expectedTools.contains($0) }
        let missing = expectedTools.filter { !listed.contains($0) }
        if !extra.isEmpty { problems.append("tools that aren't Threshold's: \(extra)") }
        if !missing.isEmpty { problems.append("Threshold's tools missing: \(missing)") }
        if servers.map(\.name) != ["threshold"] { problems.append("MCP servers \(servers.map(\.name)), not only threshold") }
        if let threshold = servers.first(where: { $0.name == "threshold" }), threshold.status != "connected" {
            problems.append("the threshold server is \(threshold.status)")
        }
        if apiKeySource != "none" { problems.append("apiKeySource is \(apiKeySource ?? "missing"), not none") }
        return problems
    }
}
