import CleanRoom
import Fields
import Foundation

// The filler: at the handoff, it fills the endpoint's form by its autocomplete tokens with
// values released for that form alone, checks them, and submits. It talks to the browser
// through `FillerBrowser` and `FillerPage`: `DevToolsBrowser` is Chromium over a DevTools
// session, and the tests use a fake.

/// The browser as the filler sees it.
@MainActor
public protocol FillerBrowser: AnyObject {
    /// The browser's top-level pages, never an iframe or a worker.
    func pages() async throws -> [BrowserPage]
    /// Opens a page for filling, and brings it to the front.
    func open(_ page: BrowserPage) async throws -> any FillerPage
}

/// A top-level page.
public struct BrowserPage: Sendable, Equatable {
    public var id: String
    public var url: String

    public init(id: String, url: String) {
        self.id = id
        self.url = url
    }
}

/// One page, opened for filling.
@MainActor
public protocol FillerPage: AnyObject {
    /// The page's origin, as the page itself reports it.
    func origin() async throws -> String
    /// The document's forms, each with its controls in order. Never a frame's.
    func forms() async throws -> [PageForm]
    func fill(_ fill: Fill) async throws
    /// A control's value as the page holds it now, and whether it passes its validation.
    func readBack(_ control: FormControl) async throws -> ReadBack
    /// Whether every control of the form passes its validation.
    func isValid(_ form: PageForm) async throws -> Bool
    /// The same form, with how it's sent and what it has set as the page has them now.
    func again(_ form: PageForm) async throws -> PageForm
    /// Submits the form as a person would, by the button that posts it (`PageForm.pressed`) or,
    /// with no button, as itself, with its validation and its submit event, and waits for the
    /// page that answers.
    func submit(_ form: PageForm, timeout: Duration) async throws -> EndpointAnswer
    /// Lets the page go. It never fails.
    func close() async
    /// The person's own released content put into `control` (milestone 8, C5): a note typed into
    /// its note box, a summary set as its file. Throws when it doesn't hold.
    func put(_ content: ReleasedContent, into control: FormControl) async throws
    /// Ticks a box whose sentence the person agreed to (milestone 9). False, with nothing ticked, where it says something else
    /// by now, and where it doesn't stay ticked.
    func agree(to control: FormControl) async throws -> Bool
    /// `form` as the page has it now, read box by box as a held one is (`takes-out`); nil where the page can't be read so.
    func asHeld(_ form: PageForm) async throws -> HeldForm?
    /// Takes out what the site had set in a box of `form` (`FormHold.takeOut`). Whether the box took it.
    func takeOut(_ box: HeldBox, for answer: Int?, of form: PageForm) async throws -> Bool
    /// What the page says, line by line as it shows it; nil where that can't be read.
    func words() async throws -> [String]?
    /// Heeds what the page asks its site for from here on.
    func listens() async throws
    /// Whether something it asked for since is still to come.
    var isWaiting: Bool { get }
}

extension FillerPage {
    public func put(_ content: ReleasedContent, into control: FormControl) async throws {
        throw FillerPageError(description: "this page takes no content of the person's own")
    }

    public func agree(to control: FormControl) async throws -> Bool { false }
    public func asHeld(_ form: PageForm) async throws -> HeldForm? { nil }
    public func takeOut(_ box: HeldBox, for answer: Int?, of form: PageForm) async throws -> Bool { false }
    public func words() async throws -> [String]? { nil }
    public func listens() async throws {}
    public var isWaiting: Bool { false }
}

/// A form's submit button, and what pressing it sends.
public struct SubmitButton: Sendable, Equatable {
    /// The browser's handle for the button.
    public var handle: String
    /// What it sends the form by: its own `formmethod`, or else the form's method.
    public var method: FormMethod
    /// What it adds to what the form holds, by name and value; both empty when it has no name.
    public var name: String
    public var value: String
    /// Where it sends the form: its own `formaction`, or else the form's address.
    public var address: String

    public init(handle: String, method: FormMethod, name: String = "", value: String = "", address: String = "") {
        self.handle = handle
        self.method = method
        self.name = name
        self.value = value
        self.address = address
    }

    /// Whether the site gets the same from both, so it doesn't matter which is pressed.
    func sendsTheSame(as other: SubmitButton) -> Bool {
        (method, name, value, address) == (other.method, other.name, other.value, other.address)
    }
}

