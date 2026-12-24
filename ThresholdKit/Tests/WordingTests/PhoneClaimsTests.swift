import Foundation
import Testing

/// What the iPhone's own lines may claim by themselves (milestone 9). How far a task got with its site is
/// said in one place, from what the Mac read of the run (`ReachedWords`), so any other line that says
/// nothing was sent must be true whenever it's shown.
@Suite struct PhoneClaimsTests {
    static let phone = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Apps/iOS")

    /// The lines that say nothing was sent, or that nothing leaves the iPhone, wherever they're shown.
    static let always: Set<String> = [
        // The one sentence, from the site's own log.
        "Nothing was sent.",
        // No site was ever opened for the task.
        "Threshold can't do this yet: none of the sites it knows does this, so nothing was sent.",
        "This depends on something Threshold can't check yet, so nothing was sent. Ask again and say what you want done.",
        // The task never left the iPhone, or stopped at its first question.
        "Your Mac can't be reached, so nothing was sent. Threshold sends tasks only on your home network.",
        "Threshold can't read your vault's check, so nothing was sent. Open Settings to see why.",
        "Okay. The task stops, and nothing is sent.",
    ]

    static func claims(_ line: String) -> Bool {
        line.contains(/(?i)\b(nothing|anything)\b[^.]*\b(sent|leaves?|released?|got)\b|\bgot nothing\b/)
    }

    @Test("A line of the iPhone's that says nothing was sent is one that's true whenever it's shown, in the code and in its catalog")
    func onlyWhatIsAlwaysTrue() throws {
        var lines: Set<String> = []
        for file in try FileManager.default.contentsOfDirectory(at: Self.phone, includingPropertiesForKeys: nil) where file.pathExtension == "swift" && file.lastPathComponent != "Fixture.swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.trimmingPrefix(while: \.isWhitespace).hasPrefix("//") {
                // What's said, not a line's note to translators or the log's words.
                let said = line.prefix(upTo: line.firstRange(of: "comment: ")?.lowerBound ?? line.endIndex)
                guard !said.contains("log.") else { continue }
                lines.formUnion(said.matches(of: /"((?:[^"\\]|\\.)*)"/).map { String($0.1) }.filter(Self.claims))
            }
        }
        #expect(lines == Self.always)
        let catalog = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Self.phone.appending(path: "Localizable.xcstrings"))) as? [String: Any])
        #expect(Set(try #require(catalog["strings"] as? [String: Any]).keys.filter(Self.claims)) == Self.always)
    }
}
