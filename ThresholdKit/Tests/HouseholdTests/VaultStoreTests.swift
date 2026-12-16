import Fields
import Foundation
import Household
import Testing

/// The vault's logic over a Keychain that behaves as the iPhone's (milestone 5, item 1).
struct VaultStoreTests {
    let items = FakeVaultItems()
    var store: VaultStore { VaultStore(items: items) }
    let services = VaultServices.product
    static let faceA = Data([1, 2, 3])
    static let faceB = Data([4, 5, 6])

    func profileItems() -> [String: FakeVaultItems.Item] {
        items.items(services(.profiles))
    }

    /// Every value the vault holds, decoded: the tests' view, which the store never has.
    func heldValues() throws -> [(account: String, value: ProfileValue)] {
        try profileItems().map { ($0.key, try JSONDecoder().decode(ProfileValue.self, from: $0.value.data)) }
    }

    @Test func aNewVaultSeedsTheSyntheticProfileAsItsDefault() throws {
        let state = try store.open(faceState: Self.faceA)
        #expect(state.directory.defaultProfile == SyntheticHousehold.home)
        #expect(state.directory.profiles.map(\.label) == ["Home"])
        #expect(state.defaultFields == SyntheticProfile.fields.sorted())
        #expect(state.directory.seeds == [.profile])
        #expect(profileItems().count == SyntheticProfile.values.count)
        #expect(profileItems().values.allSatisfy { $0.guarded && $0.seed })
        #expect(state.digest.held(in: "to 77 Lanternwick Quay")?.profile == SyntheticHousehold.home)
        #expect(state.context.isEmpty)
    }

    /// The vault before milestone 5 held the synthetic profile under one service: it's deleted
    /// when there's no directory yet, and never again.
    @Test func theOldVaultIsReplacedOnce() throws {
        let legacy = try #require(services.legacy)
        items.put(Data("old".utf8), service: legacy, account: "email", seed: false, guarded: true)
        _ = try store.open(faceState: nil)
        #expect(items.items(legacy).isEmpty)
        items.put(Data("old".utf8), service: legacy, account: "email", seed: false, guarded: true)
        _ = try store.open(faceState: nil)
        #expect(items.items(legacy).count == 1, "with a directory, the old service isn't touched")
    }

