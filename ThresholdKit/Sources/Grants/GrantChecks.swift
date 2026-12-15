import Foundation

/// The answer's shape on the wire (milestone 6 grants, item 7): every string in the answer
/// frame's JSON is a key, an id, or a value from the outcome's fixed sets (its kinds and
/// reasons). A title, a note or a name has nowhere to be; if one is there, this finds it.
public enum GrantAnswerShape {
    /// The values a string may hold, besides an id.
    public static let fixed: Set<String> = Set(GrantOutcome.Kind.allCases.map(\.rawValue)).union(GrantUnavailable.allCases.map(\.rawValue))
    /// The keys an answer frame may have.
    public static let keys: Set<String> = ["request", "grant", "outcome", "kind", "dates", "start", "end", "reason", "hours", "from", "to", "count"]

    /// The strings found in `body` (keys included), and those outside the fixed sets.
    public static func read(_ body: Data) throws -> (strings: Int, outside: [String]) {
        var strings = 0
        var outside: [String] = []
        func walk(_ value: Any) {
            switch value {
            case let object as [String: Any]:
                for (key, value) in object {
                    strings += 1
                    if !keys.contains(key) { outside.append(key) }
                    walk(value)
                }
            case let array as [Any]:
                array.forEach(walk)
            case let string as String:
                strings += 1
                if !fixed.contains(string), UUID(uuidString: string) == nil { outside.append(string) }
            default:
                break
            }
        }
        walk(try JSONSerialization.jsonObject(with: body))
        return (strings, outside)
    }
}
