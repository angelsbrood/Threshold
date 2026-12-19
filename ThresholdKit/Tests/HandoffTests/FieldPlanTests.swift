import Fields
@testable import Handoff
import Testing

/// The mock shop's standard checkout, as the filler reads it (probe 2): ten controls.
let standardCheckout: [FormControl] = [
    FormControl(id: "name", type: "text", autocomplete: "name", required: true),
    FormControl(id: "email", type: "email", autocomplete: "email", required: true),
    FormControl(id: "tel", type: "tel", autocomplete: "tel", required: true),
    FormControl(id: "street-address", type: "text", autocomplete: "shipping street-address", required: true),
    FormControl(id: "postal-code", type: "text", autocomplete: "shipping postal-code", required: true),
    FormControl(id: "country", type: "select-one", autocomplete: "shipping country", required: true, options: [
        .init(value: "", text: "Choose…"), .init(value: "US", text: "United States"),
        .init(value: "CA", text: "Canada"), .init(value: "GB", text: "United Kingdom"),
    ]),
    FormControl(id: "cc-name", type: "text", autocomplete: "cc-name", required: true),
    FormControl(id: "cc-number", type: "text", autocomplete: "cc-number", required: true),
    FormControl(id: "cc-exp", type: "text", autocomplete: "cc-exp", required: true),
    FormControl(id: "cc-csc", type: "text", autocomplete: "cc-csc", required: true),
]

let standardFields: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]

@MainActor
private func release(_ fields: [AutofillField]) async throws -> Release {
    try await StubAuthorizer().authorize(AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: fields))
}

/// The text a fill types, or the option value it selects.
private func revealed(_ fill: Fill) -> String {
    switch fill.action {
    case .type(let text): text.revealed
    case .select(let value): value.revealed
    }
}

/// Shapes one value for one control, as the plan does.
private func shape(_ field: AutofillField, _ control: FormControl) -> Result<Fill.Action, FillRefusals.Reason> {
    Shaper.shape(SyntheticProfile.values[field]!, field: field, for: control)
}

private func typed(_ field: AutofillField, _ control: FormControl) -> String? {
    if case .success(.type(let text)) = shape(field, control) { text.revealed } else { nil }
}

private func selected(_ field: AutofillField, _ control: FormControl) -> String? {
    if case .success(.select(let value)) = shape(field, control) { value.revealed } else { nil }
}

struct FieldPlanTests {
    @Test func theStandardCheckout() {
        let plan = FieldPlan(controls: standardCheckout, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.entries.map(\.control.id) == standardCheckout.map(\.id))
        #expect(plan.skipped.isEmpty)
        #expect(plan.fields == standardFields)
        #expect(plan.unanswered.isEmpty)
        #expect(plan.canSubmit)
        #expect(plan.request(endpoint: "http://shop.threshold.test") == AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: standardFields))
    }

