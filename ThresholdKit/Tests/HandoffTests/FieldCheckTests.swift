import Fields
import Foundation
@testable import Handoff
import Testing

/// The field check on its own (milestone 5, item 6): the fulfilment set, and rule A.
struct FieldCheckTests {
    @Test("The fulfilment set is probe 5's: a name, an email and a phone, an address, a card")
    func fulfilment() {
        let names: [AutofillField] = [.name, .givenName, .additionalName, .familyName]
        let contact: [AutofillField] = [.email, .tel, .telCountryCode, .telNational, .telAreaCode, .telLocal, .telLocalPrefix, .telLocalSuffix, .telExtension]
        let address: [AutofillField] = [.streetAddress, .addressLine1, .addressLine2, .addressLine3, .addressLevel1, .addressLevel2, .addressLevel3,
                                        .addressLevel4, .postalCode, .country, .countryName]
        let card: [AutofillField] = [.ccName, .ccGivenName, .ccAdditionalName, .ccFamilyName, .ccNumber, .ccExp, .ccExpMonth, .ccExpYear, .ccCSC, .ccType]
        #expect(FieldCheck.fulfilment == Set(names + contact + address + card))
        for beyond: AutofillField in [.bday, .bdayDay, .bdayMonth, .bdayYear, .sex, .organization, .organizationTitle, .username, .oneTimeCode,
                                      .currentPassword, .newPassword, .honorificPrefix, .honorificSuffix, .nickname, .url, .photo, .language, .impp,
                                      .transactionAmount, .transactionCurrency] {
            #expect(!FieldCheck.fulfilment.contains(beyond), "\(beyond.rawValue)")
        }
    }

    @Test("A field beyond the set is never planned, whatever the profile holds: optional, it's left empty; required, it blocks")
    func beyondTheSet() {
        let optional = FormControl(id: "b", type: "date", autocomplete: "bday")
        let required = FormControl(id: "t", type: "text", autocomplete: "section-x billing organization", required: true)
        let plan = FieldPlan(controls: standardCheckout + [optional, required], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(plan.fields == standardFields)
        #expect(plan.skipped == [FieldPlan.Skip(control: optional, reason: .outsideFulfilment(.bday)),
                                 FieldPlan.Skip(control: required, reason: .outsideFulfilment(.organization))])
        #expect(FieldCheck.refusal(standardCheckout + [optional, required], plan: plan) == .outsideFulfilment([.organization]))
        let left = FieldPlan(controls: standardCheckout + [optional], answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)
        #expect(FieldCheck.refusal(standardCheckout + [optional], plan: left) == nil && left.canSubmit)
    }

    @Test("A password stops the handoff, by type or by token; a hidden input's never counts")
    func passwords() {
        for control in [FormControl(id: "p", type: "password", autocomplete: nil), FormControl(id: "p", type: "text", autocomplete: "new-password"),
                        FormControl(id: "p", type: "text", autocomplete: "section-a current-password")] {
            let controls = standardCheckout + [control]
            #expect(FieldCheck.refusal(controls, plan: FieldPlan(controls: controls, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)) == .password)
        }
        let hidden = standardCheckout + [FormControl(id: "h", type: "hidden", autocomplete: "new-password", required: true)]
        #expect(FieldCheck.refusal(hidden, plan: FieldPlan(controls: hidden, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)) == nil)
    }

    @Test("Rule A: each of its three clauses alone hides a control; 4 px is shown, under it isn't")
    func ruleA() {
        let shown = FormControl(id: "e", type: "email", autocomplete: "email", shown: true, width: 200, height: 20, inPage: true)
        #expect(shown.isShown)
        var control = shown
        control.shown = false
        #expect(!control.isShown)
        control = shown
        control.width = 3.9
        #expect(!control.isShown)
        control.width = 4
        #expect(control.isShown)
        control = shown
        control.height = 1
        #expect(!control.isShown)
        control.height = 4
        #expect(control.isShown)
        control = shown
        control.inPage = false
        #expect(!control.isShown)

        // The check reads it on the controls it would fill.
        var hidden = shown
        hidden.inPage = false
        let controls = standardCheckout + [hidden]
        #expect(FieldCheck.refusal(controls, plan: FieldPlan(controls: controls, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment)) == .notShown([.email]))
    }

    @Test("A control from a log written before the read decodes as shown")
    func oldLogs() throws {
        let old = #"{"id":"c","type":"text","autocomplete":"name","required":true,"placeholder":"","options":[]}"#
        let control = try JSONDecoder().decode(FormControl.self, from: Data(old.utf8))
        #expect(control.shown == nil && control.width == nil && control.isShown)
    }

    @Test("The refusal read back from its own words, as a handoff log records them (milestone 8, A3's J1 amendment); any other words read nothing")
    func refusalRead() {
        for fields in [[AutofillField.bday], [.organization, .sex], [.bdayDay, .bdayMonth, .bdayYear]] {
            #expect(Filler.Refusal.outsideFulfilment(reading: Filler.Refusal.outsideFulfilment(fields).description) == fields)
        }
        let others: [String] = [Filler.Refusal.password.description, Filler.Refusal.notShown([.bday]).description,
                                Filler.Refusal.outsideFulfilment([]).description, "required controls ask for more than the commitment needs: shoe-size",
                                "required controls ask for more than the commitment needs: bday,sex", "", "the release wasn't approved: bday"]
        // Another sentence as long as the refusal's own words, then a field: still nothing.
        let sameLength = String(repeating: "x", count: Filler.Refusal.outsideFulfilment([]).description.count) + "bday"
        for words in others + [sameLength] { #expect(Filler.Refusal.outsideFulfilment(reading: words) == nil, "\(words)") }
    }

}
