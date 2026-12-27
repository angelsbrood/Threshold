import Fields
import Household
import LocalAuthentication
import Link
import os
import SwiftUI
import Wording

/// One ask's review, from Face ID to the answer (work item 6, rebuilt in milestone 6; its words
/// fixed and kind-free since milestone 9, C2). "Approve with Face ID" is one tap and one Face ID:
/// it reads the vault's values with that context, in memory, and signs and sends them (the
/// person, 2026-12-09, after the first sitting). "Show Details with Face ID" shows the values
/// first; "Approve" then signs them with that same `LAContext` within `ReleaseWindow.reuse` of
/// it, and later, or if the context no longer signs, Face ID asks once more, for the sending
/// alone. "Don't Approve" answers no, and reads and signs nothing. Whose details go is chosen here
/// too, before any Face ID (`whose`; the person, 2026-12-24).
///
/// The review outlives its ask: when the ask goes (sent, not sent, withdrawn by the Mac, or
/// past its expiry), the sheet says how it ended until it's closed (`PhoneLink.close`).
@MainActor
@Observable
final class ReleaseReview: Identifiable {
    enum Stage: Equatable {
        /// Nothing is read yet.
        case waiting
        /// Face ID is asking.
        case checking
        /// Face ID matched: the values, shown before they go.
        case reviewing([LinkWire.ReleasedValue])
        case sending
        /// Face ID or the link failed, in the person's words; the ask is still open.
        case failed(String)
        case ended(Ending)
    }

    enum Ending: Equatable {
        case sent
        case notSent
        /// The Mac closed the ask: its task ended or was cancelled.
        case withdrawn
        /// Past the ask's expiry.
        case expired
    }

    nonisolated let id: UUID
    let ask: LinkWire.AuthorizationAsk
    private(set) var stage: Stage = .waiting

    var isEnded: Bool {
        if case .ended = stage { true } else { false }
    }

    /// Sent or not sent: the sheet says so for a moment and closes itself, with no button to
    /// press. Withdrawn and expired wait for Done.
    var closesItself: Bool {
        stage == .ended(.sent) || stage == .ended(.notSent)
    }

    /// Whether Send asks for Face ID: until the details are shown, and again once their Face
    /// ID's `ReleaseWindow` has ended. The button's words follow it.
    private(set) var sendAsksFaceID = true