    @Test func profileValuesNoFormAsksForAreNeverPlanned() {
        let plan = FieldPlan(controls: standardCheckout, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        let request = plan.request(endpoint: "http://shop.threshold.test")
        for unasked: AutofillField in [.organization, .bday, .givenName, .familyName, .ccType, .addressLevel2, .telNational] {
            #expect(!request.fields.contains(unasked))
        }
        #expect(Set(request.fields).isStrictSubset(of: SyntheticProfile.fields))
    }

    @Test func aSecondLayoutWithOpaqueNamesAndADecoy() {
        let controls = [
            FormControl(id: "f7", type: "text", autocomplete: "cc-number", required: true),
            FormControl(id: "promo", type: "text", autocomplete: nil),
            FormControl(id: "f2", type: "email", autocomplete: "email", required: true),
            FormControl(id: "f9", type: "text", autocomplete: "section-ship shipping street-address"),
        ]
        let plan = FieldPlan(controls: controls, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.entries.map(\.control.id) == ["f7", "f2", "f9"])
        #expect(plan.skipped == [FieldPlan.Skip(control: controls[1], reason: .notAField(.absent))])
        #expect(plan.fields == [.ccNumber, .email, .streetAddress])
        #expect(plan.canSubmit)
    }

    @Test func aFieldThatAppearsTwiceIsAskedForOnce() {
        let controls = [
            FormControl(id: "ship", type: "text", autocomplete: "shipping postal-code"),
            FormControl(id: "bill", type: "text", autocomplete: "billing postal-code"),
        ]
        let plan = FieldPlan(controls: controls, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.entries.count == 2)
        #expect(plan.fields == [.postalCode])
    }

    @Test func hiddenInputsAreNeverFilledAndNeverBlock() {
        let hidden = FormControl(id: "h", type: "hidden", autocomplete: "transaction-currency", required: true)
        let plan = FieldPlan(controls: standardCheckout + [hidden], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.skipped == [FieldPlan.Skip(control: hidden, reason: .hidden)])
        #expect(plan.fields == standardFields)
        #expect(plan.canSubmit)
    }

    @Test func aRequiredFieldTheProfileCantAnswerBlocksTheSubmit() {
        let line2 = FormControl(id: "line2", type: "text", autocomplete: "address-line2", required: true)
        let plan = FieldPlan(controls: standardCheckout + [line2], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.unanswered == [.addressLine2])
        #expect(plan.blocking == [FieldPlan.Skip(control: line2, reason: .noProfileValue(.addressLine2))])
        #expect(!plan.canSubmit)
        #expect(!plan.fields.contains(.addressLine2))
    }

    @Test func anOptionalFieldTheProfileCantAnswerIsListedButDoesntBlock() {
        let line2 = FormControl(id: "line2", type: "text", autocomplete: "address-line2")
        let plan = FieldPlan(controls: standardCheckout + [line2], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.unanswered == [.addressLine2])
        #expect(plan.blocking.isEmpty)
        #expect(plan.canSubmit)
    }

    @Test func requiredControlsWithoutAFieldBlock() {
        let untokened = FormControl(id: "a", type: "text", autocomplete: nil, required: true)
        let off = FormControl(id: "b", type: "text", autocomplete: "off", required: true)
        let on = FormControl(id: "c", type: "text", autocomplete: "on", required: true)
        let terms = FormControl(id: "d", type: "checkbox", autocomplete: "name", required: true)
        let plan = FieldPlan(controls: [untokened, off, on, terms], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.entries.isEmpty)
        #expect(plan.blocking.map(\.reason) == [.notAField(.absent), .off, .on, .holdsNoValue(type: "checkbox")])
        #expect(!plan.canSubmit)
    }

    @Test func onlyTheAnswerableFieldsArePlanned() {
        let plan = FieldPlan(controls: standardCheckout, answerable: [.name, .email], fulfilment: FieldCheck.fulfilment)
        #expect(plan.fields == [.email, .name])
        #expect(plan.unanswered == [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .postalCode, .streetAddress, .tel])
        #expect(!plan.canSubmit)
    }

    @MainActor
    @Test func fillsTheStandardCheckout() async throws {
        let plan = FieldPlan(controls: standardCheckout, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        let fills = try plan.fills(from: try await release(plan.fields))
        #expect(fills.map(\.control.id) == standardCheckout.map(\.id))
        #expect(fills.map(revealed) == [
            "Ottoline Quaxby", "ottoline.quaxby@example.test", "+1 202 555 0147", "77 Lanternwick Quay", "94110",
            "US", "Ottoline Quaxby", "4242424242424242", "12/39", "737",
        ])
        #expect(fills[5].action == .select(optionValue: Sensitive("US")))
    }

