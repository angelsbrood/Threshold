// The field plan: which of a form's controls the filler fills, with which field, and
// whether the form can be submitted. It's made before any value is released, from the
// controls and the fields a release could hold. The values are shaped to each control
// only once they're released.

import Fields
import Household

/// A form control as the filler reads it through DevTools.
public struct FormControl: Sendable, Equatable, Codable {
    public struct Option: Sendable, Equatable, Codable {
        public var value: String
        public var text: String

        public init(value: String, text: String) {
            self.value = value
            self.text = text
        }
    }

    /// The filler's handle for the control.
    public var id: String
    /// The `type` IDL value: an input's type ("text", "email", "hidden"…), "select-one",
    /// "select-multiple" or "textarea".
    public var type: String
    /// The `autocomplete` attribute as written, or nil when there is none.
    public var autocomplete: String?
    public var required: Bool
    public var placeholder: String
    /// The `maxlength` limit, or nil when there is none.
    public var maxLength: Int?
    /// A select's options, in order.
    public var options: [Option]
    /// Where the page shows it, for the field check's rule A (`isShown`): whether
    /// `checkVisibility` passes with opacity and visibility, its box's size in CSS pixels, and
    /// whether the box is inside the page. Nil when it wasn't read.
    public var shown: Bool?
    public var width: Double?
    public var height: Double?
    public var inPage: Bool?
    /// What a required box that isn't ticked says, whole: the site's sentence to agree to (milestone 9, stepping in). Nil for
    /// any other control, for one with no words, and where the page shows neither the box nor its words.
    public var agreement: String?

    public init(id: String, type: String, autocomplete: String?, required: Bool = false, placeholder: String = "", maxLength: Int? = nil, options: [Option] = [],
                shown: Bool? = nil, width: Double? = nil, height: Double? = nil, inPage: Bool? = nil, agreement: String? = nil) {
        self.id = id
        self.type = type
        self.autocomplete = autocomplete
        self.required = required
        self.placeholder = placeholder
        self.maxLength = maxLength
        self.options = options
        self.shown = shown
        self.width = width
        self.height = height
        self.inPage = inPage
        self.agreement = agreement
    }
}

public struct FieldPlan: Sendable, Equatable {
    /// A control the filler fills.
    public struct Entry: Sendable, Equatable {
        public let control: FormControl
        public let detail: AutofillDetail
    }

    /// A control the filler leaves alone, and why.
    public struct Skip: Sendable, Equatable {
        public let control: FormControl
        public let reason: SkipReason
    }

    public enum SkipReason: Sendable, Equatable {
        /// A hidden input: its token describes its own value (the standard's anchor mantle).
        case hidden
        /// Its attribute names no field.
        case notAField(AutofillAttribute.Reason)
        case off
        case on
        /// A control that holds no text or choice: a checkbox, radio, file, button and so on.
        case holdsNoValue(type: String)
        /// A field the profile can't answer.
        case noProfileValue(AutofillField)
        /// A field beyond the site's fill set (`FieldCheck.fulfilment(asked:)`), whatever the
        /// profile holds: never filled, and never asked for (milestone 5, item 6).
        case outsideFulfilment(AutofillField)
    }

    public let entries: [Entry]
    public let skipped: [Skip]
    /// The boxes the site wants ticked before it takes the form: the person's to agree to on the approval sheet, and ticked
    /// after their Face ID. Empty unless the run puts them there; then a form that needs one can't be sent.
    public let agreements: [FormControl]
    /// The site wants more agreed to than a sheet can show whole: nobody's asked to, and the form can't be sent.
    public let asksTooMuch: Bool

    /// Builds the plan for `controls`, given the fields a release could hold and the fields the
    /// site's page may be filled with (`FieldCheck.fulfilment(asked:)`, milestone 9, A5: the
    /// site's, with no default). `agreeing`: a required tick box is the person's to agree to, where the sheet can show each.
    public init(controls: [FormControl], answerable: Set<AutofillField>, fulfilment: Set<AutofillField>, agreeing: Bool = false) {
        var entries: [Entry] = []
        var skipped: [Skip] = []
        let asked = agreeing ? controls.filter { $0.agreement.map { !SheetLines.oneLine($0).isEmpty } == true } : []
        asksTooMuch = !asked.isEmpty && !SheetLines(agreements: asked.compactMap(\.agreement).map(SheetLines.Agreement.init)).isShowable
        agreements = asksTooMuch ? [] : asked
        for control in controls where !agreements.contains(where: { $0.id == control.id }) {
            if control.type == "hidden" {
                skipped.append(Skip(control: control, reason: .hidden))
                continue
            }
            switch AutofillAttribute.parse(control.autocomplete) {
            case .none(let why):
                skipped.append(Skip(control: control, reason: .notAField(why)))
            case .off:
                skipped.append(Skip(control: control, reason: .off))
            case .on:
                skipped.append(Skip(control: control, reason: .on))
            case .detail(let detail):
                if !fulfilment.contains(detail.field) {
                    skipped.append(Skip(control: control, reason: .outsideFulfilment(detail.field)))
                } else if !Shaper.holdsValues(control.type) {
                    skipped.append(Skip(control: control, reason: .holdsNoValue(type: control.type)))
                } else if !answerable.contains(detail.field) {
                    skipped.append(Skip(control: control, reason: .noProfileValue(detail.field)))
                } else {
                    entries.append(Entry(control: control, detail: detail))
                }
            }
        }
        self.entries = entries
        self.skipped = skipped
    }

