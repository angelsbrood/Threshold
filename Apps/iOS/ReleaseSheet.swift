import Fields
import LocalAuthentication
import Link
import os
import SwiftUI

/// One ask's review, from Face ID to the answer (work item 6, rebuilt in milestone 6). "Send
/// with Face ID" is one tap and one Face ID: it reads the vault's values with that context, in
/// memory, and signs and sends them (the person, 2026-12-09, after the first sitting). "Show
/// Details with Face ID" shows the values first; "Send" then signs them with that same
/// `LAContext` within `ReleaseWindow.reuse` of it, and later, or if the context no longer signs,
/// Face ID asks once more, for the sending alone. "Don't Send" answers no, and reads and signs
/// nothing.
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
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "release")

    init(ask: LinkWire.AuthorizationAsk, link: PhoneLink) {
        id = ask.request
        self.ask = ask
        self.link = link
    }

    /// The shop as the sheet names it: the endpoint's host, without its scheme (decided
    /// 2026-12-09: a page's own title is the shop's claim).
    var host: String {
        URL(string: ask.endpoint)?.host() ?? ask.endpoint
    }

    /// A sign-in (milestone 8, C3): Threshold signs in to the site in its own room, with the
    /// sign-ins compartment's entry for it, before the agent's first step.
    var isSignIn: Bool {
        ask.commitment.kind == .signIn
    }

    /// A visit's release (milestone 8, C5): it carries the person's own note and headache
    /// summary, which the sheet shows word for word before Face ID.
    var carriesContent: Bool {
        ask.content?.isEmpty == false
    }

    /// The note and summary as this iPhone made them for the ask; nil until they're made.
    var content: [ReleasedContent]? {
        link.contents[ask.request]
    }

    /// Whether the release can go: a visit's content is made.
    var ready: Bool {
        !carriesContent || content != nil
    }

    /// The site a sign-in or a visit names, as its commitment names it; the host otherwise.
    var site: String {
        ask.commitment.words[Commitment.Role.at] ?? host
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
        stage = .checking
        do {
            let context = try await faceID(String(localized: "Show the details \(host) asks for",
                                                  comment: "Face ID's reason, before the details are shown. The variable is the shop's address."))
            let values = try link.values(for: ask, context: context)
            cover(context)
            stage = .reviewing(values)
        } catch {
            stage = Self.cancelled(error) ? .waiting : .failed(Self.describe(error))
        }
    }

    /// Sends the details. Before they're shown, it's one Face ID, which reads them in memory and
    /// signs them; once shown, it signs them with the context that read them.
    func release() async {
        switch stage {
        case .waiting, .failed: await sendUnseen()
        case .reviewing(let values): await send(shown: values)
        default: return
        }
    }

    /// One tap: Face ID, then the values, read and signed with that context, never shown.
    private func sendUnseen() async {
        stage = .checking
        do {
            let reason = if isSignIn {
                String(localized: "Sign in to \(site)", comment: "Face ID's reason, when signing in to a site. The variable is the site's name.")
            } else if carriesContent {
                String(localized: "Book with \(site)", comment: "Face ID's reason, when booking a visit and sending its note and summary. The variable is the clinic's name.")
            } else {
                String(localized: "Send your details to \(host)", comment: "Face ID's reason, when sending the details. The variable is the shop's address.")
            }
            let context = try await faceID(reason)
            cover(context)
            stage = .sending
            let values = try link.values(for: ask, context: context)
            if isSignIn, case .text(let username)? = values.first(where: { $0.field == .username })?.value { signedInAs = username }
            try await link.release(ask, values: values, context: context)
            finish()
            stage = .ended(.sent)
        } catch {
            let cancelled = Self.cancelled(error)
            finish()
            stage = cancelled ? .waiting : .failed(Self.describe(error))
        }
    }

    /// Signs and sends the values shown, with the context that read them.
    private func send(shown values: [LinkWire.ReleasedValue]) async {
        stage = .sending
        do {
            try await sign(values)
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

    private func sign(_ values: [LinkWire.ReleasedValue]) async throws {
        if let context, let evaluatedAt {
            if ReleaseWindow.needsFreshFaceID(evaluatedAt: evaluatedAt, now: Date()) {
                log.notice("release: the review's Face ID is past its \(Int(ReleaseWindow.reuse)) seconds; asking again")
            } else {
                do {
                    try await link.release(ask, values: values, context: context)
                    return
                } catch PhoneKeychainError.needsFaceID {
                    log.notice("release: the review's Face ID no longer signs; asking again")
                }
            }
            uncover()
        }
        let again = try await faceID(String(localized: "Send your details to \(host)",
                                            comment: "Face ID's reason, when sending the details. The variable is the shop's address."))
        cover(again)
        try await link.release(ask, values: values, context: again)
    }

    /// Answers no. The context goes first, so nothing more can be read or signed. If the
    /// Mac can't be told, it isn't sent either: the ask expires there.
    func decline() async {
        finish()
        stage = .sending
        await link.decline(ask, reason: "the person tapped Don't Send")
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
        defer { if pending === context { pending = nil } }
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        return context
    }

    private static func cancelled(_ error: any Error) -> Bool {
        guard let error = error as? LAError else { return false }
        return [.userCancel, .systemCancel, .appCancel].contains(error.code)
    }

    /// What went wrong, in the person's words. Nothing was sent in any of these.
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
            return String(localized: "Your Mac isn't reachable, so nothing was sent.")
        }
        return String(localized: "Nothing was sent. Try again.")
    }
}

