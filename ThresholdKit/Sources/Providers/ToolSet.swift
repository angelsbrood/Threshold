import Envelope
import Foundation
import MCP

/// Threshold's tool set: its actions as function tools, defined once and offered
/// unchanged to every provider. Each tool's arguments come from one table of
/// parameters, which both its JSON Schema and its parsing are read from, so what a
/// model is told and what Threshold accepts can't drift apart.
public enum ToolSet {
    public static let definitions: [ToolDefinition] = [
        ToolDefinition(
            name: "screenshot",
            description: "Take a fresh screenshot of the browser. Every turn already shows the screen after your last action, so use this only when you need to look again.",
            parameters: []
        ) { _ in .screenshot },
        ToolDefinition(
            name: "mouse_move",
            description: "Move the mouse pointer to a point, without clicking (to hover).",
            parameters: [.x, .y]
        ) { .act(.move(x: $0.int("x"), y: $0.int("y"))) },
        ToolDefinition(
            name: "click",
            description: "Click at a point. Use clicks 2 for a double click and 3 for a triple click.",
            parameters: [
                .x, .y,
                ToolParameter("button", .choice(Door.MouseButton.allCases.map(\.rawValue)), "The mouse button.", default: "left"),
                ToolParameter("clicks", .integer(min: 1, max: 3), "How many presses: 1, 2 or 3.", default: 1),
            ]
        ) { arguments in
            .act(.click(
                x: arguments.int("x"), y: arguments.int("y"),
                button: Door.MouseButton(rawValue: arguments.string("button"))!,
                count: arguments.int("clicks")
            ))
        },
        ToolDefinition(
            name: "drag",
            description: "Press the left button at one point, move to another and release.",
            parameters: [
                ToolParameter("from_x", .coordinate, "Where the drag starts, in screenshot pixels from the left."),
                ToolParameter("from_y", .coordinate, "Where the drag starts, in screenshot pixels from the top."),
                ToolParameter("to_x", .coordinate, "Where the drag ends, in screenshot pixels from the left."),
                ToolParameter("to_y", .coordinate, "Where the drag ends, in screenshot pixels from the top."),
            ]
        ) { .act(.drag(fromX: $0.int("from_x"), fromY: $0.int("from_y"), toX: $0.int("to_x"), toY: $0.int("to_y"))) },
        ToolDefinition(
            name: "scroll",
            description: "Scroll with the mouse wheel over a point.",
            parameters: [
                .x, .y,
                ToolParameter("direction", .choice(Door.ScrollDirection.allCases.map(\.rawValue)), "Which way to scroll."),
                ToolParameter("amount", .integer(min: 1, max: Door.Action.maxScrollAmount), "How many wheel steps.", default: 3),
            ]
        ) { arguments in
            .act(.scroll(
                x: arguments.int("x"), y: arguments.int("y"),
                direction: Door.ScrollDirection(rawValue: arguments.string("direction"))!,
                amount: arguments.int("amount")
            ))
        },
        ToolDefinition(
            name: "type",
            description: "Type text with the keyboard into whatever has focus. A newline in the text presses Enter.",
            parameters: [
                ToolParameter("text", .text(maxLength: Door.Action.maxTextLength), "The text to type."),
            ]
        ) { .act(.type(text: $0.string("text"))) },
        ToolDefinition(
            name: "key",
            description: "Press a key or a key combination, such as Enter, Escape, Tab, PageDown, ctrl+l or shift+Tab.",
            parameters: [
                ToolParameter("keys", .keys, "The key, or keys joined with +."),
            ]
        ) { .act(.key(combination: $0.string("keys"))) },
        ToolDefinition(
            name: "wait",
            description: "Wait, for example for a page to finish loading, then look at the screen again.",
            parameters: [
                ToolParameter("seconds", .number(min: 0, max: Double(Door.Action.maxWaitMilliseconds) / 1000), "How long to wait."),
            ]
        ) { .act(.wait(milliseconds: Int(($0.double("seconds") * 1000).rounded()))) },
    ]

    /// The researcher's tools (milestone 7, A5): the standard set, which stays as pinned, and
    /// `propose`, which puts the page the browser is on forward as one option. Threshold reads
    /// the option from the site's own records, never from the model's words or the page's text.
    public static let researcher: [ToolDefinition] = definitions + [
        ToolDefinition(
            name: "propose",
            description: "Put forward the page the browser is on as one of the options the person will choose from. Use it on each option's own page; Threshold reads the option from the site itself.",
            parameters: []
        ) { _ in .propose },
    ]

    /// Which tools an agent is offered: the standard set, or a researcher's (A5).
    public enum Role: String, Sendable, Equatable {
        case standard
        case researcher

