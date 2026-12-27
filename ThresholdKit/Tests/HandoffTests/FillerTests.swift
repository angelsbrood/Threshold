import CleanRoom
import CommitmentSamples
import CryptoKit
import Fields
import Foundation
@testable import Handoff
import Link
import Testing

// The filler's decisions, against a fake browser. `shop check --handoff` runs the same
// filler against Chromium in a room.

private struct FakeFailure: Error, CustomStringConvertible {
    var description: String { "the fake browser failed" }
}

@MainActor
private final class FakeBrowser: FillerBrowser {
    var list: [BrowserPage] = []
    var byID: [String: FakePage] = [:]
    private(set) var opened: [String] = []

    func add(_ url: String, _ page: FakePage = FakePage()) {
        let id = "target-\(list.count + 1)"
        list.append(BrowserPage(id: id, url: url))
        byID[id] = page
    }

    func pages() async throws -> [BrowserPage] { list }

    func open(_ page: BrowserPage) async throws -> any FillerPage {
        opened.append(page.id)
        return byID[page.id]!
    }
}

@MainActor
private final class FakePage: FillerPage {
    var reportedOrigin = FillerTests.endpoint
    var formList: [PageForm]
    /// What each control holds, by handle.
    var values: [String: String] = [:]
    /// Controls that keep something else than what's filled.
    var mangled: [String: String] = [:]
    var invalidControls: Set<String> = []
    var formInvalid = false
    var failOnFill = false
    var hangOnFill = false
    var answer = EndpointAnswer(status: 200, url: FillerTests.endpoint + "/order")
    private(set) var filled: [AutofillField] = []
    private(set) var formsRead = 0
    private(set) var submitted: [String] = []
    /// The button each submit pressed, or nil for the form sent as itself.
    private(set) var pressed: [String?] = []
    private(set) var closed = false
    /// Called as the form's button is pressed.
    var pressing: (() -> Void)?

    init(forms: [PageForm] = [FillerTests.checkout()]) {
        formList = forms
    }

    func origin() async throws -> String { reportedOrigin }

    func forms() async throws -> [PageForm] {
        formsRead += 1
        return formList
    }

    func fill(_ fill: Fill) async throws {
        if failOnFill { throw FakeFailure() }
        if hangOnFill { try await Task.sleep(for: .seconds(60)) }
        filled.append(fill.field)
        values[fill.control.id] = mangled[fill.control.id] ?? fill.expected.revealed
    }

    func readBack(_ control: FormControl) async throws -> ReadBack {
        ReadBack(value: Sensitive(values[control.id] ?? ""), valid: !invalidControls.contains(control.id))
    }

    func isValid(_ form: PageForm) async throws -> Bool { !formInvalid }

    /// The form as the page has made it since it was read, or as it was.
    var since: PageForm?
    func again(_ form: PageForm) async throws -> PageForm { since ?? form }

    func submit(_ form: PageForm, timeout: Duration) async throws -> EndpointAnswer {
        pressing?()
        submitted.append(form.handle)
        pressed.append(form.pressed?.handle)
        return answer
    }

    func close() async { closed = true }

    /// The sentences beside the page's boxes as they are when one's ticked, by control: its own where a test sets none.
    var sentences: [String: String] = [:]
    private(set) var ticked: [String] = []

    func agree(to control: FormControl) async throws -> Bool {
        guard sentences[control.id] ?? control.agreement == control.agreement else { return false }
        ticked.append(control.id)
        return true
    }

    /// The person's own content put, by control: its kind (C5).
    private(set) var putContent: [String: ReleaseContentKind] = [:]

    func put(_ content: ReleasedContent, into control: FormControl) async throws {
        putContent[control.id] = content.kind
        values[control.id] = content.text
    }
}

/// The stub, keeping the last release it gave, so a test can see whether it's cleared.
@MainActor
private final class Keeping: Authorizer {
    let stub = StubAuthorizer(now: { FillerTests.clock })
    private(set) var last: Release?

    var choices: ReleaseChoices? { stub.choices }

    func authorize(_ request: AuthorizationRequest) async throws -> Release {
        let release = try await stub.authorize(request)
        last = release
        return release
    }
}

/// The stub, keeping each request it was asked.
@MainActor
private final class Recording: Authorizer {
    let stub = StubAuthorizer(now: { FillerTests.clock })
    private(set) var requests: [AuthorizationRequest] = []

    var choices: ReleaseChoices? { stub.choices }

    func authorize(_ request: AuthorizationRequest) async throws -> Release {
        requests.append(request)
        return try await stub.authorize(request)
    }
}

/// An authorizer that says no.
@MainActor
private final class Refusing: Authorizer {
    struct Declined: Error, CustomStringConvertible {
        var description: String { "declined" }
    }

    var choices: ReleaseChoices? { .synthetic }
    func authorize(_ request: AuthorizationRequest) async throws -> Release { throw Declined() }
}

@MainActor
struct FillerTests {
    nonisolated static let endpoint = "http://shop.threshold.test"
    nonisolated static let clock = Date(timeIntervalSince1970: 1_800_000_000)

    /// The shop's checkout, as the filler reads it: ten fields, a token-less promo code and a
    /// hidden input.
    nonisolated static func checkout(handle: String = "form-1", extra: [FormControl] = []) -> PageForm {
        func field(_ id: String, _ token: String, _ type: String = "text", placeholder: String = "", maxLength: Int? = nil) -> FormControl {
            FormControl(id: id, type: type, autocomplete: token, required: true, placeholder: placeholder, maxLength: maxLength)
        }
        let countries = [("", "Choose…"), ("CA", "Canada"), ("US", "United States")].map { FormControl.Option(value: $0.0, text: $0.1) }
        let controls = [
            field("c-name", "name"), field("c-email", "email", "email"), field("c-tel", "tel", "tel"),
            field("c-street", "shipping street-address"), field("c-postal", "shipping postal-code"),
            FormControl(id: "c-country", type: "select-one", autocomplete: "shipping country", required: true, options: countries),
            field("c-ccname", "cc-name"), field("c-ccnumber", "cc-number"),
            field("c-ccexp", "cc-exp", placeholder: "MM/YY", maxLength: 5), field("c-csc", "cc-csc"),
            FormControl(id: "c-promo", type: "text", autocomplete: nil),
            FormControl(id: "c-csrf", type: "hidden", autocomplete: nil),
        ]
        return form(handle, with: controls + extra)
    }

    /// A form that states `method`, sent to `path`, the commitment's unless said, with a submit
    /// button for each of `buttons`: nil, the form's own method, or the button's `formmethod`.
    nonisolated static func form(_ handle: String, _ method: FormMethod = .post, to path: String = "/order", buttons: [FormMethod?] = [nil], with controls: [FormControl] = []) -> PageForm {
        PageForm(handle: handle, method: method, address: endpoint + path,
                 buttons: buttons.enumerated().map { SubmitButton(handle: "\(handle)-button-\($0)", method: $1 ?? method, address: endpoint + path) }, controls: controls)
    }

    /// A booking's form with a button for each of `sends`: what it adds by name and value, and where
    /// it sends the form.
    nonisolated static func buttoned(_ sends: [(name: String, value: String, address: String)], method: FormMethod = .post, to path: String = "/order") -> PageForm {
        PageForm(handle: "book", method: method, address: endpoint + path, buttons: sends.enumerated().map {
            SubmitButton(handle: "book-button-\($0)", method: .post, name: $1.name, value: $1.value, address: endpoint + $1.address)
        }, controls: [name])
    }

    nonisolated static let search = form("form-search", .get, to: "/search", with: [FormControl(id: "s-q", type: "search", autocomplete: nil)])

    /// A filler with a stub, logging to a file of its own, on a fixed clock, for the shirt's
    /// order.
    private func filler(
        _ authorizer: any Authorizer = StubAuthorizer(),
        localFrame: (@MainActor ([AutofillField]) async throws -> LocalFrames)? = nil,
        beside: SheetLines? = nil,
        agrees: Bool = false,
        hold: (@MainActor () async throws -> Commitment)? = nil
    ) throws -> (Filler, HandoffLog) {
        let url = FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl")
        let log = try HandoffLog(url: url)
        return (Filler(endpoint: Self.endpoint, postsTo: "/order", commitment: .shirt, fulfilment: FieldCheck.fulfilment, beside: beside, agrees: agrees, authorizer: authorizer, log: log, now: { Self.clock }, hold: hold, localFrame: localFrame), log)
    }

    private func shop(_ page: FakePage = FakePage()) -> FakeBrowser {
        let browser = FakeBrowser()
        browser.add("http://lookalike.threshold.test/lookalike")
        browser.add(Self.endpoint + "/checkout", page)
        return browser
    }

