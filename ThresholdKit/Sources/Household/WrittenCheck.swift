import Fields
import Foundation

/// The phone's check on what the person writes into the vault, as it's written (milestone 5,
/// item 1; DESIGN-Context section 2: context never holds a particular). An entry or a profile's
/// label is refused when it holds any profile's value (through the keyed digest, so no value is
/// read), or a particular's shape: an email address, or a long number, which is how a phone or
/// card number looks. A refusal names what it found by kind, never the text.
public enum WrittenCheck {
    /// An entry's most characters: 40 entries of this length fit one link frame even in 4-byte
    /// text (probe 6, 81% of 64 KiB).
    public static let entryLimit = 280
    public static let labelLimit = 40
    /// A run of this many digits, with spaces and dashes taken out, is a long number. An ISO
    /// date has 8, so dates pass.
    public static let longNumber = 9

    public enum Refusal: Sendable, Equatable {
        case empty
        case tooLong(limit: Int)
        /// It holds a profile's value: which field, and whose.
        case holds(AutofillField, profile: UUID)
        case email
        case longNumber
        /// A label the same as another profile's, ignoring case.
        case repeatsLabel
    }

    /// A context entry's text.
    public static func entry(_ text: String, digest: CheckDigest) -> Refusal? {
        common(text, limit: entryLimit, digest: digest)
    }

    /// A profile's label, against the other profiles' labels.
    public static func label(_ text: String, digest: CheckDigest, others: [String]) -> Refusal? {
        if let refusal = common(text, limit: labelLimit, digest: digest) { return refusal }
        let folded = folded(text)
        return others.contains { Self.folded($0) == folded } ? .repeatsLabel : nil
    }

    /// What the person reads, naming the field and the profile, never the text.
    public static func says(_ refusal: Refusal, labels: [UUID: String]) -> String {
        switch refusal {
        case .empty: "Write something first."
        case .tooLong(let limit): "Keep it to \(limit) characters."
        case .holds(let field, let profile):
            "It holds \(labels[profile].map { "\($0)'s" } ?? "a profile's") \(field.label.lowercased()). Keep particulars in a profile."
        case .email: "It holds an email address. Keep particulars in a profile."
        case .longNumber: "It holds a long number, like a phone or card number. Keep particulars in a profile."
        case .repeatsLabel: "Another profile has this label."
        }
    }

    private static func common(_ text: String, limit: Int, digest: CheckDigest) -> Refusal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed.count > limit { return .tooLong(limit: limit) }
        if let held = digest.held(in: trimmed) { return .holds(held.field, profile: held.profile) }
        if trimmed.contains(email) { return .email }
        if longestDigitRun(TaskCheck.Haystack(trimmed).joined) >= longNumber { return .longNumber }
        return nil
    }

    private static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    nonisolated(unsafe) private static let email = #/[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+/#

    private static func longestDigitRun(_ text: String) -> Int {
        var longest = 0, run = 0
        for character in text {
            run = character.isASCII && character.isNumber ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }
}