    /// The fields to ask for: every planned field, once each.
    public var fields: [AutofillField] { Set(entries.map(\.detail.field)).sorted() }

    /// The fields the form names that the profile can't answer.
    public var unanswered: [AutofillField] {
        Set(skipped.compactMap { if case .noProfileValue(let field) = $0.reason { field } else { nil } }).sorted()
    }

    /// Required controls the plan leaves empty. Hidden inputs aren't validated, so they
    /// never block.
    public var blocking: [Skip] {
        skipped.filter { $0.control.required && $0.reason != .hidden }
    }

    /// The fields that alone keep the form from being submitted: each required control left empty
    /// asks for one the commitment needs, the profile can't answer and the person can add to it
    /// (`AutofillField.editable`). Nil when nothing's in the way, or when anything else is, which
    /// no detail added to the profile would change. A known limit: each field is its own, so a profile
    /// that holds a phone number whole lacks one asked for as a country code and a number.
    public var lacking: [AutofillField]? {
        let blocking = blocking
        let fields = blocking.compactMap { skip -> AutofillField? in
            if case .noProfileValue(let field) = skip.reason, AutofillField.editable.contains(field) { field } else { nil }
        }
        return blocking.isEmpty || fields.count < blocking.count ? nil : Set(fields).sorted()
    }

    /// Whether the form can be submitted once the plan is filled.
    public var canSubmit: Bool { blocking.isEmpty }

    public func request(endpoint: String, commitment: Commitment? = nil, approvalOnly: Bool = false, notHeld: [DecidedFact] = [],
                        undecided: [Int] = [], noted: [Int] = [], whose: [ReleaseRow] = [], beside: SheetLines? = nil) -> AuthorizationRequest {
        AuthorizationRequest(endpoint: endpoint, fields: fields, commitment: commitment, approvalOnly: approvalOnly, notHeld: notHeld,
                             undecided: undecided, noted: noted, whose: whose, beside: beside)
    }
}

/// One control's fill, its value shaped to the control.
public struct Fill: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        /// Text for an input or a textarea.
        case type(Sensitive)
        /// A select's option, by its value.
        case select(optionValue: Sensitive)
    }

    public let control: FormControl
    public let field: AutofillField
    public let action: Action
}

/// The planned controls that a release can't fill as they are. The filler fills nothing
/// when there are any.
public struct FillRefusals: Error, Sendable, Equatable {
    public struct Refusal: Sendable, Equatable {
        public let control: FormControl
        public let field: AutofillField
        public let reason: Reason
    }

    public enum Reason: Error, Sendable, Equatable {
        /// The release holds no value for the field (it wasn't asked for, or it's cleared).
        case notReleased
        /// No option's value or text matches the value.
        case noMatchingOption
        /// The shaped value is longer than the control's `maxlength`.
        case tooLong(limit: Int)
        /// The control's type can't take this field's value, such as a card number in a
        /// month input.
        case wrongType(String)
    }

    public let refusals: [Refusal]
}

extension FieldPlan {
    /// Shapes each planned control's value from `release`. If any control can't be
    /// filled, throws them all, so nothing is filled.
    @MainActor
    public func fills(from release: Release) throws(FillRefusals) -> [Fill] {
        var fills: [Fill] = []
        var refusals: [FillRefusals.Refusal] = []
        for entry in entries {
            let field = entry.detail.field
            guard let value = release.value(for: field) else {
                refusals.append(.init(control: entry.control, field: field, reason: .notReleased))
                continue
            }
            switch Shaper.shape(value, field: field, for: entry.control) {
            case .success(let action): fills.append(Fill(control: entry.control, field: field, action: action))
            case .failure(let reason): refusals.append(.init(control: entry.control, field: field, reason: reason))
            }
        }
        guard refusals.isEmpty else { throw FillRefusals(refusals: refusals) }
        return fills
    }
}

