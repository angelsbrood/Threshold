import CleanRoom
import Envelope
import Foundation
import Handoff
import Loop
import Outlined

/// The room a run drives (milestone 6 breadth, item 4): a clean room, or in the tests a fake
/// that serves the mock sites' pages with no VM. A run reads its room only through this: its
/// screen, its egress and the narrowing, the lockdown's lift, and the browser the handoff fills.
@MainActor
public protocol RunRoom: Screen {
    var id: String { get }
    var ready: Door.Ready { get }
    var timings: Room.Timings { get }
    /// Whether its folder and clone were deleted, once it's closed; nil before.
    var removed: Bool? { get }
    var isStopped: Bool { get }
    /// Every frame the host sent into it, searched for what must never cross.
    var outbound: TrafficWatch.Snapshot { get }
    var egressLog: [String] { get }
    var egressEntries: [EgressProxy.Entry] { get }
    var egressNarrowing: EgressProxy.Narrowing? { get }
    /// From now on, it reaches only `endpoint`, and its open tunnels anywhere else are cut.
    @discardableResult
    func narrowEgress(to endpoint: String) -> EgressProxy.Narrowing
    /// Its disk clone, scanned once it's off; nil for a room with none (the tests' fake), whose
    /// run checks no clone: that check is a clean room's.
    var clone: URL? { get }
    /// Whether its screen shows the browser as a person would see it, so on-device text
    /// recognition can read the filled form. A fake's screen shows nothing, so its handoff
    /// takes no local frame: that check is a clean room's.
    var rendersPages: Bool { get }
    /// Lifts the browser's DevTools lockdown, once the provider is sealed and gone, and answers
    /// "lifted" or "already lifted", as the guest's lift does.
    func liftLockdown(timeout: Duration) async throws -> String
    /// The browser, for the handoff, once the lockdown is lifted; `rowWords` as `DevToolsBrowser` has it.
    func openBrowser(rowWords: Bool) async throws -> any RoomBrowser
    /// The real page behind an outlined run (DESIGN-Outline, section 5): the pipe attached once
    /// the lockdown is lifted, and `url` opened with `Page.navigate`. A room with no pipe refuses.
    /// `forms` hears each form its pages send, from the first page on.
    func openOutlinePage(url: String, forms: FormWatch?) async throws -> any OutlinePage
    /// The page an agent works on with its forms held (milestone 9, stepping in): the pipe attached once the lockdown is
    /// lifted, for a made-up site alone (`RunHold.refusal`). A room with no pipe refuses.
    func openFormHold() async throws -> any FormHold
}

extension RunRoom {
    public func openOutlinePage(url: String, forms: FormWatch?) async throws -> any OutlinePage {
        throw CleanRoomError.helper("this room has no DevTools pipe for an outline")
    }

    public func openFormHold() async throws -> any FormHold {
        throw CleanRoomError.helper("this room has no DevTools pipe to hold a form by")
    }
}

/// The browser the handoff fills through: DevTools, in a clean room.
public protocol RoomBrowser: FillerBrowser {
    /// Waits until the browser lets the handoff in, and says how many attempts it refused.
    func waitUntilAllowed(timeout: Duration) async throws -> Int
    /// `expression`'s value in the one top-level page at `origin`.
    func evaluate(at origin: String, _ expression: String) async throws -> JSONValue?
    /// Brings the one top-level page at `origin` to the front.
    func activate(_ origin: String) async throws
    func close()
}

/// Opens a room for a run, runs `body` with it, then stops and deletes it however `body` ends.
/// `beforeDelete` runs once the room is off and before its clone is deleted.
@MainActor
public protocol RoomOpener {
    func withRunRoom<T>(beforeDelete: (@MainActor (any RunRoom) async -> Void)?, _ body: @MainActor (any RunRoom) async throws -> T) async throws -> T
}

extension Room: RunRoom {
    public var clone: URL? { disk }
    public var rendersPages: Bool { true }

    public func openBrowser(rowWords: Bool) async throws -> any RoomBrowser {
        DevToolsRoomBrowser(try await openDevTools(), rowWords: rowWords)
    }

    public func openOutlinePage(url: String, forms: FormWatch?) async throws -> any OutlinePage {
        let session = try await openDevTools()
        do {
            try await forms?.listen(on: session)
            return try await DevToolsOutlineSite.open(session, url: url)
        } catch {
            session.close()
            throw error
        }
    }

    public func openFormHold() async throws -> any FormHold {
        let session = try await openDevTools()
        do {
            return try await DevToolsFormHold.open(session)
        } catch {
            session.close()
            throw error
        }
    }
}

extension RoomManager: RoomOpener {
    public func withRunRoom<T>(beforeDelete: (@MainActor (any RunRoom) async -> Void)?, _ body: @MainActor (any RunRoom) async throws -> T) async throws -> T {
        var scan: (@MainActor (Room) async -> Void)?
        if let beforeDelete { scan = { (room: Room) in await beforeDelete(room) } }
        return try await withRoom(beforeDelete: scan) { (room: Room) in try await body(room) }
    }
}

/// A clean room's browser: its DevTools session, which the filler fills through.
final class DevToolsRoomBrowser: RoomBrowser {
    let session: DevToolsSession
    private let filler: DevToolsBrowser

    init(_ session: DevToolsSession, rowWords: Bool) {
        self.session = session
        filler = DevToolsBrowser(session, rowWords: rowWords)
    }

    func pages() async throws -> [BrowserPage] { try await filler.pages() }
    func open(_ page: BrowserPage) async throws -> any FillerPage { try await filler.open(page) }

    func waitUntilAllowed(timeout: Duration) async throws -> Int {
        try await DevToolsBrowser.waitUntilAllowed(session, timeout: timeout)
    }

    func evaluate(at origin: String, _ expression: String) async throws -> JSONValue? {
        try await session.evaluate(at: origin, expression)
    }

    func activate(_ origin: String) async throws {
        try await session.send("Target.activateTarget", ["targetId": .string(try await session.page(at: origin).id)])
    }

    func close() { session.close() }
}
