/// The phone's check on a task before it leaves (milestone 3, question 7; work item 7). Until
/// the local layer writes briefs (milestone 4), the task as typed is the brief, so a task that
/// holds a vault value is refused on the phone, and the app names the field, never the value.
///
/// It looks for the values the link's tripwire looks for (each text value of 8 characters or
/// more, and dates in their canonical form), ignoring case. The card number and the phone
/// numbers are also looked for by their digits alone, since a person types them with spaces
/// or dashes. A shorter value, such as a security code or a postal code, would match ordinary
/// text too often to refuse on.
public enum TaskCheck {
    /// The field whose value `text` holds, or nil. When several do (a name that's also the
    /// name on the card), the longest value's field, then the one the standard lists first.
    public static func heldField(in text: String, values: [AutofillField: ProfileValue]) -> AutofillField? {
        let folded = text.lowercased()
        let joined = String(folded.filter { !separators.contains($0) })
        var found: (field: AutofillField, length: Int)?
        for field in AutofillField.allCases {
            guard let value = values[field] else { continue }
            for form in forms(of: value, as: field) {
                let haystack = form.digits ? joined : folded
                guard haystack.contains(form.text), form.text.count > found?.length ?? 0 else { continue }
                found = (field, form.text.count)
            }
        }
        return found?.field
    }

    /// What's taken out of the text before the digits-only forms are looked for.
    private static let separators: Set<Character> = [" ", "-", ".", "(", ")", "/", "\u{00A0}"]

    private static func forms(of value: ProfileValue, as field: AutofillField) -> [(text: String, digits: Bool)] {
        var forms: [(text: String, digits: Bool)] = []
        switch value {
        case .text(let text) where text.count >= 8:
            forms.append((text.lowercased(), false))
        case .date(let year, let month, let day):
            forms.append((ProfileValue.isoDate(year, month, day), false))
        default:
            break
        }
        if digitFields.contains(field), case .text(let text) = value {
            let digits = String(text.filter { $0.isASCII && $0.isNumber })
            if digits.count >= 8 { forms.append((digits, true)) }
        }
        return forms
    }

    /// Typed with spaces or dashes as often as without.
    private static let digitFields: Set<AutofillField> = [.ccNumber, .tel, .telNational]
}