        public var definitions: [ToolDefinition] { self == .researcher ? ToolSet.researcher : ToolSet.definitions }
    }

    /// The tool set as MCP tools, for a provider that takes tools over MCP.
    public static var mcpTools: [Tool] { mcpTools(definitions) }

    /// `tools` as MCP tools.
    public static func mcpTools(_ tools: [ToolDefinition]) -> [Tool] {
        tools.map { Tool(name: $0.name, description: $0.description, inputSchema: $0.inputSchema) }
    }

    /// What a tool call asks of the room. Throws a refusal written for the model when the
    /// call doesn't fit the tool set. Whether a point is on the screen is the room's check.
    public static func command(for call: ToolCall, in tools: [ToolDefinition] = definitions) throws(ToolCallError) -> ToolCommand {
        guard let definition = tools.first(where: { $0.name == call.name }) else {
            throw ToolCallError("there's no tool \"\(call.name)\"; the tools are \(tools.map(\.name).joined(separator: ", "))")
        }
        return try definition.command(call.arguments)
    }

    /// Whether `call` asks for nothing but another look at the screen, now or after a wait. A refused one doesn't.
    public static func onlyLooks(_ call: ToolCall) -> Bool {
        switch try? command(for: call) {
        case .screenshot?, .act(.wait)?: true
        default: false
        }
    }
}

/// One tool: its name, what it does, its parameters, and the command a valid call becomes.
public struct ToolDefinition: Sendable {
    public let name: String
    public let description: String
    public let parameters: [ToolParameter]
    private let make: @Sendable (ToolArguments) -> ToolCommand

    init(name: String, description: String, parameters: [ToolParameter], make: @escaping @Sendable (ToolArguments) -> ToolCommand) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.make = make
    }

    /// The arguments' JSON Schema. Parameters with no default are required, and no others are allowed.
    public var inputSchema: Value {
        var properties: [String: Value] = [:]
        for parameter in parameters { properties[parameter.name] = parameter.schema }
        return .object([
            "type": "object",
            "properties": .object(properties),
            "required": .array(parameters.filter { $0.defaultValue == nil }.map { .string($0.name) }),
            "additionalProperties": .bool(false),
        ])
    }

    func command(_ arguments: [String: Value]) throws(ToolCallError) -> ToolCommand {
        let known = Set(parameters.map(\.name))
        if let unknown = arguments.keys.sorted().first(where: { !known.contains($0) }) {
            let list = parameters.isEmpty ? "it takes none" : "its arguments are \(parameters.map(\.name).joined(separator: ", "))"
            throw ToolCallError("\(name) has no argument \"\(unknown)\"; \(list)")
        }
        var values: [String: Value] = [:]
        for parameter in parameters {
            guard let value = arguments[parameter.name] ?? parameter.defaultValue else {
                throw ToolCallError("\(name) needs \(parameter.name)")
            }
            values[parameter.name] = try parameter.check(value, in: name)
        }
        return make(ToolArguments(values: values))
    }
}

/// One argument of a tool: its type and range, as both the schema and the check read them.
public struct ToolParameter: Sendable {
    public enum Kind: Sendable, Equatable {
        case integer(min: Int, max: Int?)
        case number(min: Double, max: Double)
        case text(maxLength: Int)
        case choice([String])
        /// A key or combination, as `KeyNames` reads it.
        case keys

        /// A point on the screen, in screenshot pixels. Whether it's on this screen is the room's check.
        static let coordinate = Kind.integer(min: 0, max: nil)
    }

    public let name: String
    public let kind: Kind
    public let description: String
    /// Nil when the argument is required.
    public let defaultValue: Value?

    init(_ name: String, _ kind: Kind, _ description: String, default defaultValue: Value? = nil) {
        self.name = name
        self.kind = kind
        self.description = description
        self.defaultValue = defaultValue
    }

    static let x = ToolParameter("x", .coordinate, "Screenshot pixels from the left edge.")
    static let y = ToolParameter("y", .coordinate, "Screenshot pixels from the top edge.")

    var schema: Value {
        var schema: [String: Value] = ["description": .string(description)]
        switch kind {
        case .integer(let min, let max):
            schema["type"] = "integer"
            schema["minimum"] = .int(min)
            if let max { schema["maximum"] = .int(max) }
        case .number(let min, let max):
            schema["type"] = "number"
            schema["minimum"] = .double(min)
            schema["maximum"] = .double(max)
        case .text(let maxLength):
            schema["type"] = "string"
            schema["minLength"] = .int(1)
            schema["maxLength"] = .int(maxLength)
        case .choice(let options):
            schema["type"] = "string"
            schema["enum"] = .array(options.map { .string($0) })
        case .keys:
            schema["type"] = "string"
            schema["minLength"] = .int(1)
        }
        if let defaultValue { schema["default"] = defaultValue }
        return .object(schema)
    }

