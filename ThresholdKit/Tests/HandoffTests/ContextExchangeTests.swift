import CryptoKit
import Envelope
import Fields
import Foundation
@testable import Handoff
import Household
import Link
import Synchronization
import Testing

/// Both desks in memory, every frame passed through its encoding, in order each way.
private final class DeskPipe: Sendable {
    let mac: LinkDesk
    let phone = PhoneDesk()
    private let pumps: [Task<Void, Never>]

    init(runner: @escaping LinkDesk.Runner) async {
        mac = LinkDesk(runner: runner)
        let (toPhone, postToPhone) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        let (toMac, postToMac) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        _ = await mac.attach({ frame in if let raw = try? FakePhone.raw(frame) { postToPhone.yield(raw) } }, fields: [])
        _ = await phone.attach { frame in if let raw = try? FakePhone.raw(frame) { postToMac.yield(raw) } }
        pumps = [
            Task { [phone] in for await raw in toPhone { _ = await phone.receive(raw) } },
            Task { [mac] in for await raw in toMac { _ = await mac.receive(raw) } },
        ]
    }

    deinit {
        pumps.forEach { $0.cancel() }
    }
}

/// The whole exchange of milestone 5's item 2, as the Mac app runs it: the context through
/// `PhoneContext`, the question, the draw line, and the release through `PhoneAuthorizer`,
/// whose check passes a release from the profile the ask suggests, or one the person picked among
/// those it offers (milestone 9), and refuses any other.
@MainActor
struct ContextExchangeTests {
    static let endpoint = "http://shop.threshold.test"
    /// The mock shop's checkout asks for these ten.
    static let checkout: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]
    static let household = HouseholdFile.synthetic.compartment
    nonisolated static let home = SyntheticHousehold.home, studio = SyntheticHousehold.studio, grans = SyntheticHousehold.grans

    /// The Mac's run: reads the context, asks about the ask-first entries, shows the draw, and asks
    /// for the checkout's fields, suggesting `profile` (nil: the draw isn't sure) and offering every
    /// profile. Returns what happened, in words.
    static func run(_ run: LinkDesk.Run, releaseKey: Data, suggesting profile: UUID?) async -> String {
        do {
            let context = PhoneContext(run: run)
            let compartment = try await context.compartment()
            let answer = try await context.ask(DrawQuestion(sensitive: compartment.entries.filter(\.sensitive).map(\.id)))
            await context.show(DrawLine(drawn: answer.allowed, profile: profile, stayed: compartment.entries.count - answer.allowed.count,
                                        heldBack: compartment.heldBack))
            guard let choices = compartment.choices(suggesting: profile) else { return "no choice" }
            let authorizer = PhoneAuthorizer(run: run, releaseKey: releaseKey)
            try authorizer.choose(choices)
            let release = try await authorizer.authorize(AuthorizationRequest(endpoint: endpoint, fields: checkout, commitment: .shirt, whose: choices.rows(requiring: checkout)))
            defer { release.clear() }
            let authorization = release.authorization
            await run.update(.completed, result: "1000")
            let labels = [home: "Home", studio: "Studio", grans: "Gran's"]
            let picked = authorization.pick.map { pick in "picked, " + (pick.suggested.map { "\(labels[$0] ?? "another") suggested" } ?? "none suggested") }
            return "released \(authorization.fields.count) from \(labels[authorization.profile] ?? "another"), "
                + "\(authorization.fromDefault.count) from the default, \(picked ?? "as suggested"); Studio's address \(release.value(for: .streetAddress) == SyntheticHousehold.studioValues[.streetAddress]), "
                + "Home's email \(release.value(for: .email) == SyntheticProfile.values[.email])"
        } catch {
            return "\(error)"
        }
    }

    /// Runs a task to its release, the Mac suggesting `profile` and the phone releasing as `signs`
    /// says: the profile, the split and the pick it names and signs, given the ask.
    static func exchange(suggesting profile: UUID? = studio,
                         signs: @escaping @Sendable (LinkWire.AuthorizationAsk) -> (UUID, [AutofillField], Authorization.Pick?) = { ($0.profile ?? UUID(), $0.fromDefault, nil) })
        async throws -> (outcome: String?, card: LinkWire.Card?) {
        let key = P256.Signing.PrivateKey()
        let outcomes = Collected<String>()
        let pipe = await DeskPipe { run in
            outcomes.add(await Self.run(run, releaseKey: key.publicKey.x963Representation, suggesting: profile))
        }
        let phone = pipe.phone
        let events = Events(phone.events)
        try await phone.submit("buy a white t-shirt", source: .typed)
        guard case .contextAsk(let contextAsk)? = await events.next({ if case .contextAsk = $0 { true } else { false } }) else { return (nil, nil) }
        #expect(try await phone.grant(contextAsk.request, compartment: household) == nil)
        guard case .question(let question)? = await events.next({ if case .question = $0 { true } else { false } }) else { return (nil, nil) }
        try await phone.answer(question.request, DrawAnswer())
        guard case .ask(let ask)? = await events.next({ if case .ask = $0 { true } else { false } }) else { return (nil, nil) }
        // Each profile's own row, and the suggestion's fields as the ask's own; with none, no label
        // and no split say which was likeliest.
        #expect(ask.profile == profile && ask.label == (profile == studio ? "Studio" : profile == home ? "Home" : nil))
        #expect(ask.fromDefault == (profile == studio ? [.ccCSC, .ccExp, .ccName, .ccNumber, .email] : []))
        #expect(ask.whose?.map(\.profile) == [home, studio, grans])
        let (released, fromDefault, pick) = signs(ask)
        let approvedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let message = ReleaseProof.message(request: ask.request, profile: released, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                           fromDefault: fromDefault, commitment: ask.commitment, pick: pick, approvedAt: approvedAt)
        let values = ask.fields.compactMap { field in
            (fromDefault.contains(field) || released != studio ? SyntheticProfile.values : SyntheticHousehold.studioValues)[field]
                .map { LinkWire.ReleasedValue(field: field, value: $0) }
        }
        try await phone.release(ask.request, profile: released, fromDefault: fromDefault, approvedAt: approvedAt,
                                signature: try key.signature(for: message).derRepresentation, values: values)
        let deadline = ContinuousClock.now + .seconds(5)
        while outcomes.all.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))
        return (outcomes.all.first, await phone.heldCards.first)
    }

    @Test func aReleaseFromTheProfileSuggestedWithTheDefaultFillingTheRestPasses() async throws {
        let (outcome, card) = try await Self.exchange()
        #expect(outcome == "released 10 from Studio, 5 from the default, as suggested; Studio's address true, Home's email true")
        #expect(card?.draw == DrawLine(drawn: [], profile: Self.studio, stayed: 13))
        #expect(card?.state == .completed)
    }

    /// The person's own choice: a change from what the draw suggested, or a pick where it wasn't
    /// sure, passes with the fields and split the ask gives that profile, and its mark signed.
    @Test(arguments: [(SyntheticHousehold.home, "Home suggested"), (nil, "none suggested")] as [(UUID?, String)])
    func aReleaseFromTheProfileThePersonPickedPasses(suggested: UUID?, said: String) async throws {
        let (outcome, card) = try await Self.exchange(suggesting: suggested) { ask in
            let terms = ask.terms(from: Self.studio)
            return (Self.studio, terms?.fromDefault ?? [], terms?.pick)
        }
        #expect(outcome == "released 10 from Studio, 5 from the default, picked, \(said); Studio's address true, Home's email true")
        #expect(card?.draw?.profile == suggested, "the card named nobody the draw wasn't sure of")
    }

    /// The wrong-profile controls, each good over what it says: a split that isn't the profile's, a
    /// profile the ask didn't offer, and a profile the phone changed to without saying the person did,
    /// or said was picked when it's what was suggested.
    @Test(arguments: [
        (SyntheticHousehold.studio, [AutofillField.email], nil, "it was released from another profile than the ones asked"),
        (UUID(), [], Authorization.Pick(suggested: SyntheticHousehold.studio), "it was released from another profile than the ones asked"),
        (SyntheticHousehold.home, [], nil, "its signature isn't the paired release key's over this ask"),
        (SyntheticHousehold.home, [], Authorization.Pick(suggested: nil), "its signature isn't the paired release key's over this ask"),
        (SyntheticHousehold.studio, [.ccCSC, .ccExp, .ccName, .ccNumber, .email], Authorization.Pick(suggested: SyntheticHousehold.studio),
         "its signature isn't the paired release key's over this ask"),
    ] as [(UUID, [AutofillField], Authorization.Pick?, String)])
    func aReleaseFromAnotherProfileOrSplitIsRefused(profile: UUID, fromDefault: [AutofillField], pick: Authorization.Pick?, why: String) async throws {
        let (outcome, _) = try await Self.exchange { _ in (profile, fromDefault, pick) }
        #expect(outcome == "\(AuthorizationError.unverified(why))")
    }
}

/// A phone desk's events, read one by one.
private final class Events: @unchecked Sendable {
    private var iterator: AsyncStream<PhoneDesk.Event>.AsyncIterator

    init(_ stream: AsyncStream<PhoneDesk.Event>) {
        iterator = stream.makeAsyncIterator()
    }

    /// The next event `match` takes, skipping the rest, or nil after 5 seconds.
    func next(_ match: @escaping @Sendable (PhoneDesk.Event) -> Bool) async -> PhoneDesk.Event? {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            let event = await withTaskGroup(of: PhoneDesk.Event?.self) { group in
                group.addTask { [self] in await iterator.next() }
                group.addTask { try? await Task.sleep(for: .seconds(5)); return nil }
                defer { group.cancelAll() }
                return await group.next() ?? nil
            }
            guard let event else { return nil }
            if match(event) { return event }
        }
        return nil
    }
}

final class Collected<T: Sendable>: Sendable {
    private let values = Mutex<[T]>([])
    func add(_ value: T) { values.withLock { $0.append(value) } }
    var all: [T] { values.withLock { $0 } }
}
