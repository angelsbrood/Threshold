import Envelope
import Foundation
import MCP
@testable import Providers
import Testing

private func call(_ name: String, _ arguments: [String: Value] = [:]) -> ToolCall {
    ToolCall(name: name, arguments: arguments)
}

@Suite("The tool set")
struct ToolSetTests {
    @Test("Every tool becomes the right command, defaults included", arguments: [
        (call("screenshot"), ToolCommand.screenshot),
        (call("mouse_move", ["x": 10, "y": 20]), .act(.move(x: 10, y: 20))),
        (call("click", ["x": 640, "y": 120]), .act(.click(x: 640, y: 120, button: .left, count: 1))),
        (call("click", ["x": 1, "y": 2, "button": "right", "clicks": 2]), .act(.click(x: 1, y: 2, button: .right, count: 2))),
        (call("click", ["x": .double(640), "y": .double(120.0)]), .act(.click(x: 640, y: 120, button: .left, count: 1))),
        (call("drag", ["from_x": 1, "from_y": 2, "to_x": 3, "to_y": 4]), .act(.drag(fromX: 1, fromY: 2, toX: 3, toY: 4))),
        (call("scroll", ["x": 5, "y": 6, "direction": "down"]), .act(.scroll(x: 5, y: 6, direction: .down, amount: 3))),
        (call("scroll", ["x": 5, "y": 6, "direction": "left", "amount": 20]), .act(.scroll(x: 5, y: 6, direction: .left, amount: 20))),
        (call("type", ["text": "t-shirt\n"]), .act(.type(text: "t-shirt\n"))),
        (call("key", ["keys": "Enter"]), .act(.key(combination: "Return"))),
        (call("key", ["keys": "Ctrl+L"]), .act(.key(combination: "ctrl+l"))),
        (call("wait", ["seconds": .double(1.5)]), .act(.wait(milliseconds: 1500))),
        (call("wait", ["seconds": 2]), .act(.wait(milliseconds: 2000))),
        (call("wait", ["seconds": 0]), .act(.wait(milliseconds: 0))),
    ])
    func parses(_ call: ToolCall, _ expected: ToolCommand) throws {
        #expect(try ToolSet.command(for: call) == expected)
    }

    @Test("A call that doesn't fit is refused, in words the model can act on", arguments: [
        (call("double_click", ["x": 1, "y": 1]), "there's no tool \"double_click\"; the tools are screenshot, mouse_move, click, drag, scroll, type, key, wait"),
        (call("click", ["x": 1]), "click needs y"),
        (call("click", ["x": "640", "y": 1]), "click's x must be a whole number, not \"640\""),
        (call("click", ["x": .double(2.5), "y": 1]), "click's x must be a whole number, not 2.5"),
        (call("click", ["x": -1, "y": 1]), "click's x must be at least 0, not -1"),
        (call("click", ["x": 1, "y": 1, "clicks": 4]), "click's clicks must be from 1 to 3, not 4"),
        (call("click", ["x": 1, "y": 1, "button": "Left"]), "click's button must be one of left, middle, right, not \"Left\""),
        (call("click", ["x": 1, "y": 1, "z": 3]), "click has no argument \"z\"; its arguments are x, y, button, clicks"),
        (call("screenshot", ["full": true]), "screenshot has no argument \"full\"; it takes none"),
        (call("scroll", ["x": 1, "y": 1, "direction": "down", "amount": 0]), "scroll's amount must be from 1 to 20, not 0"),
        (call("type", ["text": ""]), "type's text must be 1 to 4096 characters, not 0"),
        (call("type", ["text": 5]), "type's text must be text, not 5"),
        (call("wait", ["seconds": 31]), "wait's seconds must be from 0 to 30, not 31"),
        (call("wait", ["seconds": .double(-0.5)]), "wait's seconds must be from 0 to 30, not -0.5"),
        (call("key", ["keys": "ctrl+"]), "\"ctrl+\" isn't a key or combination: join keys with + and name each one, such as ctrl+l, shift+Tab or Enter (type a + with the type tool)"),
    ])
    func refuses(_ call: ToolCall, _ message: String) {
        #expect(throws: ToolCallError(message)) { try ToolSet.command(for: call) }
    }

    @Test("Key names map onto xdotool's", arguments: [
        ("Enter", "Return"), ("return", "Return"), ("Esc", "Escape"), ("Tab", "Tab"), ("shift+Tab", "shift+Tab"),
        ("Backspace", "BackSpace"), ("Del", "Delete"), ("Space", "space"),
        ("ArrowUp", "Up"), ("down", "Down"), ("PageDown", "Page_Down"), ("PgUp", "Page_Up"), ("Home", "Home"), ("End", "End"),
        ("Ctrl+L", "ctrl+l"), ("control+a", "ctrl+a"), ("cmd+c", "super+c"), ("Option+Left", "alt+Left"),
        ("ctrl + shift + t", "ctrl+shift+t"), ("ctrl+-", "ctrl+minus"), ("ctrl+=", "ctrl+equal"), ("ctrl+/", "ctrl+slash"),
        ("F5", "F5"), ("f12", "F12"), ("5", "5"), ("a", "a"), ("Q", "q"),
    ])
    func keyNames(_ name: String, _ expected: String) throws {
        let mapped = try KeyNames.xdotool(name)
        #expect(mapped == expected)
        // Whatever the mapping gives, the helper must take.
        try Door.Action.key(combination: mapped).validate(width: 1280, height: 800)
    }

