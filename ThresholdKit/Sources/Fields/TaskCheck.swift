/// The phone's check on a task before it leaves (milestone 3, question 7; work item 7). Until
/// the local layer writes briefs (milestone 4), the task as typed is the brief, so a task that
/// holds a vault value is refused on the phone, and the app names the field, never the value.
///
/// It looks for the values the link's tripwire looks for (each text value of 8 characters or
/// more, and dates in their canonical form), ignoring case. The card number and the phone
/// numbers are also looked for by their digits alone, since a person types them with spaces
/// or dashes. A shorter value, such as a security code or a postal code, would match ordinary
/// text too often to refuse on.
///
/// The same forms are kept as a keyed digest for the values the phone can't read without Face
/// ID (milestone 5, item 1; `CheckDigest`), so both checks look for exactly the same things.
public enum TaskCheck {
    /// The field whose value `text` holds, or nil. When several do (a name that's also the
    /// name on the card), the longest value's field, then the one the standard lists first.
    public static func heldField(in text: String, values: [AutofillField: ProfileValue]) -> AutofillField? {
        let haystack = Haystack(text)
        var found: (field: AutofillField, length: Int)?
        for field in AutofillField.allCases {
            guard let value = values[field] else { continue }
            for form in forms(of: value, as: field) {
                guard haystack[form.digits].contains(form.text), form.text.count > found?.length ?? 0 else { continue }
                found = (field, form.text.count)
            }
        }
        return found?.field
    }

    /// One form of a value the check looks for: its text (lowercased), and whether it's looked
    /// for among the text's digits alone.
    public struct Form: Sendable, Equatable {
        public let text: String
        public let digits: Bool
    }

    /// The forms of `value` the check looks for, as `field`'s.
    public static func forms(of value: ProfileValue, as field: AutofillField) -> [Form] {
        var forms: [Form] = []
        switch value {
        case .text(let text) where text.count >= 8:
            forms.append(Form(text: text.lowercased(), digits: false))
        case .date(let year, let month, let day):
            forms.append(Form(text: ProfileValue.isoDate(year, month, day), digits: false))
        default:
            break
        }
        if digitFields.contains(field), case .text(let text) = value {
            let digits = String(text.filter { $0.isASCII && $0.isNumber })
            if digits.count >= 8 { forms.append(Form(text: digits, digits: true)) }
        }
        return forms
    }

    /// The text as the check reads it: lowercased, and lowercased with the separators taken
    /// out, where the digits-only forms are looked for.
    public struct Haystack: Sendable {
        public let folded: String
        public let joined: String

        public init(_ text: String) {
            folded = text.lowercased()
            joined = String(folded.filter { !TaskCheck.separators.contains($0) })
        }

        public subscript(digits: Bool) -> String { digits ? joined : folded }
    }

    /// What's taken out of the text before the digits-only forms are looked for.
    static let separators: Set<Character> = [" ", "-", ".", "(", ")", "/", "\u{00A0}"]

    /// Typed with spaces or dashes as often as without.
    private static let digitFields: Set<AutofillField> = [.ccNumber, .tel, .telNational]
}