/// Shapes a value to a control: the standard's canonical format where the control takes
/// it, the control's own hints where it doesn't (probe 2), and never by the label.
enum Shaper {
    /// Input types that take text as it's typed.
    static let textTypes: Set<String> = ["text", "search", "email", "tel", "url", "password", "textarea"]

    static func holdsValues(_ type: String) -> Bool {
        textTypes.contains(type) || ["number", "month", "date", "select-one"].contains(type)
    }

    static func shape(_ value: ProfileValue, field: AutofillField, for control: FormControl) -> Result<Fill.Action, FillRefusals.Reason> {
        let text: String
        switch (control.type, value) {
        case ("select-one", _):
            return select(candidates(value, field: field), from: control.options)
        case ("number", .integer(let number)):
            text = String(number)
        case ("month", .month(let year, let month)):
            text = "\(ProfileValue.padded(year, 4))-\(ProfileValue.padded(month, 2))"
        case ("date", .date(let year, let month, let day)):
            text = ProfileValue.isoDate(year, month, day)
        case (let type, _) where textTypes.contains(type):
            text = textForm(value, field: field, control: control)
        default:
            return .failure(.wrongType(control.type))
        }
        if let limit = control.maxLength, text.count > limit {
            return .failure(.tooLong(limit: limit))
        }
        return .success(.type(Sensitive(text)))
    }

    /// The value as text for a text control.
    static func textForm(_ value: ProfileValue, field: AutofillField, control: FormControl) -> String {
        switch value {
        case .text(let text):
            return text
        case .integer(let number):
            // A two-character year field wants the year's last two digits.
            if field == .ccExpYear, control.maxLength == 2 { return ProfileValue.padded(number % 100, 2) }
            return String(number)
        case .month(let year, let month):
            return expiry(year: year, month: month, control: control)
        case .date(let year, let month, let day):
            return ProfileValue.isoDate(year, month, day)
        case .country(let code, let name):
            return field == .countryName ? name : code
        }
    }

    /// A month and year in a text field. The control's `placeholder` decides when it names
    /// a format (`MM/YY`, `MM / YYYY`, `MMYY`…), then its `maxlength` (4 gives `MMYY`, 7
    /// gives `MM/YYYY`), and otherwise `MM/YY`.
    static func expiry(year: Int, month: Int, control: FormControl) -> String {
        var separator = "/"
        var fourDigitYear = false
        if let match = control.placeholder.wholeMatch(of: /\s*MM(\s*[\/\-.]?\s*)(YYYY|YY)\s*/.ignoresCase()) {
            separator = String(match.1)
            fourDigitYear = match.2.count == 4
        } else if control.maxLength == 4 {
            separator = ""
        } else if control.maxLength == 7 {
            fourDigitYear = true
        }
        let yearText = fourDigitYear ? ProfileValue.padded(year, 4) : ProfileValue.padded(year % 100, 2)
        return ProfileValue.padded(month, 2) + separator + yearText
    }

    /// The forms of a value a select's options might use, in order of preference.
    static func candidates(_ value: ProfileValue, field: AutofillField) -> [String] {
        switch value {
        case .text(let text):
            return [text]
        case .integer(let number):
            var forms = [String(number), ProfileValue.padded(number, 2)]
            if field == .ccExpYear { forms.append(ProfileValue.padded(number % 100, 2)) }
            return forms
        case .month(let year, let month):
            let mm = ProfileValue.padded(month, 2)
            return ["\(ProfileValue.padded(year, 4))-\(mm)", "\(mm)/\(ProfileValue.padded(year % 100, 2))", "\(mm)/\(ProfileValue.padded(year, 4))"]
        case .date(let year, let month, let day):
            return [ProfileValue.isoDate(year, month, day)]
        case .country(let code, let name):
            return field == .countryName ? [name, code] : [code, name]
        }
    }

    /// Matches by option value first, then by option text, ASCII case-insensitively and
    /// ignoring surrounding whitespace.
    static func select(_ candidates: [String], from options: [FormControl.Option]) -> Result<Fill.Action, FillRefusals.Reason> {
        let keys = candidates.map(\.matchKey)
        for key in keys {
            if let option = options.first(where: { $0.value.matchKey == key }) {
                return .success(.select(optionValue: Sensitive(option.value)))
            }
        }
        for key in keys {
            if let option = options.first(where: { $0.text.matchKey == key }) {
                return .success(.select(optionValue: Sensitive(option.value)))
            }
        }
        return .failure(.noMatchingOption)
    }
}

extension String {
    /// ASCII lower case, without surrounding ASCII whitespace: how option values and
    /// texts are compared.
    fileprivate var matchKey: String {
        String(drop(while: \.isASCIIWhitespace).reversed().drop(while: \.isASCIIWhitespace).reversed()).asciiLowercased
    }
}
