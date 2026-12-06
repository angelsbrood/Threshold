import Foundation

/// The narrow door's messages. The host connects to the guest helper, which sends
/// `Ready` once Chromium's window is up. Then each request from the host gets one
/// answer: `Screenshot` → `Image`, `Act` → `ActResult`, or `ErrorFrame` for either.
public enum Door {
    /// The door's vocabulary: its band is 1–19. The DevTools relay has its own.
    public enum FrameType: UInt8, FrameVocabulary, Codable {
        case ready = 1
        case screenshot = 2
        case image = 3
        case act = 4
        case actResult = 5
        case errorFrame = 6

        public static let channel = "the door"
    }

    /// Helper → host, first on every connection: Chromium's window is mapped and focused.
    public struct Ready: WireFrame, Equatable {
        public static let frameType = FrameType.ready
        public var window: String
        public var width: Int
        public var height: Int

        public init(window: String, width: Int, height: Int) {
            self.window = window
            self.width = width
            self.height = height
        }
    }

    /// Host → helper: send the screen.
    public struct Screenshot: WireFrame, Equatable {
        public static let frameType = FrameType.screenshot
        public init() {}
    }

    /// Helper → host: the screen as a PNG (base64 in the JSON body).
    public struct Image: WireFrame, Equatable {
        public static let frameType = FrameType.image
        public var width: Int
        public var height: Int
        public var png: Data

        public init(width: Int, height: Int, png: Data) {
            self.width = width
            self.height = height
            self.png = png
        }
    }

    /// Host → helper: perform one action.
    public struct Act: WireFrame, Equatable {
        public static let frameType = FrameType.act
        public var action: Action

        public init(_ action: Action) {
            self.action = action
        }
    }

    /// Helper → host: the action is done.
    public struct ActResult: WireFrame, Equatable {
        public static let frameType = FrameType.actResult
        /// How long the action took inside the guest.
        public var milliseconds: Int

        public init(milliseconds: Int) {
            self.milliseconds = milliseconds
        }
    }

    /// Either way: the request failed, or the peer broke the protocol.
    public struct ErrorFrame: WireFrame, Equatable {
        public static let frameType = FrameType.errorFrame
        public var message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    public enum MouseButton: String, Codable, Sendable, CaseIterable {
        case left, middle, right
    }

    public enum ScrollDirection: String, Codable, Sendable, CaseIterable {
        case up, down, left, right
    }

    /// One action from the tool set, other than the screenshot, which is its own frame.
    /// Both ends validate it: the host before sending, the helper before acting.
    public enum Action: Codable, Sendable, Equatable {
        case move(x: Int, y: Int)
        case click(x: Int, y: Int, button: MouseButton, count: Int)
        case drag(fromX: Int, fromY: Int, toX: Int, toY: Int)
        case scroll(x: Int, y: Int, direction: ScrollDirection, amount: Int)
        /// Text as typed on the keyboard. A newline types Return.
        case type(text: String)
        /// One xdotool key combination, such as `ctrl+l`, `shift+Tab` or `Return`.
        case key(combination: String)
        case wait(milliseconds: Int)

        public static let maxTextLength = 4096
        public static let maxWaitMilliseconds = 30_000
        public static let maxScrollAmount = 20

        /// Throws `ActionError` when the action can't be performed on a `width`×`height` screen.
        public func validate(width: Int, height: Int) throws {
            func point(_ x: Int, _ y: Int) throws {
                guard (0..<width).contains(x), (0..<height).contains(y) else {
                    throw ActionError("(\(x), \(y)) is off the \(width)×\(height) screen")
                }
            }
            switch self {
            case .move(let x, let y):
                try point(x, y)
            case .click(let x, let y, _, let count):
                try point(x, y)
                guard (1...3).contains(count) else { throw ActionError("a click is 1, 2 or 3 presses, not \(count)") }
            case .drag(let fromX, let fromY, let toX, let toY):
                try point(fromX, fromY)
                try point(toX, toY)
            case .scroll(let x, let y, _, let amount):
                try point(x, y)
                guard (1...Self.maxScrollAmount).contains(amount) else {
                    throw ActionError("a scroll is 1 to \(Self.maxScrollAmount) steps, not \(amount)")
                }
            case .type(let text):
                guard !text.isEmpty else { throw ActionError("there's no text to type") }
                guard text.count <= Self.maxTextLength else {
                    throw ActionError("the text is \(text.count) characters; the most is \(Self.maxTextLength)")
                }
                if let control = text.unicodeScalars.first(where: { $0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t" }) {
                    throw ActionError("the text holds control character U+\(String(control.value, radix: 16, uppercase: true))")
                }
            case .key(let combination):
                let parts = combination.split(separator: "+", omittingEmptySubsequences: false)
                let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
                guard combination.count <= 64, !parts.isEmpty,
                      parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(allowed.contains) }) else {
                    throw ActionError("\"\(combination)\" isn't one key combination, such as ctrl+l or Return")
                }
            case .wait(let milliseconds):
                guard (0...Self.maxWaitMilliseconds).contains(milliseconds) else {
                    throw ActionError("a wait is 0 to \(Self.maxWaitMilliseconds) ms, not \(milliseconds)")
                }
            }
        }

        /// About how long the guest takes to perform it, for the host's timeout.
        public var expectedMilliseconds: Int {
            switch self {
            case .move: 50
            case .click(_, _, _, let count): 100 * count
            case .drag: 400
            case .scroll(_, _, _, let amount): 60 * amount
            case .type(let text): 15 * text.count
            case .key: 50
            case .wait(let milliseconds): milliseconds
            }
        }
    }

    public struct ActionError: Error, Sendable, Equatable, CustomStringConvertible {
        public let description: String

        public init(_ description: String) {
            self.description = description
        }
    }
}
