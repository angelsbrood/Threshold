import Fields
import LocalAuthentication
import Link
import os
import SwiftUI

/// One ask's review, from Face ID to the answer (work item 6). "Review with Face ID" runs one
/// Face ID, which reads the vault's values for the sheet. "Release" signs and sends them with
/// that same `LAContext`. If the context no longer signs by then, Face ID asks once more, for
/// the release alone. "Decline" sends no, and reads and signs nothing.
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
        case answered(released: Bool)
        case failed(String)
    }

    nonisolated let id: UUID
    let ask: LinkWire.AuthorizationAsk
    private(set) var stage: Stage = .waiting

    /// The link owns the review.
    @ObservationIgnored private unowned let link: PhoneLink
    /// The context Face ID evaluated, which the values were read with and the release is
    /// signed with. Invalidated when the review ends.
    @ObservationIgnored private var context: LAContext?
    /// The context Face ID is evaluating, so ending the review stops the prompt.
    @ObservationIgnored private var pending: LAContext?
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "release")

    init(ask: LinkWire.AuthorizationAsk, link: PhoneLink) {
        id = ask.request
        self.ask = ask
        self.link = link
    }

    var host: String {
        URL(string: ask.endpoint)?.host() ?? ask.endpoint
    }

    /// Face ID, then the values, read with that context.
    func review() async {
        switch stage {
        case .waiting, .failed: break
        default: return
        }
        stage = .checking
        do {
            let context = try await faceID("Show what \(host) asks for")
            let values = try link.values(for: ask, context: context)
            self.context = context
            stage = .reviewing(values)
        } catch {
            stage = Self.cancelled(error) ? .waiting : .failed(Self.describe(error))
        }
    }

    /// Signs and sends the values shown, with the context that read them.
    func release() async {
        guard case .reviewing(let values) = stage else { return }
        stage = .sending
        do {
            try await send(values)
            stage = .answered(released: true)
            finish()
        } catch {
            if Self.cancelled(error) {
                // The second Face ID was cancelled: nothing went, and the values stay shown.
                stage = .reviewing(values)
            } else {
                stage = .failed(Self.describe(error))
                finish()
            }
        }
    }

    private func send(_ values: [LinkWire.ReleasedValue]) async throws {
        if let context {
            do {
                try await link.release(ask, values: values, context: context)
                return
            } catch PhoneKeychainError.needsFaceID {
                // The context no longer signs: one more Face ID, for the release alone.
                log.notice("release: the review's Face ID no longer signs; asking again")
                self.context = nil
                context.invalidate()
            }
        }
        let again = try await faceID("Release to \(host)")
        context = again
        try await link.release(ask, values: values, context: again)
    }

    /// Answers no. The context goes first, so nothing more can be read or signed.
    func decline() async {
        finish()
        stage = .sending
        do {
            try await link.decline(ask, reason: "the person tapped Decline")
            stage = .answered(released: false)
        } catch {
            stage = .failed(Self.describe(error))
        }
    }

    /// Ends the review: every context is invalidated, and any Face ID prompt stops.
    func finish() {
        pending?.invalidate()
        pending = nil
        context?.invalidate()
        context = nil
    }

    private func faceID(_ reason: String) async throws -> LAContext {
        let context = LAContext()
        // Face ID only: no passcode in the prompt.
        context.localizedFallbackTitle = ""
        pending = context
        defer { if pending === context { pending = nil } }
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        return context
    }

    private static func cancelled(_ error: any Error) -> Bool {
        guard let error = error as? LAError else { return false }
        return [.userCancel, .systemCancel, .appCancel].contains(error.code)
    }

    private static func describe(_ error: any Error) -> String {
        if let error = error as? LAError {
            switch error.code {
            case .authenticationFailed: return "Face ID didn't recognize you."
            case .biometryLockout: return "Face ID is locked. Unlock your iPhone with its passcode, then try again."
            case .biometryNotEnrolled: return "Face ID isn't set up on this iPhone."
            case .biometryNotAvailable: return "Face ID isn't available."
            case .passcodeNotSet: return "This iPhone needs a passcode."
            default: return "Face ID failed (\(error.code.rawValue))."
            }
        }
        if let error = error as? PhoneDesk.DeskError {
            return "Nothing was sent: \(error)."
        }
        return "Nothing was sent: \(error)."
    }
}

/// The Mac's ask: the endpoint, the task, the profile it ships to, the order it's for, and the
/// fields by the profile each comes from, then the values once Face ID matches. Away from the
/// Mac it says so, and reads and signs nothing.
struct ReleaseSheet: View {
    @Environment(PhoneLink.self) private var link
    let review: ReleaseReview