/// A form, how it's sent, and its controls, in order.
public struct PageForm: Sendable, Equatable {
    /// The browser's handle for the form.
    public var handle: String
    /// The form's own method.
    public var method: FormMethod
    /// The form's own address, whole: where it's sent unless a button says otherwise.
    public var address: String
    /// Its submit buttons, in order.
    public var buttons: [SubmitButton]
    public var controls: [FormControl]
    /// What it has set as it's read, in order: every control but a hidden input.
    public var set: [AlreadySet]

    public init(handle: String, method: FormMethod, address: String, buttons: [SubmitButton], controls: [FormControl], set: [AlreadySet] = []) {
        self.handle = handle
        self.method = method
        self.address = address
        self.buttons = buttons
        self.controls = controls
        self.set = set
    }

    /// What it sends as itself, by no button.
    private var itself: SubmitButton { SubmitButton(handle: handle, method: method, address: address) }

    /// Whether sending it, by any of its buttons or as itself when it has none, could make the
    /// commitment posted to `address`: that address exactly, its query with it, by a method that can
    /// commit to anything. One that states no method might, by a script, so it still counts:
    /// leaving it out could make another form look like the only one.
    public func couldCommit(to address: String) -> Bool {
        (buttons.isEmpty ? [itself] : buttons).contains { ($0.method == .post || $0.method == .unstated) && $0.address == address }
    }

    /// The buttons that post it.
    var posting: [SubmitButton] { buttons.filter { $0.method == .post } }

    /// The button the filler presses: the first that posts the form, when every one that does
    /// sends the same. "Confirm" and "Cancel booking" in one form don't, and which of them makes
    /// the commitment is the site's to know: the page says it only in words.
    public var pressed: SubmitButton? {
        posting.first.flatMap { first in posting.allSatisfy(first.sendsTheSame) ? first : nil }
    }

    /// What the filler's submit sends, by that button or, with no button at all, as itself; nil
    /// when it isn't certain to be posted. By GET the person's details would go into an address,
    /// and nothing would be committed.
    public var sent: SubmitButton? { pressed ?? (buttons.isEmpty && method == .post ? itself : nil) }
}

public struct ReadBack: Sendable, Equatable {
    public var value: Sensitive
    public var valid: Bool

    public init(value: Sensitive, valid: Bool) {
        self.value = value
        self.valid = valid
    }
}

/// The page the endpoint answered a submit with.
public struct EndpointAnswer: Sendable, Equatable {
    /// Its HTTP status.
    public var status: Int
    /// Its origin and path. Never its query, which a form sent by GET would fill with values.
    public var url: String

    public init(status: Int, url: String) {
        self.status = status
        self.url = url
    }
}

/// What the filler's local-frame step saw: frames of the filled form, taken in memory only
/// and never sent anywhere.
public struct LocalFrames: Sendable, Equatable {
    /// SHA-256 of each frame taken, in order.
    public var hashes: [String]
    /// The filled fields whose values text recognition looked for.
    public var sought: [AutofillField]
    /// Those it found.
    public var seen: [AutofillField]

    public init(hashes: [String], sought: [AutofillField], seen: [AutofillField]) {
        self.hashes = hashes
        self.sought = sought
        self.seen = seen
    }
}

/// An origin, as a page's `location.origin` gives it: `scheme://host`, with the port only
/// when it isn't the scheme's default.
public enum Origin {
    public static func of(_ url: String) -> String? {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
              let host = parts.percentEncodedHost?.lowercased(), !host.isEmpty else { return nil }
        let defaults = ["http": 80, "https": 443]
        guard let port = parts.port, port != defaults[scheme] else { return "\(scheme)://\(host)" }
        return "\(scheme)://\(host):\(port)"
    }
}

@MainActor
public final class Filler {
    public enum Outcome: Sendable, Equatable {
        /// The form was filled, checked and submitted, and the endpoint answered.
        case submitted(EndpointAnswer)
        /// The filler stopped short of submitting, and why. Nothing was submitted.
        case refused(Refusal)
    }

    /// Why the filler wouldn't go on. Tokens and counts only, never a value.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        /// The fields of an `outsideFulfilment` refusal, read back from its own words as a
        /// handoff log records them (milestone 8, A3's J1 amendment), or nil for any other
        /// reason: its words, then tokens joined as `description` joins them, every one a field.
        public static func outsideFulfilment(reading reason: String) -> [AutofillField]? {
            let prefix = Self.outsideFulfilment([]).description
            guard reason.hasPrefix(prefix) else { return nil }
            let fields = reason.dropFirst(prefix.count).components(separatedBy: ", ").map { AutofillField(rawValue: $0) }
            return fields.allSatisfy { $0 != nil } ? fields.compactMap { $0 } : nil
        }

