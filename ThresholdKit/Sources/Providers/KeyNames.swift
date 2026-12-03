import Foundation

/// Key names as models write them, mapped onto xdotool's, which is what the helper takes
/// (`Door.Action.key`). Names are matched without case, and keys in a combination are
/// joined with `+`.
public enum KeyNames {
    /// The xdotool combination for `keys`, such as `ctrl+l` for "Ctrl+L" or `Return` for "Enter".
    public static func xdotool(_ keys: String) throws(ToolCallError) -> String {
        let parts = keys.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.contains(where: \.isEmpty) else {
            throw ToolCallError("\"\(keys)\" isn't a key or combination: join keys with + and name each one, such as ctrl+l, shift+Tab or Enter (type a + with the type tool)")
        }
        var mapped: [String] = []
        for part in parts {
            guard let name = xdotool(key: part) else {
                throw ToolCallError("\"\(part)\" isn't a key name I know; use names such as Enter, Escape, Tab, Backspace, Delete, Space, ArrowUp, PageDown, Home, F5, a letter, a digit, or ctrl, alt, shift and cmd")
            }
            mapped.append(name)
        }
        return mapped.joined(separator: "+")
    }

    private static func xdotool(key: String) -> String? {
        if let named = names[key.lowercased()] { return named }
        if key.count == 1, let character = key.first {
            if character.isASCII, character.isLetter { return character.lowercased() }
            if character.isASCII, character.isNumber { return key }
            if let symbol = punctuation[character] { return symbol }
        }
        if key.count <= 3, key.first == "F" || key.first == "f", let number = Int(key.dropFirst()), (1...12).contains(number) {
            return "F\(number)"
        }
        return nil
    }

    /// Lower-cased names, aliases included.
    private static let names: [String: String] = [
        "ctrl": "ctrl", "control": "ctrl",
        "alt": "alt", "option": "alt", "opt": "alt",
        "shift": "shift",
        "cmd": "super", "command": "super", "meta": "super", "super": "super", "win": "super", "windows": "super",
        "enter": "Return", "return": "Return",
        "esc": "Escape", "escape": "Escape",
        "tab": "Tab",
        "backspace": "BackSpace",
        "delete": "Delete", "del": "Delete",
        "space": "space", "spacebar": "space",
        "up": "Up", "arrowup": "Up",
        "down": "Down", "arrowdown": "Down",
        "left": "Left", "arrowleft": "Left",
        "right": "Right", "arrowright": "Right",
        "home": "Home", "end": "End",
        "pageup": "Page_Up", "page_up": "Page_Up", "pgup": "Page_Up",
        "pagedown": "Page_Down", "page_down": "Page_Down", "pgdn": "Page_Down",
        "insert": "Insert", "ins": "Insert",
        "minus": "minus", "plus": "plus", "equal": "equal", "comma": "comma", "period": "period", "slash": "slash",
    ]

    /// Punctuation as X key names. `+` can't be one: it joins keys.
    private static let punctuation: [Character: String] = [
        "-": "minus", "=": "equal", ",": "comma", ".": "period", "/": "slash", ";": "semicolon",
        "'": "apostrophe", "[": "bracketleft", "]": "bracketright", "\\": "backslash", "`": "grave",
    ]
}