    var body: some View {
        NavigationStack {
            Form {
                AskSummary(ask: review.ask, task: link.task(of: review.ask), shipTo: sources.named)
                AskedOrder(order: review.ask.order)
                AskedFields(ask: review.ask, stage: review.stage, sources: sources)
                actions
            }
            .navigationTitle("Face ID needed")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .task(id: review.id) {
            // Past its expiry the ask closes here too, as the Mac closes it.
            let left = review.ask.expires.timeIntervalSinceNow
            try? await Task.sleep(for: .seconds(max(0, left)))
            guard !Task.isCancelled else { return }
            review.finish()
            link.drop(review.ask)
        }
        // No `.onDisappear` finish: the link ends a review when its ask goes or another comes
        // first (`PhoneLink.asks`), and a sheet replacing the question's can disappear while
        // it's presented, which would stop a Face ID prompt just started (milestone 5, item 2).
    }

    private var reachable: Bool {
        link.status == .linked
    }

    /// The profiles' labels as this iPhone names them: the one the ask names, and the default.
    private var sources: AskedFields.Sources {
        let labels = link.vault.labels
        let fallback = link.vault.state.flatMap { labels[$0.directory.defaultProfile] }
        return AskedFields.Sources(named: labels[review.ask.profile] ?? String(localized: "A profile not on this iPhone"),
                                   fallback: fallback ?? String(localized: "the default profile"))
    }

    @ViewBuilder private var actions: some View {
        Section {
            switch review.stage {
            case .waiting, .failed:
                Button("Review with Face ID", systemImage: "faceid") {
                    Task { await review.review() }
                }
                .disabled(!reachable)
            case .checking, .sending:
                LabeledContent(review.stage == .checking ? "Checking Face ID…" : "Sending…") { ProgressView() }
            case .reviewing:
                Button("Release", systemImage: "checkmark.shield") {
                    Task { await review.release() }
                }
                .disabled(!reachable)
            case .answered(let released):
                Label(released ? "Released" : "Declined", systemImage: released ? "checkmark.circle.fill" : "xmark.circle")
            }
            if review.stage != .sending, review.stage != .checking {
                Button("Decline", systemImage: "xmark", role: .destructive) {
                    Task { await review.decline() }
                }
                .disabled(!reachable)
            }
        } footer: {
            if !reachable {
                Text("Your Mac can't be reached. Nothing is read or signed until it can.")
            } else if case .failed(let why) = review.stage {
                Text(why)
            } else {
                Text("Face ID shows the values here first. Nothing leaves this iPhone until you tap Release.")
            }
        }
    }
}

/// Who asks, for which task, where it ships, and until when.
private struct AskSummary: View {
    let ask: LinkWire.AuthorizationAsk
    let task: String?
    let shipTo: String

    var body: some View {
        Section {
            LabeledContent("Endpoint", value: ask.endpoint)
            if let task {
                LabeledContent("Task") { Text(task) }
            }
            LabeledContent("Ship to") { Text(shipTo) }
                .accessibilityIdentifier("release.shipTo")
            LabeledContent("Expires") { Text(ask.expires, style: .relative) }
        }
    }
}

/// What the release is for, as the endpoint's checkout signal named it: each item's name, size
/// and quantity, and the total when the checkout shows one (2026-12-08). Shown before Face ID,
/// since none of it is a value of the person's, and signed with the release.
struct AskedOrder: View {
    let order: CheckoutOrder

    var body: some View {
        Section("Order") {
            ForEach(Array(order.lines.enumerated()), id: \.offset) { _, line in
                LabeledContent {
                    Text("× \(line.quantity)")
                } label: {
                    Text(verbatim: line.name)
                    if !line.size.isEmpty {
                        Text("Size \(line.size)")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("release.order.line")
            }
            if let total = order.total {
                LabeledContent("Total") { Text(verbatim: total.shown()) }
                    .accessibilityIdentifier("release.order.total")
            }
        }
    }
}

/// The fields asked for, by the profile each comes from: the one the ask names, and the default
/// for what that one lacks (milestone 5, item 2). Names before Face ID, and each value after,
/// the card's last four only. While Threshold isn't in front, the values are hidden: the system
/// keeps the app switcher's snapshot in the app's container, and it must never hold a value
/// (work item 8).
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

    var body: some View {
        let fromDefault = Set(ask.fromDefault)
        let named = ask.fields.filter { !fromDefault.contains($0) }
        if !named.isEmpty {
            group(fromDefault.isEmpty ? String(localized: "Asked for, from \(sources.named)") : String(localized: "From \(sources.named)"), named)
        }
        if !fromDefault.isEmpty {
            group(String(localized: "From \(sources.fallback), the default"), ask.fromDefault)
        }
    }

    private func group(_ title: String, _ fields: [AutofillField]) -> some View {
        Section(title) {
            if case .reviewing(let values) = stage {
                ForEach(values.filter { fields.contains($0.field) }, id: \.field) { released in
                    LabeledContent(released.field.label) {
                        if phase == .active {
                            Text(verbatim: released.value.shown(as: released.field))
                        } else {
                            Text("Hidden")
                        }
                    }
                }
            } else {
                ForEach(fields, id: \.self) { field in
                    Text(field.label)
                }
            }
        }
    }
}