        /// No top-level page is at the endpoint's origin.
        case noPage
        /// More than one is: which to fill is a guess, so the filler doesn't.
        case pages(Int)
        /// The page's own origin isn't the endpoint's: it has moved since it was listed.
        case pageMoved(origin: String)
        /// No form on the page could make the commitment: none is sent where it's posted by a
        /// method that can commit to anything (`PageForm.couldCommit`).
        case noForm
        /// More than one could.
        case forms(Int)
        /// The one that could isn't certain to be posted there (`PageForm.sent`): it states no
        /// method, and no button of its does.
        case notPosted
        /// This many buttons post it, and what they send differs (`PageForm.pressed`).
        case buttons(Int)
        /// Required controls the plan would leave empty: each one's token (or type) and why.
        case cannotSubmit([String])
        /// The same where only the person's details are wanting: every one of them asks for a field
        /// the commitment needs and the profile doesn't have. With those added, it could be submitted.
        case lacking([AutofillField])
        /// The form names fields, but none the profile can answer, and none is required.
        case nothingToFill
        /// The release wasn't approved: the authorizer's words, and why in the person's terms.
        case notAuthorized(String, stop: StopReason = .declined)
        /// Planned controls the released values can't fill as they are, and why.
        case cannotFill([String])
        /// Values that didn't hold once filled, or that the control won't accept.
        case didNotHold([AutofillField])
        /// The form's own validation fails once it's filled.
        case invalid
        /// The page has changed how the form is sent since it was read: by what method, where to,
        /// or with what button's name and value. It was filled, and not sent.
        case sendingChanged
        /// This many controls are already set, with no words a person could know them by
        /// (`AlreadySet.line`): what can't be shown isn't sent.
        case setUnnamed(Int)
        /// This many boxes already hold a detail of the person's that Threshold doesn't fill over.
        case setDetails(Int)
        /// What the form has set isn't what it had: since the page was judged, or, `approved`, since
        /// the person approved it. It wasn't sent.
        case setChanged(approved: Bool)
        /// The site wants more agreed to than the approval sheet can show whole.
        case agreementTooLong
        /// What the site wants agreed to doesn't say what the person agreed to any more, or its box doesn't stay ticked. Nothing
        /// of theirs was put in the page.
        case agreementChanged
        /// The field check (milestone 5, item 6), before anything is asked: the form asks for a
        /// password, which no commitment needs.
        case password
        /// Required controls ask for fields beyond what the commitment needs (an order's
        /// delivery and payment, a booking's name and contact, a message's nothing): their tokens.
        case outsideFulfilment([AutofillField])
        /// Controls the filler would fill that the page doesn't show: their tokens.
        case notShown([AutofillField])
        /// The endpoint's commitment, held after the approval, isn't the one approved
        /// (2026-12-08): the endpoint's. Nothing was filled.
        case commitmentChanged(Commitment)

        /// Why the task stopped, in the person's terms (milestone 6): the cart's change, the
        /// release's own reason, details the profile lacks, or else a form Threshold won't fill.
        public var stop: StopReason {
            switch self {
            case .notAuthorized(_, let stop): stop
            case .commitmentChanged, .setChanged(approved: true), .agreementChanged: .commitmentChanged
            case .lacking: .detailMissing
            case .agreementTooLong: .agreementTooLong
            default: .formRefused
            }
        }

        public var description: String {
            switch self {
            case .noPage: "no top-level page is at the endpoint's origin"
            case .pages(let count): "\(count) top-level pages are at the endpoint's origin"
            case .pageMoved(let origin): "the page is now at \(origin)"
            case .noForm: "no form on the page could make the commitment"
            case .forms(let count): "\(count) forms on the page could make the commitment"
            case .notPosted: "the page doesn't say that its form is posted"
            case .buttons(let count): "\(count) buttons post the form, and they don't send the same"
            case .cannotSubmit(let blocking): "required controls would be left empty: \(blocking.joined(separator: ", "))"
            case .lacking(let fields): "required controls ask for what the profile doesn't have: \(fields.map(\.rawValue).joined(separator: ", "))"
            case .nothingToFill: "the form asks for nothing the profile can answer"
            case .notAuthorized(let why, _): "the release wasn't approved: \(why)"
            case .cannotFill(let why): "the released values can't fill: \(why.joined(separator: ", "))"
            case .didNotHold(let fields): "values didn't hold once filled: \(fields.map(\.rawValue).joined(separator: ", "))"
            case .invalid: "the form's own validation fails once it's filled"
            case .sendingChanged: "the page changed how its form is sent"
            case .setUnnamed(let count): "\(count) of the form's controls \(count == 1 ? "is" : "are") already set, with no words to show the person"
            case .setDetails(let count): "\(count) of the form's boxes already \(count == 1 ? "holds" : "hold") a detail of the person's that isn't filled over"
            case .setChanged: "the page changed what its form has set"
            case .agreementTooLong: "the site wants more agreed to than the approval sheet can show whole"
            case .agreementChanged: "the page changed what it wants agreed to"
            case .password: "the form asks for a password"
            case .outsideFulfilment(let fields): "required controls ask for more than the commitment needs: \(fields.map(\.rawValue).joined(separator: ", "))"
            case .notShown(let fields): "controls to fill aren't shown on the page: \(fields.map(\.rawValue).joined(separator: ", "))"
            case .commitmentChanged(let held): Self.changed(held)
            }
        }