/// The Mac's ask, rebuilt (milestone 6, DESIGN-Moments 4.4): the question first ("Send your
/// details to shop.threshold.test?"), then the commitment (the order with its prices, the
/// booking or the message), then the details, as a sentence before Face ID and as rows after,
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
                    ReleaseHeader(review: review, task: link.task(of: review.ask))
                }
                if review.isSignIn {
                    SignInRows(review: review, agent: agent)
                } else {
                    AskedCommitment(commitment: review.ask.commitment, host: review.host)
                }
                if review.carriesContent, !review.isEnded {
                    SentWithIt(review: review, agent: agent)
                }
                if !review.isSignIn, !review.isEnded, !review.ask.fields.isEmpty {
                    AskedFields(ask: review.ask, stage: review.stage, sources: sources, agent: agent,
                                show: reachable ? { Task { await review.review() } } : nil)
                }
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

    /// The profiles' labels as this iPhone names them: the one the ask names, and the default.
    private var sources: AskedFields.Sources {
        let labels = link.vault.labels
        let fallback = link.vault.state.flatMap { labels[$0.directory.defaultProfile] }
        return AskedFields.Sources(named: labels[review.ask.profile] ?? String(localized: "a profile not on this iPhone"),
                                   fallback: fallback ?? String(localized: "your default profile"))
    }
}