    @Test func fillsThePlannedControlsChecksThemAndSubmits() async throws {
        let stub = StubAuthorizer(now: { Self.clock })
        let (filler, log) = try filler(stub)
        let page = FakePage()
        let browser = shop(page)
        let outcome = try await filler.run(browser)

        #expect(outcome == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(browser.opened == ["target-2"])
        #expect(page.submitted == ["form-1"])
        #expect(page.closed)
        #expect(page.values == [
            "c-name": "Ottoline Quaxby", "c-email": "ottoline.quaxby@example.test", "c-tel": "+1 202 555 0147",
            "c-street": "77 Lanternwick Quay", "c-postal": "94110", "c-country": "US", "c-ccname": "Ottoline Quaxby",
            "c-ccnumber": "4242424242424242", "c-ccexp": "12/39", "c-csc": "737",
        ])
        let asked: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]
        #expect(stub.approvals.map(\.fields) == [asked])

        let entries = log.entries
        try #require(entries.map(\.stage) == [.page, .form, .authorization, .filled, .checked, .submitted, .answer, .end])
        #expect(entries[0].pages == 2 && entries[0].pagesAtEndpoint == 1 && entries[0].endpoint == Self.endpoint)
        #expect(entries[1].fields == asked && entries[1].unanswered == [])
        let filledNotes = try #require(entries[3].controls)
        #expect(filledNotes.map(\.result) == Array(repeating: "filled", count: 10) + ["left empty", "left empty"])
        #expect(filledNotes[10] == HandoffLog.ControlNote(token: nil, type: "text", result: "left empty", why: "no token"))
        #expect(filledNotes[11].why == "hidden")
        #expect(entries[2].method == .stub && entries[2].fields == asked)
        #expect(entries[6].status == 200 && entries[6].url == Self.endpoint + "/order")
        #expect(entries[7].outcome == "submitted" && entries[7].release == "cleared")
        #expect(try HandoffLog.read(log.url) == entries)
    }

    /// What the person decided that the page has no place for goes with the request the filler
    /// makes (the person's review, 2026-12-18), so the phone shows it and the release signs it.
    @Test func theRequestCarriesWhatThePageHasNoPlaceFor() async throws {
        let issue = DecidedFact("Issue", .equal, [.text("Cracked glass")], source: .ask)
        let recording = Recording()
        let log = try HandoffLog(url: FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl"))
        let carrying = Filler(endpoint: Self.endpoint, postsTo: "/order", commitment: .shirt, fulfilment: FieldCheck.fulfilment, notHeld: [issue], authorizer: recording, log: log, now: { Self.clock })
        let outcome = try await carrying.run(shop())
        #expect(outcome == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(recording.requests.map(\.notHeld) == [[issue]])
        // The control: a filler given none asks with none.
        let none = Recording()
        _ = try await filler(none).0.run(shop())
        #expect(none.requests.map(\.notHeld) == [[]])
    }

    /// So do the places of the chosen facts nobody decided (milestone 9, C3), and of who a note names (B2), for the sheet's marks.
    @Test func theRequestCarriesWhatNobodyDecided() async throws {
        let recording = Recording(), none = Recording()
        let log = try HandoffLog(url: FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl"))
        let marking = Filler(endpoint: Self.endpoint, postsTo: "/order", commitment: .shirt, fulfilment: FieldCheck.fulfilment, undecided: [1], noted: [0], authorizer: recording, log: log, now: { Self.clock })
        _ = try await marking.run(shop())
        _ = try await filler(none).0.run(shop())
        #expect(recording.requests.map(\.undecided) == [[1]] && none.requests.map(\.undecided) == [[]])
        #expect(recording.requests.map(\.noted) == [[0]] && none.requests.map(\.noted) == [[]])
    }

    @Test func theLocalFrameComesOnceTheFormIsCheckedAndBeforeTheSubmit() async throws {
        let keeping = Keeping()
        let page = FakePage()
        var log: HandoffLog?
        var seenAtFrame: (stage: HandoffLog.Entry.Stage?, submitted: Int, cleared: Bool?, fields: [AutofillField])?
        let frames = LocalFrames(hashes: ["a1", "b2"], sought: [.email, .name], seen: [.email])
        let (filler, made) = try filler(keeping) { fields in
            seenAtFrame = (log?.entries.last?.stage, page.submitted.count, keeping.last?.isCleared, fields)
            return frames
        }
        log = made
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))

        let at = try #require(seenAtFrame)
        #expect(at.stage == .checked && at.submitted == 0 && at.cleared == false)
        #expect(Set(at.fields) == Set(keeping.stub.approvals.first?.fields ?? []) && at.fields.count == 10)
        #expect(keeping.last?.isCleared == true)
        let entries = made.entries
        try #require(entries.map(\.stage) == [.page, .form, .authorization, .filled, .checked, .frame, .submitted, .answer, .end])
        #expect(entries[5].frames == ["a1", "b2"] && entries[5].fields == [.email, .name] && entries[5].seen == [.email])
        #expect(try HandoffLog.read(made.url) == entries)
    }

    @Test("The log's file says the form is submitted before its button is pressed, so a run that dies in between is never read as one that didn't get there (milestone 9)")
    func theFileSaysSoBeforeThePress() async throws {
        let page = FakePage(), (filler, log) = try filler()
        var written: [HandoffLog.Entry.Stage]?
        page.pressing = { written = try? HandoffLog.read(log.url).map(\.stage) }
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
        #expect(written == [.page, .form, .authorization, .filled, .checked, .submitted])
    }

    // MARK: - The shop's cart, held after the approval (2026-12-08)

    @Test func theCartIsHeldOnceRightAfterTheApprovalAndBeforeTheFill() async throws {
        let keeping = Keeping()
        let page = FakePage()
        var log: HandoffLog?
        var atHold: [(stage: HandoffLog.Entry.Stage?, filled: Int, cleared: Bool?)] = []
        let (filler, made) = try filler(keeping, hold: {
            atHold.append((log?.entries.last?.stage, page.filled.count, keeping.last?.isCleared))
            return .shirt
        })
        log = made
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))

        try #require(atHold.count == 1)
        #expect(atHold[0].stage == .authorization && atHold[0].filled == 0 && atHold[0].cleared == false)
        let entries = made.entries
        try #require(entries.map(\.stage) == [.page, .form, .authorization, .held, .filled, .checked, .submitted, .answer, .end])
        #expect(entries[3].commitment == .shirt)
        #expect(entries.last?.outcome == "submitted" && entries.last?.release == "cleared")
        #expect(try HandoffLog.read(made.url) == entries)
    }

    @Test func aCartChangedAfterTheApprovalStopsTheHandoffBeforeAnythingIsFilled() async throws {
        let keeping = Keeping()
        let page = FakePage()
        let changed = Commitment.order([SampleLine("Plain white t-shirt", "M", each: 1800), SampleLine("Wool socks", "M")], total: 3000)
        var framed = 0
        let (filler, log) = try filler(keeping, localFrame: { _ in
            framed += 1
            return LocalFrames(hashes: [], sought: [], seen: [])
        }, hold: { changed })
        let outcome = try await filler.run(shop(page))

        #expect(outcome == .refused(.commitmentChanged(changed)))
        #expect(Filler.Refusal.commitmentChanged(changed).description
                == "the site's record isn't the one approved: it holds Item: Plain white t-shirt, Detail: M, Quantity: 1, Price each: $18.00, Item: Wool socks, Detail: M, Quantity: 1, Total: $30.00")
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed && framed == 0)
        #expect(keeping.stub.approvals.count == 1 && keeping.last?.isCleared == true)
        let entries = log.entries
        try #require(entries.map(\.stage) == [.page, .form, .authorization, .held, .end])
        #expect(entries[3].commitment == changed)
        #expect(entries[4].outcome == "refused" && entries[4].release == "cleared" && entries[4].reason == Filler.Refusal.commitmentChanged(changed).description)
    }

    /// Each held cart differs from the approved shirt in one way only: its size, its total, or
    /// its being empty.
    @Test(arguments: [
        Commitment.shirtInL,
        Commitment.order([SampleLine("Plain white t-shirt", "M", each: 1800)], total: 2000),
        Commitment.order([], total: 0),
    ])
    func anyChangeToTheCartIsRefused(_ held: Commitment) async throws {
        let page = FakePage()
        let (filler, _) = try filler(hold: { held })
        #expect(try await filler.run(shop(page)) == .refused(.commitmentChanged(held)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty)
    }

    @Test func anEmptyCartReadsAsNothing() {
        #expect(Filler.Refusal.commitmentChanged(.order([], total: 0)).description == "the site's record isn't the one approved: it holds nothing")
    }

    @Test func aHoldThatFailsStopsWithNothingFilledAndTheReleaseCleared() async throws {
        let keeping = Keeping()
        let page = FakePage()
        let (filler, log) = try filler(keeping, hold: { throw FakeFailure() })
        await #expect(throws: FakeFailure.self) { try await filler.run(shop(page)) }
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(keeping.last?.isCleared == true)
        #expect(log.entries.map(\.stage) == [.page, .form, .authorization, .end])
        #expect(log.entries.last?.outcome == "failed" && log.entries.last?.release == "cleared")
    }

    @Test func aLocalFrameThatFailsStopsTheSubmitAndClearsTheRelease() async throws {
        let keeping = Keeping()
        let page = FakePage()
        let (filler, log) = try filler(keeping) { _ in throw FakeFailure() }
        await #expect(throws: FakeFailure.self) { try await filler.run(shop(page)) }
        #expect(page.submitted.isEmpty && page.closed)
        #expect(keeping.last?.isCleared == true)
        #expect(log.entries.map(\.stage) == [.page, .form, .authorization, .filled, .checked, .end])
        #expect(log.entries.last?.outcome == "failed" && log.entries.last?.release == "cleared")
    }

    @Test func noLocalFrameIsTakenWhenTheFillerRefuses() async throws {
        var taken = 0
        let page = FakePage()
        page.mangled["c-email"] = "someone.else@example.test"
        let (filler, log) = try filler { _ in
            taken += 1
            return LocalFrames(hashes: [], sought: [], seen: [])
        }
        #expect(try await filler.run(shop(page)) == .refused(.didNotHold([.email])))
        #expect(taken == 0 && page.submitted.isEmpty)
        #expect(!log.entries.contains { $0.stage == .frame })
    }

    @Test(arguments: [
        ([String](), Filler.Refusal.noPage),
        ([endpoint + "/checkout", endpoint + "/"], .pages(2)),
        (["https://shop.threshold.test/checkout"], .noPage),
        (["http://shop.threshold.test:8080/checkout"], .noPage),
        (["http://shop.threshold.test.example/checkout"], .noPage),
        (["http://lookalike.threshold.test/?http://shop.threshold.test/"], .noPage),
    ])
    func refusesUnlessExactlyOnePageIsAtTheEndpoint(urls: [String], refusal: Filler.Refusal) async throws {
        let stub = StubAuthorizer()
        let (filler, log) = try filler(stub)
        let browser = FakeBrowser()
        browser.add("http://lookalike.threshold.test/lookalike")
        for url in urls { browser.add(url) }
        #expect(try await filler.run(browser) == .refused(refusal))
        #expect(browser.opened.isEmpty)
        #expect(stub.approvals.isEmpty)
        #expect(log.entries.map(\.stage) == [.page, .end])
        #expect(log.entries.last?.release == "never released")
    }

    @Test func refusesAPageThatHasMovedSinceItWasListed() async throws {
        let stub = StubAuthorizer()
        let (filler, _) = try filler(stub)
        let page = FakePage()
        page.reportedOrigin = "http://lookalike.threshold.test"
        #expect(try await filler.run(shop(page)) == .refused(.pageMoved(origin: "http://lookalike.threshold.test")))
        #expect(page.formsRead == 0 && stub.approvals.isEmpty && page.closed)
    }

    @Test func fillsTheOneFormThatAsksForFields() async throws {
        let (filler, _) = try filler()
        let page = FakePage(forms: [Self.search, Self.checkout()])
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
        #expect(page.submitted == ["form-1"])
        #expect(page.values["s-q"] == nil)
    }

    @Test(arguments: [
        ([search], Filler.Refusal.noForm),
        ([search, checkout(handle: "form-1"), checkout(handle: "form-2")], .forms(2)),
    ])
    func refusesUnlessExactlyOneFormAsks(forms: [PageForm], refusal: Filler.Refusal) async throws {
        let stub = StubAuthorizer()
        let (filler, _) = try filler(stub)
        let page = FakePage(forms: forms)
        #expect(try await filler.run(shop(page)) == .refused(refusal))
        #expect(stub.approvals.isEmpty && page.filled.isEmpty && page.submitted.isEmpty)
    }

    @Test(arguments: [
        (FormControl(id: "c-line2", type: "text", autocomplete: "address-line2", required: true), "address-line2: the profile has no address-line2"),
        (FormControl(id: "c-terms", type: "checkbox", autocomplete: nil, required: true), "checkbox: no token"),
    ])
    func refusesBeforeAskingWhenARequiredControlWouldBeLeftEmpty(control: FormControl, why: String) async throws {
        let stub = StubAuthorizer()
        let (filler, log) = try filler(stub)
        let page = FakePage(forms: [Self.checkout(extra: [control])])
        #expect(try await filler.run(shop(page)) == .refused(.cannotSubmit([why])))
        #expect(stub.approvals.isEmpty && page.filled.isEmpty && page.submitted.isEmpty)
        #expect(log.entries.map(\.stage) == [.page, .form, .end])
        #expect(log.entries.last?.outcome == "refused" && log.entries.last?.release == "never released")
    }

    // MARK: - The field check (milestone 5, item 6)

    @Test(arguments: [
        (FormControl(id: "c-bday", type: "date", autocomplete: "bday", required: true), Filler.Refusal.outsideFulfilment([.bday])),
        (FormControl(id: "c-title", type: "text", autocomplete: "organization-title", required: true), .outsideFulfilment([.organizationTitle])),
        (FormControl(id: "c-pass", type: "password", autocomplete: "new-password"), .password),
        (FormControl(id: "c-pass", type: "password", autocomplete: nil), .password),
        (FormControl(id: "c-user", type: "text", autocomplete: "current-password"), .password),
        (FormControl(id: "c-hidden", type: "email", autocomplete: "billing email", required: true, shown: false, width: 200, height: 20, inPage: true), .notShown([.email])),
    ])
    func theFieldCheckRefusesBeforeAnythingIsAsked(control: FormControl, refusal: Filler.Refusal) async throws {
        let stub = StubAuthorizer()
        let (filler, log) = try filler(stub)
        let page = FakePage(forms: [Self.checkout(extra: [control])])
        #expect(try await filler.run(shop(page)) == .refused(refusal))
        #expect(stub.approvals.isEmpty && page.filled.isEmpty && page.submitted.isEmpty)
        #expect(log.entries.map(\.stage) == [.page, .form, .end])
        #expect(log.entries.last?.outcome == "refused" && log.entries.last?.release == "never released")
        // The reason names tokens, never a value.
        let reason = log.entries.last?.reason ?? ""
        #expect(!SyntheticProfile.canaries.contains { reason.contains($0) })
    }

    @Test func anOptionalFieldBeyondDeliveryAndPaymentIsLeftEmptyAndNeverAskedFor() async throws {
        // The profile holds both.
        #expect(SyntheticProfile.fields.isSuperset(of: [.bday, .organization]))
        let stub = StubAuthorizer()
        let (filler, log) = try filler(stub)
        let extra = [FormControl(id: "c-bday", type: "date", autocomplete: "bday"), FormControl(id: "c-company", type: "text", autocomplete: "organization")]
        let page = FakePage(forms: [Self.checkout(extra: extra)])
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
        #expect(stub.approvals.count == 1 && stub.approvals.allSatisfy { !$0.fields.contains(.bday) && !$0.fields.contains(.organization) })
        #expect(!page.filled.contains(.bday) && !page.filled.contains(.organization) && page.values["c-bday"] == nil && page.values["c-company"] == nil)
        let notes = log.entries.first { $0.stage == .form }?.controls?.filter { ["bday", "organization"].contains($0.token) }
        #expect(notes?.map(\.result) == ["left empty", "left empty"] && notes?.map(\.why) == ["not what the commitment needs", "not what the commitment needs"])
    }

    @Test func aHiddenInputIsNeverRead() async throws {
        let stub = StubAuthorizer()
        let (filler, _) = try filler(stub)
        let extra = [FormControl(id: "h-bday", type: "hidden", autocomplete: "bday", required: true, shown: false, width: 0, height: 0, inPage: false),
                     FormControl(id: "h-pass", type: "hidden", autocomplete: "new-password", shown: false, width: 0, height: 0, inPage: false)]
        let page = FakePage(forms: [Self.checkout(extra: extra)])
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
    }

    @Test func ruleAOnlyReadsTheControlsToFill() async throws {
        // Unshown, but nothing is filled into them: one with no token, one beyond the set.
        let stub = StubAuthorizer()
        let (filler, _) = try filler(stub)
        let extra = [FormControl(id: "c-size", type: "radio", autocomplete: nil, shown: false, width: 1, height: 1, inPage: true),
                     FormControl(id: "c-company", type: "text", autocomplete: "organization", shown: false, width: 0, height: 0, inPage: false)]
        let page = FakePage(forms: [Self.checkout(extra: extra)])
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
    }

    @Test func thePrecheckRefusesAsTheRunWouldAndAsksNothing() async throws {
        let cases: [(PageForm, Filler.Refusal?)] = [
            (Self.checkout(), nil),
            (Self.checkout(extra: [FormControl(id: "c-bday", type: "date", autocomplete: "bday", required: true)]), .outsideFulfilment([.bday])),
            (Self.checkout(extra: [FormControl(id: "c-pass", type: "password", autocomplete: "new-password")]), .password),
            (Self.checkout(extra: [FormControl(id: "c-id", type: "text", autocomplete: nil, required: true)]), .cannotSubmit(["text: no token"])),
            (Self.search, .noForm),
        ]
        for (form, refusal) in cases {
            let stub = StubAuthorizer()
            let (filler, log) = try filler(stub)
            let page = FakePage(forms: [form])
            #expect(try await filler.precheck(shop(page)) == refusal)
            #expect(stub.approvals.isEmpty && page.filled.isEmpty && page.submitted.isEmpty && page.closed && log.entries.isEmpty)
            if let refusal {
                let (again, _) = try self.filler(StubAuthorizer())
                #expect(try await again.run(shop(FakePage(forms: [form]))) == .refused(refusal))
            }
        }
        let browser = FakeBrowser()
        #expect(try await filler().0.precheck(browser) == .noPage)
    }

    @Test func refusesAFormThatAsksForNothingTheProfileHas() async throws {
        let stub = StubAuthorizer()
        let (filler, _) = try filler(stub)
        let form = Self.form("form-1", with: [FormControl(id: "c-title", type: "text", autocomplete: "organization-title")])
        #expect(try await filler.run(shop(FakePage(forms: [form]))) == .refused(.nothingToFill))
        #expect(stub.approvals.isEmpty)
    }

    @Test func refusesWhenTheReleaseIsntApproved() async throws {
        let (filler, log) = try filler(Refusing())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .refused(.notAuthorized("declined", stop: .handoffFailed)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(log.entries.last?.release == "never released")
    }

    /// A decline on the iPhone, over the link's desk: the handoff ends refused with nothing
    /// released, which `RunHandoff` reports as `handoffRefused`.
    @Test func refusesWhenThePhoneDeclines() async throws {
        let phone = await FakePhone(answer: .decline("not now"))
        let (filler, log) = try filler(try await phone.authorizer())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .refused(.notAuthorized("declined on the iPhone (not now)")))
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(log.entries.last?.release == "never released")
        #expect(phone.sent(LinkWire.AuthorizationAsk.self).count == 1)
        #expect(phone.sent(LinkWire.ReleaseCleared.self).isEmpty)
    }

    /// A release from the iPhone, over the link's desk: the filler fills and submits, clears
    /// the values, and the phone hears how long they were held.
    @Test func fillsFromTheReleaseThePhoneSent() async throws {
        let phone = await FakePhone(answer: .release)
        let (filler, log) = try filler(try await phone.authorizer())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(log.entries.last?.release == "cleared")
        let ask = try #require(phone.sent(LinkWire.AuthorizationAsk.self).first)
        #expect(ask.endpoint == Self.endpoint && ask.fields == log.entries.first { $0.stage == .authorization }?.fields)
        let deadline = ContinuousClock.now + .seconds(5)
        while phone.sent(LinkWire.ReleaseCleared.self).isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(phone.sent(LinkWire.ReleaseCleared.self).map(\.request) == [ask.request])
    }

    /// A release whose signature isn't the paired key's is refused: nothing is filled, and the
    /// handoff ends refused.
    @Test func refusesAReleaseSignedByAnotherKey() async throws {
        let phone = await FakePhone(answer: .forged)
        let (filler, log) = try filler(try await phone.authorizer())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .refused(.notAuthorized("the release failed its check (its signature isn't the paired release key's over this ask)", stop: .releaseCheckFailed)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(log.entries.last?.release == "never released")
        #expect(!log.entries.contains { $0.stage == .authorization })
    }

    /// A Face ID approval's line in the handoff log carries its proof and the order it covers,
    /// and no value.
    @Test func theAuthorizationLineCarriesTheProof() async throws {
        let phone = await FakePhone(answer: .release)
        let (filler, log) = try filler(try await phone.authorizer())
        _ = try await filler.run(shop(FakePage()))
        let ask = try #require(phone.sent(LinkWire.AuthorizationAsk.self).first)
        let line = try #require(log.entries.first { $0.stage == .authorization })
        #expect(line.method == .faceID)
        #expect(line.proof?.request == ask.request && line.proof?.nonce == ask.nonce && line.proof?.signature.isEmpty == false)
        #expect(line.profile == SyntheticProfile.id && line.fromDefault == [])
        #expect(ask.commitment == .shirt && line.commitment == .shirt)
        #expect(ReleaseProof.verify(signature: line.proof?.signature ?? Data(), releaseKey: phone.releasePub, request: ask.request,
                                    profile: try #require(line.profile), nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                    fromDefault: try #require(line.fromDefault), commitment: try #require(line.commitment),
                                    approvedAt: try #require(line.approvedAt)))
    }

    /// A phone that signed over another order than the one asked (one that showed another) is
    /// refused through the filler: nothing is filled.
    @Test func refusesAReleaseSignedOverAnotherOrder() async throws {
        let phone = await FakePhone(answer: .over(.shirtInL))
        let (filler, log) = try filler(try await phone.authorizer())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .refused(.notAuthorized("the release failed its check (its signature isn't the paired release key's over this ask)", stop: .releaseCheckFailed)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(!log.entries.contains { $0.stage == .authorization })
    }

    /// An older phone build's release, signed over `/2` without the order, is refused: nothing
    /// is filled.
    @Test func refusesAnOlderPhonesRelease() async throws {
        let phone = await FakePhone(answer: .older)
        let (filler, log) = try filler(try await phone.authorizer())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .refused(.notAuthorized("the release failed its check (its signature isn't the paired release key's over this ask)", stop: .releaseCheckFailed)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(phone.sent(LinkWire.AuthorizationAsk.self).count == 1)
    }

    /// A filler with no order at the signal never asks the phone: nothing is filled.
    @Test func neverAsksThePhoneWithoutAnOrder() async throws {
        let phone = await FakePhone(answer: .release)
        let url = FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl")
        let log = try HandoffLog(url: url)
        let filler = Filler(endpoint: Self.endpoint, postsTo: "/order", fulfilment: FieldCheck.fulfilment, authorizer: try await phone.authorizer(), log: log, now: { Self.clock })
        let page = FakePage()
        #expect(try await filler.run(shop(page))
            == .refused(.notAuthorized("the endpoint named no commitment to show on the iPhone, so it wasn't asked", stop: .handoffFailed)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty)
        #expect(phone.sent(LinkWire.AuthorizationAsk.self).isEmpty)
    }

    /// The wrong-profile control, through the filler: a phone that released from another
    /// profile than the one asked is refused, though its signature is good over what it
    /// says. Nothing is filled. (`fillsFromTheReleaseThePhoneSent` is the positive control.)
    @Test func refusesAReleaseFromAnotherProfile() async throws {
        let phone = await FakePhone(answer: .from(UUID()))
        let (filler, log) = try filler(try await phone.authorizer())
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .refused(.notAuthorized("the release failed its check (it was released from another profile than the ones asked)", stop: .releaseCheckFailed)))
        #expect(page.filled.isEmpty && page.submitted.isEmpty && page.closed)
        #expect(!log.entries.contains { $0.stage == .authorization })
    }

    /// Whose details the person picked at the approval (milestone 9): the page is filled from that
    /// one's own plan, whether the ask had suggested another or nobody, and the log's line keeps the pick.
    @Test(arguments: [SyntheticProfile.id, nil] as [UUID?])
    func fillsFromTheProfileThePersonPicked(suggested: UUID?) async throws {
        let studio = ReleaseChoice(profile: UUID(), label: "Studio", held: [.name, .tel, .streetAddress, .postalCode, .country],
                                   defaultHeld: SyntheticProfile.fields)
        let choices = try #require(ReleaseChoices(all: [.synthetic, studio], suggested: suggested, standard: SyntheticProfile.id))
        let phone = await FakePhone(answer: .picking(studio.profile))
        let authorizer = PhoneAuthorizer(run: try await phone.run(), releaseKey: phone.releasePub)
        try authorizer.choose(choices)
        let (filler, log) = try filler(authorizer)
        let page = FakePage()
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
        let ask = try #require(phone.sent(LinkWire.AuthorizationAsk.self).first), line = try #require(log.entries.first { $0.stage == .authorization })
        #expect(ask.profile == suggested && ask.label == (suggested == nil ? nil : SyntheticProfile.label) && ask.whose?.map(\.profile) == [SyntheticProfile.id, studio.profile])
        #expect(line.profile == studio.profile && line.pick == Authorization.Pick(suggested: suggested) && line.fromDefault == [.ccCSC, .ccExp, .ccName, .ccNumber, .email])
        #expect(page.values["c-name"] == "Ottoline Quaxby" && page.filled.count == 10)
    }

    /// An optional box only one of them could fill is filled when that one's picked, and left empty
    /// when the other is, though the ask was for both.
    @Test(arguments: [true, false])
    func theFormIsFilledByThePlanOfWhomThePersonPicked(withAPhone: Bool) async throws {
        var form = Self.checkout()
        form.controls[2].required = false
        let bare = ReleaseChoice(profile: UUID(), label: "Studio", held: SyntheticProfile.fields.subtracting([.tel]))
        let choices = try #require(ReleaseChoices(all: [.synthetic, bare], suggested: nil, standard: SyntheticProfile.id))
        let stub = StubAuthorizer(now: { Self.clock }, standingIn: [bare.profile], picks: { $0.first { ($0 == bare.profile) != withAPhone } })
        try stub.choose(choices)
        let (filler, log) = try filler(stub)
        let page = FakePage(forms: [form])
        #expect(try await filler.run(shop(page)) == .submitted(page.answer))
        #expect(log.entries.first { $0.stage == .authorization }?.profile == (withAPhone ? SyntheticProfile.id : bare.profile))
        #expect(page.filled.contains(.tel) == withAPhone && page.filled.count == (withAPhone ? 10 : 9))
    }

    @Test func refusesToFillAnythingWhenOneValueCantBeShaped() async throws {
        let stub = StubAuthorizer()
        let (filler, log) = try filler(stub)
        var form = Self.checkout()
        form.controls[0].maxLength = 4
        let page = FakePage(forms: [form])
        #expect(try await filler.run(shop(page)) == .refused(.cannotFill(["name: tooLong(limit: 4)"])))
        #expect(stub.approvals.count == 1)
        #expect(page.filled.isEmpty && page.submitted.isEmpty)
        #expect(log.entries.last?.release == "cleared")
    }

    @Test(arguments: ["mangled", "invalid"])
    func refusesToSubmitWhenAValueDoesntHold(how: String) async throws {
        let (filler, log) = try filler()
        let page = FakePage()
        if how == "mangled" { page.mangled["c-email"] = "ottoline.quaxby" } else { page.invalidControls = ["c-email"] }
        #expect(try await filler.run(shop(page)) == .refused(.didNotHold([.email])))
        #expect(page.filled.count == 10 && page.submitted.isEmpty)
        #expect(log.entries.map(\.stage) == [.page, .form, .authorization, .filled, .end])
        #expect(log.entries.last?.release == "cleared")
    }

    @Test func refusesToSubmitAFormItsOwnValidationFails() async throws {
        let (filler, _) = try filler()
        let page = FakePage()
        page.formInvalid = true
        #expect(try await filler.run(shop(page)) == .refused(.invalid))
        #expect(page.submitted.isEmpty)
    }

    @Test func aBrowserFailureThrowsAndTheReleaseIsCleared() async throws {
        let (filler, log) = try filler()
        let page = FakePage()
        page.failOnFill = true
        await #expect(throws: FakeFailure.self) { try await filler.run(shop(page)) }
        #expect(page.closed)
        #expect(log.entries.last?.outcome == "failed" && log.entries.last?.reason == "the fake browser failed")
        #expect(log.entries.last?.release == "cleared")
    }

    @Test func cancellingTheHandoffClearsTheRelease() async throws {
        let (filler, log) = try filler()
        let page = FakePage()
        page.hangOnFill = true
        let browser = shop(page)
        let task = Task { try await filler.run(browser) }
        let deadline = ContinuousClock.now + .seconds(5)
        while log.entries.last?.stage != .authorization, ContinuousClock.now < deadline { await Task.yield() }
        task.cancel()
        try #require(log.entries.contains { $0.stage == .authorization })
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(page.submitted.isEmpty && page.closed)
        #expect(log.entries.last?.reason == "cancelled" && log.entries.last?.release == "cleared")
    }

    @Test func theLogHoldsNoValueAndNoHashOfOne() async throws {
        let (filler, log) = try filler()
        _ = try await filler.run(shop())
        let text = try String(contentsOf: log.url, encoding: .utf8)
        // Every profile value, and every value as it was shaped for the form.
        var values: Set<String> = ["12/39", "US", "737", "94110"]
        for value in SyntheticProfile.values.values {
            if case .text(let text) = value { values.insert(text) }
        }
        for value in values {
            if value.count >= 3 { #expect(!text.contains(value), "\(value)") }
            let hash = SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
            #expect(!text.lowercased().contains(hash), "the hash of \(value)")
        }
        for canary in SyntheticProfile.canaries {
            #expect(!text.contains(canary), "\(canary)")
        }
    }

    @Test(arguments: [
        ("http://shop.threshold.test/checkout?x=1", "http://shop.threshold.test"),
        ("HTTP://Shop.Threshold.Test:80/", "http://shop.threshold.test"),
        ("http://shop.threshold.test:8080/", "http://shop.threshold.test:8080"),
        ("https://shop.threshold.test:443/a", "https://shop.threshold.test"),
        ("http://lookalike.threshold.test/?http://shop.threshold.test", "http://lookalike.threshold.test"),
        ("about:blank", nil),
    ])
    func originsAreWhatThePageWouldReport(url: String, origin: String?) {
        #expect(Origin.of(url) == origin)
    }

    // MARK: - Each kind's fill (milestone 6 breadth, item 4)

    nonisolated static let haircut = Commitment.booking("Haircut", "30 minutes", when: DateInterval(start: clock, duration: 1800), at: "Studio Fennick", total: 4000)
    nonisolated static let late = Commitment.message(to: "Ash Morrow", "Running ten minutes late, save me a seat.")

    /// A filler for `commitment` on a site whose spec asks for `asked` (milestone 9, A5: the fill
    /// set is the site's, by group, never a kind's).
    private func kindFiller(for commitment: Commitment, asking asked: [AutofillField], _ authorizer: any Authorizer) throws -> (Filler, HandoffLog) {
        let log = try HandoffLog(url: FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl"))
        return (Filler(endpoint: Self.endpoint, postsTo: "/order", commitment: commitment, fulfilment: FieldCheck.fulfilment(asked: asked), authorizer: authorizer, log: log,
                       now: { Self.clock }), log)
    }

    /// The fields a site's spec asks for: a booking's name and contact, a shop's delivery and
    /// payment, a message's none.
    nonisolated static let booking: [AutofillField] = [.email, .name, .tel]
    nonisolated static let shop: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]

    @Test func aSiteIsFilledByTheGroupsOfWhatItAsks() {
        #expect(FieldCheck.fulfilment(asked: Self.shop) == FieldCheck.fulfilment)
        #expect(FieldCheck.fulfilment(asked: Self.booking) == AutofillField.contact)
        #expect(FieldCheck.fulfilment(asked: Self.booking).isSuperset(of: [.givenName, .familyName, .telNational]))
        #expect(FieldCheck.fulfilment(asked: Self.booking).isDisjoint(with: [.streetAddress, .postalCode, .country, .ccNumber, .ccCSC]))
        #expect(FieldCheck.fulfilment(asked: [.name, .postalCode]) == AutofillField.contact.union(AutofillField.address))
        #expect(FieldCheck.fulfilment(asked: []).isEmpty && FieldCheck.fulfilment(asked: [.bday]).isEmpty)
    }

    @Test func aBookingIsFilledWithANameAndContactAndNeverAnAddressOrCard() async throws {
        let stub = StubAuthorizer(now: { Self.clock })
        let (filler, _) = try kindFiller(for: Self.haircut, asking: Self.booking, stub)
        let optional = [FormControl(id: "b-street", type: "text", autocomplete: "street-address"), FormControl(id: "b-cc", type: "text", autocomplete: "cc-number")]
        let form = Self.form("booking-form", with: [
            FormControl(id: "b-name", type: "text", autocomplete: "name", required: true),
            FormControl(id: "b-email", type: "email", autocomplete: "email", required: true),
            FormControl(id: "b-tel", type: "tel", autocomplete: "tel", required: true),
        ] + optional)
        let page = FakePage(forms: [form])
        #expect(try await filler.run(shop(page)) == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(page.values == ["b-name": "Ottoline Quaxby", "b-email": "ottoline.quaxby@example.test", "b-tel": "+1 202 555 0147"])
        #expect(stub.approvals.map(\.fields) == [[.email, .name, .tel]] && stub.approvals.first?.commitment == Self.haircut)

        // Required, an address is beyond what a booking needs, and nothing is asked.
        let refusing = StubAuthorizer(now: { Self.clock })
        let (strict, _) = try kindFiller(for: Self.haircut, asking: Self.booking, refusing)
        var required = form
        required.controls[3].required = true
        #expect(try await strict.run(shop(FakePage(forms: [required]))) == .refused(.outsideFulfilment([.streetAddress])))
        #expect(refusing.approvals.isEmpty)
    }

    @Test func aMessageIsSentWithTheApprovalAloneAndNothingReleased() async throws {
        let stub = StubAuthorizer(now: { Self.clock })
        let (filler, log) = try kindFiller(for: Self.late, asking: [], stub)
        // The review's one form: hidden inputs and a button, no field.
        let send = Self.send
        let page = FakePage(forms: [send])
        #expect(try await filler.run(shop(page)) == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(page.filled.isEmpty && page.submitted == ["send-form"])
        #expect(stub.approvals.map(\.fields) == [[]] && stub.approvals.first?.commitment == Self.late)
        #expect(log.entries.map(\.stage) == [.page, .form, .authorization, .filled, .checked, .submitted, .answer, .end])

        // An order's form with nothing to fill isn't the order's.
        let (order, _) = try kindFiller(for: .shirt, asking: Self.shop, StubAuthorizer())
        #expect(try await order.run(shop(FakePage(forms: [send]))) == .refused(.nothingToFill))
    }

    // MARK: - Which form makes the commitment (milestone 9)

    nonisolated static let send = form("send-form", with: [FormControl(id: "m-to", type: "hidden", autocomplete: nil), FormControl(id: "m-draft", type: "hidden", autocomplete: nil)])
    nonisolated static let name = FormControl(id: "f-name", type: "text", autocomplete: "name", required: true)
    /// A newsletter box's: it asks, but doesn't insist.
    nonisolated static let email = FormControl(id: "f-email", type: "email", autocomplete: "email")

    struct Page: Sendable, CustomTestStringConvertible {
        var what: String
        var forms: [PageForm]
        /// What the site asks for: a message's nothing, or a booking's contact details.
        var asked: [AutofillField]
        /// The form that goes on and the button it's sent by, nil for as itself; or why it's refused.
        var form: String? = nil
        var button: String? = nil
        var refusal: Filler.Refusal? = nil

        var testDescription: String { what }
    }

    nonisolated static let pages: [Page] = [
        // A search box is no candidate, by its type.
        Page(what: "a search box above a commitment that asks for nothing", forms: [search, send], asked: [], form: "send-form", button: "send-form-button-0"),
        Page(what: "a search box alone, for a message", forms: [search], asked: [], refusal: .noForm),
        Page(what: "a search box alone, for a booking", forms: [search], asked: booking, refusal: .noForm),
        Page(what: "a GET form that asks for an email, beside a commitment that asks for a name", forms: [form("alerts", .get, to: "/alerts", with: [email]), form("book", with: [name])], asked: booking,
             form: "book", button: "book-button-0"),
        Page(what: "a GET form that asks for a name, alone", forms: [form("book", .get, with: [name])], asked: booking, refusal: .noForm),
        Page(what: "a dialog's form that asks for an email, beside the commitment", forms: [form("close", .dialog, to: "/close", with: [email]), form("book", with: [name])], asked: booking,
             form: "book", button: "book-button-0"),
        // The commitment is the one posted where the signal says, whatever the others ask for.
        Page(what: "a newsletter's form below a commitment that asks for nothing", forms: [send, form("news", to: "/news", with: [email])], asked: [], form: "send-form", button: "send-form-button-0"),
        Page(what: "a newsletter's form above a commitment that asks for a name", forms: [form("news", to: "/news", with: [email]), form("book", with: [name])], asked: booking,
             form: "book", button: "book-button-0"),
        Page(what: "a newsletter's form that asks for a name, beside a commitment that asks for a name", forms: [form("news", to: "/news", with: [name]), form("book", with: [name])], asked: booking,
             form: "book", button: "book-button-0"),
        Page(what: "a way to sign out beside a commitment that asks for nothing", forms: [form("sign-out", to: "/sign-out"), send], asked: [], form: "send-form", button: "send-form-button-0"),
        Page(what: "a way to sign out beside a commitment that asks for a name", forms: [form("sign-out", to: "/sign-out"), form("book", with: [name])], asked: booking,
             form: "book", button: "book-button-0"),
        // None is posted there, so none is it, however like it one looks.
        Page(what: "a newsletter's form alone", forms: [form("news", to: "/news", with: [email])], asked: booking, refusal: .noForm),
        Page(what: "a form that asks for a name, sent to another address", forms: [form("book", to: "/order/1", with: [name])], asked: booking, refusal: .noForm),
        Page(what: "a form sent there with a query of its own", forms: [form("book", to: "/order?for=news", with: [name])], asked: booking, refusal: .noForm),
        Page(what: "a form sent to the same path on another site", forms: [PageForm(handle: "book", method: .post, address: "http://shop.example.test/order", buttons: [], controls: [name])], asked: booking,
             refusal: .noForm),
        // Two posted there stay a guess.
        Page(what: "two forms posted there that ask for nothing", forms: [send, form("again")], asked: [], refusal: .forms(2)),
        Page(what: "a voucher's form posted there too, asking for nothing the person has", forms: [form("voucher"), form("book", with: [name])], asked: booking, refusal: .forms(2)),
        // A button's own address is where its press sends the form.
        Page(what: "a form its button posts there", forms: [buttoned([("", "", "/order")], to: "/basket")], asked: booking, form: "book", button: "book-button-0"),
        Page(what: "a form its button posts elsewhere", forms: [buttoned([("", "", "/basket")])], asked: booking, refusal: .noForm),
        Page(what: "a form sent there by no stated method, and posted elsewhere by its other button", forms: [
            PageForm(handle: "book", method: .unstated, address: endpoint + "/order", buttons: [
                SubmitButton(handle: "a", method: .unstated, address: endpoint + "/order"), SubmitButton(handle: "b", method: .post, address: endpoint + "/basket"),
            ], controls: [name]),
        ], asked: booking, refusal: .notPosted),
        // A button's own method is what its press sends.
        Page(what: "a GET form its button posts", forms: [form("book", .get, buttons: [.post], with: [name])], asked: booking, form: "book", button: "book-button-0"),
        Page(what: "a POST form its button sends by GET", forms: [form("book", buttons: [.get], with: [name])], asked: booking, refusal: .noForm),
        Page(what: "a POST form its button sends by GET, beside the commitment", forms: [form("find", buttons: [.get]), send], asked: [], form: "send-form", button: "send-form-button-0"),
        Page(what: "a POST form with a way back by GET", forms: [form("book", buttons: [.get, nil], with: [name])], asked: booking, form: "book", button: "book-button-1"),
        Page(what: "a form that states nothing, with a button that posts it", forms: [form("book", .unstated, buttons: [.post], with: [name])], asked: booking, form: "book", button: "book-button-0"),
        Page(what: "a POST form with no button, sent as itself", forms: [form("book", buttons: [], with: [name])], asked: booking, form: "book"),
        // Two that post it: which is pressed doesn't matter when both send the same, and is a guess
        // when they don't.
        Page(what: "a POST form with two buttons that send the same", forms: [buttoned([("", "", "/order"), ("", "", "/order")])], asked: booking, form: "book", button: "book-button-0"),
        Page(what: "a GET form with two buttons that post the same", forms: [buttoned([("step", "book", "/order"), ("step", "book", "/order")], method: .get)], asked: booking,
             form: "book", button: "book-button-0"),
        Page(what: "two buttons that send another value", forms: [buttoned([("act", "confirm", "/order"), ("act", "cancel", "/order")])], asked: booking, refusal: .buttons(2)),
        Page(what: "two buttons, one with a name", forms: [buttoned([("", "", "/order"), ("cancel", "", "/order")])], asked: booking, refusal: .buttons(2)),
        Page(what: "two buttons that send to another address", forms: [buttoned([("", "", "/order"), ("", "", "/cancel")])], asked: booking, refusal: .buttons(2)),
        Page(what: "three buttons, the last another", forms: [buttoned([("", "", "/order"), ("", "", "/order"), ("act", "cancel", "/order")])], asked: booking, refusal: .buttons(3)),
        Page(what: "two buttons that send another value, on a commitment that asks for nothing",
             forms: [PageForm(handle: "send", method: .post, address: endpoint + "/order", buttons: [
                 SubmitButton(handle: "a", method: .post, name: "act", value: "send", address: endpoint + "/order"),
                 SubmitButton(handle: "b", method: .post, name: "act", value: "bin", address: endpoint + "/order"),
             ], controls: [])], asked: [], refusal: .buttons(2)),
        // One that states nothing is never sent, and still counts: a script may send it.
        Page(what: "a form that states no method, alone", forms: [form("book", .unstated, with: [name])], asked: booking, refusal: .notPosted),
        Page(what: "a form that states no method, alone, for a message", forms: [form("find", .unstated)], asked: [], refusal: .notPosted),
        Page(what: "a commitment that states no method, beside a newsletter's form", forms: [form("book", .unstated, with: [name]), form("news", to: "/news", with: [email])], asked: booking, refusal: .notPosted),
        Page(what: "a form that states no method, beside a commitment that asks for nothing", forms: [form("find", .unstated, to: "/find"), send], asked: [], form: "send-form", button: "send-form-button-0"),
        Page(what: "a form that states no method, sent where the commitment's is", forms: [form("find", .unstated), send], asked: [], refusal: .forms(2)),
    ]

    @Test("Which form makes the commitment: the check before the ask, the precheck and the handoff give each page the same answer, and only that form is filled and sent", arguments: pages)
    func onlyTheCommitmentsFormIsFilledAndSent(_ page: Page) async throws {
        let commitment = page.asked.isEmpty ? Self.late : Self.haircut
        #expect(Filler.refusal(page.forms, address: Self.endpoint + "/order", answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment(asked: page.asked)) == page.refusal)
        let before = StubAuthorizer(now: { Self.clock }), read = FakePage(forms: page.forms)
        #expect(try await kindFiller(for: commitment, asking: page.asked, before).0.precheck(shop(read)) == page.refusal)
        #expect(before.approvals.isEmpty && read.filled.isEmpty && read.submitted.isEmpty)

        let stub = StubAuthorizer(now: { Self.clock }), filled = FakePage(forms: page.forms)
        let outcome = try await kindFiller(for: commitment, asking: page.asked, stub).0.run(shop(filled))
        if let refusal = page.refusal {
            #expect(outcome == .refused(refusal))
            #expect(stub.approvals.isEmpty && filled.values.isEmpty && filled.submitted.isEmpty)
        } else {
            #expect(outcome == .submitted(filled.answer))
            #expect(stub.approvals.count == 1 && filled.submitted == [page.form] && filled.pressed == [page.button])
            let own = page.forms.first { $0.handle == page.form }?.controls.map(\.id) ?? []
            #expect(Set(filled.values.keys).isSubset(of: own), "only its own controls are filled")
        }
    }

    @Test("How the form is sent is read again just before it goes: whatever the page has changed since, it's filled and never sent")
    func changedSinceItWasRead() async throws {
        let read = Self.form("book", with: [Self.name]), bare = Self.form("book", buttons: [], with: [Self.name])
        let changes: [(read: PageForm, since: PageForm)] = [
            (read, Self.form("book", to: "/news", with: [Self.name])), (read, Self.form("book", .get, with: [Self.name])), (read, Self.form("book", buttons: [.get], with: [Self.name])),
            (read, Self.buttoned([("act", "cancel", "/order")])), (read, Self.buttoned([("", "", "/order"), ("act", "cancel", "/order")])),
            (bare, Self.form("book", to: "/news", buttons: [], with: [Self.name])), (bare, Self.form("book", .unstated, buttons: [], with: [Self.name])),
        ]
        for (index, change) in changes.enumerated() {
            let (filler, log) = try kindFiller(for: Self.haircut, asking: Self.booking, StubAuthorizer(now: { Self.clock }))
            let page = FakePage(forms: [change.read])
            page.since = change.since
            #expect(try await filler.run(shop(page)) == .refused(.sendingChanged), "\(index)")
            #expect(page.filled == [.name] && page.submitted.isEmpty && log.entries.last?.release == "cleared", "\(index)")
        }
        // The same button drawn again is sent, as it is now.
        let page = FakePage(forms: [read])
        page.since = PageForm(handle: "book", method: .post, address: read.address, buttons: [SubmitButton(handle: "new", method: .post, address: read.address)], controls: read.controls)
        #expect(try await kindFiller(for: Self.haircut, asking: Self.booking, StubAuthorizer(now: { Self.clock })).0.run(shop(page)) == .submitted(page.answer) && page.pressed == ["new"])
    }

    @Test("The method a page states, in any case; none, or a word the standard doesn't know, states nothing")
    func methods() {
        #expect(["post", "POST", "Get", "dialog"].map(FormMethod.init(stated:)) == [.post, .post, .get, .dialog])
        #expect([nil, "", "put"].map(FormMethod.init(stated:)) == [.unstated, .unstated, .unstated])
    }

    // MARK: - What else the sheet shows (milestone 9, stepping in)

    nonisolated static func box(_ id: String, _ sentence: String?) -> FormControl { FormControl(id: id, type: "checkbox", autocomplete: nil, required: true, agreement: sentence) }
    nonisolated static let terms = "I agree to the shop's terms."

    @Test("What a site wants agreed to is on the ask, whole, and ticked after the approval and before anything's filled; where the run doesn't put it there, such a form can't be sent, as before")
    func agreements() async throws {
        for agrees in [true, false] {
            let recording = Recording(), page = FakePage(forms: [Self.checkout(extra: [Self.box("c-terms", Self.terms)])])
            let (filler, log) = try filler(recording, agrees: agrees), outcome = try await filler.run(shop(page))
            guard agrees else {
                #expect(recording.requests.isEmpty && page.filled.isEmpty && page.ticked.isEmpty && page.submitted.isEmpty)
                guard case .refused = outcome else { Issue.record("\(outcome)"); return }
                #expect(try await self.filler(agrees: false).0.precheck(shop(page)) != nil)
                continue
            }
            #expect(recording.requests.map { $0.beside?.agreements } == [[.init(Self.terms)]] && recording.requests[0].beside?.entered.isEmpty == true)
            #expect(page.ticked == ["c-terms"] && page.submitted == ["form-1"] && !page.filled.isEmpty)
            #expect(try await self.filler(agrees: true).0.precheck(shop(page)) == nil)
            let text = try String(contentsOf: log.url, encoding: .utf8)
            #expect(text.contains("ticked, as the person agreed") && !text.contains(Self.terms), "the log says that it was, never what")
        }
        // A form with nothing to agree to asks as it always did.
        let plain = Recording()
        _ = try await filler(plain, agrees: true).0.run(shop(FakePage()))
        #expect(plain.requests.map(\.beside) == [nil])
    }

    @Test("A sentence that changed after the approval, or a box that doesn't stay ticked: nothing is filled or sent. One with no words, or more than a sheet can show whole: the form can't be sent, nobody's asked, and the end says which it was")
    func agreementsThatChange() async throws {
        let changed = FakePage(forms: [Self.checkout(extra: [Self.box("c-terms", Self.terms)])])
        changed.sentences["c-terms"] = "I agree to anything."
        let (filler, log) = try filler(agrees: true)
        #expect(try await filler.run(shop(changed)) == .refused(.agreementChanged))
        #expect(changed.filled.isEmpty && changed.submitted.isEmpty && changed.ticked.isEmpty && log.entries.last?.release == "cleared")
        let long = String(repeating: "a", count: SheetLines.longestAgreed)
        for (extra, isLong) in [([Self.box("c-terms", nil)], false), ([Self.box("c-terms", " \u{200B} ")], false), ([Self.box("c-terms", long)], nil), ([Self.box("c-terms", long + "a")], true),
                                ((0...SheetLines.mostAgreements).map { Self.box("c-\($0)", "\(Self.terms) \($0)") }, true)] as [([FormControl], Bool?)] {
            let recording = Recording(), page = FakePage(forms: [Self.checkout(extra: extra)]), filler = try self.filler(recording, agrees: true).0
            let before = try await filler.precheck(shop(page)), outcome = try await filler.run(shop(page))
            guard let isLong else {
                #expect(recording.requests.first?.beside?.agreements.map(\.words) == [long] && page.submitted == ["form-1"], "as long as it may be: whole on the ask")
                continue
            }
            #expect(recording.requests.isEmpty && page.filled.isEmpty && page.submitted.isEmpty, "\(extra.count)")
            #expect((outcome == .refused(.agreementTooLong)) == isLong && (before == .agreementTooLong) == isLong && before != nil, "\(outcome)")
        }
        #expect(Filler.Refusal.agreementTooLong.stop == .agreementTooLong)
    }

    @Test("What the hand entered on the way goes to the iPhone with the ask and is signed by its digest, which is all the log keeps; an iPhone that doesn't show it can't approve it")
    func whatWentIn() async throws {
        let beside = SheetLines(entered: [.init("How many people", "4", .said), .init("Your loom", "the Harrisville one", .note)])
        for aware in [true, false] {
            let phone = await FakePhone(answer: aware ? .release : .unaware), page = FakePage()
            let (filler, log) = try filler(try await phone.authorizer(), beside: beside), outcome = try await filler.run(shop(page))
            #expect(phone.sent(LinkWire.AuthorizationAsk.self).map(\.beside) == [beside])
            guard aware else {
                #expect(outcome == .refused(.notAuthorized("the release failed its check (its signature isn't the paired release key's over this ask)", stop: .releaseCheckFailed)))
                #expect(page.filled.isEmpty && page.submitted.isEmpty)
                continue
            }
            #expect(outcome == .submitted(page.answer))
            let text = try String(contentsOf: log.url, encoding: .utf8)
            #expect(!text.contains("Harrisville") && !text.contains("How many people"), "the person's words are in no record")
        }
    }

    // MARK: - A visit's own content (milestone 8, C5)

    nonisolated static let visit = Commitment.visit(focus: "Headaches and migraine", when: DateInterval(start: clock, duration: 1800))

    nonisolated static let visitForm = form("visit-form", with: [
        FormControl(id: "v-tel", type: "tel", autocomplete: "tel", required: true),
        FormControl(id: "v-note", type: "textarea", autocomplete: nil),
        FormControl(id: "v-file", type: "file", autocomplete: nil),
    ])

    nonisolated static let note = ReleasedContent(kind: .note, text: "Headaches on about 6 days a month, usually moderate.")
    nonisolated static let summary = ReleasedContent(kind: .summary, text: "Headache journal summary\nHeadache days: about 6 a month\n", fileName: "headache-summary.txt", fileType: "text/plain")

    @Test func aVisitAsksForTheNoteAndSummaryAndPutsThemInTheirControlsAfterTheRelease() async throws {
        let stub = StubAuthorizer(now: { Self.clock })
        stub.content = [Self.summary, Self.note]
        let (filler, log) = try kindFiller(for: Self.visit, asking: [.tel], stub)
        let page = FakePage(forms: [Self.visitForm])
        #expect(try await filler.run(shop(page)) == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(stub.approvals.map(\.content) == [[.note, .summary]] && stub.approvals.map(\.fields) == [[.tel]])
        #expect(page.putContent == ["v-note": .note, "v-file": .summary])
        #expect(page.values["v-note"] == Self.note.text && page.values["v-file"] == Self.summary.text)
        // The log names the kinds, never the words.
        let authorization = log.entries.first { $0.stage == .authorization }
        #expect(authorization?.content == [.note, .summary])
        let filled = log.entries.first { $0.stage == .filled }?.controls ?? []
        #expect(filled.contains { $0.result == "filled with the released note" } && filled.contains { $0.result == "filled with the released summary" })
        let written = try String(contentsOf: log.url, encoding: .utf8)
        #expect(!written.contains("Headaches on about") && !written.contains("journal summary"))
    }

    @Test func aReleaseWithoutTheContentAskedFillsNothing() async throws {
        // The stand-in made no summary: the release is refused before anything's filled.
        let stub = StubAuthorizer(now: { Self.clock })
        stub.content = [Self.note]
        let (filler, _) = try kindFiller(for: Self.visit, asking: [.tel], stub)
        let page = FakePage(forms: [Self.visitForm])
        let outcome = try await filler.run(shop(page))
        #expect(outcome != .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(page.filled.isEmpty && page.putContent.isEmpty && page.submitted.isEmpty)
    }

    @Test func aBookingNeverAsksForContentEvenWithANoteBox() async throws {
        let stub = StubAuthorizer(now: { Self.clock })
        stub.content = [Self.note, Self.summary]
        let (filler, _) = try kindFiller(for: Self.haircut, asking: Self.booking, stub)
        let form = Self.form("booking-form", with: [
            FormControl(id: "b-name", type: "text", autocomplete: "name", required: true),
            FormControl(id: "b-note", type: "textarea", autocomplete: nil),
            FormControl(id: "b-file", type: "file", autocomplete: nil),
        ])
        let page = FakePage(forms: [form])
        #expect(try await filler.run(shop(page)) == .submitted(EndpointAnswer(status: 200, url: Self.endpoint + "/order")))
        #expect(stub.approvals.map(\.content) == [nil] && page.putContent.isEmpty)
    }

    /// Only a request the filler marks as the approval alone, for a site filled with nothing,
    /// names no field, and only with a showable commitment (milestone 9, A5: marked by the
    /// site's fill set, never read from a kind).
    @Test func onlyAShowableCommitmentMarkedForTheApprovalAloneIsApprovedWithNoField() async throws {
        #expect(AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: Self.late, approvalOnly: true).asksOnlyForApproval)
        #expect(!AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: Self.late).asksOnlyForApproval)
        #expect(!AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: .shirt).asksOnlyForApproval)
        #expect(!AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: Self.haircut).asksOnlyForApproval)
        #expect(!AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: .message(to: "Ash Morrow", " "), approvalOnly: true).asksOnlyForApproval)
        #expect(!AuthorizationRequest(endpoint: Self.endpoint, fields: [], approvalOnly: true).asksOnlyForApproval)
        #expect(!AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: Self.late, approvalOnly: true).asksOnlyForApproval)
        await #expect(throws: AuthorizationError.emptyRequest) {
            _ = try await StubAuthorizer().authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: .shirt))
        }
        await #expect(throws: AuthorizationError.emptyRequest) {
            _ = try await StubAuthorizer().authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: Self.late))
        }
    }
}

