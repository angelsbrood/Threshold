import Darwin
import Foundation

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

        public init(
            executable: URL,
            configDirectory: URL,
            model: String = "claude-opus-5-5",
            systemPrompt: String,
            timeout: Duration = .seconds(180),
            debugFile: URL? = nil
        ) {
            self.executable = executable
            self.configDirectory = configDirectory
            self.model = model
            self.systemPrompt = systemPrompt
            self.timeout = timeout
            self.debugFile = debugFile
        }
    }

    public enum Ending: Sendable {
        /// The model asked for a Threshold tool, and the process was stopped.
        case toolCall(InertMCPServer.ToolCall)
        /// The model finished without asking for a tool.
        case result
        /// A rate-limit event showed the step drawing on extra usage. Stopped.
        case overage(String)
        /// The model asked for a tool that isn't Threshold's. Stopped.
        case unexpectedTool(String)
        /// The process ended on its own before any of the above.
        case exited
        case timedOut
    }

    public struct Report: Sendable {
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
    }

    /// Runs one step. Each batch is a list of stream-json input lines. After every
    /// batch but the last, the step waits for a `result` event before writing the next.
    public static func run(_ configuration: Configuration, server: InertMCPServer, batches: [[Data]]) async throws -> Report {
        precondition(!batches.isEmpty)
        let workingDirectory = URL.temporaryDirectory.appending(path: "threshold-step-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workingDirectory) }

        let arguments = commandArguments(configuration, server: server)
        let process = Process()
        process.executableURL = configuration.executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment(configuration)
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let pid = process.processIdentifier

        let log = EventLog()
        let (signals, signal) = AsyncStream<Signal>.makeStream()

        let reader = Task {
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    log.append(line)
                    if let event = Self.signal(for: line) { signal.yield(event) }
                }
            } catch {}
            signal.yield(.outputClosed)
        }
        let errorReader = Task {
            String(decoding: (try? errors.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
        }
        let callWatcher = Task {
            for await call in server.calls {
                signal.yield(.toolCall(call))
                break
            }
        }
        let timer = Task {
            try? await Task.sleep(for: configuration.timeout)
            if !Task.isCancelled { signal.yield(.timedOut) }
        }

        var ending = Ending.exited
        var descendants: [pid_t] = []
        var nextBatch = 0
        func writeNextBatch() {
            for line in batches[nextBatch] {
                try? input.fileHandleForWriting.write(contentsOf: line + Data("\n".utf8))
            }
            nextBatch += 1
        }
        func stop(_ why: Ending) {
            ending = why
            descendants = Self.descendants(of: pid)
            kill(pid, SIGTERM)
        }

        writeNextBatch()
        loop: for await event in signals {
            switch event {
            case .result:
                if nextBatch < batches.count {
                    writeNextBatch()
                } else {
                    ending = .result
                    try? input.fileHandleForWriting.close()
                    break loop
                }
            case .toolCall(let call):
                stop(.toolCall(call))
                break loop
            case .overage(let line):
                stop(.overage(line))
                break loop
            case .unexpectedTool(let name):
                stop(.unexpectedTool(name))
                break loop
            case .timedOut:
                stop(.timedOut)
                break loop
            case .outputClosed:
                ending = .exited
                break loop
            }
        }
        timer.cancel()
        callWatcher.cancel()

        // Give it time to exit on its own, then force it.
        let deadline = ContinuousClock.now + .seconds(10)
        while process.isRunning, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if process.isRunning {
            if descendants.isEmpty { descendants = Self.descendants(of: pid) }
            kill(pid, SIGKILL)
            process.waitUntilExit()
        }
        try? input.fileHandleForWriting.close()
        await reader.value
        let standardError = await errorReader.value

        return Report(
            ending: ending,
            events: log.lines,
            standardError: standardError,
            terminationStatus: process.terminationStatus,
            terminatedBySignal: process.terminationReason == .uncaughtSignal,
            descendants: descendants,
            survivors: descendants.filter { kill($0, 0) == 0 },
            arguments: arguments
        )
    }

    // MARK: - The command

    static func commandArguments(_ configuration: Configuration, server: InertMCPServer) -> [String] {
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
        ]
        if let debugFile = configuration.debugFile {
            arguments += ["--debug-file", debugFile.path]
        }
        return arguments
    }

    /// The whole environment, allowlisted. Nothing comes from Threshold's own.
    static func environment(_ configuration: Configuration) -> [String: String] {
        let user = NSUserName()
        return [
            "HOME": NSHomeDirectory(),
            "USER": user,
            "LOGNAME": user,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": URL.temporaryDirectory.path,
            "CLAUDE_CONFIG_DIR": configuration.configDirectory.path,
            "DISABLE_AUTOUPDATER": "1",
            // Telemetry, error reporting and the update check off (probe 12: analytics were on by default).
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ]
    }

    // MARK: - The stream

    enum Signal: Sendable {
        case result
        case toolCall(InertMCPServer.ToolCall)
        case overage(String)
        case unexpectedTool(String)
        case timedOut
        case outputClosed
    }

    static func signal(for line: String) -> Signal? {
        guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        switch event["type"] as? String {
        case "result":
            return .result
        case "rate_limit_event":
            let info = event["rate_limit_info"] as? [String: Any] ?? [:]
            return info["isUsingOverage"] as? Bool == true ? .overage(line) : nil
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