    /// The link owns the review.
    @ObservationIgnored private unowned let link: PhoneLink
    /// The context Face ID evaluated, which the values were read with and the release is
    /// signed with, and when. Invalidated when the review ends.
    @ObservationIgnored private var context: LAContext?
    /// When Face ID last matched for this review, which Send reuses until `ReleaseWindow.end`.
    @ObservationIgnored private var evaluatedAt: Date?
    /// Turns `sendAsksFaceID` back on at the window's end.
    @ObservationIgnored private var windowEnds: Task<Void, Never>?
    /// The context Face ID is evaluating, so ending the review stops the prompt.
    @ObservationIgnored private var pending: LAContext?
    /// How many times Face ID has asked for this review, for auth-sim's checks.
    @ObservationIgnored private(set) var prompts = 0
    /// The reason Face ID last gave for this review, for auth-sim's checks.
    @ObservationIgnored private(set) var asked: String?
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "release")

    init(ask: LinkWire.AuthorizationAsk, link: PhoneLink) {
        id = ask.request
        self.ask = ask
        self.link = link
        whose = ask.profile
        // The sheet's words are started as the review opens, so they're usually written by the
        // time the sheet shows; until then it shows the fallback's lines (C1).
        let wording = link.wording, key = wordingKey, request = wordingRequest
        Task { await wording.write(key, request) }
    }

    /// The sheet's words (milestone 9, C1 and C2): a title and lines from the commitment's facts;
    /// nil for the moment they're being written.
    var words: Wording? { link.wording.words(wordingKey, wordingRequest) }
    private var wordingKey: PhoneWording.Key { PhoneWording.Key(id: id, moment: .approve) }
    /// What the written lines are asked for, and what the Simulator's checks hold them to.
    var wordingRequest: WordingRequest {
        let facts = ask.commitment.facts, marked = undecided + noted
        return PhoneWording.request(.approve, site: site, action: ask.commitment.action, facts: facts.indices.filter { !marked.contains($0) }.map { facts[$0] },
                                    beside: facts.indices.filter(marked.contains).map { facts[$0] })
    }

    /// The places of the commitment's chosen facts nobody decided (milestone 9, C3): each has a row
    /// of its own with the mark, so the written lines leave it out.
    var undecided: [Int] { ask.undecided ?? [] }

    /// What a note of the person's decided (B2 and C3): each a row of its own too, marked as from
    /// their note.
    var noted: [Int] { ask.noted ?? [] }

    /// The site's address: the endpoint's host, without its scheme (decided 2026-12-09: a page's
    /// own title is the site's claim).
    var host: String {
        URL(string: ask.endpoint)?.host() ?? ask.endpoint
    }

    /// A sign-in (milestone 8, C3): Threshold signs in to the site in its own room, with the
    /// sign-ins compartment's entry for it, before the agent's first step.
    var isSignIn: Bool {
        AutofillField.isSignIn(ask.fields)
    }

    /// Whether the sheet's lines hold words the person entered (a message's text): hidden, as
    /// the task's words are, while Threshold isn't in front (work item 8).
    var hidesLines: Bool {
        ask.commitment.facts.contains { $0.origin == .entered && $0.value.type == .text }
    }

    /// A release that carries what this iPhone makes for the site (milestone 8, C5: the
    /// person's note and headache summary), which the sheet shows word for word before Face ID.
    var carriesContent: Bool {
        !ask.commitment.made.isEmpty
    }

    /// The note and summary as this iPhone made them for the ask; nil until they're made.
    var content: [ReleasedContent]? {
        link.contents[ask.request]
    }

    /// Whether the release can go: the sheet shows its words, what it carries is made, someone's
    /// details are chosen, who has every one the site requires, and what the site wants agreed to is agreed to.
    var ready: Bool {
        words != nil && (!carriesContent || content != nil) && terms != nil && agreesToAll
    }

    // MARK: What else the sheet shows (milestone 9, stepping in)

    /// What the site wants agreed to, by place, that the person has agreed to here: nothing beforehand.
    private(set) var agreed: Set<Int> = []

    /// Whether the person has agreed to all the site wants agreed to. The Mac ticks the site's boxes on the release alone, so
    /// nothing is signed before.
    var agreesToAll: Bool { ask.beside?.agreements.indices.allSatisfy(agreed.contains) ?? true }

    func agree(_ isAgreed: Bool, to place: Int) {
        guard canChoose else { return }
        if isAgreed { agreed.insert(place) } else { agreed.remove(place) }
    }

    // MARK: Whose details (milestone 9; the person, 2026-12-24)

    /// Whose details go, by the vault's id, or the sign-in's: the one the ask suggests until the
    /// person changes it, and nil until they choose where it suggests none.
    private(set) var whose: UUID?

    /// The profiles the person may choose among, each with what it would release; none where the ask
    /// leaves nothing to choose.
    var rows: [ReleaseRow] { link.rows(of: ask) }

    /// What would go as chosen now; nil until someone's chosen.
    var chosen: ReleaseRow? {
        guard let whose else { return nil }
        guard ask.whose != nil else { return ReleaseRow(profile: whose, fields: ask.fields, fromDefault: ask.fromDefault) }
        return rows.first { $0.profile == whose }
    }

    /// What Face ID reads and signs, by the rule the Mac checks it by (`ReleaseAsk.terms(from:)`);
    /// nil while nobody's chosen, or the one chosen lacks a detail the site requires.
    var terms: ReleaseTerms? { chosen.flatMap { ask.terms(from: $0.profile) } }

    /// Whether whose details go can still be chosen: not under Face ID, nor once they're on their way.
    var canChoose: Bool {
        switch stage {
        case .waiting, .failed, .reviewing: true
        case .checking, .sending, .ended: false
        }
    }

    /// The person chose whose details go. Any shown were another's, so they go, with the Face ID that
    /// read them: the next are read, and signed, under a Face ID of their own.
    func choose(_ profile: UUID) {
        guard canChoose, profile != whose, rows.contains(where: { $0.profile == profile }) else { return }
        whose = profile
        finish()
        stage = .waiting
    }

    /// The site as the commitment names it (dialect 5), the host otherwise.
    var site: String {
        ask.commitment.site ?? host
    }

    /// The sheet's title, once its words are there. A sign-in's says so by its fields, as the rest
    /// of its sheet does: the site names no act for it, and it's no commitment to approve. It says
    /// the address, which the person can check before a password goes there, never the name the
    /// site gives itself.
    var title: String? {
        guard let words else { return nil }
        return isSignIn ? String(localized: "Sign in to \(host)?", comment: "The sign-in sheet's title. The variable is the site's address.") : words.title
    }

    /// The name the site gives itself, for the small line under the sheet's title: none where the
    /// title names the site already, nor until there's a title.
    var nameUnderTitle: String? {
        words != nil && wordingRequest.siteApart == nil ? ask.commitment.site : nil
    }

    /// The account a sign-in signed in as, once Face ID has read it: the sheet's "Signs in as"
    /// row says it after Face ID, never before, and hides it while Threshold isn't in front.
    private(set) var signedInAs: String?

    /// Face ID, then the values, read with that context.
    func review() async {
        switch stage {
        case .waiting, .failed: break
        default: return
        }
        guard let terms else { return }
        stage = .checking
        do {
            let context = try await faceID(String(localized: "Show the details \(host) asks for",
                                                  comment: "Face ID's reason, before the details are shown. The variable is the site's address."))
            let values = try link.values(for: ask, terms, context: context)
            cover(context)
            stage = .reviewing(values)
        } catch {
            stage = Self.cancelled(error) ? .waiting : .failed(Self.describe(error))
        }
    }

    /// Sends the details. Before they're shown, it's one Face ID, which reads them in memory and
    /// signs them; once shown, it signs them with the context that read them.
    func release() async {
        guard let terms, agreesToAll else { return }
        switch stage {
        case .waiting, .failed: await sendUnseen(terms)
        case .reviewing(let values): await send(shown: values, terms)
        default: return
        }
    }

    /// One tap: Face ID, then the values, read and signed with that context, never shown.
    private func sendUnseen(_ terms: ReleaseTerms) async {
        stage = .checking
        do {
            let context = try await faceID(Self.approving(host))
            cover(context)
            stage = .sending
            let values = try link.values(for: ask, terms, context: context)
            if isSignIn, case .text(let username)? = values.first(where: { $0.field == .username })?.value { signedInAs = username }
            try await link.release(ask, terms, values: values, context: context)
            finish()
            stage = .ended(.sent)
        } catch {
            let cancelled = Self.cancelled(error)
            finish()
            stage = cancelled ? .waiting : .failed(Self.describe(error))
        }
    }

    /// Signs and sends the values shown, with the context that read them.
    private func send(shown values: [LinkWire.ReleasedValue], _ terms: ReleaseTerms) async {
        stage = .sending
        do {
            try await sign(values, terms)
            finish()
            stage = .ended(.sent)
        } catch {
            if Self.cancelled(error) {
                // The second Face ID was cancelled: nothing went, and the values stay shown.
                stage = .reviewing(values)
            } else {
                finish()
                stage = .failed(Self.describe(error))
            }
        }
    }

    private func sign(_ values: [LinkWire.ReleasedValue], _ terms: ReleaseTerms) async throws {
        if let context, let evaluatedAt {
            if ReleaseWindow.needsFreshFaceID(evaluatedAt: evaluatedAt, now: Date()) {
                log.notice("release: the review's Face ID is past its \(Int(ReleaseWindow.reuse)) seconds; asking again")
            } else {
                do {
                    try await link.release(ask, terms, values: values, context: context)
                    return
                } catch PhoneKeychainError.needsFaceID {
                    log.notice("release: the review's Face ID no longer signs; asking again")
                }
            }
            uncover()
        }
        let again = try await faceID(Self.approving(host))
        cover(again)
        try await link.release(ask, terms, values: values, context: again)
    }

    /// Face ID's reason when approving, in fixed words that name no kind of task (milestone 9, C2),
    /// and the site by its address: its name is its own claim.
    static func approving(_ host: String) -> String {
        String(localized: "Approve for \(host)", comment: "Face ID's reason, when approving what the sheet shows. The variable is the site's address.")
    }

    /// Answers no. The context goes first, so nothing more can be read or signed. If the
    /// Mac can't be told, it isn't sent either: the ask expires there.
    func decline() async {
        finish()
        stage = .sending
        await link.decline(ask, reason: "the person tapped Don't Approve")
        stage = .ended(.notSent)
    }

    /// The Mac closed the ask, or it's past its expiry: the sheet says so.
    func end(_ ending: Ending) {
        finish()
        stage = .ended(ending)
    }

    /// Ends the review's Face ID: every context is invalidated, and any prompt stops.
    func finish() {
        pending?.invalidate()
        pending = nil
        uncover()
    }

    /// Face ID matched with `context`: Send reuses it until the window ends.
    private func cover(_ context: LAContext) {
        uncover()
        let now = Date()
        self.context = context
        evaluatedAt = now
        sendAsksFaceID = false
        windowEnds = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ReleaseWindow.reuse))
            guard !Task.isCancelled else { return }
            self?.sendAsksFaceID = true
        }
    }

    /// The context goes, and Send asks for Face ID again.
    private func uncover() {
        windowEnds?.cancel()
        windowEnds = nil
        context?.invalidate()
        context = nil
        evaluatedAt = nil
        sendAsksFaceID = true
    }

    private func faceID(_ reason: String) async throws -> LAContext {
        let context = LAContext()
        // Face ID only: no passcode in the prompt.
        context.localizedFallbackTitle = ""
        pending = context
        prompts += 1
        asked = reason
        defer { if pending === context { pending = nil } }
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        return context
    }

    private static func cancelled(_ error: any Error) -> Bool {
        guard let error = error as? LAError else { return false }
        return [.userCancel, .systemCancel, .appCancel].contains(error.code)
    }

    /// What went wrong, in the person's words. The approval wasn't sent in any of these.
    private static func describe(_ error: any Error) -> String {
        if let error = error as? LAError {
            switch error.code {
            case .authenticationFailed: return String(localized: "Face ID didn't recognize you. Try again.")
            case .biometryLockout: return String(localized: "Face ID is locked. Unlock your iPhone with its passcode, then try again.")
            case .biometryNotEnrolled: return String(localized: "Face ID isn't set up on this iPhone.")
            case .biometryNotAvailable: return String(localized: "Face ID isn't available.")
            case .passcodeNotSet: return String(localized: "This iPhone needs a passcode.")
            default: return String(localized: "Face ID didn't work (\(error.code.rawValue)). Try again.",
                                   comment: "The variable is the system's error code.")
            }
        }
        if let error = error as? PhoneDesk.DeskError, error == .notConnected {
            return String(localized: "Your Mac isn't reachable, so your approval wasn't sent.")
        }
        return String(localized: "Your approval wasn't sent. Try again.")
    }
}