// MARK: - What the form already has set (milestone 9, m9-already-set.md)

@Suite("What a site's form already has set")
@MainActor
struct AlreadySetTests {
    nonisolated static let towels = AlreadySet(type: "checkbox", label: "Add towel hire, $6 a month", state: .on)
    nonisolated static let line = Fact("Add towel hire, $6 a month", .yesNo(true), origin: .site)

    @Test("Each thing set is a line of the page in the site's own words; one with no words, or a detail of the person's, is none")
    func lines() {
        func line(_ type: String, _ label: String, _ state: AlreadySet.State) -> Fact? { AlreadySet(type: type, label: label, state: state).line }
        #expect(Self.towels.line == Self.line)
        #expect(line("radio", "Delivery", .chosen("Courier, $14")) == Fact("Delivery", .option("Courier, $14"), origin: .site))
        // A choice under no heading says it alone.
        #expect(line("radio", " ", .chosen("Courier, $14")) == Fact("Courier, $14", .yesNo(true), origin: .site))
        #expect(line("select-one", "Plan", .chosen("Yearly")) == Fact("Plan", .option("Yearly"), origin: .site))
        #expect(line("range", "Tip", .holds("15")) == Fact("Tip", .number(15), origin: .site))
        #expect(line("date", "Starts", .holds("2026-12-30"))?.value == CalendarDay("2026-12-30").map(Fact.Value.date))
        #expect(line("text", "Code", .holds("SAVE10")) == Fact("Code", .text("SAVE10"), origin: .site))
        for nameless in [line("checkbox", "", .on), line("checkbox", "\u{202E} ", .on), line("radio", "", .chosen("")), line("select-one", "Plan", .chosen(" ")), line("text", " ", .holds("SAVE10")),
                         line("email", "Email", .detail), line("checkbox", "\u{2060}", .on), line("checkbox", "\u{2800}", .on), line("select-one", "Plan", .chosen("\u{3164}")), line("text", "\u{200B}", .holds("SAVE10")), line("text", "Code", .holds("\u{200C}"))] {
            #expect(nameless == nil)
        }
        #expect(line("radio", "\u{200B}", .chosen("Courier, $14")) == Fact("Courier, $14", .yesNo(true), origin: .site))
    }