    @Test func entriesAreSavedCheckedAndRemoved() throws {
        var state = try store.open(faceState: nil)
        let entry = ContextEntry(text: "  My shoe size is 42.  ", kind: .size)
        state = try store.save(entry, in: state)
        #expect(try store.open(faceState: nil).context.map(\.text) == ["My shoe size is 42."])
        #expect(throws: VaultStore.Failure.refused(.holds(.streetAddress, profile: SyntheticHousehold.home))) {
            try store.save(ContextEntry(text: "Ship to 77 Lanternwick Quay"), in: state)
        }
        #expect(throws: VaultStore.Failure.noSuchProfile) {
            try store.save(ContextEntry(text: "For the cabin", profile: UUID()), in: state)
        }
        #expect(try store.open(faceState: nil).context.count == 1, "a refused entry isn't written")
        state = try store.removeEntry(entry.id, in: state)
        #expect(try store.open(faceState: nil).context.isEmpty)
    }

    @Test func aWrittenProfileIsIndexedAndChecked() throws {
        var state = try store.open(faceState: Self.faceA)
        let saved = try store.saveProfile(nil, label: "Cabin", changes: [
            .name: .text("Ottoline Quaxby"), .streetAddress: .text("5 Heronsgate Lane"), .postalCode: .text("94133"),
        ], faceState: Self.faceA, in: state)
        state = saved.state
        let reopened = try store.open(faceState: Self.faceA)
        #expect(reopened.directory.profile(saved.id)?.fields == [.name, .postalCode, .streetAddress])
        #expect(reopened.directory.profile(saved.id)?.origin == .written)
        #expect(reopened.digest.held(in: "deliver to 5 heronsgate lane") == .init(field: .streetAddress, profile: saved.id))
        #expect(reopened.digest.held(in: "for Ottoline Quaxby")?.profile == SyntheticHousehold.home, "a shared value names the default first")
        #expect(throws: VaultStore.Failure.refused(.repeatsLabel)) {
            try store.saveProfile(nil, label: "cabin", changes: [:], faceState: nil, in: reopened)
        }
        #expect(throws: VaultStore.Failure.refused(.holds(.streetAddress, profile: saved.id))) {
            try store.saveProfile(nil, label: "5 Heronsgate Lane", changes: [:], faceState: nil, in: reopened)
        }
        // Clearing a field removes its item and its forms.
        state = try store.saveProfile(saved.id, label: "Cabin", changes: [.streetAddress: nil], faceState: Self.faceA, in: reopened).state
        #expect(state.digest.held(in: "deliver to 5 heronsgate lane") == nil)
        #expect(profileItems()[VaultServices.account(saved.id, .streetAddress)] == nil)
        #expect(try store.open(faceState: Self.faceA).directory.profile(saved.id)?.fields == [.name, .postalCode])
    }

    @Test func theDefaultStaysAndARemovedProfilesEntriesAreUnlinked() throws {
        var state = try store.open(faceState: nil)
        #expect(throws: VaultStore.Failure.defaultProfile) { try store.removeProfile(SyntheticHousehold.home, in: state) }
        let saved = try store.saveProfile(nil, label: "Cabin", changes: [.streetAddress: .text("5 Heronsgate Lane")], faceState: nil, in: state)
        state = try store.save(ContextEntry(text: "The cabin has no doorbell.", kind: .delivery, profile: saved.id), in: saved.state)
        state = try store.removeProfile(saved.id, in: state)
        let reopened = try store.open(faceState: nil)
        #expect(reopened.directory.profile(saved.id) == nil)
        #expect(reopened.context.map(\.profile) == [nil])
        #expect(reopened.digest.held(in: "5 Heronsgate Lane") == nil)
        #expect(profileItems().keys.allSatisfy { !$0.hasPrefix(saved.id.uuidString) })
    }

    /// What the directory names but isn't there is dropped at the next open, and the digest
    /// keeps only what the directory names.
    @Test func openingReconcilesWithWhatsThere() throws {
        _ = try store.open(faceState: nil)
        items.remove(service: services(.profiles), account: VaultServices.account(SyntheticHousehold.home, .email))
        let state = try store.open(faceState: nil)
        #expect(!state.defaultFields.contains(.email))
        // The address still holds the given name: what's gone is the email itself.
        #expect(state.digest.held(in: "ottoline.quaxby@example.test")?.field == .givenName)
        #expect(state.digest.held(in: "77 Lanternwick Quay") != nil)
    }

    /// Pairing again replaces the seed and keeps the person's entries, profiles and edits.
    @Test func pairingAgainKeepsWhatThePersonWrote() throws {
        var state = try store.open(faceState: Self.faceA)
        state = try store.seed(.household, faceState: Self.faceA, in: state)
        state = try store.save(ContextEntry(text: "I take a size 42 shoe.", kind: .size), in: state)
        let cabin = try store.saveProfile(nil, label: "Cabin", changes: [.streetAddress: .text("5 Heronsgate Lane")], faceState: Self.faceA, in: state)
        state = try store.saveProfile(SyntheticHousehold.home, label: "Home", changes: [.email: .text("o.quaxby.home@example.test")],
                                      faceState: Self.faceA, in: cabin.state).state
        var edited = try #require(state.context.first { $0.origin == .seed })
        edited.text = "I like gifts wrapped in plain green paper."
        state = try store.save(edited, in: state)

        let paired = try store.pairAgain(faceState: Self.faceB, in: state)
        #expect(paired.context.filter { $0.origin == .written }.map(\.text).sorted() == ["I like gifts wrapped in plain green paper.", "I take a size 42 shoe."])
        #expect(paired.context.filter { $0.origin == .seed }.count == SyntheticHousehold.entries(.household).count - 1)
        #expect(paired.directory.profile(cabin.id)?.fields == [.streetAddress])
        #expect(paired.directory.profiles.count == 4)
        #expect(paired.defaultFields == SyntheticProfile.fields.sorted())
        #expect(paired.digest.held(in: "o.quaxby.home@example.test")?.field == .email)
        #expect(paired.digest.held(in: "ottoline.quaxby@example.test")?.field == .givenName, "the seed didn't overwrite the person's edit")
        let values = try heldValues()
        #expect(values.contains { $0.account == VaultServices.account(SyntheticHousehold.home, .email) && $0.value == .text("o.quaxby.home@example.test") })
        #expect(profileItems()[VaultServices.account(SyntheticHousehold.home, .email)]?.seed == false)
        #expect(profileItems()[VaultServices.account(SyntheticHousehold.home, .name)]?.seed == true)
    }

    /// The sign-ins compartment (milestone 8, C3): the household's seed writes the clinic's
    /// sign-in behind Face ID, one item per field, and the directory names the entry and its
    /// fields, never a value; pairing again writes it anew.
    @Test func theHouseholdSeedsItsSignIn() throws {
        var state = try store.seed(.household, faceState: Self.faceA, in: try store.open(faceState: Self.faceA))
        let entry = try #require(state.directory.signIn(origin: "http://ferrowyn.threshold.test"))
        #expect(entry.id == SyntheticHousehold.clinicSignIn && entry.site == "Ferrowyn Clinic" && entry.fields == [.currentPassword, .username])
        let held = items.items(services(.signIns))
        #expect(Set(held.keys) == [VaultServices.account(entry.id, .username), VaultServices.account(entry.id, .currentPassword)])
        #expect(held.values.allSatisfy { $0.guarded && $0.seed })
        let directory = String(decoding: try JSONEncoder().encode(state.directory), as: UTF8.self)
        #expect(!directory.contains(SyntheticHousehold.signInCanary) && !directory.contains("wren.tally"), "the directory holds no value")
        #expect(try state.grant().get().signIn(origin: entry.origin) == entry)
        state = try store.pairAgain(faceState: Self.faceB, in: state)
        #expect(state.directory.signIns == [entry] && items.items(services(.signIns)).count == 2)
        // A vault with the profile's seed alone has none.
        let bare = VaultStore(items: FakeVaultItems())
        #expect(try bare.open(faceState: nil).directory.signIns == nil)
    }

    /// The control: deleting by service, as pairing did before milestone 5, wipes them.
    @Test func deletingByServiceWipesWhatThePersonWrote() throws {
        var state = try store.open(faceState: nil)
        state = try store.save(ContextEntry(text: "I take a size 42 shoe."), in: state)
        try items.deleteAll(service: services(.context))
        #expect(try store.open(faceState: nil).context.isEmpty)
    }

    /// A profile written under another Face ID state is flagged until it's read with Face ID
    /// or written whole again; a partial edit keeps the flag.
    @Test func aChangedFaceStateFlagsWhatWasWrittenBefore() throws {
        var state = try store.open(faceState: Self.faceA)
        let cabin = try store.saveProfile(nil, label: "Cabin", changes: [.name: .text("Ottoline Quaxby"), .streetAddress: .text("5 Heronsgate Lane")],
                                          faceState: Self.faceA, in: state)
        state = try store.open(faceState: Self.faceB)
        #expect(state.faceChanged == [SyntheticHousehold.home, cabin.id])
        #expect(try store.open(faceState: nil).faceChanged.isEmpty, "with no Face ID state, nothing is flagged")
        state = try store.saveProfile(cabin.id, label: "Cabin", changes: [.streetAddress: .text("6 Heronsgate Lane")], faceState: Self.faceB, in: state).state
        #expect(state.faceChanged.contains(cabin.id), "a partial edit keeps the flag")
        state = try store.saveProfile(cabin.id, label: "Cabin", changes: [.name: .text("O. Quaxby"), .streetAddress: .text("6 Heronsgate Lane")],
                                      faceState: Self.faceB, in: state).state
        #expect(!state.faceChanged.contains(cabin.id))
        state = try store.confirmFace(SyntheticHousehold.home, faceState: Self.faceB, in: state)
        #expect(try store.open(faceState: Self.faceB).faceChanged.isEmpty)
    }

    /// An entry written before a profile held its words is flagged once it does.
    @Test func anEntryIsFlaggedWhenAProfileComesToHoldIt() throws {
        var state = try store.open(faceState: nil)
        state = try store.save(ContextEntry(text: "The cabin is on Heronsgate Lane."), in: state)
        #expect(state.flagged.isEmpty)
        let cabin = try store.saveProfile(nil, label: "Cabin", changes: [.addressLevel2: .text("Heronsgate Lane")], faceState: nil, in: state)
        #expect(cabin.state.flagged.values.first == .holds(.addressLevel2, profile: cabin.id))
    }

    /// The grant (milestone 5, item 2): the seeded household whole; then an entry that comes to
    /// hold a profile's value is left out and counted; and a label that does grants nothing.
    @Test func theGrantLeavesOutWhatHoldsAParticularNow() throws {
        var state = try store.seed(.household, faceState: nil, in: try store.open(faceState: nil))
        let whole = try state.grant().get()
        var seeded = HouseholdFile.synthetic.compartment
        seeded.signIns = SeedSet.allCases.flatMap(SyntheticHousehold.signIns).map(\.entry)
        #expect(whole == seeded, "the seed's grant is the seed's household file, with the seed's sign-ins (C3)")
        state = try store.save(ContextEntry(text: "The cabin is on Heronsgate Lane."), in: state)
        #expect(try state.grant().get().entries.count == 14)
        let cabin = try store.saveProfile(nil, label: "Cabin", changes: [.addressLevel2: .text("Heronsgate Lane")], faceState: nil, in: state)
        let granted = try cabin.state.grant().get()
        #expect(granted.entries.count == 13 && granted.heldBack == 1)
        #expect(!granted.entries.contains { $0.text.contains("Heronsgate") })
        #expect(granted.profiles.map(\.label) == ["Home", "Studio", "Gran's", "Cabin"])
        // A label can't be written holding a value, but one can come to: a profile's value
        // changes to the label's words.
        let named = try store.saveProfile(nil, label: "Brassmoor Annex", changes: [.name: .text("Ottoline Quaxby")], faceState: nil, in: cabin.state)
        #expect(throws: Never.self) { try named.state.grant().get() }
        let holding = try store.saveProfile(cabin.id, label: "Cabin", changes: [.addressLine2: .text("Brassmoor Annex")], faceState: nil, in: named.state)
        #expect(holding.state.grant() == .failure(.label))
    }

    /// A step cut short at any change never leaves a value the digest doesn't know.
    @Test func aStepCutShortNeverHidesAValue() throws {
        for cut in 0..<12 {
            let items = FakeVaultItems()
            let store = VaultStore(items: items)
            var state = try store.open(faceState: nil)
            let cabin = try store.saveProfile(nil, label: "Cabin", changes: [.streetAddress: .text("5 Heronsgate Lane")], faceState: nil, in: state)
            state = cabin.state
            items.failAt(cut)
            _ = try? store.saveProfile(cabin.id, label: "Cabin", changes: [
                .streetAddress: nil, .name: .text("Philippa Moorcroft"), .addressLevel2: .text("Gullwater Strand"),
            ], faceState: nil, in: state)
            _ = try? store.pairAgain(faceState: nil, in: state)
            items.failAt(nil)
            let reopened = try store.open(faceState: nil)
            for (account, item) in items.items(VaultServices.product(.profiles)) {
                let value = try JSONDecoder().decode(ProfileValue.self, from: item.data)
                guard case .text(let text) = value, text.count >= 8 else { continue }
                #expect(reopened.digest.held(in: text) != nil, "cut at \(cut): \(account) isn't known to the digest")
            }
            for profile in reopened.directory.profiles {
                for field in profile.fields {
                    #expect(items.items(VaultServices.product(.profiles))[VaultServices.account(profile.id, field)] != nil, "cut at \(cut)")
                }
            }
        }
    }

    /// The checks' services never touch the product's.
    @Test func theChecksLeaveThePersonsVaultAlone() throws {
        var state = try store.open(faceState: nil)
        state = try store.save(ContextEntry(text: "I take a size 42 shoe."), in: state)
        let before = VaultServices.Service.allCases.map { items.items(services($0)) }
        var lines: [String] = []
        #expect(VaultChecks.run(items, faceState: nil) { lines.append($0) })
        #expect(VaultServices.Service.allCases.map { items.items(services($0)) } == before)
        #expect(lines.allSatisfy { $0.hasPrefix("PASS ") }, "\(lines.filter { !$0.hasPrefix("PASS ") })")
    }
}
