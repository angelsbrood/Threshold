import Fields
import Foundation
import Household
import Testing

/// The on-device checks, run on the fake: they pass, they name no value, they clean up, and
/// they fail when pairing again wipes what was written.
struct VaultChecksTests {
    @Test func theyPassAndNameNoValue() {
        let items = FakeVaultItems()
        var lines: [String] = []
        let passed = VaultChecks.run(items, faceState: Data([7])) { lines.append($0) }
        #expect(passed, "\(lines)")
        #expect(lines.count >= 9)
        let values = (SeedSet.allCases.flatMap(SyntheticHousehold.profiles).flatMap { Array($0.values.values) }
            + [.text("Ambrosine Quillfeather"), .text("8 Larkspire Close"), .text("+1 202 555 0191"), .text("ambrosine.q@example.test")])
            .compactMap { value -> String? in if case .text(let text) = value, text.count >= 8 { text.lowercased() } else { nil } }
        let said = lines.joined(separator: "\n").lowercased()
        for value in values { #expect(!said.contains(value)) }
        for service in VaultServices.Service.allCases { #expect(items.items(VaultServices.check(service)).isEmpty) }
    }

    /// The mutation the checks exist for: pairing again that deletes everything fails them.
    @Test func theyFailWhenPairingAgainWipesWhatWasWritten() {
        let items = FakeVaultItems()
        items.makeDeleteSeededWipe()
        var lines: [String] = []
        #expect(!VaultChecks.run(items, faceState: nil) { lines.append($0) })
        #expect(lines.contains { $0.hasPrefix("FAIL pairing again keeps 40 written entries") })
    }
}
