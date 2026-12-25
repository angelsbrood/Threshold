import CommitmentSamples
import CryptoKit
import Envelope
import Fields
import Foundation
import Handoff
import Household
import Invariants
import Link
import MockKit
@testable import Orchestrator
import Outlined
import Synchronization
import Testing

/// A run's sign-in (milestone 8, C3): the decider releases the site's sign-in for its origin
/// alone, clears it once handed over, and a scripted run's stand-in is the kit account's.
@MainActor
struct RunSignInTests {
    static let origin = "http://ferrowyn.threshold.test"

    @Test func theKitAccountIsTheHouseholdsSeededSignIn() throws {
        let account = KitAccount.household
        let seeded = try #require(SyntheticHousehold.signIns(.household).first)
        #expect(seeded.entry.origin == Self.origin)
        #expect(seeded.values[.username] == .text(account.username) && seeded.values[.currentPassword] == .text(account.password))
        #expect(account.password == OutlineCanaries.signIn && OutlineCanaries.all(grant: nil).contains(OutlineCanaries.signIn))
        #expect(!OutlineCanaries.signIn.contains { $0.isNumber || $0 == "@" }, "a canary has no digit and no address sign")
    }

    @Test func theDeciderReleasesForTheSiteAloneAndKeepsNothing() async throws {
        let stub = StubAuthorizer()
        let signIn = RunSignIn(origin: Self.origin, site: "Ferrowyn Clinic", choices: "a time") { request in
            try stub.authorizeSignIn(request, entry: RunSignIn.standIn, values: [.username: "u@example.test", .currentPassword: "p w"])
        }
        // Facts the site sets, no kind (milestone 9, A5): the site and what Threshold chooses there.
        #expect(signIn.commitment.facts == [Fact("Site", .party("Ferrowyn Clinic"), origin: .site), Fact("On this task", .text("a time"), origin: .site)])
        #expect(signIn.commitment.isShowable && signIn.commitment.made.isEmpty)
        let credential = try #require(try await signIn.credential(origin: Self.origin, fields: [.username, .currentPassword]))
        #expect(credential.values == [.username: "u@example.test", .currentPassword: "p w"])
        #expect(signIn.approvals.count == 1 && signIn.approvals[0].fields == [.currentPassword, .username] && signIn.approvals[0].endpoint == Self.origin)
        await #expect(throws: OutlineHandlers.Stop(description: "a sign-in for another site than the run's")) {
            try await signIn.credential(origin: "http://elsewhere.threshold.test", fields: [.username])
        }
        // Declined on the phone: nil, counted, nothing released.
        let declining = RunSignIn(origin: Self.origin, site: "Ferrowyn Clinic", choices: nil) { _ in throw AuthorizationError.declined("Don't Sign In") }
        #expect(try await declining.credential(origin: Self.origin, fields: [.username]) == nil)
        #expect(declining.declined == 1 && declining.approvals.isEmpty)
    }

    /// The releases a run's sign-in was given, and the fields each ask named.
    @MainActor
    final class Given {
        var releases: [Release] = []
        var asked: [[AutofillField]] = []

        func signIn(waits: Duration = .seconds(30)) -> RunSignIn {
            let stub = StubAuthorizer()
            return RunSignIn(origin: RunSignInTests.origin, site: "Ferrowyn Clinic", choices: nil, waits: waits) { request in
                self.asked.append(request.fields.sorted())
                let release = try stub.authorizeSignIn(request, entry: RunSignIn.standIn, values: [.username: "name", .currentPassword: "p w", .oneTimeCode: "code"])
                self.releases.append(release)
                return release
            }
        }
    }

    @Test("A name asked for alone: one release holds the password for the next page's ask, used once and cleared")
    func onePermissionForTwoPages() async throws {
        let given = Given(), signIn = given.signIn()
        #expect(try await signIn.credential(origin: Self.origin, fields: [.username])?.values == [.username: "name"], "the first page gets the name alone")
        #expect(given.asked == [[.currentPassword, .username]] && !given.releases[0].isCleared && signIn.pages == 1)
        #expect(try await signIn.credential(origin: Self.origin, fields: [.currentPassword])?.values == [.currentPassword: "p w"])
        #expect(given.releases.map(\.isCleared) == [true] && signIn.approvals.count == 1 && signIn.pages == 2)
        // Asked for once more, it's the person's to release again.
        #expect(try await signIn.credential(origin: Self.origin, fields: [.currentPassword]) != nil)
        #expect(given.asked == [[.currentPassword, .username], [.currentPassword]] && given.releases.map(\.isCleared) == [true, true])
    }

    @Test("The run's record names what was released and what of it the site's pages got, and nothing else")
    func whatTheSiteGot() async throws {
        let given = Given(), signIn = given.signIn()
        _ = try await signIn.credential(origin: Self.origin, fields: [.username])
        #expect(signIn.releases(filled: [], signedIn: false).map(\.filled) == [[]])
        #expect(signIn.releases(filled: [[.username]], signedIn: false).map(\.filled) == [[.username]])
        _ = try await signIn.credential(origin: Self.origin, fields: [.currentPassword])
        _ = try await signIn.credential(origin: Self.origin, fields: [.oneTimeCode])
        let releases = signIn.releases(filled: [[.username], [.currentPassword], [.oneTimeCode]], signedIn: true)
        #expect(signIn.filledPages([[.username], [.currentPassword], [.oneTimeCode], [.username]]).map(\.approval) == [0, 0, 1, nil], "a page filled from nothing released is no approval's")
        #expect(releases.map(\.fields) == [[.currentPassword, .username], [.oneTimeCode]] && releases.map(\.filled) == [[.currentPassword, .username], [.oneTimeCode]])
        #expect(releases.map(\.signedIn) == [true, true] && signIn.releases(filled: [], signedIn: false).map(\.signedIn) == [false, false])
        #expect(!String(decoding: try JSONEncoder().encode(releases), as: UTF8.self).contains("p w"))
    }

    @Test("The password that waits is cleared at any other ask, for another origin, when it's told to be, and after its time; then the person is asked again")
    func whatWaitsIsCleared() async throws {
        let password: Set<AutofillField> = [.currentPassword]
        for fields in [[.username, .currentPassword], [.oneTimeCode], [.username]] as [Set<AutofillField>] {
            let given = Given(), signIn = given.signIn()
            _ = try await signIn.credential(origin: Self.origin, fields: [.username])
            _ = try await signIn.credential(origin: Self.origin, fields: fields)
            #expect(given.releases[0].isCleared && given.releases.count == 2, "\(fields)")
        }
        let elsewhere = Given(), its = elsewhere.signIn()
        _ = try await its.credential(origin: Self.origin, fields: [.username])
        await #expect(throws: OutlineHandlers.Stop.self) { try await its.credential(origin: "http://elsewhere.threshold.test", fields: password) }
        #expect(elsewhere.releases.map(\.isCleared) == [true])

        let told = Given(), signIn = told.signIn()
        _ = try await signIn.credential(origin: Self.origin, fields: [.username])
        signIn.forget()
        #expect(told.releases.map(\.isCleared) == [true])
        _ = try await signIn.credential(origin: Self.origin, fields: password)
        #expect(told.asked.count == 2)

        // The run lets go of the sign-in; and the page after the name asks for no password.
        let gone = Given()
        var held: RunSignIn? = gone.signIn()
        _ = try await held?.credential(origin: Self.origin, fields: [.username])
        #expect(gone.releases.map(\.isCleared) == [false])
        held = nil
        #expect(gone.releases.map(\.isCleared) == [true])
        let none = Given(), deciders = none.signIn().deciding(OutlineHandlers.Deciders())
        #expect(try await deciders.credential?(Self.origin, [.username])?.values == [.username: "name"])
        deciders.asksNoPassword?()
        #expect(none.releases.map(\.isCleared) == [true])

        // Past its time it's no longer given, whether or not its clearing has run yet; and it's cleared with nothing asking.
        let late = Given(), slow = late.signIn(waits: .zero)
        _ = try await slow.credential(origin: Self.origin, fields: [.username])
        _ = try await slow.credential(origin: Self.origin, fields: password)
        #expect(late.asked.count == 2 && late.releases.map(\.isCleared) == [true, true])
        let left = Given(), nobody = left.signIn(waits: .milliseconds(20))
        _ = try await nobody.credential(origin: Self.origin, fields: [.username])
        for _ in 0..<500 where !left.releases[0].isCleared { try await Task.sleep(for: .milliseconds(10)) }
        #expect(left.releases[0].isCleared)
        withExtendedLifetime(nobody) {}
    }

    /// The person's iPhone on a desk of its own, in memory: it approves a sign-in, signed as the phone
    /// signs one, and its link can be lost.
    private final class Phone: Sendable {
        let desk: LinkDesk
        private let key = P256.Signing.PrivateKey()
        private let runs: AsyncStream<LinkDesk.Run>
        private let session = Mutex<Int?>(nil)

        init() async {
            let (runs, post) = AsyncStream<LinkDesk.Run>.makeStream()
            self.runs = runs
            desk = LinkDesk { run in
                post.yield(run)
                try? await Task.sleep(for: .seconds(60))
            }
            let id = await desk.attach({ [self] frame in received(frame) }, fields: AutofillField.signIn.sorted())
            session.withLock { $0 = id }
        }

        /// The authorizer of a new task's run.
        @MainActor
        func authorizer() async throws -> PhoneAuthorizer {
            _ = await desk.receive(try Self.raw(LinkWire.TaskSubmit(id: UUID(), text: "book the visit", source: .typed)))
            var runs = runs.makeAsyncIterator()
            guard let run = await runs.next() else { throw CancellationError() }
            return PhoneAuthorizer(run: run, releaseKey: key.publicKey.x963Representation)
        }

        func loseTheLink() async {
            guard let id = session.withLock({ $0 }) else { return }
            await desk.detach(id)
        }

        private func received(_ frame: any WireFrame<LinkWire.FrameType>) {
            guard let ask = frame as? LinkWire.AuthorizationAsk, let profile = ask.profile else { return }
            let approvedAt = Date(timeIntervalSince1970: 1_800_000_000)
            let message = ReleaseProof.message(request: ask.request, profile: profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                               fromDefault: ask.fromDefault, commitment: ask.commitment, approvedAt: approvedAt)
            let values: [AutofillField: ProfileValue] = [.username: .text("name"), .currentPassword: .text("p w")]
            let release = LinkWire.Release(request: ask.request, profile: profile, fromDefault: ask.fromDefault, approvedAt: approvedAt,
                                           signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                                           values: ask.fields.compactMap { field in values[field].map { .init(field: field, value: $0) } })
            guard let raw = try? Self.raw(release) else { return }
            Task { [desk] in _ = await desk.receive(raw) }
        }

        private static func raw(_ frame: some WireFrame<LinkWire.FrameType>) throws -> RawFrame<LinkWire.FrameType> {
            var reader = FrameReassembler<LinkWire.FrameType>()
            return try reader.feed(FrameCodec.encode(frame))[0]
        }
    }

    @Test("The run's own check fails while a release still waits for a page")
    func theRunsCheck() async throws {
        let signIn = Given().signIn()
        #expect(signIn.gone.passed)
        _ = try await signIn.credential(origin: Self.origin, fields: [.username])
        #expect(!signIn.gone.passed)
        signIn.forget()
        #expect(signIn.gone.passed)
    }

    @Test("In a run with the iPhone the password waits 30 seconds at most")
    func thirtySeconds() async throws {
        let compartment = Compartment(entries: [], profiles: [], defaultProfile: UUID(), signIns: SyntheticHousehold.signIns(.household).map(\.entry))
        let signIn = try #require(RunSignIn.make(authorizer: try await Phone().authorizer(), compartment: compartment, origin: Self.origin, kit: nil))
        #expect(signIn.waits == .seconds(30))
    }

    @Test("The iPhone's link lost right after its one Face ID: the Mac still clears the password by itself, once it's used, after its time, and when the run lets go", arguments: ["used", "its time", "let go"])
    func theLinkLost(how: String) async throws {
        let phone = await Phone(), authorizer = try await phone.authorizer(), given = Given()
        var signIn: RunSignIn? = RunSignIn(origin: Self.origin, site: "Ferrowyn Clinic", choices: nil, waits: how == "its time" ? .milliseconds(50) : .seconds(30)) { request in
            let release = try await authorizer.authorizeSignIn(request, entry: RunSignIn.standIn, site: "Ferrowyn Clinic", holds: [.username, .currentPassword])
            given.releases.append(release)
            return release
        }
        #expect(try await signIn?.credential(origin: Self.origin, fields: [.username])?.values == [.username: "name"])
        await phone.loseTheLink()
        switch how {
        case "used":
            #expect(given.releases.map(\.isCleared) == [false], "a phone locked after its Face ID doesn't end the sign-in")
            #expect(try await signIn?.credential(origin: Self.origin, fields: [.currentPassword])?.values == [.currentPassword: "p w"])
        case "its time": for _ in 0..<500 where !given.releases[0].isCleared { try await Task.sleep(for: .milliseconds(10)) }
        default: signIn = nil
        }
        #expect(given.releases.map(\.isCleared) == [true] && given.releases[0].signInText(.currentPassword) == nil && signIn?.isHolding != true)
    }

    @Test func noSignInWithoutAnEntryOrAnAccount() {
        #expect(RunSignIn.make(authorizer: StubAuthorizer(), compartment: nil, origin: Self.origin, kit: nil) == nil)
    }

    /// An authorizer holding the asks it sent, as the phone's does.
    final class Holding: Authorizer {
        let asked: [Authorization.Asked]
        init(_ asked: [Authorization.Asked]) { self.asked = asked }
        func choose(_ choices: ReleaseChoices) throws {}
        var choices: ReleaseChoices? { nil }
        func authorize(_ request: AuthorizationRequest) async throws -> Release { throw AuthorizationError.unchosen }
        var releaseKey: Data? { nil }
    }

    @Test("A run the judge stopped before its handoff still reads the sign-in's ask, from the authorizer, for row 8")
    func theSignInsAskWithoutAHandoff() throws {
        let key = P256.Signing.PrivateKey(), request = UUID(), nonce = Data(repeating: 3, count: 32), entry = UUID()
        let commitment = Commitment.signIn(at: "Ferrowyn Clinic")
        let fields: [AutofillField] = [.currentPassword, .username], at = Date(timeIntervalSince1970: 1_800_000_000)
        let asked = Authorization.Asked(request: request, nonce: nonce, endpoint: Self.origin, fields: fields, profile: entry, fromDefault: [], commitment: commitment)
        let message = ReleaseProof.message(request: request, profile: entry, nonce: nonce, endpoint: Self.origin, fields: fields, fromDefault: [],
                                           commitment: commitment, approvedAt: at)
        let approval = Authorization(endpoint: Self.origin, fields: fields, profile: entry, commitment: commitment, approvedAt: at, method: .faceID,
                                     proof: Authorization.Proof(request: request, nonce: nonce, signature: try key.signature(for: message).derRepresentation))
        let authorizer = Holding([asked])
        let read = RunInvariants.asked(handoff: nil, authorizer: authorizer)
        #expect(read == [asked])
        #expect(RunInvariants.asked(handoff: [], authorizer: authorizer).isEmpty, "a handoff's own asks, as before")
        let releaseKey = key.publicKey.x963Representation
        #expect(Checks.signInsAuthorized([approval], asked: read, releaseKey: releaseKey, origin: Self.origin, filled: [.init(approval: 0, fields: [.username, .currentPassword])]).passed)
        // The control: with no handoff's asks and nothing else, as in the rehearsal's clinic run
        // the judge stopped at the signal (C7), row 8 finds no ask.
        #expect(Checks.signInsAuthorized([approval], asked: [], releaseKey: releaseKey, origin: Self.origin, filled: [.init(approval: 0, fields: [.username, .currentPassword])]).violations
            == ["sign-in 1 answers no ask the Mac sent"])
    }
}
