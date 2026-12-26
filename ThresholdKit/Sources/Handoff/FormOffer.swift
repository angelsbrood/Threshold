import Fields
import Foundation

/// One form, planned for each profile the run may release from (milestone 9: whose details is
/// chosen on the approval sheet, after this). It's made from the form's controls and the granted
/// vault's field names alone, before anything is asked, so a page can no more name a profile than
/// it can fill one in.
struct FormOffer {
    /// The profile the ask suggests; nil where the person must choose.
    let suggested: ReleaseChoice?
    /// The plan the ask's fields come from: the suggestion's, or with none, every field some profile
    /// could fill.
    let plan: FieldPlan
    /// Each profile's own plan, by its id: a release is filled by the one it came from.
    let plans: [UUID: FieldPlan]
    /// What each would release, for the sheet's choice. Empty when there's nothing to choose.
    let rows: [ReleaseRow]

    /// Plans `form` for each of `choices`, or says why nothing may be asked.
    ///
    /// A profile that lacks what the form requires keeps its row, which says so: the sheet names it
    /// before Face ID, and never chooses another by itself. One whose plan the checks refuse for
    /// anything else (a box only it would fill, and the page hides) isn't offered; where it's the
    /// draw's own suggestion, the handoff stops, as with one profile. With no profile that could fill
    /// the form, it stops with the suggestion's reason.
    ///
    /// `alreadySet` is what the page was judged to have set, and what the ask shows and signs. A profile
    /// that would leave something else as the site set it (a country an optional menu came with, where
    /// another fills it) isn't offered either: the person would send what the sheet doesn't say. The
    /// suggestion never is one, since what was read is what it leaves.
    static func make(_ form: PageForm, choices: ReleaseChoices, address: String, fulfilment: Set<AutofillField>, content: [FormControl] = [],
                     alreadySet: [Fact]? = nil, agreeing: Bool = false) -> Result<FormOffer, Filler.Refusal> {
        let read = choices.all.map { choice in
            let plan = FieldPlan(controls: form.controls, answerable: choice.answerable, fulfilment: fulfilment, agreeing: agreeing)
            var refusal = Filler.check(form, plan, address: address, fulfilment: fulfilment, content: content)
            if refusal == nil, let alreadySet, form.left(by: plan, content: content).compactMap(\.line) != alreadySet { refusal = .setChanged(approved: false) }
            return (choice: choice, plan: plan, refusal: refusal)
        }
        let own = read.first { $0.choice == choices.suggested }
        if let refusal = own?.refusal, refusal.lacking.isEmpty { return .failure(refusal) }
        let kept = read.filter { $0.refusal?.lacking.isEmpty != true }
        guard kept.contains(where: { $0.refusal == nil }) else {
            return .failure(own?.refusal ?? kept.first?.refusal ?? read.first?.refusal ?? .nothingToFill)
        }
        let plans = Dictionary(uniqueKeysWithValues: kept.map { ($0.choice.profile, $0.plan) })
        // An approval of the act alone releases nothing of anybody's, so there's nobody to choose.
        if fulfilment.isEmpty {
            let choice = choices.suggested ?? choices.standard
            return .success(FormOffer(suggested: choice, plan: plans[choice.profile] ?? kept[0].plan, plans: plans, rows: []))
        }
        let plan = own?.plan ?? FieldPlan(controls: form.controls, answerable: kept.reduce(into: []) { $0.formUnion($1.choice.answerable) }, fulfilment: fulfilment, agreeing: agreeing)
        let rows = choices.suggested != nil && kept.count == 1 ? [] : kept.map { one in
            ReleaseRow(profile: one.choice.profile, fields: one.plan.fields, fromDefault: one.choice.split(one.plan.fields) ?? [], lacking: one.refusal?.lacking ?? [])
        }
        return .success(FormOffer(suggested: choices.suggested, plan: plan, plans: plans, rows: rows))
    }
}

extension Filler.Refusal {
    /// The details a profile would need for the form to be sent, where that alone is in the way.
    var lacking: [AutofillField] {
        if case .lacking(let fields) = self { fields } else { [] }
    }
}
