import Fields
import Household
import LocalAuthentication
import SwiftUI

/// One delivery profile, new or edited (milestone 5, item 1). Each field says only whether
/// it's set: a value is replaced or cleared without the old one being read. "Show Values"
/// reads them after Face ID, and they're hidden whenever Threshold isn't in front, and gone
/// once it's in the background, as the release sheet's are.
struct ProfileForm: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let id: UUID?
    private let original: String
    @State private var label: String
    /// Edits not yet saved: a new value, or nil to clear the field.
    @State private var changes: [AutofillField: ProfileValue?]
    @State private var editing: Edited?
    @State private var shown: [AutofillField: ProfileValue]?
    @State private var failure: String?
    @State private var removing: Bool

    init(profile: DeliveryProfile?) {
        id = profile?.id
        original = profile?.label ?? ""
        label = profile?.label ?? ""
        changes = [:]
        editing = nil
        shown = nil
        failure = nil
        removing = false
    }

    /// The field being edited, for the sheet.
    struct Edited: Identifiable {
        let field: AutofillField
        var id: AutofillField { field }
    }

    var body: some View {
        let vault = link.vault
        let state = vault.state
        let held = Set(id.flatMap { state?.directory.profile($0) }?.fields ?? [])
        let refusal = vault.refusal(ofLabel: label, for: id)
        let isDefault = id != nil && id == state?.directory.defaultProfile
        Form {
            if let id, state?.faceChanged.contains(id) == true {
                Section {
                    Label("Face ID has changed since these values were saved. If Show Values can't read them, enter them again.",
                          systemImage: "faceid")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("profile.faceChanged")
                }
            }
            Section {
                TextField("Label, like Home or Studio", text: $label)
                    .accessibilityIdentifier("profile.label")
            } header: {
                Text("Label")
            } footer: {
                if let refusal, label != original {
                    Label(vault.says(refusal), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("profile.check")
                }
            }
            ForEach(AutofillField.groups, id: \.name) { group in
                Section(group.name) {
                    ForEach(group.fields, id: \.self) { field in
                        Button {
                            editing = Edited(field: field)
                        } label: {
                            LabeledContent {
                                Text(status(of: field, held: held))
                            } label: {
                                Text(field.name)
                            }
                        }
                        .tint(.primary)
                        .accessibilityIdentifier("field.\(field.rawValue)")
                        .swipeActions {
                            if held.contains(field) || changes[field] != nil {
                                Button("Clear", role: .destructive) { changes[field] = .some(nil) }
                            }
                        }
                    }
                }
            }
            if let id, !held.isEmpty {
                Section {
                    Button("Show Values", systemImage: "faceid") {
                        Task { await show(Array(held), of: id) }
                    }
                    .disabled(shown != nil)
                } footer: {
                    Text("Values show after Face ID, and hide whenever Threshold isn't in front.")
                }
            }
            if let id, !isDefault {
                Section {
                    Button("Remove Profile", role: .destructive) { removing = true }
                        .accessibilityIdentifier("profile.remove")
                }
                .confirmationDialog("Remove \(original)?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { remove(id) }
                } message: {
                    Text("Its values are deleted from this iPhone. Entries about it are kept.")
                }
            }
        }
        .navigationTitle(id == nil ? "New Profile" : original)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(refusal != nil || (id != nil && changes.isEmpty && label == original))
                    .accessibilityIdentifier("profile.save")
            }
        }
        .sheet(item: $editing) { edited in
            FieldEditor(field: edited.field) { value in changes[edited.field] = .some(value) }
        }
        .alert("Not Saved", item: $failure) { _ in
            Button("OK") {}
        } message: { failure in
            Text(failure)
        }
        .onChange(of: phase) { _, phase in
            // In the background the values go: the system keeps a snapshot of the screen.
            if phase == .background { shown = nil }
        }
    }

    /// What a field's row says: a value only after Face ID, and only while in front.
    private func status(of field: AutofillField, held: Set<AutofillField>) -> String {
        switch changes[field] {
        case .some(.some): return String(localized: "Changed")
        case .some(.none): return String(localized: "Cleared")
        case .none: break
        }
        if let value = shown?[field] {
            return phase == .active ? value.shown(as: field) : String(localized: "Hidden")
        }
        return held.contains(field) ? String(localized: "Set") : String(localized: "Not set")
    }

    private func show(_ fields: [AutofillField], of id: UUID) async {
        let context = LAContext()
        // Face ID only: no passcode in the prompt.
        context.localizedFallbackTitle = ""
        defer { context.invalidate() }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Show \(original)'s values")
            let values = try link.vault.values(fields.sorted(), of: id, context: context)
            shown = Dictionary(values.map { ($0.field, $0.value) }, uniquingKeysWith: { first, _ in first })
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return
        } catch is LAError {
            failure = String(localized: "Face ID didn't recognize you.")
        } catch {
            failure = String(localized: "These values can't be read with Face ID as it is now. Enter them again.")
        }
    }

    private func save() {
        do {
            try link.vault.saveProfile(id, label: label, changes: changes)
            dismiss()
        } catch VaultStore.Failure.refused(let refusal) {
            failure = link.vault.says(refusal)
        } catch {
            failure = "\(error)"
        }
    }

    private func remove(_ id: UUID) {
        do {
            try link.vault.removeProfile(id)
            dismiss()
        } catch {
            failure = "\(error)"
        }
    }
}