    /// The value, checked against this parameter and normalised: integers as `.int`,
    /// numbers as `.double`, keys in xdotool's names.
    func check(_ value: Value, in tool: String) throws(ToolCallError) -> Value {
        let label = "\(tool)'s \(name)"
        switch kind {
        case .integer(let min, let max):
            let integer: Int
            switch value {
            case .int(let found):
                integer = found
            case .double(let found) where found.rounded() == found && abs(found) < 1e15:
                integer = Int(found)
            default:
                throw ToolCallError("\(label) must be a whole number, not \(Self.show(value))")
            }
            guard integer >= min, max.map({ integer <= $0 }) ?? true else {
                throw ToolCallError("\(label) must be \(max.map { "from \(min) to \($0)" } ?? "at least \(min)"), not \(integer)")
            }
            return .int(integer)
        case .number(let min, let max):
            let number: Double
            switch value {
            case .int(let found): number = Double(found)
            case .double(let found): number = found
            default: throw ToolCallError("\(label) must be a number, not \(Self.show(value))")
            }
            guard (min...max).contains(number) else {
                throw ToolCallError("\(label) must be from \(Self.show(.double(min))) to \(Self.show(.double(max))), not \(Self.show(value))")
            }
            return .double(number)
        case .text(let maxLength):
            guard case .string(let text) = value else { throw ToolCallError("\(label) must be text, not \(Self.show(value))") }
            guard !text.isEmpty, text.count <= maxLength else {
                throw ToolCallError("\(label) must be 1 to \(maxLength) characters, not \(text.count)")
            }
            return value
        case .choice(let options):
            guard case .string(let text) = value, options.contains(text) else {
                throw ToolCallError("\(label) must be one of \(options.joined(separator: ", ")), not \(Self.show(value))")
            }
            return value
        case .keys:
            guard case .string(let text) = value else { throw ToolCallError("\(label) must be text, not \(Self.show(value))") }
            return .string(try KeyNames.xdotool(text))
        }
    }

    /// A value as the model wrote it, for a refusal.
    static func show(_ value: Value) -> String {
        switch value {
        case .string(let text): "\"\(text)\""
        case .int(let number): String(number)
        case .double(let number): number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
        case .bool(let flag): String(flag)
        case .null: "null"
        case .array: "a list"
        case .object: "an object"
        case .data: "data"
        }
    }
}

/// A call's arguments once checked, read by the tool that made them.
struct ToolArguments {
    let values: [String: Value]

    func int(_ name: String) -> Int { values[name]!.intValue! }
    func double(_ name: String) -> Double { values[name]!.doubleValue! }
    func string(_ name: String) -> String { values[name]!.stringValue! }
}

/// A tool call as a provider returns it: the tool's name and its arguments as JSON values.
public struct ToolCall: Sendable, Equatable, CustomStringConvertible {
    public let name: String
    public let arguments: [String: Value]

    public init(name: String, arguments: [String: Value]) {
        self.name = name
        self.arguments = arguments
    }

    /// `click(button: "left", x: 640, y: 120)`, arguments in name order.
    public var description: String {
        "\(name)(" + arguments.keys.sorted().map { "\($0): \(ToolParameter.show(arguments[$0]!))" }.joined(separator: ", ") + ")"
    }

    /// The call as a screen reads it: the words the agent itself put in it. The tool's name and its
    /// arguments' names are Threshold's, there whatever the agent does, so a left-out "text" isn't
    /// in `type(text: "hello")`; a place on the screen, an amount, a key or one of an argument's own
    /// options is a move and says nothing, so a left-out "7" isn't in `click(x: 7, y: 300)`. A tool or
    /// an argument Threshold doesn't have, and a value its argument doesn't take, are the agent's
    /// words, and read.
    public var agentsWords: String {
        let tool = ToolSet.researcher.first { $0.name == name }
        let said = arguments.keys.sorted().compactMap { key -> String? in
            let value = arguments[key]!, shown = ToolParameter.show(value)
            guard let parameter = tool?.parameters.first(where: { $0.name == key }) else { return "\(key): \(shown)" }
            if case .text = parameter.kind { return shown }
            return (try? parameter.check(value, in: name)) == nil ? shown : nil
        }
        return ((tool == nil ? [name] : []) + said).joined(separator: ", ")
    }
}

/// What a tool call asks of the room, or of Threshold.
public enum ToolCommand: Sendable, Equatable {
    case screenshot
    case act(Door.Action)
    /// The researcher puts the page it's on forward (milestone 7, A5).
    case propose
}

/// Why a tool call was refused, written for the model, which gets it back as the call's result.
public struct ToolCallError: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}
