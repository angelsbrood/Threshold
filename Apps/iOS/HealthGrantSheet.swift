import Grants
import SwiftUI

/// The standing Health grant's sheet (milestone 8, C4; DESIGN-Outline, section 7), from Settings,
/// under Sources: its scope in the person's words, then each limit with its badge, as a calendar
/// grant shows them. Allow asks iOS's own Health prompt the first time, then the grant stands
/// until the person stops it in Settings. Unlike a calendar grant, no task waits on it.
struct HealthGrantSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var giving = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Let Threshold use your headache journal?", comment: "The standing Health grant's sheet: its title.")
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text("To arrange care and flag what might set off a migraine.", comment: "The standing Health grant's sheet: what it's for, under the title.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                limits
                if actionsInline {
                    Section { actions }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .listSectionSpacing(.compact)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                        .accessibilityIdentifier("health.cancel")
                }
            }
            // As a calendar grant's sheet: pinned on an opaque bar, so the limits never show
            // through behind its buttons, and in the form at the accessibility sizes.
            .safeAreaInset(edge: .bottom) {
                if !actionsInline { actions.pinnedBar() }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(giving)
    }

    private var actionsInline: Bool { size.isAccessibilitySize }

    private var limits: some View {
        Section {
            GrantRow(symbol: "heart.text.square", label: LocalizedStringResource("Looks at", comment: "A grant's row: which calendars."), kind: .always) {
                Text("Only the headache journal Threshold keeps in Health, on this iPhone", comment: "The standing Health grant's Looks at row.")
            }
            GrantRow(symbol: "calendar.badge.clock", label: LocalizedStringResource("Dates", comment: "A grant's row: its window."), kind: .always) {
                Text("The last 90 days, each time a task needs it", comment: "The standing Health grant's Dates row.")
            }
            GrantRow(symbol: "list.bullet.clipboard", label: LocalizedStringResource("Reads", comment: "The standing Health grant's row: what it reads."), kind: .always) {
                Text("Headaches, with their severity and triggers, and the nausea and sleep around them. Each use reads only what it needs.",
                     comment: "The standing Health grant's Reads row.")
            }
            GrantRow(symbol: "arrow.uturn.backward", label: LocalizedStringResource("Gives back", comment: "A grant's row: what the Mac gets."), kind: .always) {
                Text("To your Mac, at most a range of hours to avoid. A summary for a clinic leaves only with what you release. A check of a site's options stays on this iPhone.",
                     comment: "The standing Health grant's Gives back row.")
            }
            GrantRow(symbol: "hourglass", label: LocalizedStringResource("Lasts", comment: "A grant's row: how long it lasts."), kind: .always) {
                Text("Until you stop it, in Settings, under Sources", comment: "The standing Health grant's Lasts row.")
            }
        } footer: {
            Text("Each use is logged on this iPhone, and the task's card says what it read.", comment: "Under the standing Health grant's limits.")
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if failed {
                Text("iOS didn't let Threshold read your headache journal, so nothing was turned on.", comment: "The standing Health grant's sheet, when iOS's Health prompt failed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("health.failure")
            }
            Button {
                Task {
                    giving = true
                    let given = await link.giveHealthGrant()
                    giving = false
                    if given { dismiss() } else { failed = true }
                }
            } label: {
                Text("Allow", comment: "The standing Health grant's sheet: gives the grant.").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(giving)
            .accessibilityIdentifier("health.allow")
            Button {
                dismiss()
            } label: {
                Text("Don't Allow", comment: "The standing Health grant's sheet: closes it, giving nothing.")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(giving)
            .accessibilityIdentifier("health.dontAllow")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}