/// A field's new value, typed by the kind of value it holds. The old value isn't read.
struct FieldEditor: View {
    let field: AutofillField
    let done: (ProfileValue) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var date = Date()
    @State private var month = Calendar.current.component(.month, from: .now)
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var region = Locale.current.region?.identifier ?? "US"

    var body: some View {
        NavigationStack {
            Form {
                switch field.valueKind {
                case .text, .integer:
                    TextField(text: $text) { Text(field.name) }
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(field == .email ? .never : .words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("field.input")
                case .month:
                    Picker("Month", selection: $month) {
                        ForEach(1...12, id: \.self) { month in
                            Text(Calendar.current.monthSymbols[month - 1]).tag(month)
                        }
                    }
                    Picker("Year", selection: $year) {
                        ForEach(Self.thisYear...(Self.thisYear + 15), id: \.self) { year in
                            Text(verbatim: String(year)).tag(year)
                        }
                    }
                case .date:
                    DatePicker(selection: $date, displayedComponents: .date) { Text(field.name) }
                case .country:
                    Picker("Country", selection: $region) {
                        ForEach(Self.regions, id: \.code) { region in
                            Text(region.name).tag(region.code)
                        }
                    }
                }
            }
            .navigationTitle(Text(field.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let value {
                            done(value)
                            dismiss()
                        }
                    }
                    .disabled(value == nil)
                    .accessibilityIdentifier("field.done")
                }
            }
        }
    }

    /// The value as entered, or nil while it isn't one.
    private var value: ProfileValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field.valueKind {
        case .text:
            return trimmed.isEmpty ? nil : .text(trimmed)
        case .integer:
            return Int(trimmed).map(ProfileValue.integer)
        case .month:
            return .month(year: year, month: month)
        case .date:
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
            return .date(year: year, month: month, day: day)
        case .country:
            return Self.regions.first { $0.code == region }.map { .country(code: $0.code, name: $0.name) }
        }
    }

    private var keyboard: UIKeyboardType {
        switch field {
        case .email: .emailAddress
        case .tel, .telNational, .telCountryCode: .phonePad
        case .ccNumber, .ccCSC: .numberPad
        default: field.valueKind == .integer ? .numberPad : .default
        }
    }

    private static let thisYear = Calendar.current.component(.year, from: .now)

    /// Every country and region with a two-letter code, by name.
    private static let regions: [(code: String, name: String)] = Locale.Region.isoRegions
        .map(\.identifier)
        .filter { $0.count == 2 }
        .compactMap { code in Locale.current.localizedString(forRegionCode: code).map { (code, $0) } }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
