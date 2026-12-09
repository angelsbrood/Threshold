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
/// whose check passes a release from the profile and split asked, and refuses any other.
@MainActor
struct ContextExchangeTests {
    static let endpoint = "http://shop.threshold.test"
    /// The mock shop's checkout asks for these ten.
    static let checkout: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]
    static let household = HouseholdFile.synthetic.compartment
    static let studio = SyntheticHousehold.studio

    /// The Mac's run: reads the context, asks which profile, shows the draw, and asks for the
    /// checkout's fields from the profile answered. Returns what happened, in words.
    static func run(_ run: LinkDesk.Run, releaseKey: Data) async -> String {
        do {
            let context = PhoneContext(run: run)
            let compartment = try await context.compartment()
            let question = DrawQuestion(profiles: compartment.profiles.map(\.id), sensitive: compartment.entries.filter(\.sensitive).map(\.id))
            let answer = try await context.ask(question)
            await context.show(DrawLine(drawn: answer.allowed, profile: answer.profile, stayed: compartment.entries.count - answer.allowed.count,
                                        heldBack: compartment.heldBack))
            guard let choice = answer.profile.flatMap(compartment.choice) else { return "no choice" }
            let authorizer = PhoneAuthorizer(run: run, releaseKey: releaseKey)
            try authorizer.choose(choice)
            let release = try await authorizer.authorize(AuthorizationRequest(endpoint: endpoint, fields: checkout, commitment: .shirt))
            defer { release.clear() }
            let authorization = release.authorization
            await run.update(.completed, result: "1000")
            return "released \(authorization.fields.count) from \(authorization.profile == studio ? "Studio" : "another"), "
                + "\(authorization.fromDefault.count) from the default; Studio's address \(release.value(for: .streetAddress) == SyntheticHousehold.studioValues[.streetAddress]), "
                + "Home's email \(release.value(for: .email) == SyntheticProfile.values[.email])"
        } catch {
            return "\(error)"
        }
    }

    /// Runs a task to its release, the phone answering Studio and releasing as `signs` says:
    /// the profile and split it names and signs, given the ask.
    static func exchange(signs: @escaping @Sendable (LinkWire.AuthorizationAsk) -> (UUID, [AutofillField]) = { ($0.profile, $0.fromDefault) })
        async throws -> (outcome: String?, card: LinkWire.Card?) {
        let key = P256.Signing.PrivateKey()
        let outcomes = Collected<String>()
        let pipe = await DeskPipe { run in
            outcomes.add(await Self.run(run, releaseKey: key.publicKey.x963Representation))
        }
        let phone = pipe.phone
        let events = Events(phone.events)
        try await phone.submit("buy a white t-shirt", source: .typed)
        guard case .contextAsk(let contextAsk)? = await events.next({ if case .contextAsk = $0 { true } else { false } }) else { return (nil, nil) }
        #expect(try await phone.grant(contextAsk.request, compartment: household) == nil)
        guard case .question(let question)? = await events.next({ if case .question = $0 { true } else { false } }) else { return (nil, nil) }
        try await phone.answer(question.request, DrawAnswer(profile: studio))
        guard case .ask(let ask)? = await events.next({ if case .ask = $0 { true } else { false } }) else { return (nil, nil) }
        #expect(ask.profile == studio && ask.label == "Studio" && ask.fromDefault == [.ccCSC, .ccExp, .ccName, .ccNumber, .email])
        let (profile, fromDefault) = signs(ask)
        let approvedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let message = ReleaseProof.message(request: ask.request, profile: profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                           fromDefault: fromDefault, commitment: ask.commitment, approvedAt: approvedAt)
        let values = ask.fields.compactMap { field in
            (fromDefault.contains(field) || profile != studio ? SyntheticProfile.values : SyntheticHousehold.studioValues)[field]
                .map { LinkWire.ReleasedValue(field: field, value: $0) }
        }
        try await phone.release(ask.request, profile: profile, fromDefault: fromDefault, approvedAt: approvedAt,
                                signature: try key.signature(for: message).derRepresentation, values: values)
        let deadline = ContinuousClock.now + .seconds(5)
        while outcomes.all.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))
        return (outcomes.all.first, await phone.heldCards.first)
    }

    @Test func aReleaseFromTheProfileAnsweredWithTheDefaultFillingTheRestPasses() async throws {
        let (outcome, card) = try await Self.exchange()
        #expect(outcome == "released 10 from Studio, 5 from the default; Studio's address true, Home's email true")
        #expect(card?.draw == DrawLine(drawn: [], profile: Self.studio, stayed: 13))
        #expect(card?.state == .completed)
    }

    /// The wrong-profile control: a phone that signs Home when Studio was asked, or another
    /// split, is refused by the Mac's check, though its signature is good over what it says.
    @Test(arguments: [
        (SyntheticProfile.id, [AutofillField]()),
        (SyntheticHousehold.studio, [AutofillField.email]),
        (SyntheticHousehold.grans, [AutofillField.ccCSC, .ccExp, .ccName, .ccNumber, .email]),
    ])
    func aReleaseFromAnotherProfileOrSplitIsRefused(profile: UUID, fromDefault: [AutofillField]) async throws {
        let (outcome, _) = try await Self.exchange { _ in (profile, fromDefault) }
        #expect(outcome == "\(AuthorizationError.unverified("it was released from another profile than the one asked"))")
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
