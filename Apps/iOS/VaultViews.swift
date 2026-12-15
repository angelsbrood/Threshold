import Fields
import Household
import SwiftUI

/// The vault, as the person edits it (milestone 5, item 1): the context entries they wrote,
/// and the delivery profiles, by label. Nothing here shows a value: a profile's values show
/// only after Face ID, in its own form.
struct VaultView: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        let vault = link.vault
        List {
            if let state = vault.state {
                ContextSection(state: state)
                ProfilesSection(state: state)
            } else {
                Section {
                    Text(vault.problem ?? "The vault isn't open.")
                        .accessibilityIdentifier("vault.problem")
                }
            }
        }
        .navigationTitle("Your Vault")
    }
}

/// Settings' way in to the vault, and Debug builds' household seed.
struct VaultSection: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        Section {
            NavigationLink {
                VaultView()
            } label: {
                Label("Your Vault", systemImage: "lock.rectangle.stack")
            }
            .accessibilityIdentifier("vault.open")
            #if DEBUG
            Button("Seed the Synthetic Household", systemImage: "leaf") {
                link.vault.seedHousehold()
            }
            #endif
        } header: {
            Text("Vault")
        } footer: {
            Text("What Threshold knows about you, and your profiles. Pairing again keeps what you wrote.", comment: "Settings, under Vault.")
        }
    }
}

/// The context entries, oldest first: what the agent may know about the person's life.
private struct ContextSection: View {
    @Environment(PhoneLink.self) private var link
    let state: VaultStore.State

    var body: some View {
        let flagged = state.flagged
        Section {
            ForEach(state.context) { entry in
                NavigationLink {
                    EntryForm(entry: entry)
                } label: {
                    EntryRow(entry: entry, refusal: flagged[entry.id], profile: entry.profile.flatMap { state.directory.labels[$0] })
                }
                .accessibilityIdentifier("entry.row")
            }
            .onDelete { offsets in
                for entry in offsets.map({ state.context[$0] }) {
                    try? link.vault.removeEntry(entry.id)
                }
            }
            NavigationLink {
                EntryForm(entry: nil)
            } label: {
                Label("Add an Entry", systemImage: "plus")
            }
            .accessibilityIdentifier("entry.add")
        } header: {
            Text("Context")
        } footer: {
            Text("Sizes, preferences, people and places: what Threshold may use to understand a task. Keep particulars, like addresses and numbers, in a profile.")
        }
    }
}

private struct EntryRow: View {
    let entry: ContextEntry
    let refusal: WrittenCheck.Refusal?
    let profile: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.text)
                .lineLimit(2)
            HStack(spacing: 8) {
                Text(entry.kind.title)
                if entry.sensitive {
                    Label("Asks first", systemImage: "hand.raised")
                }
                if let profile {
                    Label(profile, systemImage: "shippingbox")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if refusal != nil {
                Label("Holds a particular now: edit it", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// The delivery profiles, by label: the default first.
private struct ProfilesSection: View {
    @Environment(PhoneLink.self) private var link
    let state: VaultStore.State

    var body: some View {
        let profiles = state.directory.profiles
        Section {
            ForEach(profiles) { profile in
                NavigationLink {
                    ProfileForm(profile: profile)
                } label: {
                    ProfileRow(profile: profile, isDefault: profile.id == state.directory.defaultProfile,
                               faceChanged: state.faceChanged.contains(profile.id))
                }
                .deleteDisabled(profile.id == state.directory.defaultProfile)
                .accessibilityIdentifier("profile.row")
            }
            .onDelete { offsets in
                for profile in offsets.map({ profiles[$0] }) {
                    try? link.vault.removeProfile(profile.id)
                }
            }
            NavigationLink {
                ProfileForm(profile: nil)
            } label: {
                Label("Add a Profile", systemImage: "plus")
            }
            .accessibilityIdentifier("profile.add")
        } header: {
            Text("Profiles", comment: "The vault: the heading of the profiles (name, address and so on, kept behind Face ID), used for an order's delivery or a booking's or form's contact details.")
        } footer: {
            Text("A profile's values are kept behind Face ID: where an order goes, and whose details a booking or form carries. A task uses the default profile unless you choose another for it, and the default fills in what that one lacks.", comment: "Under the vault's profiles.")
        }
    }
}

private struct ProfileRow: View {
    let profile: DeliveryProfile
    let isDefault: Bool
    let faceChanged: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(profile.label)
                if isDefault {
                    Text("Default")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text("^[\(profile.fields.count) field](inflect: true) set")
                .font(.caption)
                .foregroundStyle(.secondary)
            if faceChanged {
                Label("Face ID changed: check its values", systemImage: "faceid")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// One entry, new or edited. The check runs as the person writes, and Save is off while it
/// refuses: what it found is named, never quoted.
struct EntryForm: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.dismiss) private var dismiss
    private let entry: ContextEntry?
    @State private var text: String
    @State private var kind: ContextEntry.Kind
    @State private var sensitive: Bool
    @State private var profile: UUID?
    @State private var failure: String?

    init(entry: ContextEntry?) {
        self.entry = entry
        text = entry?.text ?? ""
        kind = entry?.kind ?? .note
        sensitive = entry?.sensitive ?? false
        profile = entry?.profile
    }

    var body: some View {
        let vault = link.vault
        let refusal = vault.refusal(ofEntry: text)
        Form {
            Section {
                TextField("What should Threshold know?", text: $text, axis: .vertical)
                    .lineLimit(3...8)
                    .accessibilityIdentifier("entry.text")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(text.count) of \(WrittenCheck.entryLimit)")
                        .monospacedDigit()
                    if let refusal, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(vault.says(refusal), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("entry.check")
                    }
                }
            }
            Section {
                Picker("Kind", selection: $kind) {
                    ForEach(ContextEntry.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                Toggle("Ask Me Before It's Used", isOn: $sensitive)
                    .accessibilityIdentifier("entry.sensitive")
                Picker("About a Profile", selection: $profile) {
                    Text("None").tag(UUID?.none)
                    ForEach(vault.state?.directory.profiles ?? []) { profile in
                        Text(profile.label).tag(Optional(profile.id))
                    }
                }
                .accessibilityIdentifier("entry.profile")
            } footer: {
                Text("Threshold asks you before it uses an entry marked to ask, such as one about health or money.")
            }
        }
        .navigationTitle(entry == nil ? "New Entry" : "Entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(refusal != nil)
                    .accessibilityIdentifier("entry.save")
            }
        }
        .alert("Not Saved", item: $failure) { _ in
            Button("OK") {}
        } message: { failure in
            Text(failure)
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if entry == nil, text.isEmpty, let prefill = Fixture.launched?.takeEntryPrefill() { text = prefill }
        }
        #endif
    }

    private func save() {
        var saved = entry ?? ContextEntry(text: text)
        saved.text = text
        saved.kind = kind
        saved.sensitive = sensitive
        saved.profile = profile
        do {
            try link.vault.save(saved)
            dismiss()
        } catch VaultStore.Failure.refused(let refusal) {
            failure = link.vault.says(refusal)
        } catch {
            failure = "\(error)"
        }
    }
}

extension ContextEntry.Kind {
    var title: LocalizedStringResource {
        switch self {
        case .size: "Size"
        case .preference: "Preference"
        case .avoid: "Avoid"
        case .occasion: "Occasion"
        case .person: "Person"
        case .place: "Place"
        case .health: "Health"
        case .circumstance: "Circumstance"
        case .delivery: "Delivery"
        case .note: "Note"
        }
    }
}