        /// The endpoint holds `held` instead (milestone 7, B4), in words of no kind (milestone 9,
        /// A5): "the site's record isn't the one approved: it holds …", nothing when it holds no
        /// fact the person chose or entered (an empty cart, its total alone).
        static func changed(_ held: Commitment) -> String {
            let holding = held.facts.allSatisfy { $0.origin == .site } ? "nothing" : held.description
            return "the site's record isn't the one approved: it holds \(holding)"
        }
    }

    /// The origin that sent the threshold signal, such as `http://shop.threshold.test`.
    public let endpoint: String
    /// Where the commitment is posted, as the signal says: a path on the endpoint, made whole. The
    /// form sent there makes it, and no other on the page.
    let address: String
    /// The commitment at the threshold signal, which the ask shows the person (2026-12-08). Nil
    /// only for the stub's checks, which ask no phone.
    public let commitment: Commitment?
    /// What the person decided that the site's page has no place for (the person's review,
    /// 2026-12-18): the ask shows each with the commitment, and the release signs them.
    public let notHeld: [DecidedFact]
    /// The places of the commitment's chosen facts nobody decided (milestone 9, C3): the ask marks
    /// each, and the release signs them.
    public let undecided: [Int]
    /// The places a note of the person's decided, marked as theirs and signed in the same way (B2).
    public let noted: [Int]
    /// What the ask shows beside the commitment, signed by its digest (`SheetLines`).
    public let beside: SheetLines?
    /// Whether a box the site wants ticked is put on the ask, for the person to agree to. Off: such a form can't be sent.
    public let agrees: Bool
    /// What the last page's form already had set when it was judged (`alreadySet(_:…)`): lines of
    /// the page after the commitment's own, which the ask shows and the release signs.
    public let alreadySet: [Fact]
    private let authorizer: any Authorizer
    private let log: HandoffLog
    private let answerTimeout: Duration
    private let now: () -> Date
    private let localFrame: (@MainActor ([AutofillField]) async throws -> LocalFrames)?
    private let hold: (@MainActor () async throws -> Commitment)?
    /// The release, once one is approved.
    private var release: Release?

    /// What the site's page may be filled with: the fields its spec asks for, by group
    /// (`FieldCheck.fulfilment(asked:)`); empty where the person approves the act alone.
    private let fulfilment: Set<AutofillField>

    /// `hold`, if given, runs once, right after the approval and before anything is filled: the
    /// endpoint's commitment as it is now (for an order, its cart), read where the room can't
    /// reach, which the endpoint then keeps from changing until the act (2026-12-08). It's
    /// logged as the `held` stage, and unless it's the commitment approved the filler refuses,
    /// filling nothing.
    /// `localFrame`, if given, runs once the form is filled and checked, before the submit,
    /// with the fields filled. What it returns is logged as the `frame` stage. The submit
    /// goes ahead whatever it saw: judging that is the caller's.
    public init(
        endpoint: String,
        postsTo path: String,
        commitment: Commitment? = nil,
        fulfilment: Set<AutofillField>,
        notHeld: [DecidedFact] = [],
        undecided: [Int] = [],
        noted: [Int] = [],
        beside: SheetLines? = nil,
        agrees: Bool = false,
        alreadySet: [Fact] = [],
        authorizer: any Authorizer,
        log: HandoffLog,
        answerTimeout: Duration = .seconds(30),
        now: @escaping () -> Date = Date.init,
        hold: (@MainActor () async throws -> Commitment)? = nil,
        localFrame: (@MainActor ([AutofillField]) async throws -> LocalFrames)? = nil
    ) {
        self.endpoint = endpoint
        address = endpoint + path
        self.commitment = commitment
        self.fulfilment = fulfilment
        self.notHeld = notHeld
        self.undecided = undecided
        self.noted = noted
        self.beside = beside
        self.agrees = agrees
        self.alreadySet = alreadySet
        self.authorizer = authorizer
        self.log = log
        self.answerTimeout = answerTimeout
        self.now = now
        self.hold = hold
        self.localFrame = localFrame
    }

    /// Fills the endpoint's form and submits it, or refuses. It throws when the browser
    /// fails or the task is cancelled. However it ends, the release is cleared, and the log's
    /// last line says how it ended.
    public func run(_ browser: any FillerBrowser) async throws -> Outcome {
        do {
            let outcome = try await findAndFill(browser)
            var end = entry(.end)
            switch outcome {
            case .submitted: end.outcome = "submitted"
            case .refused(let refusal):
                end.outcome = "refused"
                end.reason = refusal.description
            }
            end.release = releaseState
            log.append(end)
            return outcome
        } catch {
            var end = entry(.end)
            end.outcome = "failed"
            end.reason = error is CancellationError ? "cancelled" : String(describing: error)
            end.release = releaseState
            log.append(end)
            throw error
        }
    }

    private var releaseState: String {
        guard let release else { return "never released" }
        return release.isCleared ? "cleared" : "not cleared"
    }

    // MARK: - The steps

    /// 1. The one top-level page at the endpoint's origin.
    private func findAndFill(_ browser: any FillerBrowser) async throws -> Outcome {
        let pages = try await browser.pages()
        let here = pages.filter { Origin.of($0.url) == endpoint }
        var found = entry(.page)
        found.endpoint = endpoint
        found.pages = pages.count
        found.pagesAtEndpoint = here.count
        log.append(found)
        guard here.count == 1, let target = here.first else { return .refused(here.isEmpty ? .noPage : .pages(here.count)) }

        let page = try await browser.open(target)
        do {
            let outcome = try await fill(page)
            await page.close()
            return outcome
        } catch {
            await page.close()
            throw error
        }
    }

    /// What a handoff would do up to the ask, asking for nothing, filling nothing and logging
    /// nothing: why it would refuse, or nil where it would ask (`local frames --field-check`).
    public func precheck(_ browser: any FillerBrowser) async throws -> Refusal? {
        let here = try await browser.pages().filter { Origin.of($0.url) == endpoint }
        guard here.count == 1, let target = here.first else { return here.isEmpty ? .noPage : .pages(here.count) }
        let page = try await browser.open(target)
        do {
            let origin = try await page.origin()
            let forms = try await page.forms()
            await page.close()
            guard origin == endpoint else { return .pageMoved(origin: origin) }
            guard let choices = authorizer.choices else { return .notAuthorized(String(describing: AuthorizationError.unchosen)) }
            return Self.refusal(forms, address: address, choices: choices, fulfilment: fulfilment, agreeing: agrees)
        } catch {
            await page.close()
            throw error
        }
    }

    /// What the form that makes the commitment already has set and a handoff wouldn't fill over, where it's a
    /// line of the last page (milestone 9, m9-already-set.md): read once the page is judged fit to go
    /// on, for the rule, and again by the handoff. Empty where a handoff would refuse the page. `clearing` is given the
    /// form first, and may change what the site has set there: what's said is what then stands.
    public static func alreadySet(_ browser: any FillerBrowser, endpoint: String, postsTo path: String, commitment: Commitment?, answerable: Set<AutofillField>,
                                  fulfilment: Set<AutofillField>, clearing: (@MainActor (any FillerPage, PageForm) async throws -> Void)? = nil) async throws -> [AlreadySet] {
        let here = try await browser.pages().filter { Origin.of($0.url) == endpoint }
        guard here.count == 1, let target = here.first else { return [] }
        let page = try await browser.open(target)
        do {
            let origin = try await page.origin()
            var committing = try await page.forms().filter { $0.couldCommit(to: endpoint + path) }
            if let clearing, origin == endpoint, committing.count == 1 {
                try await clearing(page, committing[0])
                committing = try await page.forms().filter { $0.couldCommit(to: endpoint + path) }
            }
            await page.close()
            guard origin == endpoint, committing.count == 1, let form = committing.first else { return [] }
            return form.left(by: FieldPlan(controls: form.controls, answerable: answerable, fulfilment: fulfilment), content: contentControls(form, for: commitment).map(\.control))
                .filter { $0.line != nil }
        } catch {
            await page.close()
            throw error
        }
    }

    /// Why a handoff would refuse a page's `forms` before anything is asked of the phone, or nil
    /// where it would ask: the one form sent to the commitment's `address`, its plan for the fields
    /// each profile the person may choose could release (`choices`) and the commitment may be filled
    /// with (`fulfilment`), and the checks on those plans. It reads the forms' controls, never a value. The handoff's
    /// read before the ask calls it, and the fill makes the same checks by the same parts on
    /// the form it plans (milestone 9, B4: a rejudge calls it with a frame's forms as the kit
    /// serves them).
    public nonisolated static func refusal(_ forms: [PageForm], address: String, choices: ReleaseChoices, fulfilment: Set<AutofillField>, agreeing: Bool = false) -> Refusal? {
        let committing = forms.filter { $0.couldCommit(to: address) }
        guard committing.count == 1, let form = committing.first else { return committing.isEmpty ? .noForm : .forms(committing.count) }
        guard case .failure(let refusal) = FormOffer.make(form, choices: choices, address: address, fulfilment: fulfilment, agreeing: agreeing) else { return nil }
        return refusal
    }

    /// The same for one profile that answers `answerable`, with no other to change to.
    public nonisolated static func refusal(_ forms: [PageForm], address: String, answerable: Set<AutofillField>, fulfilment: Set<AutofillField>) -> Refusal? {
        refusal(forms, address: address, choices: ReleaseChoices(ReleaseChoice(profile: SyntheticProfile.id, label: SyntheticProfile.label, held: answerable)),
                fulfilment: fulfilment)
    }

    /// The checks on the form and its plan before anything is asked: the field check, then
    /// whether it's certain to be posted there, and by which button, then whether it can be submitted,
    /// then whether there's anything to fill, unless the commitment may be filled with nothing, then
    /// whether the person can be shown everything else it would send.
    nonisolated static func check(_ form: PageForm, _ plan: FieldPlan, address: String, fulfilment: Set<AutofillField>, content: [FormControl] = []) -> Refusal? {
        if let refusal = FieldCheck.refusal(form.controls, plan: plan) { return refusal }
        guard let sent = form.sent else { return form.posting.isEmpty ? .notPosted : .buttons(form.posting.count) }
        // Its button may post it elsewhere, while what's sent to the commitment's address states no method.
        guard sent.address == address else { return .notPosted }
        guard !plan.asksTooMuch else { return .agreementTooLong }
        guard plan.canSubmit else { return plan.lacking.map(Refusal.lacking) ?? .cannotSubmit(plan.blocking.map(Self.describe)) }
        guard !plan.entries.isEmpty || fulfilment.isEmpty else { return .nothingToFill }
        let left = form.left(by: plan, content: content), details = left.filter { $0.state == .detail }.count
        if details > 0 { return .setDetails(details) }
        let unnamed = left.filter { $0.line == nil }.count
        return unnamed > 0 ? .setUnnamed(unnamed) : nil
    }

    /// 2–3. The form, its plan, and the release.
    private func fill(_ page: any FillerPage) async throws -> Outcome {
        let origin = try await page.origin()
        guard origin == endpoint else { return .refused(.pageMoved(origin: origin)) }
        let forms = try await page.forms()
        let committing = forms.filter { $0.couldCommit(to: address) }
        guard committing.count == 1, let form = committing.first else {
            var noted = entry(.form)
            noted.forms = forms.count
            log.append(noted)
            return .refused(committing.isEmpty ? .noForm : .forms(committing.count))
        }

        guard let choices = authorizer.choices else { return .refused(.notAuthorized(String(describing: AuthorizationError.unchosen))) }
        let content = contentControls(form)
        // What's asked for, and what each profile the person may choose would release. What the form has
        // set is what the rule read, or the person would be shown a page nobody judged.
        let offer = FormOffer.make(form, choices: choices, address: address, fulfilment: fulfilment, content: content.map(\.control), alreadySet: alreadySet, agreeing: agrees)
        let plan = (try? offer.get().plan) ?? FieldPlan(controls: form.controls, answerable: choices.asked, fulfilment: fulfilment, agreeing: agrees)
        var planned = entry(.form)
        planned.forms = forms.count
        planned.controls = notes(form, plan, filled: false, content: content)
        planned.fields = plan.fields
        planned.unanswered = plan.unanswered
        log.append(planned)
        // The field check, before anything is asked or released: the checks `refusal` makes.
        let whose: FormOffer
        switch offer {
        case .failure(let refusal): return .refused(refusal)
        case .success(let made): whose = made
        }

        var beside = beside ?? SheetLines()
        beside.agreements = plan.agreements.compactMap(\.agreement).map(SheetLines.Agreement.init)
        do {
            return try await authorizer.withRelease(plan.request(endpoint: endpoint, commitment: Self.making(commitment, content.map(\.kind))?.adding(alreadySet), approvalOnly: fulfilment.isEmpty,
                                                                 notHeld: notHeld, undecided: undecided, noted: noted, whose: whose.rows, beside: beside)) { release in
                self.release = release
                var approved = entry(.authorization)
                approved.fields = release.authorization.fields
                approved.method = release.authorization.method
                approved.profile = release.authorization.profile
                approved.fromDefault = release.authorization.fromDefault
                approved.pick = release.authorization.pick
                approved.commitment = release.authorization.commitment
                approved.approvedAt = release.authorization.approvedAt
                approved.proof = release.authorization.proof
                approved.content = release.authorization.content
                log.append(approved)
                if let refusal = try await held(release) { return .refused(refusal) }
                // The form is filled by the plan of the profile the release came from, which its
                // checked record names.
                guard let own = whose.plans[release.authorization.profile] else {
                    return .refused(.notAuthorized(String(describing: AuthorizationError.profileRefused), stop: .releaseCheckFailed))
                }
                return try await fillAndSubmit(page, form, own, release, content: content)
            }
        } catch let error where release == nil && !(error is CancellationError) {
            // The authorizer said no; nothing was released.
            return .refused(.notAuthorized(String(describing: error), stop: (error as? AuthorizationError)?.stop ?? .handoffFailed))
        }
    }

    /// 3½. The endpoint's commitment, held, against the one the person approved: why not to go
    /// on, or nil. Without `hold` (the stub's checks), nothing is held.
    private func held(_ release: Release) async throws -> Refusal? {
        guard let hold else { return nil }
        // The site's record, with what the page's form has set, as the person approved them.
        let endpoint = try await hold().adding(alreadySet)
        var held = entry(.held)
        held.commitment = endpoint
        log.append(held)
        guard let approved = release.authorization.commitment, approved.mismatch(endpoint) == nil else { return .commitmentChanged(endpoint) }
        return nil
    }

    /// 4–6. Fill, read back, the local frame, submit.
    private func fillAndSubmit(_ page: any FillerPage, _ form: PageForm, _ plan: FieldPlan, _ release: Release,
                               content: [(kind: ReleaseContentKind, control: FormControl)] = []) async throws -> Outcome {
        let fills: [Fill]
        do {
            fills = try plan.fills(from: release)
        } catch {
            return .refused(.cannotFill(error.refusals.map { "\($0.control.autocomplete ?? $0.control.type): \($0.reason)" }))
        }
        let pieces = content.compactMap { asked in release.content(asked.kind).map { (piece: $0, control: asked.control) } }
        guard pieces.count == content.count else {
            return .refused(.cannotFill(content.filter { release.content($0.kind) == nil }.map { "\($0.control.type): the release held no \($0.kind.rawValue)" }))
        }

        let started = ContinuousClock.now
        // What they agreed to first: where its sentence has changed since, nothing of theirs is put in the page.
        for control in plan.agreements {
            guard try await page.agree(to: control) else { return .refused(.agreementChanged) }
        }
        for fill in fills {
            try await page.fill(fill)
        }
        // The person's own content (C5), into its controls, in Threshold's room only.
        for (piece, control) in pieces {
            try await page.put(piece, into: control)
        }
        var filled = entry(.filled)
        filled.controls = notes(form, plan, filled: true, content: content)
        filled.milliseconds = started.duration(to: .now).wholeMilliseconds
        log.append(filled)

        var didNotHold: [AutofillField] = []
        for fill in fills {
            let back = try await page.readBack(fill.control)
            if !back.valid || back.value != fill.expected { didNotHold.append(fill.field) }
        }
        guard didNotHold.isEmpty else { return .refused(.didNotHold(didNotHold)) }
        guard try await page.isValid(form) else { return .refused(.invalid) }
        var checked = entry(.checked)
        checked.fields = fills.map(\.field)
        log.append(checked)

        if let localFrame {
            let framing = ContinuousClock.now
            let frames = try await localFrame(fills.map(\.field))
            var framed = entry(.frame)
            framed.milliseconds = framing.duration(to: .now).wholeMilliseconds
            framed.frames = frames.hashes
            framed.fields = frames.sought
            framed.seen = frames.seen
            log.append(framed)
        }

        // How it's sent, read once more: the page may have changed it since the person approved.
        let now = try await page.again(form)
        guard let before = form.sent, now.sent?.sendsTheSame(as: before) == true else { return .refused(.sendingChanged) }
        // And what it sends beside what was filled.
        let filledOver = content.map(\.control)
        guard now.left(by: plan, content: filledOver) == form.left(by: plan, content: filledOver) else { return .refused(.setChanged(approved: true)) }

        log.append(entry(.submitted))
        let submitted = ContinuousClock.now
        let answer = try await page.submit(now, timeout: answerTimeout)
        var answered = entry(.answer)
        answered.status = answer.status
        answered.url = answer.url
        answered.milliseconds = submitted.duration(to: .now).wholeMilliseconds
        log.append(answered)
        return .submitted(answer)
    }

    // MARK: - Pieces

    private func entry(_ stage: HandoffLog.Entry.Stage) -> HandoffLog.Entry {
        HandoffLog.Entry(stage: stage, time: now())
    }

    /// The commitment the phone is asked to approve: what it makes (C5) only what the form has a
    /// control for, so what's signed is exactly what's made and put in (milestone 9, A1).
    static func making(_ commitment: Commitment?, _ kinds: [ReleaseContentKind]) -> Commitment? {
        guard var asked = commitment else { return nil }
        asked.made.removeAll { !kinds.contains($0.made) }
        return asked
    }

    /// The person's own content the commitment has the phone make (C5; `Commitment.made` since
    /// milestone 9, A1), and the form's control for each: its one shown note box for the note,
    /// its one shown file control for the summary. None for a commitment that makes none.
    func contentControls(_ form: PageForm) -> [(kind: ReleaseContentKind, control: FormControl)] { Self.contentControls(form, for: commitment) }

    static func contentControls(_ form: PageForm, for commitment: Commitment?) -> [(kind: ReleaseContentKind, control: FormControl)] {
        let kinds = commitment?.made.map(\.made) ?? []
        guard !kinds.isEmpty else { return [] }
        let boxes = form.controls.filter { $0.type == "textarea" && $0.isShown }
        let files = form.controls.filter { $0.type == "file" && $0.isShown }
        var found: [(kind: ReleaseContentKind, control: FormControl)] = []
        if kinds.contains(.note), boxes.count == 1 { found.append((.note, boxes[0])) }
        if kinds.contains(.summary), files.count == 1 { found.append((.summary, files[0])) }
        return found
    }

    /// Each control of the form, by its token: planned (or filled), or left empty and why.
    private func notes(_ form: PageForm, _ plan: FieldPlan, filled: Bool,
                       content: [(kind: ReleaseContentKind, control: FormControl)] = []) -> [HandoffLog.ControlNote] {
        form.controls.map { control in
            if let asked = content.first(where: { $0.control.id == control.id }) {
                return HandoffLog.ControlNote(token: control.autocomplete, type: control.type,
                                              result: filled ? "filled with the released \(asked.kind.rawValue)" : "planned for the released \(asked.kind.rawValue)")
            }
            if plan.entries.contains(where: { $0.control.id == control.id }) {
                return HandoffLog.ControlNote(token: control.autocomplete, type: control.type, result: filled ? "filled" : "planned")
            }
            if plan.agreements.contains(where: { $0.id == control.id }) {
                return HandoffLog.ControlNote(token: control.autocomplete, type: control.type, result: filled ? "ticked, as the person agreed" : "for the person to agree to")
            }
            if form.set.contains(where: { $0.control == control.id }) {
                return HandoffLog.ControlNote(token: control.autocomplete, type: control.type, result: "already set by the site")
            }
            let why = plan.skipped.first { $0.control.id == control.id }.map { Self.describe($0.reason) }
            return HandoffLog.ControlNote(token: control.autocomplete, type: control.type, result: "left empty", why: why)
        }
    }

    private nonisolated static func describe(_ skip: FieldPlan.Skip) -> String {
        "\(skip.control.autocomplete ?? skip.control.type): \(describe(skip.reason))"
    }

    private nonisolated static func describe(_ reason: FieldPlan.SkipReason) -> String {
        switch reason {
        case .hidden: "hidden"
        case .notAField(.absent): "no token"
        case .notAField(let why): "not a field (\(why))"
        case .off: "autocomplete off"
        case .on: "autocomplete on"
        case .holdsNoValue(let type): "a \(type) holds no value to fill"
        case .noProfileValue(let field): "the profile has no \(field.rawValue)"
        case .outsideFulfilment: "not what the commitment needs"
        }
    }
}

extension Fill {
    /// The value the control should hold once filled.
    var expected: Sensitive {
        switch action {
        case .type(let text): text
        case .select(let value): value
        }
    }
}

extension Duration {
    var wholeMilliseconds: Int {
        Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
