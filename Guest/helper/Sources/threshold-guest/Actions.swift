#if canImport(Musl)
import Envelope
import Foundation
import Musl

/// Chromium's window and the screen, through xdotool and scrot.
enum Screen {
    /// Chromium's window, once it's mapped. Keys sent before then are lost (probe 3).
    static func chromiumWindow(within timeout: Duration) -> String? {
        let deadline = ContinuousClock.now + timeout
        repeat {
            if let window = try? Tool.run(xdotool, ["search", "--onlyvisible", "--class", "chromium"])
                .split(separator: "\n").first {
                return String(window)
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while ContinuousClock.now < deadline
        return nil
    }

    static func activate(_ window: String) {
        _ = try? Tool.run(xdotool, ["windowactivate", "--sync", window])
    }

    /// The display's size, as `xdotool getdisplaygeometry` prints it ("1280 800").
    static func size() -> (Int, Int)? {
        guard let output = try? Tool.run(xdotool, ["getdisplaygeometry"]) else { return nil }
        let numbers = output.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        return numbers.count == 2 ? (numbers[0], numbers[1]) : nil
    }

    /// The screen as a PNG. scrot writes it into a folder only this process can read,
    /// and the file is removed once read.
    static func capture() throws -> Data {
        let file = scratch.appending(path: "screen.png")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try Tool.run("/usr/bin/scrot", ["--overwrite", "--silent", file.path])
        return try Data(contentsOf: file)
    }

    private static let scratch: URL = {
        var template = Array((NSTemporaryDirectory() + "threshold-guest-XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { fail("mkdtemp") }
        return URL(fileURLWithPath: String(cString: made))
    }()
}

/// The tool set's actions, other than the screenshot.
enum Actions {
    static func perform(_ action: Door.Action) throws {
        switch action {
        case .move(let x, let y):
            try Tool.run(xdotool, ["mousemove", "\(x)", "\(y)"])
        case .click(let x, let y, let button, let count):
            try Tool.run(xdotool, ["mousemove", "\(x)", "\(y)", "click", "--repeat", "\(count)", "--delay", "80", number(button)])
        case .drag(let fromX, let fromY, let toX, let toY):
            // Through two points on the way, so the page sees a drag rather than a jump.
            let path = [(fromX * 2 + toX) / 3, (fromY * 2 + toY) / 3, (fromX + toX * 2) / 3, (fromY + toY * 2) / 3]
            try Tool.run(xdotool, [
                "mousemove", "\(fromX)", "\(fromY)", "mousedown", "1", "sleep", "0.1",
                "mousemove", "\(path[0])", "\(path[1])", "sleep", "0.1",
                "mousemove", "\(path[2])", "\(path[3])", "sleep", "0.1",
                "mousemove", "\(toX)", "\(toY)", "sleep", "0.1", "mouseup", "1",
            ])
        case .scroll(let x, let y, let direction, let amount):
            let button = switch direction { case .up: "4"; case .down: "5"; case .left: "6"; case .right: "7" }
            try Tool.run(xdotool, ["mousemove", "\(x)", "\(y)", "click", "--repeat", "\(amount)", "--delay", "60", button])
        case .type(let text):
            // From standard input, so nothing in the text can be read as an option.
            try Tool.run(xdotool, ["type", "--delay", "12", "--file", "-"], input: Data(text.utf8))
        case .key(let combination):
            try Tool.run(xdotool, ["key", "--clearmodifiers", combination])
        case .wait(let milliseconds):
            Thread.sleep(forTimeInterval: Double(milliseconds) / 1000)
        }
    }

    private static func number(_ button: Door.MouseButton) -> String {
        switch button {
        case .left: "1"
        case .middle: "2"
        case .right: "3"
        }
    }
}

let xdotool = "/usr/bin/xdotool"

struct ToolFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Runs a tool with arguments, never through a shell, and returns its standard output.
enum Tool {
    @discardableResult
    static func run(_ executable: String, _ arguments: [String], input: Data? = nil) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice
        try process.run()
        if let stdin, let input {
            try stdin.fileHandleForWriting.write(contentsOf: input)
            try stdin.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ToolFailure("\(URL(fileURLWithPath: executable).lastPathComponent) exited with \(process.terminationStatus)" + (detail.isEmpty ? "" : ": \(detail)"))
        }
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