    @Test("Unknown keys and broken combinations are refused", arguments: ["", "+", "ctrl+", "ctrl++", "Hyper", "F13", "F0", "é", "ctrl+Enter key", "ctrl;l"])
    func keyRefusals(_ name: String) {
        #expect(throws: ToolCallError.self) { try KeyNames.xdotool(name) }
    }

    @Test("The schema a model sees and the parsing Threshold does agree")
    func schemaAgreesWithParsing() throws {
        let mcp = ToolSet.mcpTools
        #expect(mcp.map(\.name) == ToolSet.definitions.map(\.name))
        #expect(Set(mcp.map(\.name)).count == mcp.count)
        for definition in ToolSet.definitions {
            guard case .object(let schema) = definition.inputSchema, case .object(let properties)? = schema["properties"] else {
                Issue.record("\(definition.name): the schema isn't an object with properties")
                continue
            }
            #expect(schema["type"] == "object")
            #expect(schema["additionalProperties"] == .bool(false))
            #expect(Set(properties.keys) == Set(definition.parameters.map(\.name)), "\(definition.name)")
            let required = definition.parameters.filter { $0.defaultValue == nil }.map(\.name)
            #expect(schema["required"] == .array(required.map { .string($0) }), "\(definition.name)")

            // The smallest call the schema allows parses, and the room would take its action.
            var minimal: [String: Value] = [:]
            for parameter in definition.parameters where parameter.defaultValue == nil {
                minimal[parameter.name] = smallest(parameter.kind)
            }
            let command = try ToolSet.command(for: ToolCall(name: definition.name, arguments: minimal))
            if case .act(let action) = command { try action.validate(width: 1280, height: 800) }

            // Each required argument is needed.
            for name in required {
                var missing = minimal
                missing[name] = nil
                #expect(throws: ToolCallError("\(definition.name) needs \(name)")) {
                    try ToolSet.command(for: ToolCall(name: definition.name, arguments: missing))
                }
            }
        }
    }

    @Test("Ranges come from the door's own limits")
    func rangesMatchTheDoor() throws {
        let scroll = try #require(ToolSet.definitions.first { $0.name == "scroll" })
        #expect(scroll.parameters.first { $0.name == "amount" }?.kind == .integer(min: 1, max: Door.Action.maxScrollAmount))
        let type = try #require(ToolSet.definitions.first { $0.name == "type" })
        #expect(type.parameters.first?.kind == .text(maxLength: Door.Action.maxTextLength))
        let wait = try #require(ToolSet.definitions.first { $0.name == "wait" })
        #expect(wait.parameters.first?.kind == .number(min: 0, max: Double(Door.Action.maxWaitMilliseconds) / 1000))
        #expect(try ToolSet.command(for: call("wait", ["seconds": 30])) == .act(.wait(milliseconds: Door.Action.maxWaitMilliseconds)))
    }

    @Test("A call reads as name(arguments), in name order")
    func callDescription() {
        #expect(call("click", ["y": 120, "x": 640, "button": "left"]).description == "click(button: \"left\", x: 640, y: 120)")
        #expect(call("wait", ["seconds": .double(1.5)]).description == "wait(seconds: 1.5)")
        #expect(call("screenshot").description == "screenshot()")
    }

    private func smallest(_ kind: ToolParameter.Kind) -> Value {
        switch kind {
        case .integer(let min, _): .int(min)
        case .number(let min, _): .double(min)
        case .text: "a"
        case .choice(let options): .string(options[0])
        case .keys: "Enter"
        }
    }
}

@Suite("The researcher's tools (milestone 7, A5)")
struct ResearcherToolsTests {
    @Test("The researcher's set is the standard one and propose; the standard set stays as pinned, and refuses propose")
    func theSets() throws {
        #expect(ToolSet.researcher.map(\.name) == ToolSet.definitions.map(\.name) + ["propose"])
        #expect(ToolSet.Role.standard.definitions.map(\.name) == ToolSet.definitions.map(\.name))
        #expect(ToolSet.Role.researcher.definitions.map(\.name) == ToolSet.researcher.map(\.name))
        #expect(!ToolSet.definitions.contains { $0.name == "propose" })
        let propose = ToolCall(name: "propose", arguments: [:])
        #expect(throws: ToolCallError.self) { try ToolSet.command(for: propose) }
        #expect(try ToolSet.command(for: propose, in: ToolSet.researcher) == .propose)
        #expect(throws: ToolCallError.self) { try ToolSet.command(for: ToolCall(name: "propose", arguments: ["page": "x"]), in: ToolSet.researcher) }
        #expect(ToolSet.mcpTools(ToolSet.researcher).map(\.name).last == "propose")
        #expect(ClaudeProvider.expectedTools(ToolSet.researcher).last == "mcp__threshold__propose")
        #expect(ClaudeProvider.expectedTools == ToolSet.definitions.map { "mcp__threshold__" + $0.name })
    }
}