/// The sheet's question, the task's words, and how long the endpoint holds the commitment; or,
/// once the review has ended, how it ended. The question names the act (milestone 6 breadth).
private struct ReleaseHeader: View {
    @Environment(\.scenePhase) private var phase
    let review: ReleaseReview
    let task: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch review.stage {
            case .ended(let ending):
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: ending == .sent ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(ending == .sent ? .green : .secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ending.words(host: review.host, kind: review.ask.commitment.kind, site: review.site))
                            .font(.title3.bold())
                        if ending == .withdrawn || ending == .expired {
                            Text(nothingSent)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("release.ended")
            default:
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("release.title")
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
                held
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    /// The question, naming the act: sending details for an order, booking, or sending a
    /// message to its recipient, in the kind's words (milestone 7, B4).
    private var title: LocalizedStringResource {
        let commitment = review.ask.commitment
        return KindWords.resource(commitment.kind.descriptor?.sheet(on: review.host).title ?? "Send your details to {host}?",
                                  commitment.words.merging(["host": review.host]) { $1 })
    }

    /// Once the ask was withdrawn or expired: nothing went to the endpoint.
    private var nothingSent: LocalizedStringResource {
        KindWords.resource(review.ask.commitment.kind.descriptor?.sheet(on: review.host).nothingSent ?? "Nothing was sent to {host}.", ["host": review.host])
    }

    /// How long the ask stays open, in the commitment's words.
    private var held: Text {
        let countdown = Text(timerInterval: Date()...max(Date(), review.ask.expires), countsDown: true)
        let template = review.ask.commitment.kind.descriptor?.sheet(on: review.host).held ?? "This stays open for {countdown}."
        var interpolation = LocalizedStringKey.StringInterpolation(literalCapacity: template.count, interpolationCount: 2)
        for piece in Template.pieces(template) {
            switch piece {
            case .words(let words): interpolation.appendLiteral(words)
            case .slot("countdown", _): interpolation.appendInterpolation(countdown)
            case .slot(let name, _): interpolation.appendInterpolation(name == "host" ? review.host : review.ask.commitment.words[name] ?? "")
            }
        }
        return Text(LocalizedStringKey(stringInterpolation: interpolation))
    }
}

extension ReleaseReview.Ending {
    /// The ending in the kind's words (milestone 7, B4): after Don't Send and past the expiry,
    /// the descriptor's on `host`; sent and withdrawn, every kind's.
    func words(host: String, kind: Commitment.Kind, site: String? = nil) -> LocalizedStringResource {
        let sheet = kind.descriptor?.sheet(on: host)
        if kind.descriptor?.content?.isEmpty == false, self == .sent {
            return LocalizedStringResource("Booked with \(site ?? host)", comment: "The visit's sheet, a moment after booking. The variable is the clinic's name.")
        }
        if kind == .signIn {
            let site = site ?? host
            switch self {
            case .sent: return LocalizedStringResource("Signed in to \(site)", comment: "The sign-in sheet, a moment after signing in. The variable is the site's name.")
            case .notSent: return LocalizedStringResource("Not signed in. \(site) got nothing.", comment: "The sign-in sheet, after Don't Sign In. The variable is the site's name.")
            default: break
            }
        }
        return switch self {
        case .sent: LocalizedStringResource("Sent to \(host)", comment: "The release sheet, a moment after sending. The variable is the site's address.")
        case .notSent: KindWords.resource(sheet?.notSent ?? "Not sent. {host} got nothing.", ["host": host])
        case .withdrawn: LocalizedStringResource("Your Mac stopped this request.", comment: "The release sheet, when the Mac withdrew the ask.")
        case .expired: KindWords.resource(sheet?.expired ?? "This request expired.", ["host": host])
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
            if !reachable, !review.isEnded {
                Text("Your Mac isn't reachable. Nothing has been read or sent.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if case .failed(let why) = review.stage {
                Text(why)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("release.failure")
            }
            primary
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if !review.isEnded, review.stage != .sending, review.stage != .checking {
                Button {
                    Task { await review.decline() }
                } label: {
                    Group {
                        if review.isSignIn {
                            Text("Don't Sign In", comment: "The sign-in sheet's button: Threshold doesn't sign in, and the site gets nothing.")
                        } else if review.carriesContent {
                            Text("Don't Book", comment: "The visit's sheet: nothing is booked, and the clinic gets nothing.")
                        } else {
                            Text("Don't Send")
                        }
                    }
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

    @ViewBuilder private var primary: some View {
        switch review.stage {
        case .waiting, .failed:
            Button {
                Task { await review.release() }
            } label: {
                Group {
                    if review.isSignIn {
                        Label { Text("Sign In with Face ID", comment: "The sign-in sheet's button: Face ID, then Threshold signs in to the site in its own room.") } icon: { Image(systemName: "faceid") }
                    } else if review.carriesContent {
                        Label { Text("Book with Face ID", comment: "The visit's sheet: Face ID, then the visit is booked and its note and summary sent.") } icon: { Image(systemName: "faceid") }
                    } else {
                        Label("Send with Face ID", systemImage: "faceid")
                    }
                }
                    .frame(maxWidth: .infinity)
            }
            .disabled(!reachable || !review.ready)
            .accessibilityIdentifier("release.send")
        case .reviewing:
            // "Send" while the details' Face ID still covers it, "Send with Face ID" once it
            // doesn't: the words say whether Face ID will ask.
            Button {
                Task { await review.release() }
            } label: {
                if review.sendAsksFaceID {
                    Label("Send with Face ID", systemImage: "faceid")
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Send", systemImage: "paperplane.fill")
                        .frame(maxWidth: .infinity)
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
                    } else if review.isSignIn {
                        Text("Signing In…", comment: "The sign-in sheet's button while the sign-in goes to the Mac.")
                    } else if review.carriesContent {
                        Text("Booking…", comment: "The visit's sheet's button while the release goes to the Mac.")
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

/// A sign-in's rows (DESIGN-Outline, section 8.1): who it signs in as, said only after Face ID
/// has read it, and what Threshold does there for the task, which the site sees as a draft;
/// under them, that the agent never sees the site.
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
            VStack(alignment: .leading, spacing: 4) {
                Text("On this task", comment: "The sign-in sheet: what Threshold does on the site for the task.")
                    .font(.subheadline.weight(.semibold))
                Text(onThisTask)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("release.signIn.task")
        } footer: {
            Text("\(agent) never sees this site. It sees an outline of each page, with the site's words taken out.",
                 comment: "The sign-in sheet's footer. The variable is the agent, such as Claude.")
        }
    }

    /// "Threshold chooses a reason, a doctor and a time there. …", from the choices the ask
    /// names; with none named, what Threshold fills there.
    private var onThisTask: LocalizedStringResource {
        let site = review.site
        if let choices = review.ask.commitment.words[Commitment.Role.subject], !choices.isEmpty {
            return LocalizedStringResource("Threshold chooses \(choices) there. \(site) sees them as a draft. Nothing is booked or sent until you send it with Face ID.",
                                           comment: "The sign-in sheet: what Threshold does on the site. The first variable lists the choices, such as a reason, a doctor and a time; the second is the site's name.")
        }
        return LocalizedStringResource("Threshold fills in what the task needs there. \(site) sees it as a draft. Nothing is booked or sent until you send it with Face ID.",
                                       comment: "The sign-in sheet: what Threshold does on the site, when the ask names no choices. The variable is the site's name.")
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
            Text("Sent with it", comment: "The visit's sheet: the header over the note and the summary that go with the booking.")
        } footer: {
            Text("The summary comes from your headache journal on this iPhone. \(agent) never saw the clinic, the doctor, the time or anything in your journal.",
                 comment: "The visit's sheet's footer. The variable is the agent, such as Claude.")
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

/// What the release is for, as the endpoint's threshold signal named it (2026-12-08; prices
/// since `threshold-release/4`, every kind since `/5`, any kind as data since `/6`). Shown
/// before Face ID, since none of it is a value of the person's, and signed with the release.
/// Its kind's descriptor gives the section's header and each part's row, in the slots' order,
/// which is the order the release signs (`CommitmentKind.admits`).
struct AskedCommitment: View {
    let commitment: Commitment
    /// The endpoint's host: an endpoint's own register on it (milestone 8, B4).
    let host: String

    var body: some View {
        if let kind = commitment.kind.descriptor {
            Section {
                ForEach(Array(kind.slots.enumerated()), id: \.offset) { _, slot in
                    AskedSlot(slot: slot, detail: kind.detail(slot, on: host), parts: commitment.parts(slot.role), currency: commitment.total?.currency)
                }
            } header: {
                Text(KindWords.resource(kind.sheet(on: host).header))
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// One slot's parts, each in the row its descriptor names: a line counted and priced (an
/// order's item), a line named (a booking's service), a value beside its label (a time, a
/// place, a recipient, a form's answer under its question), the person's own words (a
/// message's text, hidden as the task's are while Threshold isn't in front, work item 8), or
/// the total.
private struct AskedSlot: View {
    @Environment(\.scenePhase) private var phase
    let slot: CommitmentKind.Slot
    /// A line's detail template on this endpoint: the demo shop's "Size {detail}"; nil shows
    /// the detail as it is.
    let detail: String?
    let parts: [Commitment.Part]
    /// The total's currency, for a line's price.
    let currency: String?

    var body: some View {
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            row(part)
        }
    }

    @ViewBuilder private func row(_ part: Commitment.Part) -> some View {
        switch (slot.shown.row, part.value) {
        case (.item, .line(let line)):
            LabeledContent {
                VStack(alignment: .trailing, spacing: 2) {
                    if let price = price(of: line) {
                        Text(verbatim: price)
                            .foregroundStyle(.primary)
                    }
                    Text("× \(line.quantity ?? 1)", comment: "An order line's quantity.")
                }
            } label: {
                Text(verbatim: line.what)
                if let detail = line.detail {
                    Text(KindWords.resource(self.detail ?? "{detail}", ["detail": detail]))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(slot.shown.id)
        case (.named, .line(let line)):
            LabeledContent {
                if let detail = line.detail {
                    Text(verbatim: detail)
                }
            } label: {
                Text(verbatim: line.what)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(slot.shown.id)
        case (.named, _):
            // What a form or a change is to, as the row's title.
            Text(verbatim: shown(part.value))
                .accessibilityIdentifier(slot.shown.id)
        case (.hidden, _):
            Group {
                if phase == .active {
                    Text(verbatim: shown(part.value))
                } else {
                    Text("Hidden")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(slot.shown.id)
        case (.total, .money(let total)):
            AskedTotal(total: total)
        default:
            LabeledContent {
                Text(verbatim: shown(part.value))
                    .foregroundStyle(.primary)
            } label: {
                // The endpoint's own label for the part, such as a form's question, or the slot's.
                if let label = part.label {
                    Text(verbatim: label)
                } else {
                    Text(KindWords.resource(slot.shown.label ?? ""))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(slot.shown.id)
        }
    }

    /// A value as the sheet shows it: a time as its span, an amount in its currency, words as
    /// they are.
    private func shown(_ value: Commitment.Value) -> String {
        switch value {
        case .text(let words), .party(let words), .reference(let words): words
        case .time(let when): (when.start..<when.end).formatted(date: .abbreviated, time: .shortened)
        case .money(let total): total.shown()
        case .count(let count): count.formatted()
        case .line(let line): line.what
        }
    }

    /// The line's price, its unit price times its quantity, when the endpoint named one.
    private func price(of line: Commitment.Line) -> String? {
        guard let unit = line.unitMinor, let currency else { return nil }
        return Commitment.Total(minorUnits: unit * (line.quantity ?? 1), currency: currency).shown()
    }
}

/// The total, when the endpoint named one.
private struct AskedTotal: View {
    let total: Commitment.Total?

    var body: some View {
        if let total {
            LabeledContent {
                Text(verbatim: total.shown())
                    .font(.headline)
                    .foregroundStyle(.primary)
            } label: {
                Text("Total")
                    .font(.headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("release.order.total")
        }
    }
}

/// The details asked for, by the profile each comes from: the one the ask names, and the
/// default for what that one lacks (milestone 5, item 2). Before Face ID, a sentence that names
/// them; after it, a row each with its value, the card's last four only. While Threshold isn't
/// in front, the values are hidden (work item 8). Under them, who sees them.
struct AskedFields: View {
    /// The labels the sections name.
    struct Sources {
        var named: String
        var fallback: String
    }

    @Environment(\.scenePhase) private var phase
    let ask: LinkWire.AuthorizationAsk
    let stage: ReleaseReview.Stage
    let sources: Sources
    var agent: LocalizedStringResource = "The agent"
    /// Shows the values with Face ID; nil while the Mac isn't reachable.
    var show: (() -> Void)?

    var body: some View {
        let fromDefault = Set(ask.fromDefault)
        let named = ask.fields.filter { !fromDefault.contains($0) }
        if case .reviewing(let values) = stage {
            if !named.isEmpty {
                rows(String(localized: "From \(sources.named)", comment: "A section of details, by the profile they come from."), values, named)
            }
            if !fromDefault.isEmpty {
                rows(String(localized: "From \(sources.fallback), your default", comment: "A section of details from the default profile."), values, ask.fromDefault)
            }
            Section {} footer: { whoSees }
        } else {
            Section {
                // One row: the sentences naming the details, and the way to see them. A button
                // alone in a form row becomes the row (2026-12-09).
                VStack(alignment: .leading, spacing: 10) {
                    if !named.isEmpty {
                        Text("Your \(AutofillField.listed(named)), from \(sources.named).",
                             comment: "The details asked for, before Face ID. The first variable lists them, the second is a profile's label.")
                    }
                    if !fromDefault.isEmpty, named.isEmpty {
                        Text("Your \(AutofillField.listed(ask.fromDefault)), from \(sources.fallback), your default.",
                             comment: "The details asked for, all from the default profile, before Face ID. The first variable lists them, the second is the default profile's label.")
                    } else if !fromDefault.isEmpty {
                        Text("And your \(AutofillField.listed(ask.fromDefault)), from \(sources.fallback), your default.",
                             comment: "The details the default profile fills in, after those from another profile, before Face ID. The first variable lists them, the second is the default profile's label.")
                    }
                    if stage == .waiting || isFailed {
                        Button {
                            show?()
                        } label: {
                            // The standard style, its icon at the text's scale like Send with Face ID's:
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
            } header: {
                Text("Your details")
                    .font(.subheadline.weight(.semibold))
            } footer: {
                whoSees
            }
            .accessibilityIdentifier("release.details")
        }
    }

    private var isFailed: Bool {
        if case .failed = stage { true } else { false }
    }

    private var whoSees: some View {
        Text("\(Text(agent)) never sees these. They go straight to \(URL(string: ask.endpoint)?.host() ?? ask.endpoint) from a fresh browser on your Mac.",
             comment: "Who sees the details. The first variable names the agent, such as Claude; the second is the site's address.")
    }

    private func rows(_ title: String, _ values: [LinkWire.ReleasedValue], _ fields: [AutofillField]) -> some View {
        Section(title) {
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
