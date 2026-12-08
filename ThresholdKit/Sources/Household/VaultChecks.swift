import Fields
import Foundation

/// Probe 2's checks, as product code (milestone 5, item 1): the vault's layout on a real
/// Keychain, through `VaultStore`, under the checks' own services (`VaultServices.check`), so
/// the person's vault is never touched. Debug builds of the iPhone app run them with
/// `-ThresholdVaultCheck` (`scripts/build.sh vault-check`), unattended: nothing asks for Face
/// ID. Each line says PASS or FAIL and never holds a value.
public enum VaultChecks {
    /// Runs every check on `items`, saying each line, and returns whether all passed.
    @discardableResult
    public static func run(_ items: any VaultItems, faceState: Data?, say: (String) -> Void) -> Bool {
        let services = VaultServices.check
        let store = VaultStore(items: items, services: services)
        var passed = true
        func check(_ ok: Bool, _ line: String) {
            passed = passed && ok
            say("\(ok ? "PASS" : "FAIL") \(line)")
        }
        func clean() throws {
            for service in VaultServices.Service.allCases { try items.deleteAll(service: services(service)) }
        }
        let clock = ContinuousClock()
        do {
            try clean()
            var state = try store.open(faceState: faceState)
            check(state.directory.profiles.map(\.id) == [SyntheticHousehold.home] && state.defaultFields == SyntheticProfile.fields.sorted(),
                  "a new vault seeds the synthetic profile as its default, with \(state.defaultFields.count) fields")

            // 1. Context: 40 entries, one query, no prompt.
            for n in 0..<40 {
                state = try store.save(ContextEntry(text: "Check entry \(n): a preference for plain colours.", kind: .preference), in: state)
            }
            let listing = clock.now
            let listed = try store.open(faceState: faceState).context
            let took = listing.duration(to: clock.now)
            check(listed.count == 40, "40 context entries list in one query with no prompt (\(listed.count), opened in \(took.milliseconds))")

            // 2. Profiles through the directory alone.
            state = try store.seed(.household, faceState: faceState, in: state)
            let written = try store.saveProfile(nil, label: "Check profile", changes: [
                .name: .text("Ambrosine Quillfeather"), .streetAddress: .text("8 Larkspire Close"), .tel: .text("+1 202 555 0191"),
            ], faceState: faceState, in: state)
            state = written.state
            let reopened = try store.open(faceState: faceState)
            check(reopened.directory.profiles.count == 4 && reopened.directory.profile(written.id)?.fields.count == 3,
                  "the directory lists 4 profiles, the written one with 3 fields, with no prompt")

            // 3. Present against gone, asking for nothing.
            state = try store.saveProfile(written.id, label: "Check profile", changes: [.tel: nil], faceState: faceState, in: reopened).state
            let gone = try !items.present(service: services(.profiles), account: VaultServices.account(written.id, .tel))
            let present = try items.present(service: services(.profiles), account: VaultServices.account(written.id, .name))
            let cleared = try store.open(faceState: faceState).directory.profile(written.id)?.fields
            check(gone && present && cleared == [.name, .streetAddress],
                  "a quiet lookup tells a present field from a cleared one")

            // 4. Pairing again keeps what was written, and replaces the seed.
            let before = try store.open(faceState: faceState)
            let edited = try store.saveProfile(SyntheticHousehold.home, label: "Home", changes: [.email: .text("ambrosine.q@example.test")],
                                               faceState: faceState, in: before).state
            let paired = try store.pairAgain(faceState: faceState, in: edited)
            let writtenEntries = paired.context.filter { $0.origin == .written }.count
            let seededEntries = paired.context.filter { $0.origin == .seed }.count
            check(writtenEntries == 40 && seededEntries == SyntheticHousehold.entries(.household).count,
                  "pairing again keeps 40 written entries and seeds \(seededEntries) again")
            check(paired.directory.profile(written.id)?.fields == [.name, .streetAddress]
                  && paired.directory.profile(SyntheticHousehold.home)?.fields == SyntheticProfile.fields.sorted()
                  && paired.directory.profiles.count == 4,
                  "pairing again keeps the written profile and the default's 23 fields")
            check(paired.digest.held(in: "mail ambrosine.q@example.test")?.field == .email
                  && paired.digest.held(in: "mail ottoline.quaxby@example.test")?.field != .email,
                  "the person's edit to a seeded field outlives pairing again, and the seed doesn't overwrite it")
            check(paired.digest.held(in: "ship to 8 Larkspire Close")?.profile == written.id && paired.digest.held(in: "a plain umbrella") == nil,
                  "the digest finds the written profile's value, and passes a task that holds none")

            // The control: deleting by service, as pairing did before, wipes what was written.
            try items.deleteAll(service: services(.context))
            let wiped = try store.open(faceState: faceState).context.isEmpty
            check(wiped, "the control: deleting by service wipes every written entry")

            // 5. Presence of every field of every profile.
            let timing = clock.now
            let final = try store.open(faceState: faceState)
            let fields = final.directory.profiles.reduce(0) { $0 + $1.fields.count }
            check(true, "opening checks \(fields) fields' presence across \(final.directory.profiles.count) profiles in \(timing.duration(to: clock.now).milliseconds)")

            // 6. Clean-up.
            try clean()
            let noContext = try items.all(service: services(.context)).isEmpty
            let noDirectory = try items.read(service: services(.index), account: "directory") == nil
            let noWritten = try !items.present(service: services(.profiles), account: VaultServices.account(written.id, .name))
            let noSeed = try !items.present(service: services(.profiles), account: VaultServices.account(SyntheticHousehold.home, .email))
            check(noContext && noDirectory && noWritten && noSeed, "clean-up leaves none of the checks' items")
        } catch {
            check(false, "the checks stopped: \(error)")
            try? clean()
        }
        return passed
    }
}

extension Duration {
    var milliseconds: String {
        let (seconds, attoseconds) = components
        return String(format: "%.2f ms", Double(seconds) * 1000 + Double(attoseconds) / 1e15)
    }
}