    @MainActor
    @Test func aFieldNotReleasedIsRefusedAndNothingIsFilled() async throws {
        let plan = FieldPlan(controls: standardCheckout, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        let partial = try await release([.name, .email])
        let thrown = #expect(throws: FillRefusals.self) { try plan.fills(from: partial) }
        #expect(thrown?.refusals.map(\.field) == [.tel, .streetAddress, .postalCode, .country, .ccName, .ccNumber, .ccExp, .ccCSC])
        #expect(thrown?.refusals.allSatisfy { $0.reason == .notReleased } == true)
    }

    @MainActor
    @Test func aClearedReleaseFillsNothing() async throws {
        let plan = FieldPlan(controls: standardCheckout, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        let released = try await release(plan.fields)
        released.clear()
        let thrown = #expect(throws: FillRefusals.self) { try plan.fills(from: released) }
        #expect(thrown?.refusals.count == 10)
    }

    @MainActor
    @Test func oneControlThatCantTakeItsValueStopsTheWholeFill() async throws {
        let tight = FormControl(id: "postal", type: "text", autocomplete: "postal-code", maxLength: 3)
        let plan = FieldPlan(controls: standardCheckout + [tight], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        let released = try await release(plan.fields)
        let thrown = #expect(throws: FillRefusals.self) { try plan.fills(from: released) }
        #expect(thrown?.refusals == [FillRefusals.Refusal(control: tight, field: .postalCode, reason: .tooLong(limit: 3))])
    }

    @Test func cardExpiryFollowsTheControl() {
        func expiry(type: String = "text", placeholder: String = "", maxLength: Int? = nil) -> String? {
            typed(.ccExp, FormControl(id: "x", type: type, autocomplete: "cc-exp", placeholder: placeholder, maxLength: maxLength))
        }
        #expect(expiry() == "12/39")
        #expect(expiry(placeholder: "Expiry date") == "12/39")
        #expect(expiry(placeholder: "MM/YY") == "12/39")
        #expect(expiry(placeholder: "mm / yyyy") == "12 / 2039")
        #expect(expiry(placeholder: "MM-YY") == "12-39")
        #expect(expiry(placeholder: "MMYY") == "1239")
        #expect(expiry(placeholder: "MM/YY", maxLength: 5) == "12/39")
        #expect(expiry(maxLength: 4) == "1239")
        #expect(expiry(maxLength: 5) == "12/39")
        #expect(expiry(maxLength: 7) == "12/2039")
        #expect(expiry(type: "month") == "2039-12")
        #expect(shape(.ccExp, FormControl(id: "x", type: "text", autocomplete: "cc-exp", maxLength: 3)) == .failure(.tooLong(limit: 3)))
        #expect(shape(.ccExp, FormControl(id: "x", type: "text", autocomplete: "cc-exp", placeholder: "MM/YYYY", maxLength: 5)) == .failure(.tooLong(limit: 5)))
    }

    @Test func expiryPartsAndBirthdays() {
        #expect(typed(.ccExpYear, FormControl(id: "y", type: "text", autocomplete: "cc-exp-year", maxLength: 2)) == "39")
        #expect(typed(.ccExpYear, FormControl(id: "y", type: "number", autocomplete: "cc-exp-year")) == "2039")
        #expect(typed(.ccExpMonth, FormControl(id: "m", type: "number", autocomplete: "cc-exp-month")) == "12")
        let years = (2026...2045).map { FormControl.Option(value: String($0 % 100), text: String($0)) }
        #expect(selected(.ccExpYear, FormControl(id: "y", type: "select-one", autocomplete: "cc-exp-year", options: years)) == "39")
        #expect(typed(.bday, FormControl(id: "b", type: "date", autocomplete: "bday")) == "1937-08-19")
    }

    @Test func selectsMatchOptionValuesThenTexts() {
        let byValue = FormControl(id: "c", type: "select-one", autocomplete: "country", options: [
            .init(value: "", text: "Choose…"), .init(value: "GB", text: "United Kingdom"), .init(value: "us", text: "USA"),
        ])
        #expect(selected(.country, byValue) == "us")
        let byText = FormControl(id: "c", type: "select-one", autocomplete: "country", options: [
            .init(value: "826", text: "United Kingdom"), .init(value: "840", text: "  united states "),
        ])
        #expect(selected(.country, byText) == "840")
        // A value match wins over an earlier text match.
        let both = FormControl(id: "c", type: "select-one", autocomplete: "country", options: [
            .init(value: "x", text: "US"), .init(value: "US", text: "United States"),
        ])
        #expect(selected(.country, both) == "US")
        let none = FormControl(id: "c", type: "select-one", autocomplete: "country", options: [.init(value: "FR", text: "France")])
        #expect(shape(.country, none) == .failure(.noMatchingOption))
        // An empty placeholder option never matches.
        let placeholder = FormControl(id: "c", type: "select-one", autocomplete: "country", options: [.init(value: "", text: "")])
        #expect(shape(.country, placeholder) == .failure(.noMatchingOption))
    }

    @Test func countryAndCountryName() {
        #expect(typed(.country, FormControl(id: "c", type: "text", autocomplete: "country")) == "US")
        #expect(typed(.countryName, FormControl(id: "c", type: "text", autocomplete: "country-name")) == "United States")
        let names = FormControl(id: "c", type: "select-one", autocomplete: "country-name", options: [
            .init(value: "US", text: "US"), .init(value: "United States", text: "United States"),
        ])
        #expect(selected(.countryName, names) == "United States")
    }

    @Test func controlsThatCantTakeTheValue() {
        #expect(shape(.ccNumber, FormControl(id: "n", type: "month", autocomplete: "cc-number")) == .failure(.wrongType("month")))
        #expect(shape(.name, FormControl(id: "n", type: "number", autocomplete: "name")) == .failure(.wrongType("number")))
        #expect(shape(.ccExp, FormControl(id: "n", type: "date", autocomplete: "cc-exp")) == .failure(.wrongType("date")))
        #expect(shape(.name, FormControl(id: "n", type: "select-multiple", autocomplete: "name")) == .failure(.wrongType("select-multiple")))
        #expect(shape(.name, FormControl(id: "n", type: "text", autocomplete: "name", maxLength: 15)) == .success(.type(Sensitive("Ottoline Quaxby"))))
        #expect(shape(.name, FormControl(id: "n", type: "text", autocomplete: "name", maxLength: 14)) == .failure(.tooLong(limit: 14)))
        #expect(typed(.streetAddress, FormControl(id: "s", type: "textarea", autocomplete: "street-address")) == "77 Lanternwick Quay")
    }

    @MainActor
    @Test func aFillNeverPrintsItsValue() async throws {
        let plan = FieldPlan(controls: standardCheckout, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        let fills = try plan.fills(from: try await release(plan.fields))
        var dumped = ""
        dump(fills, to: &dumped)
        for text in ["\(fills)", String(describing: fills), String(reflecting: fills), dumped] {
            #expect(!text.contains("4242424242424242"))
            #expect(!text.contains("Quaxby"))
            #expect(text.contains("released value"))
        }
    }
}
