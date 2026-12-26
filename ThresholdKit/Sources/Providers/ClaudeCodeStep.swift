import Darwin
import Foundation
import Synchronization

/// One step through Claude Code, on the person's own Claude plan.
///
/// Request-scoped (THRESHOLD.md, section 4): every step is a fresh `claude -p`
/// process in a fresh, empty working directory. Its environment is an allowlist,
/// and nothing is inherited from Threshold's own. It signs in through Anthropic's
/// own flow, kept in Threshold's Claude Code configuration directory, and
/// Threshold never reads, copies or relays the credential. Its only tools are
/// Threshold's, offered by an `InertMCPServer`, and it's stopped as soon as it
/// asks for one.
public enum ClaudeCodeStep {
    public struct Configuration: Sendable {
        public var executable: URL
        /// Threshold's own Claude Code configuration directory (`CLAUDE_CONFIG_DIR`).
        public var configDirectory: URL
        public var model: String
        public var systemPrompt: String
        public var timeout: Duration
        /// Claude Code's debug log, written locally. Diagnostics only.
        public var debugFile: URL?
        /// Whether the step runs on a Claude Code version the module hasn't been checked on. Only the
        /// check itself asks for that, with nothing of anyone's in its message.
        public var anyVersion: Bool
        /// How long the step's module has to say it's in place.
        public var wordTimeout: Duration

        public init(
            executable: URL,
            configDirectory: URL,
            model: String = "claude-opus-5-5",
            systemPrompt: String,
            timeout: Duration = .seconds(180),
            debugFile: URL? = nil,
            anyVersion: Bool = false,
            wordTimeout: Duration = .seconds(20)
        ) {
            self.executable = executable
            self.configDirectory = configDirectory
            self.model = model
            self.systemPrompt = systemPrompt
            self.timeout = timeout
            self.debugFile = debugFile
            self.anyVersion = anyVersion
            self.wordTimeout = wordTimeout
        }
    }

    public enum Ending: Sendable, Equatable {
        /// The model asked for a Threshold tool, and the process was stopped.
        case toolCall(ToolCall)
        /// The model finished without asking for a tool.
        case result
        /// A rate-limit event showed the step drawing on extra usage. Stopped.
        case overage(String)
        /// The model asked for a tool that isn't Threshold's. Stopped.
        case unexpectedTool(String)
        /// The process ended on its own before any of the above.
        case exited
        case timedOut
        /// The step's task was cancelled, as when the run is interrupted. Stopped.
        case cancelled
        /// No request went: the step's module never said it was in place, so the message wasn't
        /// handed over, or the module let no request go (`ClaudeStepModule`).
        case heldBack(String)
    }

    public struct Report: Sendable {
        public var pid: pid_t
        public var ending: Ending
        /// Every stream-json line the process printed, in order, including any after it was stopped.
        public var events: [String]
        public var standardError: String
        /// The exit status, or the signal if one ended the process.
        public var terminationStatus: Int32
        public var terminatedBySignal: Bool
        /// The process's descendants when it was stopped, and which of them were still alive afterwards.
        public var descendants: [pid_t]
        public var survivors: [pid_t]
        public var arguments: [String]
        /// The names of the environment variables the process was given, sorted.
        public var environment: [String] = []
        /// How long the tool call was held unanswered, waiting for the step's rate-limit
        /// event, before the stop. Nil unless the step stopped at a tool call.
        public var held: Duration? = nil
        /// Each model request as Claude Code made it, one an attempt: what it gave the model (`ClaudeRequest.kept`).
        public var requests: [String] = []
        /// The kinds in those requests that Threshold neither put there nor allows.
        public var strangers: [String] = []
    }

    /// How long a tool call is held for the step's rate-limit event before the stop. The event comes
    /// when the whole answer is written, and an answer can go on after its first call, with another
    /// one: at 1 s such a step was stopped first (milestone 9, 2026-12-25).
    public static let rateLimitGrace = Duration.seconds(5)