/// The Mac's ask, rebuilt (milestone 6, DESIGN-Moments 4.4): the title first, then the lines
/// of what it commits to, both C1's words for the commitment's facts, whatever the site
/// (milestone 9, C2), then the details, as a sentence before Face ID and as rows after,
/// and who sees them. The buttons are pinned under
/// it all, so the act never scrolls away. Away from the Mac it says so, and reads and signs
/// nothing. While Threshold isn't in front, the task's words and the values are hidden: the
/// system keeps the app switcher's snapshot in the app's container, and it must never hold a
/// value (work item 8).
struct ReleaseSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.dynamicTypeSize) private var size
    let review: ReleaseReview

    private var actions: some View {
        ReleaseActions(review: review, reachable: reachable) { link.close(review) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ReleaseHeader(review: review, task: link.task(of: review.ask), title: review.title)
                }
                if let entered = review.ask.beside?.entered, entered.contains(where: \.source.standsFirst) { EnteredRows(lines: entered, unasked: true) }
                if let words = review.words {
                    if !words.lines.isEmpty { WordedLines(lines: words.lines, addresses: [review.host], hidden: review.hidesLines, id: "release.line") }
                    if !review.undecided.isEmpty || !review.noted.isEmpty {
                        MarkedRows(commitment: review.ask.commitment, undecided: review.undecided, noted: review.noted, hidden: review.hidesLines)
                    }
                    if case let notHeld = review.ask.notHeld(beside: link.task(of: review.ask)), !notHeld.isEmpty {
                        NotHeldRows(facts: notHeld)
                    }
                    if let entered = review.ask.beside?.entered, !entered.isEmpty { EnteredRows(lines: entered) }
                }
                if review.isSignIn {
                    SignInRows(review: review, agent: agent)
                }
                if review.carriesContent, !review.isEnded {
                    SentWithIt(review: review, agent: agent)
                }
                // An ask that suggests someone with none of the details has no fields, and rows: it isn't
                // the act's approval alone.
                if !review.isSignIn, !review.isEnded, !review.ask.fields.isEmpty || review.ask.whose != nil {
                    AskedFields(host: review.host, asked: review.ask.fields, row: review.chosen, stage: review.stage, sources: sources, agent: agent,
                                show: reachable ? { Task { await review.review() } } : nil, whose: whose)
                }
                if !review.isEnded, let agreements = review.ask.beside?.agreements, !agreements.isEmpty { AgreementRows(review: review, agreements: agreements) }
                if size.isAccessibilitySize, !review.closesItself {
                    Section { actions }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .safeAreaInset(edge: .bottom) {
                // At the accessibility sizes a pinned bar would cover most of the sheet: the
                // buttons come after the commitment and the details instead.
                if !size.isAccessibilitySize, !review.closesItself { actions.pinnedBar() }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(!review.isEnded)
        .sensoryFeedback(.success, trigger: review.stage == .ended(.sent))
        .task(id: review.id) {
            // Past its expiry the ask closes here too, as the Mac closes it.
            try? await Task.sleep(for: .seconds(max(0, review.ask.expires.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            link.drop(review.ask)
        }
        .task(id: review.stage) {
            // Sent or not, the sheet says so for a moment, then closes, and the card goes on.
            guard review.closesItself else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            link.close(review)
        }
        // No `.onDisappear` finish: the review ends when its ask goes (`PhoneLink.remove`), and
        // a sheet replacing the question's can disappear while it's presented, which would stop
        // a Face ID prompt just started (milestone 5, item 2).
    }

    private var reachable: Bool {
        link.status == .linked
    }


    private var agent: LocalizedStringResource {
        link.agent(for: review.ask.task)
    }

    /// The labels this iPhone gives the one chosen and the default. An ask that names one it doesn't
    /// hold is answered no before it's shown (`PhoneLink.refusal(of:)`), so each is here.
    private var sources: AskedFields.Sources {
        let labels = link.vault.labels
        let fallback = link.vault.state.flatMap { labels[$0.directory.defaultProfile] }
        return AskedFields.Sources(named: review.whose.flatMap { labels[$0] } ?? "", fallback: fallback ?? "")
    }

    /// Whose details may go, by this iPhone's labels, in the vault's order; nil with nothing to choose.
    private var whose: AskedFields.Whose? {
        let labels = link.vault.labels
        let options = review.rows.map { AskedFields.Whose.Option(id: $0.profile, label: labels[$0.profile] ?? "") }
        guard review.whose == nil || options.count > 1 else { return nil }
        return AskedFields.Whose(options: options, chosen: Binding { review.whose } set: { if let id = $0 { review.choose(id) } }, enabled: review.canChoose)
    }
}

/// The sheet's title, the site's address, the task's words, and how long the ask stays open; or,
/// once the review has ended, how it ended. The title is the app's own: the site's words for the act,
/// and the site (`PhoneWording.title`), or that it's a sign-in.
private struct ReleaseHeader: View {
    @Environment(\.scenePhase) private var phase
    let review: ReleaseReview
    let task: String?
    /// Nil for the moment the words are being written.
    let title: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch review.stage {
            case .ended(let ending):
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: ending == .sent ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(ending == .sent ? .green : .secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        AddressText(review.words(of: ending), addresses: [review.host])
                            .font(.title3.bold())
                        if ending == .withdrawn || ending == .expired {
                            Text(review.notDone)
                                .foregroundStyle(.secondary)
                        }
                        // The words above name the site as it names itself.
                        SiteAddress(name: nil, host: review.host)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("release.ended")
            default:
                if let title {
                    AddressText(verbatim: title, addresses: [review.host])
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("release.title")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(Text("Writing what this approves", comment: "The release sheet, read aloud, for the moment its words are being written on this iPhone."))
                }
                // A sign-in's title is the address already.
                if !review.isSignIn { SiteAddress(name: review.nameUnderTitle, host: review.host) }
                if let task {
                    Group {
                        if phase == .active {
                            Text(verbatim: "“\(task)”")
                        } else {
                            Text("Hidden")
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                Text("This stays open for \(Text(timerInterval: Date()...max(Date(), review.ask.expires), countsDown: true)).",
                     comment: "The release sheet: how long the ask stays open. The variable counts down, such as 4:59.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Where the site is, drawn by code on every ask, with fields or none (milestone 9; decided
/// 2026-12-09): the name it gives itself, which is only its claim, and its address on a line of
/// its own under it, so no name can pass for one. A sign-in's title says the address itself.
private struct SiteAddress: View {
    /// Nil when the site gives none, or the words above it say it.
    let name: String?
    let host: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name { Text(verbatim: name) }
            AddressText(host)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        // A host alone reads as an identifier, not words.
        .accessibilityLabel(name.map { Text("\($0), at \(host)", comment: "The release sheet, read aloud, under its title: the site asking. The first variable is the name the site gives itself, the second its address.") }
            ?? Text("At \(host)", comment: "The release sheet, read aloud, under its title or its ending: the site asking, which gives no name of its own there. The variable is its address."))
        .accessibilityIdentifier("release.site")
    }
}

extension ReleaseReview {
    /// Over an Approve that's off: what to do about whose details go, or what the site wants agreed to. Nil where that's settled,
    /// and where there's nobody else's to change to.
    var toApprove: LocalizedStringResource? {
        guard terms == nil else {
            return agreesToAll ? nil : LocalizedStringResource("To approve, first agree to what the site asks.",
                                                               comment: "The release sheet, over its button, which stays off until the person has turned on “I agree to this” for all the site wants agreed to.")
        }
        guard whose != nil else {
            return LocalizedStringResource("To approve, first choose where your details come from.",
                                           comment: "The release sheet, over its button, which stays off until the person has chosen whose details go.")
        }
        return LocalizedStringResource("To approve, change where your details come from.",
                                       comment: "The release sheet, over its button, which stays off while the one chosen, such as Studio, doesn't have a detail the site needs. The sheet says which above.")
    }

    /// What wasn't done, once the ask ended with no approval. This iPhone signed nothing for it, and
    /// the Mac can neither press the site's last button nor sign in without that.
    var notDone: LocalizedStringResource {
        isSignIn ? ReachedWords.notSignedIn : ReachedWords.untaken
    }

    /// `ending` in fixed words that name no kind of task (milestone 9, C2).
    func words(of ending: Ending) -> LocalizedStringResource {
        switch ending {
        // The Mac has it; the site gets it on its next page, or never (milestone 9).
        case .sent where isSignIn: LocalizedStringResource("Released to your Mac", comment: "The release sheet, a moment after approving a sign-in: the Mac signs in with it.")
        case .sent: LocalizedStringResource("Sent to \(site)", comment: "The release sheet, a moment after approving. The variable is the site's name.")
        case .notSent: ReachedWords.after(LocalizedStringResource("Not approved.", comment: "The release sheet, after Don't Approve."), notDone)
        case .withdrawn: LocalizedStringResource("Your Mac stopped this request.", comment: "The release sheet, when the Mac withdrew the ask.")
        case .expired: LocalizedStringResource("This request expired.", comment: "The release sheet, past the ask's expiry.")
        }
    }
}

/// The sheet's buttons, pinned to its bottom edge: the prominent one for the stage, and Don't
/// Send. Once the ask was withdrawn or expired, Done; sent and not sent close themselves.
private struct ReleaseActions: View {
    let review: ReleaseReview
    let reachable: Bool
    let close: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if !review.isEnded, review.ask.beside?.isAgain == true {
                Text("This was sent once already. This would send it again.",
                     comment: "Above the release sheet's button, when the same form was sent before and nobody knows whether the site took it.")
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("release.again")
            }
            if !reachable, !review.isEnded {
                Text("Your Mac isn't reachable. Your approval isn't sent until it is.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if case .failed(let why) = review.stage {
                Text(why)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("release.failure")
            } else if !review.isEnded, let first = review.toApprove {
                Text(first)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("release.whose.first")
            }
            primary
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            // The button is in reach while the site's own lines may still be below the edge: what may cost money is said here too.
            if !review.isEnded, let count = review.ask.beside?.setWithAPrice {
                Text("and ^[\(count) thing](inflect: true) the site had set",
                     comment: "Under the release sheet's approve button, going on from its words: how many things the site had ticked, chosen or filled in by itself go with the approval, where any of them names a price. Their lines stand on the sheet under Already set by the site.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("release.set")
            }
            if !review.isEnded, review.stage != .sending, review.stage != .checking {
                Button {
                    Task { await review.decline() }
                } label: {
                    Text("Don't Approve", comment: "The release sheet's button: the person says no, and what the sheet shows isn't done.")
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("release.dontSend")
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// The main button's words and symbol, in the button's own colours. A `Label` takes a Form row's
    /// instead, where the largest sizes put it, and one that can't be pressed looked as if it could.
    private func act(_ words: Text, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            // Whole at any size: a Form row cut its last word short.
            words.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var primary: some View {
        switch review.stage {
        case .waiting, .failed:
            Button {
                Task { await review.release() }
            } label: {
                act(Text("Approve with Face ID", comment: "The release sheet's button: Face ID, then what the sheet shows goes to the site."), symbol: "faceid")
            }
            .disabled(!reachable || !review.ready)
            .accessibilityIdentifier("release.send")
        case .reviewing:
            // "Approve" while the details' Face ID still covers it, "Approve with Face ID" once
            // it doesn't: the words say whether Face ID will ask.
            Button {
                Task { await review.release() }
            } label: {
                if review.sendAsksFaceID {
                    act(Text("Approve with Face ID", comment: "The release sheet's button: Face ID, then what the sheet shows goes to the site."), symbol: "faceid")
                } else {
                    act(Text("Approve", comment: "The release sheet's button once the details are shown under a Face ID that still covers sending them."), symbol: "checkmark")
                }
            }
            .disabled(!reachable || !review.ready)
            .accessibilityIdentifier("release.send")
        case .checking, .sending:
            Button {} label: {
                HStack(spacing: 8) {
                    ProgressView()
                    if review.stage == .checking {
                        Text("Checking Face ID…")
                    } else {
                        Text("Sending…")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(true)
        case .ended:
            Button(action: close) {
                Text("Done")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("release.done")
        }
    }
}

/// A sign-in's row (DESIGN-Outline, section 8.1): who it signs in as, said only after Face ID
/// has read it; the sheet's lines say what it's for, from its facts (milestone 9, C2); under
/// them, that the agent never sees the site.
private struct SignInRows: View {
    @Environment(\.scenePhase) private var phase
    let review: ReleaseReview
    let agent: LocalizedStringResource

    var body: some View {
        Section {
            LabeledContent {
                if let username = review.signedInAs {
                    if phase == .active { Text(verbatim: username) } else { Text("Hidden") }
                } else {
                    Text("After Face ID", comment: "The sign-in sheet's account row, before Face ID has read it.")
                }
            } label: {
                Text("Signs in as", comment: "The sign-in sheet: the account it signs in with.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("release.signIn.as")
        } footer: {
            Text("\(agent) never sees this site. It sees an outline of each page, with the site's words taken out.",
                 comment: "The sign-in sheet's footer. The variable is the agent, such as Claude.")
        }
    }
}

/// What goes with a visit (DESIGN-Outline, section 8.2): the note, word for word, and the
/// headache summary's lines, made on this iPhone by code from the journal and shown before Face
/// ID, hidden while Threshold isn't in front; under them, where the summary comes from and what
/// the agent never saw.
private struct SentWithIt: View {
    @Environment(\.scenePhase) private var phase
    let review: ReleaseReview
    let agent: LocalizedStringResource

    var body: some View {
        Section {
            if let content = review.content {
                ForEach(content, id: \.kind) { piece in
                    VStack(alignment: .leading, spacing: 4) {
                        title(piece.kind)
                            .font(.subheadline.weight(.semibold))
                        if phase == .active {
                            Text(verbatim: shown(piece))
                        } else {
                            Text("Hidden")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("release.content.\(piece.kind.rawValue)")
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading your headache journal…", comment: "The visit's sheet, while the phone makes the note and summary from the journal.")
                }
                .accessibilityIdentifier("release.content.reading")
            }
        } header: {
            Text("Sent with it", comment: "The release sheet: the header over what this iPhone made to go with it, such as a note and a summary.")
        } footer: {
            Text("The summary comes from your headache journal on this iPhone. \(agent) never saw this site or anything in your journal.",
                 comment: "The release sheet's footer under what's made on this iPhone and sent with it. The variable is the agent, such as Claude.")
        }
    }

    private func title(_ kind: ReleaseContentKind) -> Text {
        switch kind {
        case .note: Text("The note, word for word", comment: "The visit's sheet: the note sent to the clinic, shown exactly as it goes.")
        case .summary: Text("The headache summary", comment: "The visit's sheet: the summary of the headache journal, attached as a file.")
        }
    }

    /// The note as it goes; the summary's lines, without its file's title line.
    private func shown(_ piece: ReleasedContent) -> String {
        guard piece.kind == .summary else { return piece.text }
        return piece.text.split(separator: "\n").dropFirst().joined(separator: "\n")
    }
}

/// What the release is for (milestone 9, C2): the lines Apple's on-device model wrote from the
/// commitment's facts and code checked, else each fact as "label: value", in the site's order,
/// which is the order the release signs. Shown before Face ID, since none of it is a value of
/// the person's; when the person's own words are among them (a message's text), hidden while
/// Threshold isn't in front (work item 8).
struct WordedLines: View {
    @Environment(\.scenePhase) private var phase
    let lines: [String]
    /// The addresses a line may hold.
    let addresses: [String]
    let hidden: Bool
    /// Each line's accessibility identifier: this, a full stop and its place.
    let id: String

    var body: some View {
        Section {
            ForEach(Array(lines.enumerated()), id: \.offset) { place, line in
                Group {
                    if hidden, phase != .active {
                        Text("Hidden")
                    } else {
                        AddressText(verbatim: line, addresses: addresses)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(id).\(place)")
            }
        }
    }
}

/// The commitment's chosen facts nobody decided (milestone 9, C3), and those a note of the person's
/// decided (B2), after its written lines and left out of them, in the site's
/// order: each as its label above its value, by code and never by the on-device model, and under
/// them who decided it. The release's signature covers which they are.
/// In a commitment of several lines (a basket), a fact of one is under that line's own first words.
struct MarkedRows: View {
    @Environment(\.scenePhase) private var phase
    let commitment: Commitment
    let undecided: [Int]
    let noted: [Int]
    let hidden: Bool

    var body: some View {
        Section {
            ForEach((undecided + noted).sorted(), id: \.self) { place in
                let fact = commitment.facts[place]
                VStack(alignment: .leading, spacing: 2) {
                    if hidden, phase != .active {
                        Text("Hidden")
                    } else {
                        Text(verbatim: [line(of: place), fact.label].compactMap(\.self).joined(separator: ": "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(verbatim: Rendering().value(fact))
                    }
                    (noted.contains(place)
                        ? Text("Your note", comment: "Under a row of the release sheet: something one of the person's own notes decided, such as a size or who the task is with, so they approve knowing where it came from.")
                        : Text("chosen for you", comment: "Under a row of the release sheet: something the person's agent chose where nothing the person said or wrote decides it, so they approve knowing it."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(undecided.firstIndex(of: place).map { "release.undecided.\($0)" } ?? "release.noted.\(noted.firstIndex(of: place) ?? 0)")
            }
        }
    }

    /// The words that name the line a fact is in, when the commitment holds several: its first
    /// fact's, as the site orders them. Nil for the one line, and for that fact itself.
    private func line(of place: Int) -> String? {
        let facts = commitment.facts
        guard let group = facts[place].group, Set(facts.compactMap(\.group)).count > 1, let first = facts.firstIndex(where: { $0.group == group }), first != place else { return nil }
        return Rendering().value(facts[first])
    }
}

/// What went with the site's forms on the way that its last page doesn't show (milestone 9, stepping in): the site's question,
/// the answer, and whose words it is; then, under a heading of its own, what the site had set and nobody touched. An answer whose
/// origin this phone doesn't know stands there too, so nothing that was sent is left out. What home took out of a form stands with the
/// person's own, and what the site had set and nobody asked for is for the top of the sheet (`unasked`). Hidden while Threshold isn't in front.
struct EnteredRows: View {
    @Environment(\.scenePhase) private var phase
    let lines: [SheetLines.Entered]
    var unasked = false

    var body: some View {
        let places = lines.indices.filter { lines[$0].source.standsFirst == unasked }, ours = places.filter { lines[$0].source.isOurs || lines[$0].source.isTakenOut }, sites = places.filter { !ours.contains($0) }
        if unasked {
            Section {
                rows(places)
            } header: {
                Text("Set by the site, not by you", comment: "The release sheet's header, before anything else on it, over what a site had ticked, chosen or filled in by itself that the person didn't ask for, or that nobody can say they did, such as an extra that costs money. It goes with the rest if they approve.")
            }
        } else if !ours.isEmpty {
            Section { rows(ours) }
        }
        if !unasked, !sites.isEmpty {
            Section {
                rows(sites)
            } header: {
                Text("Already set by the site", comment: "The release sheet's header over what a site had ticked, chosen or filled in on its earlier pages by itself, such as an extra that costs money: nobody asked for it, and it was sent with the rest.")
            }
        }
    }

    private func rows(_ places: [Int]) -> some View {
        ForEach(places, id: \.self) { place in
            let line = lines[place]
            VStack(alignment: .leading, spacing: 2) {
                if phase != .active {
                    Text("Hidden")
                } else {
                    Text(verbatim: line.question)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(verbatim: line.answer)
                }
                if let was = line.was {
                    if phase == .active, line.source == .takenOutSameTotal {
                        Text("Taken out, but the total didn't change. The site had: \(was)", comment: "Under a row at the top of the release sheet: the site had something with a price set that the person didn't ask for, and Threshold took it out of the last page's form, but no amount on that page changed. The variable is what the site had, in the site's words or as Yes.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if phase == .active, line.source == .changed {
                        Text("The site changed this when Threshold put a choice right. Before: \(was)", comment: "Under a row at the top of the release sheet: one choice on the site's last page wasn't what the person asked for, so Threshold went back and chose again, and this line of the site's own, such as a price or a delivery day, changed with it. The variable is what the line said before, in the site's words.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if phase == .active {
                        Text("Taken out for you. The site had: \(was)", comment: "Under a row of the release sheet: the site had something set that the person didn't ask for, such as an extra that costs money, and Threshold took it out of the form. The row says what stands there now, and the variable what the site had, in the site's words or as Yes.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if let whose = Self.whose(line.source) {
                    whose
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("release.entered.\(place)")
        }
    }

    /// Whose an answer is, under it; nil for the site's, which its heading says.
    private static func whose(_ source: SheetLines.Entered.Source) -> Text? {
        switch source {
        case .said: Text("You said", comment: "Under a row of the release sheet: an answer the person gave, in their request or to a question of the site's, that the site has and its last page doesn't show.")
        case .note: Text("Your note", comment: "Under a row of the release sheet: something one of the person's own notes decided, such as a size or who the task is with, so they approve knowing where it came from.")
        case .chosen: Text("chosen for you", comment: "Under a row of the release sheet: something the person's agent chose where nothing the person said or wrote decides it, so they approve knowing it.")
        default: nil
        }
    }
}

/// What the site wants agreed to, in its own words and whole, each over a switch that's off until the person agrees: Face ID
/// waits for them all. Long words are in pieces, a row each, since the list draws a row at a time and one row could be too tall.
struct AgreementRows: View {
    let review: ReleaseReview
    let agreements: [SheetLines.Agreement]

    var body: some View {
        Section {
            ForEach(Array(agreements.enumerated()), id: \.offset) { place, agreement in
                let pieces = agreement.pieces()
                ForEach(Array(pieces.enumerated()), id: \.offset) { part, words in
                    let isLast = part == pieces.count - 1
                    // The marks stand where the site's words start and where they end.
                    Text(verbatim: "\(part == 0 ? "“" : "")\(words)\(isLast ? "”" : "")")
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowSeparator(isLast ? .automatic : .hidden, edges: .bottom)
                        .accessibilityIdentifier("release.agreement.\(place).\(isLast ? "end" : "\(part)")")
                }
                Toggle(isOn: Binding(get: { review.agreed.contains(place) }, set: { review.agree($0, to: place) })) {
                    Text("I agree to this", comment: "The switch under what a site wants agreed to, in the site's own words. It's off until the person turns it on.")
                }
                .disabled(!review.canChoose)
                .accessibilityIdentifier("release.agree.\(place)")
            }
        } header: {
            AddressText(LocalizedStringResource("\(review.host) asks you to agree to this, in its own words.",
                                                comment: "The release sheet's header over what the site wants agreed to. The variable is the site's address."),
                        addresses: [review.host])
        }
    }
}

/// What the person decided that the site's page has no place for (the person's review,
/// 2026-12-18), after the commitment's lines: each as its decided label, above what was decided,
/// written by code and never by the on-device model, and under them that the site won't hold it. The release's
/// signature covers them. They're the person's own words, so they're hidden while Threshold isn't
/// in front (work item 8).
struct NotHeldRows: View {
    @Environment(\.scenePhase) private var phase
    let facts: [DecidedFact]

    var body: some View {
        Section {
            ForEach(Array(facts.enumerated()), id: \.offset) { place, fact in
                VStack(alignment: .leading, spacing: 2) {
                    if phase != .active {
                        Text("Hidden")
                    } else {
                        // The decided label above the value, as in the mock the person approved.
                        Text(verbatim: fact.label)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(verbatim: Self.decided(fact))
                    }
                    Text("the site's page doesn't say this", comment: "Under a row of the release sheet: something the person decided that the site's page has no place for or doesn't meet, so they approve knowing it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("release.notHeld.\(place)")
            }
        }
    }

    /// What was decided, in words: the value for an equal, else the relation's words around the
    /// values, each rendered as the sheet renders a fact (`Rendering`); a list in the locale's own
    /// words, with no string of its own.
    static func decided(_ fact: DecidedFact) -> String {
        let values = fact.values.map { value in
            switch value {
            case .held(let held): Rendering().value(Fact(fact.label, held, origin: .entered))
            case .clock(let clock):
                (Calendar.current.date(bySettingHour: clock.minutes / 60, minute: clock.minutes % 60, second: 0, of: .now) ?? .now)
                    .formatted(date: .omitted, time: .shortened)
            }
        }
        let first = values.first ?? ""
        switch fact.relation {
        case .equal:
            return values.formatted(.list(type: .and))
        case .oneOf:
            return values.formatted(.list(type: .or))
        // A day or a time as a limit: "at most December 11" says nothing.
        case .atMost where fact.values.first?.isWhen == true:
            return String(localized: "by \(first)", comment: "A decided day or time on the release sheet: this or earlier, such as by Friday, December 11.")
        case .atLeast where fact.values.first?.isWhen == true:
            return String(localized: "from \(first)", comment: "A decided day or time on the release sheet: this or later, such as from Friday, December 11.")
        case .atMost:
            return String(localized: "at most \(first)", comment: "A decided value on the release sheet: no more than this, such as at most £90.00.")
        case .atLeast:
            return String(localized: "at least \(first)", comment: "A decided value on the release sheet: no less than this, such as at least 2.")
        case .within where values.count == 2:
            return String(localized: "\(values[0]) to \(values[1])", comment: "A decided range on the release sheet: from the first value to the second.")
        case .within:
            return String(localized: "within \(first)", comment: "A decided value on the release sheet: inside this window or day.")
        case .noneOf:
            return String(localized: "not \(values.formatted(.list(type: .or)))", comment: "Decided values on the release sheet: what the person ruled out, such as not Monday or Tuesday.")
        }
    }
}

/// The details asked for, by the profile each comes from: the one chosen, and the
/// default for what that one lacks (milestone 5, item 2). Before Face ID, a sentence that names
/// them; after it, a row each with its value, the card's last four only. While Threshold isn't
/// in front, the values are hidden (work item 8). Under them, who sees them. Beside them, Change,
/// where there's another's to use; and where Threshold isn't sure whose, the question alone, with
/// nobody chosen (the person, 2026-12-24).
struct AskedFields: View {
    /// The labels the sections name.
    struct Sources {
        var named: String
        var fallback: String
    }

    /// Whose details may go, by label alone, and whose do.
    struct Whose {
        struct Option: Identifiable {
            let id: UUID
            let label: String
        }

        let options: [Option]
        let chosen: Binding<UUID?>
        let enabled: Bool

        /// The system's own menu and picker, so no choice can be below the fold: as rows of the form
        /// the third was under the buttons (seen 2026-12-24).
        @MainActor func menu(_ title: Text) -> some View {
            Menu {
                Picker(selection: chosen) {
                    ForEach(options) { Text(verbatim: $0.label).tag(UUID?.some($0.id)) }
                } label: {
                    Text("Where your details come from", comment: "The release sheet, read aloud: the picker of whose details go.")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    title
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
            }
            .disabled(!enabled)
        }

        /// Change, read aloud with whose go now.
        @MainActor var change: some View {
            menu(Text("Change", comment: "The release sheet's menu beside whose details go: another one's instead."))
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Change where your details come from", comment: "The release sheet, read aloud: the menu of whose details go."))
                .accessibilityValue(Text(verbatim: options.first { $0.id == chosen.wrappedValue }?.label ?? ""))
                .accessibilityIdentifier("release.whose.change")
        }
    }

    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    /// The site's address.
    let host: String
    /// Every detail the ask names, for the question while nobody's chosen.
    let asked: [AutofillField]
    /// What the one chosen would release; nil while nobody is.
    let row: ReleaseRow?
    let stage: ReleaseReview.Stage
    let sources: Sources
    var agent: LocalizedStringResource = "The agent"
    /// Shows the values with Face ID; nil while the Mac isn't reachable.
    var show: (() -> Void)?
    /// Nil where there's nobody else's to choose.
    var whose: Whose?

    var body: some View {
        let fromDefault = row?.fromDefault ?? []
        let named = row?.fields.filter { !fromDefault.contains($0) } ?? []
        if case .reviewing(let values) = stage {
            if !named.isEmpty {
                rows(String(localized: "From \(sources.named)", comment: "A section of details, by the profile they come from."), values, named, changes: true)
            }
            if !fromDefault.isEmpty {
                rows(String(localized: "From \(sources.fallback), your default", comment: "A section of details from the default profile."), values, fromDefault, changes: named.isEmpty)
            }
            Section {} footer: { whoSees }
        } else {
            Section {
                if let row {
                    details(row, named)
                } else if let whose {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Where should your \(AutofillField.listed(asked)) come from?",
                             comment: "The release sheet's question where Threshold isn't sure whose details to use. The variable lists the details.")
                            .fixedSize(horizontal: false, vertical: true)
                        whose.menu(Text("Choose", comment: "The release sheet's menu where Threshold isn't sure whose details to use."))
                            // The sheet's one prominent button while Approve is off.
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel(Text("Choose where your details come from", comment: "The release sheet, read aloud: the menu of whose details go, before one is chosen."))
                            .accessibilityIdentifier("release.whose.choose")
                    }
                }
            } header: {
                Text("Your details")
                    .font(.subheadline.weight(.semibold))
            } footer: {
                whoSees
            }
            .accessibilityIdentifier("release.details")
        }
    }

    /// One row: the sentences naming the details and whose they are, Change, and the way to see them.
    /// A button alone in a form row becomes the row (2026-12-09).
    private func details(_ row: ReleaseRow, _ named: [AutofillField]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Change beside the sentences, or under them at the accessibility sizes.
            let beside = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            beside {
                VStack(alignment: .leading, spacing: 10) {
                    if !named.isEmpty {
                        Text("Your \(AutofillField.listed(named)), from \(sources.named).",
                             comment: "The details asked for, before Face ID. The first variable lists them, the second is a profile's label.")
                    }
                    if !row.fromDefault.isEmpty, named.isEmpty {
                        Text("Your \(AutofillField.listed(row.fromDefault)), from \(sources.fallback), your default.",
                             comment: "The details asked for, all from the default profile, before Face ID. The first variable lists them, the second is the default profile's label.")
                    } else if !row.fromDefault.isEmpty {
                        Text("And your \(AutofillField.listed(row.fromDefault)), from \(sources.fallback), your default.",
                             comment: "The details the default profile fills in, after those from another profile, before Face ID. The first variable lists them, the second is the default profile's label.")
                    }
                    if !row.lacking.isEmpty {
                        // The card's own words for it, before Face ID.
                        Text(AutofillField.lacking(row.lacking, from: sources.named).why)
                            .accessibilityIdentifier("release.whose.lacking")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let whose { whose.change }
            }
            // With a detail missing there's nothing to approve, so nothing to read either.
            if stage == .waiting || isFailed, row.lacking.isEmpty {
                Button {
                    show?()
                } label: {
                    // The standard style, its icon at the text's scale like Approve with Face ID's:
                    // the list's own style draws it large, as tall as the line, and the audit
                    // read the label as clipped (25 and 27, milestone 8, B4), with or without
                    // padding, and drawn by hand at that size too; at the text's scale it's clean.
                    Label("Show Details with Face ID", systemImage: "faceid")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderless)
                .disabled(show == nil)
                .accessibilityIdentifier("release.show")
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = stage { true } else { false }
    }

    private var whoSees: some View {
        AddressText(LocalizedStringResource("\(agent) never sees these. They go straight to \(host) from a fresh browser on your Mac.",
                                            comment: "Who sees the details. The first variable names the agent, such as Claude; the second is the site's address."),
                    addresses: [host])
    }

    /// A section of values. `changes`: Change goes in its header, on the first section alone.
    private func rows(_ title: String, _ values: [LinkWire.ReleasedValue], _ fields: [AutofillField], changes: Bool) -> some View {
        Section {
            ForEach(values.filter { fields.contains($0.field) }, id: \.field) { released in
                LabeledContent {
                    if phase == .active {
                        Text(verbatim: released.value.shown(as: released.field))
                    } else {
                        Text("Hidden")
                    }
                } label: {
                    Text(released.field.name)
                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title)
                if changes, let whose {
                    Spacer()
                    whose.change
                }
            }
        }
    }
}

extension View {
    /// The background of a sheet's pinned buttons: opaque, so the form never shows through
    /// behind what they say, with a hairline above where it scrolls beneath them.
    func pinnedBar() -> some View {
        background(Color(.systemGroupedBackground))
            .overlay(alignment: .top) { Divider() }
            // Found by its identifier, its buttons by theirs: the moments' audit takes the bar's
            // edge as it takes the screen's, for a row scrolled beneath it (milestone 8, B4).
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pinned.bar")
    }
}
