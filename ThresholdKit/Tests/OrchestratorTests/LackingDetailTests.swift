import Bench
import Fields
import Foundation
import Handoff
import Household
import Link
import MockKit
import Testing
@testable import Orchestrator

/// A last page that requires a detail of the person's the profile doesn't have (the planner,
/// 2026-12-24): the run stops as it always did, and the card names the detail, but only one the
/// commitment needs. An empty box that isn't required is no matter.
@MainActor
@Suite("A last page that requires what the profile doesn't have")
struct LackingDetailTests {
    /// The first ask that commits on each of the sites that ask for a phone number.
    static let asking: [Scenario] = ScenarioRoomTests.files.filter { $0.site.fields.contains("tel") && $0.site.review != nil }
        .compactMap { file in file.scenarios.first { $0.ask.expects != nil && $0.ask.stops == nil && $0.ask.variant == nil } }

    /// `scenario`'s last page as the kit serves it, its forms as the filler reads them.
    static func page(_ scenario: Scenario) async throws -> [PageForm] {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-lacking-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let review = try #require(try await ScenarioCheck.run(scenario, folder: folder).review, "\(scenario.id)")
        return review.enumerated().map { PageForm($1, index: $0) }
    }

    /// Why the handoff would refuse `forms`, for a profile that has everything but a phone number.
    static func refusal(_ scenario: Scenario, _ forms: [PageForm]) -> Filler.Refusal? {
        let site = scenario.file.site
        return Filler.refusal(forms, address: site.path(.submit), answerable: SyntheticProfile.fields.subtracting([.tel]),
                              fulfilment: FieldCheck.fulfilment(asked: site.fields.compactMap(AutofillField.init(rawValue:))))
    }

    @Test("Ten sites: the required box stops and is named; the same box not required goes on; one the commitment doesn't need is refused, and never named as wanting")
    func plantedPages() async throws {
        let ten = Array(Self.asking.prefix(10))
        #expect(ten.count == 10 && Set(ten.map(\.file.id)).count == 10)
        for scenario in ten {
            let forms = try await Self.page(scenario)
            let at = try #require(forms.firstIndex { $0.controls.contains { $0.autocomplete == "tel" } }, "\(scenario.id)")
            #expect(Self.refusal(scenario, forms) == .lacking([.tel]), "\(scenario.id)")

            var optional = forms
            for control in optional[at].controls.indices where optional[at].controls[control].autocomplete == "tel" { optional[at].controls[control].required = false }
            #expect(Self.refusal(scenario, optional) == nil, "\(scenario.id)")

            // A birthday beside it, which no commitment needs: that refusal's own words, whatever else is wanting.
            for held in [forms, optional] {
                var asksMore = held
                asksMore[at].controls.append(FormControl(id: "bday", type: "date", autocomplete: "bday", required: true))
                #expect(Self.refusal(scenario, asksMore) == .outsideFulfilment([.bday]), "\(scenario.id)")
            }
            // A box nothing in a profile would tick: adding the phone number wouldn't do.
            var terms = forms
            terms[at].controls.append(FormControl(id: "terms", type: "checkbox", autocomplete: nil, required: true))
            guard case .cannotSubmit(let blocking)? = Self.refusal(scenario, terms) else { Issue.record("\(scenario.id)"); continue }
            #expect(blocking.count == 2)
        }
    }

    @Test("Only the details that are wanting say so, each once; any other refusal names none")
    func ends() {
        let end = RunEnd.handoff(.lacking([.tel, .email]))
        #expect(end.stop == .detailMissing && end == .handoffRefused(Filler.Refusal.lacking([.tel, .email]).description, stop: .detailMissing, lacking: [.tel, .email]))
        #expect(end.card.state == .refused && end.description == "handoffRefused (required controls ask for what the profile doesn't have: tel, email)")
        for refusal in [Filler.Refusal.outsideFulfilment([.bday]), .cannotSubmit(["checkbox: no token"]), .password, .noForm] {
            #expect(refusal.stop == .formRefused && RunEnd.handoff(refusal) == .handoffRefused(refusal.description), "\(refusal)")
        }
        #expect(FieldPlan(controls: [], answerable: [], fulfilment: []).lacking == nil, "nothing's in the way")
        let twice = [FormControl(id: "a", type: "tel", autocomplete: "tel", required: true), FormControl(id: "b", type: "tel", autocomplete: "home tel", required: true)]
        #expect(FieldPlan(controls: twice, answerable: [], fulfilment: FieldCheck.fulfilment).lacking == [.tel])
    }

    @Test("Every detail a profile can hold is named when it's all that's wanting, and no other is: a card never asks the person to add what the editor has no row for")
    func editable() {
        for field in FieldCheck.fulfilment.sorted() {
            let control = FormControl(id: "a", type: "text", autocomplete: field.rawValue, required: true)
            let plan = FieldPlan(controls: [control], answerable: FieldCheck.fulfilment.subtracting([field]), fulfilment: FieldCheck.fulfilment)
            #expect(!plan.canSubmit && plan.lacking == (AutofillField.groups.contains { $0.fields.contains(field) } ? [field] : nil), "\(field)")
        }
        // A page that asks for the number in two boxes, for a profile that holds it whole.
        let split = [FormControl(id: "a", type: "tel", autocomplete: "tel-area-code", required: true), FormControl(id: "b", type: "tel", autocomplete: "tel-local", required: true)]
        #expect(FieldPlan(controls: split, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment).lacking == nil)
    }

    @Test("A scenario that should stop has stopped as expected at a form that wants a detail, as at one the filler won't fill")
    func expected() {
        let stops = RunExpectation(kit: .stopped)
        for end in [RunEnd.handoff(.lacking([.tel])), .handoff(.cannotSubmit(["checkbox: no token"]))] {
            #expect(stops.met(by: end, stopAtCheckout: false) && stops.refusedAsExpected(end), "\(end)")
        }
        #expect(!stops.met(by: .completed(reference: "1"), stopAtCheckout: false))
        #expect(!RunExpectation().met(by: .handoff(.lacking([.tel])), stopAtCheckout: false) && !RunExpectation().refusedAsExpected(.handoff(.lacking([.tel]))))
    }

    @Test("A whole run on such a page asks for no Face ID and commits to nothing, and its card names the detail; with the detail, the same run completes and names none")
    func wholeRun() async throws {
        let scenario = ScenarioRoomTests.scenario("linden-clinic-a1")
        #expect(scenario.file.site.fields.contains("tel"))
        var without = try ScenarioRoomTests.setup(scenario).household
        for index in without.file.profiles.indices { without.file.profiles[index].fields.removeAll { [.tel, .telNational, .telCountryCode].contains($0) } }
        let ran = try await ScenarioRoomTests.run(scenario, with: { $0.context = ScenarioContext(without, scenario: scenario) })
        #expect(ran.record.endState?.stop == .detailMissing && ran.record.footprint?.lacking == [.tel], "\(ran.ending) \(ran.report)")
        #expect(ran.record.footprint?.releases.isEmpty == true && ran.record.footprint?.stop == nil && ran.record.footprint?.unconfirmed == nil)
        #expect(ran.record.footprint?.reached == .beforeTheLastStep, "the clinic had the time chosen before its last page, so its card doesn't say nothing was sent")
        #expect(ran.ending == .refused && !ran.score.success)
        let has = try await ScenarioRoomTests.run(scenario)
        #expect(has.ending == .completed && has.record.footprint?.lacking == nil)
    }
}