    /// Runs one step. Nothing is written to the process before its module's word
    /// (`ClaudeStepModule`). Each batch is a list of stream-json input lines. After every
    /// batch but the last, the step waits for a `result` event before writing the next.
    public static func run(_ configuration: Configuration, server: InertMCPServer, batches: [[Data]]) async throws -> Report {
        precondition(!batches.isEmpty)
        removeLeftRequests()
        let workingDirectory = URL.temporaryDirectory.appending(path: "threshold-step-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workingDirectory) }
        // Beside the step's folder, which stays empty but for the module's word.
        let module = workingDirectory.deletingLastPathComponent().appending(path: workingDirectory.lastPathComponent + moduleSuffix)
        defer { try? FileManager.default.removeItem(at: module) }
        try ClaudeStepModule.write(to: module)
        // Where Claude Code writes each request's body, for this account alone to read, gone with the step.
        let bodies = requestsFolder.appending(path: "\(getpid())-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bodies, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: bodies) }

        let arguments = commandArguments(configuration, server: server, module: module)
        let process = Process()
        process.executableURL = configuration.executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        let environment = environment(configDirectory: configuration.configDirectory, bodies: bodies)
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        // A message written to a process that has just ended fails, and ends the step (`writeNextBatch`);
        // without this the broken pipe's signal would end Threshold.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let pid = process.processIdentifier

        let log = EventLog()
        let (signals, signal) = AsyncStream<Signal>.makeStream()

        let reader = Task {
            func heard(_ said: Data) {
                guard !said.isEmpty else { return }
                let line = String(decoding: said, as: UTF8.self)
                log.append(line)
                if let event = Self.signal(for: line) { signal.yield(event) }
            }
            var rest = Data()
            for await piece in Self.pieces(from: output) {
                rest.append(piece)
                while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                    heard(rest[..<end])
                    rest.removeSubrange(...end)
                }
            }
            heard(rest)
            signal.yield(.outputClosed)
        }
        let errorReader = Task {
            var said = Data()
            for await piece in Self.pieces(from: errors) { said.append(piece) }
            return String(decoding: said, as: UTF8.self)
        }
        let callWatcher = Task {
            for await call in server.calls {
                signal.yield(.toolCall(call))
                break
            }
        }
        let limit = ContinuousClock.now + configuration.timeout
        let timer = Task {
            try? await Task.sleep(for: configuration.timeout)
            if !Task.isCancelled { signal.yield(.timedOut) }
        }

        var ending = Ending.exited
        var descendants: [pid_t] = []
        var held: Duration?
        var nextBatch = 0
        var decided = false
        func stop(_ why: Ending) {
            decided = true
            ending = why
            // Its number may be another process's once it has ended.
            guard process.isRunning else { return }
            descendants = Self.descendants(of: pid)
            kill(pid, SIGTERM)
        }
        // What the process says meanwhile waits in `signals`, and is heard only once it has the whole message.
        func writeNextBatch() async {
            switch await Self.write(batches[nextBatch].reduce(into: Data()) { $0 += $1 + Data("\n".utf8) }, to: input, until: limit) {
            case .whole: nextBatch += 1
            case .unread: stop(nextBatch == 0 ? .heldBack("Claude Code ended, or closed its input, before it was handed its message") : .exited)
            case .late: stop(.timedOut)
            case .cancelled: stop(.cancelled)
            }
        }

        var steering = Steering(batches: batches.count)
        var callArrived: ContinuousClock.Instant?
        var grace: Task<Void, Never>?
        switch await word(in: workingDirectory, of: process, configuration) {
        case .inPlace: await writeNextBatch()
        case .problem(let why): stop(.heldBack(why))
        // Cancelled while it waited: stopped below.
        case .notYet: break
        }
        var incoming = signals.makeAsyncIterator()
        loop: while nextBatch > 0, !decided, let event = await incoming.next() {
            if case .toolCall = event, callArrived == nil { callArrived = .now }
            switch steering.handle(event) {
            case .wait:
                continue
            case .writeNextBatch:
                await writeNextBatch()
            case .holdCall:
                grace = Task {
                    try? await Task.sleep(for: rateLimitGrace)
                    if !Task.isCancelled { signal.yield(.graceOver) }
                }
            case .stop(let why):
                if case .toolCall = why { held = callArrived.map { $0.duration(to: .now) } }
                stop(why)
                break loop
            case .finish(let why):
                decided = true
                ending = why
                if why == .result { try? input.fileHandleForWriting.close() }
                break loop
            }
        }
        grace?.cancel()
        timer.cancel()
        callWatcher.cancel()
        // The signals never finish on their own, so a loop that ended undecided was
        // cancelled, as when the run is interrupted: stop the process now.
        if !decided { stop(.cancelled) }

        // Give it time to exit on its own, then force it.
        let deadline = ContinuousClock.now + .seconds(10)
        while process.isRunning, ContinuousClock.now < deadline {
            await Self.pause(.milliseconds(50))
        }
        if process.isRunning {
            if descendants.isEmpty { descendants = Self.descendants(of: pid) }
            kill(pid, SIGKILL)
            process.waitUntilExit()
        }
        try? input.fileHandleForWriting.close()
        await reader.value
        let standardError = await errorReader.value
        if let kinds = try? Data(contentsOf: workingDirectory.appending(path: ClaudeStepModule.heldBack)) {
            let named = (try? JSONDecoder().decode([String].self, from: kinds)) ?? []
            ending = .heldBack("the request would have carried more than the step's message and the date (\(named.joined(separator: ", ")))")
        }
        let made = ((try? FileManager.default.contentsOfDirectory(at: bodies, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".request.json") }.compactMap { try? Data(contentsOf: $0) }
        let lines = batches.flatMap { $0 }

        return Report(
            pid: pid,
            ending: ending,
            events: log.lines,
            standardError: standardError,
            terminationStatus: process.terminationStatus,
            terminatedBySignal: process.terminationReason == .uncaughtSignal,
            descendants: descendants,
            survivors: descendants.filter { kill($0, 0) == 0 },
            arguments: arguments,
            environment: environment.keys.sorted(),
            held: held,
            requests: made.map { ClaudeRequest.kept($0) ?? "" },
            strangers: made.flatMap { ClaudeRequest.strangers(in: $0, instructions: configuration.systemPrompt, lines: lines, tools: server.tools) }
        )
    }

    /// Holds one folder a running step, named after its Threshold's process. One of their own, as the
    /// temporary folder can hold half a million names, too many to go through at every step.
    static let requestsFolder = URL.temporaryDirectory.appending(path: "threshold-step-requests")

    /// A Threshold killed in the middle of a step leaves that step's request on the disk, whole, with
    /// the account's numbers. The next step removes it: only a folder named as `run` names one, and
    /// only once the process in its name is gone.
    private static func removeLeftRequests() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: requestsFolder.path)) ?? [] {
            guard let left = name.wholeMatch(of: /([0-9]+)-[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}/),
                  let owner = pid_t(left.1), kill(owner, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: requestsFolder.appending(path: name))
        }
    }

    /// What comes through `pipe`, as it comes, until nothing holds its other end. It takes no thread
    /// while nothing comes. `readToEnd` in a task holds one of the few that all tasks share for as
    /// long as the process runs, so as many steps at once as the Mac has processors stand still; and
    /// `FileHandle.bytes` reads every pipe through one reader that blocks, so a silent one holds up
    /// the rest, a step's own among them (milestone 9, 2026-12-25).
    private static func pieces(from pipe: Pipe) -> AsyncStream<Data> {
        AsyncStream { pieces in
            // Holds the pipe too, for as long as anything listens.
            pieces.onTermination = { _ in pipe.fileHandleForReading.readabilityHandler = nil }
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let piece = handle.availableData
                if piece.isEmpty { pieces.finish() } else { pieces.yield(piece) }
            }
        }
    }

    private enum Written { case whole, unread, late, cancelled }

    /// Hands `message` over as fast as the process reads it, and takes no thread while it doesn't: a pipe
    /// holds 64 KB, a message with a screenshot is longer, and a write that waited for a process that
    /// never reads would keep the step from its limit and from being cancelled (milestone 9, 2026-12-25).
    /// `.unread` when the process ended or closed its input first; `.late` at `limit`.
    private static func write(_ message: Data, to pipe: Pipe, until limit: ContinuousClock.Instant) async -> Written {
        let handle = pipe.fileHandleForWriting, descriptor = handle.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        let (outcomes, outcome) = AsyncStream<Written>.makeStream()
        let rest = Mutex(message)
        handle.writeabilityHandler = { _ in
            let written: Written? = rest.withLock { rest in
                while !rest.isEmpty {
                    let count = rest.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
                    // Full for now: called again once the process has read some.
                    if count < 0 { return errno == EAGAIN || errno == EINTR ? nil : .unread }
                    rest = rest.dropFirst(count)
                }
                return .whole
            }
            guard let written else { return }
            handle.writeabilityHandler = nil
            outcome.yield(written)
        }
        let timer = Task {
            try await Task.sleep(until: limit, clock: .continuous)
            outcome.yield(.late)
        }
        defer {
            timer.cancel()
            handle.writeabilityHandler = nil
            // Nothing more goes out, even from a call under way: the descriptor may be another's soon.
            rest.withLock { $0 = Data() }
        }
        for await written in outcomes { return written }
        return .cancelled
    }

    /// Sleeps even when the step's task is cancelled, as a plain `Task.sleep` wouldn't,
    /// so waiting for a stopped process can't turn into a spin.
    private static func pause(_ duration: Duration) async {
        await Task.detached { try? await Task.sleep(for: duration) }.value
    }

    // MARK: - The module's word

    /// Waits for the module's word in the step's folder, while the process runs and for
    /// `wordTimeout` at most. Nothing has been handed over yet, so any problem leaves nothing sent.
    /// `.notYet` when the step's task was cancelled.
    private static func word(in folder: URL, of process: Process, _ configuration: Configuration) async -> ClaudeStepModule.Word {
        let file = folder.appending(path: ClaudeStepModule.word)
        let versions = configuration.anyVersion ? nil : ClaudeStepModule.versions(beside: configuration.configDirectory)
        let deadline = ContinuousClock.now + configuration.wordTimeout
        while !Task.isCancelled {
            // Asked before the word is read, so a word written just before the end still counts.
            let running = process.isRunning, late = ContinuousClock.now >= deadline
            let word = ClaudeStepModule.read(try? Data(contentsOf: file), versions: versions)
            guard word == .notYet else { return word }
            if !running { return .problem("Claude Code ended before its module said it was in place") }
            if late { return .problem("its module didn't say it was in place within \(configuration.wordTimeout)") }
            await pause(.milliseconds(20))
        }
        return .notYet
    }

    // MARK: - The command

    /// What the module's folder is called, after the step's own.
    static let moduleSuffix = "-module"

    static func commandArguments(_ configuration: Configuration, server: InertMCPServer, module: URL) -> [String] {
        let mcpConfiguration = #"{"mcpServers":{"threshold":{"type":"http","url":"\#(server.url.absoluteString)"}}}"#
        var arguments = [
            "-p",
            "--model", configuration.model,
            // No built-in tools, no MCP servers but Threshold's, and only Threshold's tools allowed.
            "--tools", "",
            "--strict-mcp-config", "--mcp-config", mcpConfiguration,
            "--allowedTools", "mcp__threshold__*",
            "--permission-prompts", "none",
            "--disable-slash-commands",
            "--system-prompt", configuration.systemPrompt,
            "--no-session-persistence",
            "--input-format", "stream-json",
            "--output-format", "stream-json", "--verbose",
            // A backstop: the step is stopped at the first tool call anyway.
            "--max-turns", "1",
            // Threshold's own module, for this step alone: it leaves out what Claude Code adds.
            "--plugin-dir", module.path,
        ]
        if let debugFile = configuration.debugFile {
            arguments += ["--debug-file", debugFile.path]
        }
        return arguments
    }

    /// The names a step's environment may hold: the allowlist below, and nothing else.
    public static var allowedEnvironment: Set<String> {
        Set(environment(configDirectory: URL(filePath: "/"), bodies: URL(filePath: "/")).keys)
    }

    /// The whole environment, allowlisted. Nothing comes from Threshold's own.
    static func environment(configDirectory: URL, bodies: URL? = nil) -> [String: String] {
        let user = NSUserName()
        // Each request's body, whole, into that folder and nowhere else: telemetry stays off.
        let log = bodies.map { ["OTEL_LOG_RAW_API_BODIES": "file:" + $0.path] } ?? [:]
        return [
            "HOME": NSHomeDirectory(),
            "USER": user,
            "LOGNAME": user,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": URL.temporaryDirectory.path,
            "CLAUDE_CONFIG_DIR": configDirectory.path,
            "DISABLE_AUTOUPDATER": "1",
            // Telemetry, error reporting and the update check off (probe 12: analytics were on by default).
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ].merging(log) { first, _ in first }
    }

    // MARK: - Sign-in

    /// What `claude auth status --json` says of a configuration directory. Only these four
    /// fields are read; the account's email and organisation are never decoded. The status
    /// holds no credential.
    public struct AuthStatus: Sendable, Equatable, Decodable {
        public var loggedIn: Bool
        public var authMethod: String?
        public var subscriptionType: String?
        public var loginExpiresAt: String?

        /// Signed in to a Claude plan, the only sign-in Threshold uses. A Console sign-in
        /// bills the API, and Threshold uses no API keys.
        public var onClaudePlan: Bool { loggedIn && authMethod == "claude.ai" }

        public init(loggedIn: Bool, authMethod: String?, subscriptionType: String?, loginExpiresAt: String?) {
            self.loggedIn = loggedIn
            self.authMethod = authMethod
            self.subscriptionType = subscriptionType
            self.loginExpiresAt = loginExpiresAt
        }

        public static func decode(_ data: Data) throws -> AuthStatus {
            try JSONDecoder().decode(AuthStatus.self, from: data)
        }
    }

    /// Asks Claude Code whether `configDirectory` is signed in, with the steps' own environment.
    public static func authStatus(executable: URL, configDirectory: URL) async throws -> AuthStatus {
        try AuthStatus.decode(await statusData(executable: executable, configDirectory: configDirectory))
    }

    /// The signed-in account's own address, so that a step's call that holds it can be refused
    /// (`ClaudeAccount`). Only that one field is decoded, from the same status, which reads no
    /// sign-in file of Claude Code's here and holds no credential.
    public static func account(executable: URL, configDirectory: URL) async throws -> ClaudeAccount {
        try ClaudeAccount.decode(await statusData(executable: executable, configDirectory: configDirectory))
    }

    private static func statusData(executable: URL, configDirectory: URL) async throws -> Data {
        try await Task.detached {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["auth", "status", "--json"]
            process.environment = environment(configDirectory: configDirectory)
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return data
        }.value
    }

    /// Runs Claude Code's own sign-in, `claude auth login --claudeai`, in this terminal: it
    /// takes the terminal's input and output, so the person signs in through Anthropic's
    /// flow and Threshold never sees the credential. Returns the exit status.
    public static func login(executable: URL, configDirectory: URL) async throws -> Int32 {
        try await Task.detached {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["auth", "login", "--claudeai"]
            process.environment = environment(configDirectory: configDirectory)
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
    }

    // MARK: - The stream

    enum Signal: Sendable, Equatable {
        case result
        case toolCall(ToolCall)
        /// A rate-limit event showing the plan, without extra usage.
        case rateLimit
        case overage(String)
        case unexpectedTool(String)
        case timedOut
        /// A held tool call's wait for the rate-limit event is over.
        case graceOver
        case outputClosed
    }

    /// What a step does with each signal. Pure, so its rules are tested without a process.
    ///
    /// A tool call is held unanswered until the step's rate-limit event has been seen, or
    /// for `rateLimitGrace`, and only then is the process stopped. Claude Code emits that
    /// event at the end of the model's response, which can come after the call reaches
    /// Threshold, and a process stopped first never shows whether the step drew on extra
    /// usage. While the call is held Claude Code is waiting on it, so it sends nothing.
    struct Steering {
        enum Action: Equatable {
            case wait
            case writeNextBatch
            /// Hold the call, and send `.graceOver` after `rateLimitGrace`.
            case holdCall
            /// Stop the process with SIGTERM.
            case stop(Ending)
            /// The process is done without being stopped.
            case finish(Ending)
        }

        let batches: Int
        private var written = 1
        private var heldCall: ToolCall?
        private var sawRateLimit = false

        init(batches: Int) {
            self.batches = batches
        }

        mutating func handle(_ signal: Signal) -> Action {
            switch signal {
            case .result:
                if let heldCall { return .stop(.toolCall(heldCall)) }
                guard written < batches else { return .finish(.result) }
                written += 1
                // The next batch's request has its own rate-limit event.
                sawRateLimit = false
                return .writeNextBatch
            case .toolCall(let call):
                guard heldCall == nil else { return .wait }
                heldCall = call
                return sawRateLimit ? .stop(.toolCall(call)) : .holdCall
            case .rateLimit:
                sawRateLimit = true
                return heldCall.map { .stop(.toolCall($0)) } ?? .wait
            case .graceOver:
                return heldCall.map { .stop(.toolCall($0)) } ?? .wait
            case .overage(let line):
                return .stop(.overage(line))
            case .unexpectedTool(let name):
                return .stop(.unexpectedTool(name))
            case .timedOut:
                return .stop(.timedOut)
            case .outputClosed:
                return .finish(.exited)
            }
        }
    }

    static func signal(for line: String) -> Signal? {
        guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        switch event["type"] as? String {
        case "result":
            return .result
        case "rate_limit_event":
            let info = event["rate_limit_info"] as? [String: Any] ?? [:]
            return info["isUsingOverage"] as? Bool == true ? .overage(line) : .rateLimit
        case "assistant":
            let message = event["message"] as? [String: Any] ?? [:]
            for block in message["content"] as? [[String: Any]] ?? [] where block["type"] as? String == "tool_use" {
                let name = block["name"] as? String ?? ""
                if !name.hasPrefix("mcp__threshold__") { return .unexpectedTool(name) }
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - Processes

    /// Every process descended from `pid`, found through libproc.
    static func descendants(of pid: pid_t) -> [pid_t] {
        var found: [pid_t] = []
        var pending = [pid]
        while let parent = pending.popLast() {
            let estimate = proc_listchildpids(parent, nil, 0)
            guard estimate > 0 else { continue }
            var buffer = [pid_t](repeating: 0, count: Int(estimate) + 16)
            let count = proc_listchildpids(parent, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.stride))
            guard count > 0 else { continue }
            let children = buffer.prefix(Int(count)).filter { $0 > 0 }
            found += children
            pending += children
        }
        return found
    }

    private final class EventLog: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []

        var lines: [String] { lock.withLock { stored } }

        func append(_ line: String) {
            lock.withLock { stored.append(line) }
        }
    }
}
