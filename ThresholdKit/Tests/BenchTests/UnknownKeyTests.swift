import Bench
import Fields
import Foundation
import Testing

/// Unknown keys are refused at every level (milestone 9, A2): in each object of every
/// development, original and outlined scenario file, a key the format doesn't have is refused,
/// with its path. Each shape of object (its path with the lists' places left out) is tried once,
/// in the first file that has it; together they are every object the 187 files hold.
struct UnknownKeyTests {
    static let eval = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Eval")
    /// Objects whose keys are the data's own, not the format's: a site's paths by page and its
    /// form's names by field.
    static let maps: Set<String> = ["site.paths", "site.formNames"]
    static let unknown = "notAKeyOfTheFormat"

    enum Step { case key(String), index(Int) }

    /// Each object in `value` by its path.
    static func objects(_ value: Any, at path: [Step] = [], into found: inout [[Step]]) {
        if let object = value as? [String: Any] {
            found.append(path)
            for (key, child) in object { objects(child, at: path + [.key(key)], into: &found) }
        } else if let list = value as? [Any] {
            for (index, child) in list.enumerated() { objects(child, at: path + [.index(index)], into: &found) }
        }
    }

    /// `value` with the unknown key added to the object at `path`.
    static func adding(_ value: Any, at path: ArraySlice<Step>) -> Any {
        guard let step = path.first else {
            var object = value as! [String: Any]
            object[unknown] = true
            return object
        }
        switch step {
        case .key(let key):
            var object = value as! [String: Any]
            object[key] = adding(object[key]!, at: path.dropFirst())
            return object
        case .index(let index):
            var list = value as! [Any]
            list[index] = adding(list[index], at: path.dropFirst())
            return list
        }
    }

    static func written(_ path: [Step], places: Bool) -> String {
        path.reduce(into: "") { text, step in
            switch step {
            case .key(let key): text += (text.isEmpty ? "" : ".") + key
            case .index(let index): text += places ? "[\(index)]" : "[]"
            }
        }
    }

    @Test("Every level of a scenario file refuses a key the format doesn't have, with its path")
    func everyLevel() throws {
        var shapes: [String: (file: String, json: Any, path: [Step])] = [:]
        for folder in ["scenarios", "originals", "outlined"] {
            let url = Self.eval.appending(path: folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path).filter({ $0.hasSuffix(".json") }).sorted() {
                let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url.appending(path: name)))
                var found: [[Step]] = []
                Self.objects(json, into: &found)
                for path in found {
                    let shape = Self.written(path, places: false)
                    if shapes[shape] == nil, !Self.maps.contains(shape) { shapes[shape] = ("\(folder)/\(name)", json, path) }
                }
            }
        }
        #expect(shapes.count >= 35, "\(shapes.count) shapes of object")
        var accepted: [String] = []
        for (shape, found) in shapes.sorted(by: { $0.key < $1.key }) {
            let data = try JSONSerialization.data(withJSONObject: Self.adding(found.json, at: found.path[...]))
            do {
                _ = try ScenarioFile.read(data)
                accepted.append("\(shape) (\(found.file))")
            } catch {
                let at = Self.written(found.path + [.key(Self.unknown)], places: true)
                #expect(Strict.why(error) == "an unknown key, \"\(Self.unknown)\", at \(at)", "\(shape) in \(found.file)")
            }
        }
        #expect(accepted.isEmpty, "objects that took an unknown key: \(accepted.joined(separator: "; "))")
    }

    @Test("A converted file reads as itself; a misspelt expects is refused, never an ask that expects nothing")
    func aMisspeltExpects() throws {
        let url = Self.eval.appending(path: "scenarios/aqua-water.json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        _ = try ScenarioFile.read(JSONSerialization.data(withJSONObject: json))
        var asks = json["asks"] as! [[String: Any]]
        asks[0]["expect"] = asks[0].removeValue(forKey: "expects")
        json["asks"] = asks
        #expect(throws: (any Error).self) { try ScenarioFile.read(JSONSerialization.data(withJSONObject: json)) }
    }
}
