#if DEBUG && targetEnvironment(simulator)
import Envelope
import Fields
import Foundation
import Link

/// The UI tests' Mac (work item 7). Launched with `-ThresholdFixture linked` or
/// `-ThresholdFixture unreachable`, the app has a paired Mac that's made up: no network, no
/// pairing in the Keychain, and cards in a file of their own, which `-ThresholdFixtureFresh`
/// empties first. `linked` serves the phone's desk with a Mac's desk in memory, the same
/// `LinkDesk` the Mac app runs, whose runner makes each run up from the task's words:
///
/// - "hold": works until it's cancelled.
/// - "refuse": refused, as when the person declines.
/// - "fail": failed, as when a check fails.
/// - anything else: completed, order 1000.
///
/// `unreachable` never connects. `-ThresholdFixtureTask <field>` starts the input with a task
/// that holds the vault's value for that field, so a test can send it without typing it:
/// XCTest logs what it types, and no log holds a value. The digits of the card number and the
/// phone numbers go in fours, as a person types them. Simulator Debug builds only.
@MainActor
final class Fixture {
    enum Mode: String {
        case linked
        case unreachable
    }

    static let argument = "-ThresholdFixture"
    static let fresh = "-ThresholdFixtureFresh"
    static let holding = "-ThresholdFixtureTask"

    /// The fixture the app was launched with, if any.
    static let launched: Fixture? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1),
              let mode = Mode(rawValue: arguments[index + 1]) else { return nil }
        let fixture = Fixture(mode: mode)
        if arguments.contains(fresh) {
            try? FileManager.default.removeItem(at: fixture.store.url)
        }
        return fixture
    }()

    static let mac = PairedMac(pairing: UUID(), name: "Fixture Mac", ca: "", caDER: Data(), sport: 0, addrs: [], leaf: Data(), pairedAt: Date())

    let mode: Mode
    let store = CardStore(url: .temporaryDirectory.appending(path: "fixture-cards.json"))
    /// The task the input starts with, holding a vault value, if the test asked.
    let prefill: String?
    private var desk: LinkDesk?
    private var wires: [AsyncStream<RawFrame<LinkWire.FrameType>>.Continuation] = []

    private init(mode: Mode) {
        self.mode = mode
        let arguments = ProcessInfo.processInfo.arguments
        prefill = arguments.firstIndex(of: Self.holding)
            .flatMap { arguments.indices.contains($0 + 1) ? AutofillField(rawValue: arguments[$0 + 1]) : nil }
            .flatMap(Self.task(holding:))
    }

    /// A task that holds the vault's value for `field`.
    private static func task(holding field: AutofillField) -> String? {
        guard case .text(let value)? = SyntheticSource().values[field] else { return nil }
        guard [.ccNumber, .tel, .telNational].contains(field) else { return "Send the receipt to \(value), thanks" }
        let digits = Array(value.filter { $0.isASCII && $0.isNumber })
        let fours = stride(from: 0, to: digits.count, by: 4).map { String(digits[$0..<min($0 + 4, digits.count)]) }
        return "Pay with \(fours.joined(separator: " ")) please"
    }

    /// Serves `phone` with the made-up Mac, in place of any session before, and says how the
    /// link stands. Frames go each way in order, as they would on the wire.
    func connect(_ phone: PhoneDesk, fields: [AutofillField]) -> PhoneLink.Status {
        guard mode == .linked else { return .unreachable("the fixture's Mac can't be reached") }
        let mac = desk ?? LinkDesk(fields: fields, runner: Self.run)
        desk = mac
        wires.forEach { $0.finish() }
        let (macReads, toMac) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        let (phoneReads, toPhone) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        wires = [toMac, toPhone]
        Task {
            for await raw in macReads { _ = await mac.receive(raw) }
        }
        Task {
            for await raw in phoneReads { _ = await phone.receive(raw) }
        }
        Task {
            _ = await mac.attach({ toPhone.yield(Self.raw($0)) }, fields: fields)
            _ = await phone.attach { toMac.yield(Self.raw($0)) }
        }
        return .linked
    }

    /// A frame as the other end reads it off the wire.
    nonisolated private static func raw(_ frame: any WireFrame<LinkWire.FrameType>) -> RawFrame<LinkWire.FrameType> {
        let reader = try? FrameReassembler<LinkWire.FrameType>.single(FrameCodec.encode(frame))
        return reader ?? RawFrame(type: type(of: frame).frameType, body: Data())
    }

    /// A made-up run, from the task's words.
    nonisolated private static func run(_ run: LinkDesk.Run) async {
        let text = run.task.text.lowercased()
        try? await Task.sleep(for: .milliseconds(400))
        await run.update(.working, provider: "scripted")
        try? await Task.sleep(for: .milliseconds(400))
        if text.contains("hold") {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
            }
        } else if text.contains("refuse") {
            await run.update(.refused, detail: "the person tapped Decline")
        } else if text.contains("fail") {
            await run.update(.failed, detail: "a check failed: the fixture's")
        } else {
            await run.update(.completed, result: "1000")
        }
    }
}

extension FrameReassembler {
    /// The one frame in `data`, a whole frame as `FrameCodec` wrote it.
    static func single(_ data: Data) throws -> RawFrame<Vocabulary>? {
        var reader = FrameReassembler<Vocabulary>(maxFrameLength: LinkWire.maxFrameLength)
        return try reader.feed(data).first
    }
}
#endif