    /// The shop's checkout with `set` on it, and how a handoff that was told of `told` ends on it.
    private static func run(_ set: [AlreadySet], told: [Fact], since: [AlreadySet]? = nil, held: Commitment = .shirt) async throws
        -> (outcome: Filler.Outcome, asked: [AuthorizationRequest], page: FakePage, log: HandoffLog) {
        var form = FillerTests.checkout()
        form.set = set
        let page = FakePage(forms: [form])
        if let since {
            form.set = since
            page.since = form
        }
        let browser = FakeBrowser(), recording = Recording()
        browser.add(FillerTests.endpoint + "/checkout", page)
        let log = try HandoffLog(url: FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl"))
        let filler = Filler(endpoint: FillerTests.endpoint, postsTo: "/order", commitment: .shirt, fulfilment: FieldCheck.fulfilment, alreadySet: told, authorizer: recording, log: log,
                            now: { FillerTests.clock }, hold: { held })
        return (try await filler.run(browser), recording.requests, page, log)
    }

    @Test("The person is asked for the commitment with what the form has set, after the record's own facts, and the site's hold is held to the record")
    func isAsked() async throws {
        let (outcome, asked, page, log) = try await Self.run([Self.towels], told: [Self.line])
        #expect(outcome == .submitted(page.answer) && asked.map(\.commitment) == [Commitment.shirt.adding([Self.line])])
        #expect(log.entries.first { $0.stage == .held }?.commitment == Commitment.shirt.adding([Self.line]))
        // The control: a form with nothing set asks for the record alone.
        #expect(try await Self.run([], told: []).asked.map(\.commitment) == [.shirt])
        // A record that changed still stops, whatever is set beside it.
        let other = try await Self.run([Self.towels], told: [Self.line], held: Commitment(facts: []))
        #expect(other.outcome == .refused(.commitmentChanged(Commitment(facts: [Self.line]))) && other.page.filled.isEmpty)
    }

    @Test("What Threshold fills over is no line: a prefilled name it types again, a country it chooses")
    func filledOver() async throws {
        let set = [AlreadySet(control: "c-name", type: "text", label: "Name", state: .detail), AlreadySet(control: "c-country", type: "select-one", label: "Country", state: .chosen("Canada"))]
        let (outcome, asked, page, _) = try await Self.run(set, told: [])
        #expect(outcome == .submitted(page.answer) && asked.map(\.commitment) == [.shirt])
    }

    @Test("Nothing is asked where the form has something set that wasn't there to judge, that has no words, or that holds a detail of the person's")
    func stopsBeforeAsking() async throws {
        let nameless = AlreadySet(type: "checkbox", label: "", state: .on), code = AlreadySet(control: "c-promo", type: "text", label: "Work phone", state: .detail)
        for (set, told, refusal) in [([Self.towels], [], Filler.Refusal.setChanged(approved: false)), ([], [Self.line], .setChanged(approved: false)),
                                     ([Self.towels, nameless], [Self.line], .setUnnamed(1)), ([Self.towels, code], [Self.line], .setDetails(1))] {
            let (outcome, asked, page, log) = try await Self.run(set, told: told)
            #expect(outcome == .refused(refusal) && asked.isEmpty && page.filled.isEmpty && page.submitted.isEmpty)
            #expect(refusal.stop == .formRefused && log.entries.last?.release == "never released")
        }
    }

    @Test("Read again right before the button: a box ticked, changed or gone since the person approved, and nothing is sent")
    func readAgain() async throws {
        let gift = AlreadySet(type: "checkbox", label: "Gift wrap, $4", state: .on), dearer = AlreadySet(type: "checkbox", label: "Add towel hire, $9 a month", state: .on)
        for since in [[Self.towels, gift], [dearer], []] {
            let (outcome, asked, page, log) = try await Self.run([Self.towels], told: [Self.line], since: since)
            #expect(outcome == .refused(.setChanged(approved: true)) && asked.count == 1 && page.submitted.isEmpty)
            #expect(Filler.Refusal.setChanged(approved: true).stop == .commitmentChanged && !log.entries.contains { $0.stage == .submitted })
        }
        // The control: the same again.
        #expect(try await Self.run([Self.towels], told: [Self.line], since: [Self.towels]).page.submitted == ["form-1"])
    }

    /// Whose details is chosen on the approval, and the sheet says once what the page has set. So one whose
    /// approval would send a menu as the site had it, unsaid, isn't among them.
    @Test("A profile that would leave a menu as the site set it isn't offered, and the run stops where it's the one suggested")
    func offersOnlyWhomTheSheetIsTrueOf() throws {
        var form = FillerTests.checkout()
        form.controls[5].required = false
        form.set = [Self.towels, AlreadySet(control: "c-country", type: "select-one", label: "Country", state: .chosen("Canada"))]
        let bare = ReleaseChoice(profile: UUID(), label: "Studio", held: SyntheticProfile.fields.subtracting([.country]))
        func offer(_ suggested: UUID?, told: [Fact]?) throws -> Result<FormOffer, Filler.Refusal> {
            let choices = try #require(ReleaseChoices(all: [.synthetic, bare], suggested: suggested, standard: SyntheticProfile.id))
            return FormOffer.make(form, choices: choices, address: FillerTests.endpoint + "/order", fulfilment: FieldCheck.fulfilment, alreadySet: told)
        }
        let country = Fact("Country", .option("Canada"), origin: .site)
        #expect(try offer(SyntheticProfile.id, told: [Self.line]).get().plans.keys.map { $0 } == [SyntheticProfile.id])
        #expect(try offer(nil, told: [Self.line]).get().rows.map(\.profile) == [SyntheticProfile.id])
        #expect(throws: Filler.Refusal.setChanged(approved: false)) { try offer(bare.profile, told: [Self.line]).get() }
        #expect(try offer(bare.profile, told: [Self.line, country]).get().plans.keys.map { $0 } == [bare.profile])
        // A menu the site requires is a detail this one lacks, which its row can say truly: it keeps it.
        form.controls[5].required = true
        #expect(try offer(nil, told: [Self.line]).get().rows.map(\.lacking) == [[], [.country]])
        // The control: with nothing set, both are.
        form.controls[5].required = false
        form.set = []
        #expect(try offer(nil, told: []).get().rows.map(\.profile) == [SyntheticProfile.id, bare.profile])
    }

    @Test("What the page is read for beforehand is what the handoff finds: the form's lines, less what would be filled over")
    func readBeforehand() async throws {
        var form = FillerTests.checkout()
        form.set = [AlreadySet(control: "c-name", type: "text", label: "Name", state: .detail), Self.towels, AlreadySet(type: "checkbox", label: "", state: .on)]
        let page = FakePage(forms: [FillerTests.search, form]), browser = FakeBrowser()
        browser.add(FillerTests.endpoint + "/checkout", page)
        func read(_ path: String = "/order") async throws -> [Fact] {
            try await Filler.alreadySet(browser, endpoint: FillerTests.endpoint, postsTo: path, commitment: .shirt, answerable: SyntheticProfile.fields, fulfilment: FieldCheck.fulfilment).compactMap(\.line)
        }
        #expect(try await read() == [Self.line] && page.closed && page.filled.isEmpty)
        // A page a handoff would refuse has none.
        #expect(try await read("/elsewhere").isEmpty)
    }
}
