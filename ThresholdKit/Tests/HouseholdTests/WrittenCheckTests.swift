import Fields
import Foundation
import Household
import Testing

/// The check on what the person writes (milestone 5, item 1). Each refusal's case holds a
/// text that only its own rule catches: the others would all let it by (lesson, 2026-12-06).
struct WrittenCheckTests {
    static let studio = SyntheticHousehold.studio

    static var digest: CheckDigest {
        var digest = CheckDigest(key: CheckDigest.newKey())
        for set in SeedSet.allCases {
            for (profile, values) in SyntheticHousehold.profiles(set) { digest.set(values, for: profile.id) }
        }
        return digest
    }

    @Test func eachRefusalHasItsOwnCase() {
        let digest = Self.digest
        #expect(WrittenCheck.entry("   \n", digest: digest) == .empty)
        #expect(WrittenCheck.entry(String(repeating: "a", count: 281), digest: digest) == .tooLong(limit: 280))
        #expect(WrittenCheck.entry("Send it to Fenmarrow Reach", digest: digest) == .holds(.addressLevel2, profile: Self.studio))
        #expect(WrittenCheck.entry("Write to someone@example.test about it", digest: digest) == .email)
        #expect(WrittenCheck.entry("My reference is 123 456 789", digest: digest) == .longNumber)
        #expect(WrittenCheck.label("home", digest: digest, others: ["Home", "Studio"]) == .repeatsLabel)
        #expect(WrittenCheck.label(String(repeating: "b", count: 41), digest: digest, others: []) == .tooLong(limit: 40))
    }

    /// Each case's text, run past every other rule: only its own catches it.
    @Test func noOtherRuleCatchesACase() {
        let empty = CheckDigest(key: CheckDigest.newKey())
        #expect(WrittenCheck.entry("Send it to Fenmarrow Reach", digest: empty) == nil, "only the digest catches the value")
        #expect(WrittenCheck.entry("Write to someone@example.test about it", digest: Self.digest) != .longNumber)
        #expect(WrittenCheck.entry("My reference is 123 456 789", digest: empty) == .longNumber)
        #expect(WrittenCheck.entry("My reference is 12345678", digest: empty) == nil, "8 digits pass: a date has 8")
        #expect(WrittenCheck.label("Home", digest: Self.digest, others: ["Studio"]) == nil)
    }

    @Test func ordinaryEntriesPass() {
        let digest = Self.digest
        for text in ["My trousers are W30 L32.", "I'm away from 2026-12-20 to 2026-12-27.", "No polyester for me.",
                     "Tobin's birthday is on 14 January.", "Keep anything under 50 dollars.", String(repeating: "é", count: 280)] {
            #expect(WrittenCheck.entry(text, digest: digest) == nil, "\(text)")
        }
    }

    @Test func theSeededHouseholdPassesItsOwnCheck() {
        let digest = Self.digest
        for entry in SeedSet.allCases.flatMap(SyntheticHousehold.entries) {
            #expect(WrittenCheck.entry(entry.text, digest: digest) == nil, "\(entry.text)")
        }
        let labels = SeedSet.allCases.flatMap(SyntheticHousehold.profiles).map { $0.profile.label }
        for label in labels {
            #expect(WrittenCheck.label(label, digest: digest, others: labels.filter { $0 != label }) == nil, "\(label)")
        }
    }

    /// What the person reads names the field and the profile, never the text.
    @Test func whatItSaysHoldsNoValue() {
        let said = WrittenCheck.says(.holds(.addressLevel2, profile: Self.studio), labels: [Self.studio: "Studio"])
        #expect(said.contains("Studio's"))
        #expect(!said.lowercased().contains("fenmarrow"))
        #expect(WrittenCheck.says(.holds(.email, profile: UUID()), labels: [:]).contains("a profile's"))
    }

    /// The editor's groups are the synthetic profile's fields, and each field's kind is the
    /// kind of value the synthetic profile holds there.
    @Test func theEditorsGroupsAndKindsMatchTheProfile() {
        let grouped = AutofillField.groups.flatMap(\.fields)
        #expect(Set(grouped) == SyntheticProfile.fields)
        #expect(grouped.count == SyntheticProfile.fields.count)
        for (field, value) in SyntheticProfile.values {
            let kind: AutofillField.ValueKind = switch value {
            case .text: .text
            case .month: .month
            case .date: .date
            case .integer: .integer
            case .country: .country
            }
            #expect(field.valueKind == kind, "\(field)")
        }
    }
}
