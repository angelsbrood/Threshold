import Envelope
import Foundation
import Virtualization

/// Gives each task its own clean room: an APFS clone of the golden disk, booted with no
/// network device, whose only way out is the egress proxy across the virtio socket.
/// `withRoom` runs the room's whole life, and its cleanup runs on every exit path.
@MainActor
public final class RoomManager {
    /// The guest helper's vsock port: the narrow door. The helper sends `Ready` once
    /// Chromium's window is mapped, then answers `Screenshot` and `Act` frames.
    public static let helperPort: UInt32 = 6000

    public struct Settings: Sendable {
        public var golden: URL
        public var rooms: URL
        public var cpuCount: Int
        public var memorySize: UInt64
        public var egress: EgressPolicy
        public var readyTimeout: Duration
        /// Patterns that must never be in what the host sends a room (`Room.outbound`).
        public var outboundPatterns: [String]

        public init(
            golden: URL,
            rooms: URL,
            cpuCount: Int = 4,
            memorySize: UInt64 = 4 << 30,
            egress: EgressPolicy = EgressPolicy(),
            readyTimeout: Duration = .seconds(60),
            outboundPatterns: [String] = []
        ) {
            self.golden = golden
            self.rooms = rooms
            self.cpuCount = cpuCount
            self.memorySize = memorySize
            self.egress = egress
            self.readyTimeout = readyTimeout
            self.outboundPatterns = outboundPatterns
        }
    }

    /// Task rooms' folder names start with this. Image builds and probes use their own.
    public static let roomPrefix = "room-"

    public let settings: Settings
    /// Rooms whose owners had gone, removed when this manager was made.
    public let swept: [String]

    public init(settings: Settings) {
        self.settings = settings
        swept = RoomDirectory.sweep(settings.rooms)
    }

    /// Clones, boots and waits for a room, runs `body` with it, then stops the room and
    /// deletes it, whether `body` returns, throws or is cancelled. `beforeDelete`, if given,
    /// runs once the VM is off and before its folder and disk clone are deleted, such as to
    /// scan the clone (`Room.disk`).
    public func withRoom<T>(beforeDelete: (@MainActor (Room) async -> Void)? = nil, _ body: @MainActor (Room) async throws -> T) async throws -> T {
        let room = try await open()
        do {
            let result = try await body(room)
            await room.close(beforeDelete: beforeDelete)
            return result
        } catch {
            await room.close(beforeDelete: beforeDelete)
            throw error
        }
    }

    private func open() async throws -> Room {
        let clock = ContinuousClock()
        let opened = clock.now
        let directory = try RoomDirectory.create(in: settings.rooms, prefix: Self.roomPrefix)
        var machine: CleanRoom?
        do {
            let disk = directory.url.appending(path: "disk.raw")
            try DiskClone.make(from: settings.golden, at: disk)
            let cloned = clock.now
            let vm = try CleanRoom(configuration: RoomConfiguration(
                disk: disk,
                efiVariableStore: directory.url.appending(path: "efi-vars"),
                console: directory.url.appending(path: "console.log"),
                cpuCount: settings.cpuCount,
                memorySize: settings.memorySize
            ))
            machine = vm
            // Listening before the VM starts, so the guest can never connect ahead of the proxy.
            let egress = EgressProxy(policy: settings.egress)
            try vm.listen(port: EgressProxy.vsockPort) { egress.serve($0) }
            let starting = clock.now
            try await vm.start()
            let started = clock.now
            let (door, hello) = try await HelperDoor.open(vm, port: Self.helperPort, until: opened + settings.readyTimeout)
            let ready = clock.now
            return Room(
                directory: directory,
                machine: vm,
                egress: egress,
                watch: TrafficWatch(patterns: settings.outboundPatterns),
                door: door,
                ready: hello,
                timings: Room.Timings(
                    clone: opened.duration(to: cloned),
                    start: starting.duration(to: started),
                    ready: starting.duration(to: ready),
                    total: opened.duration(to: ready)
                )
            )
        } catch {
            await machine?.stop(grace: .zero)
            directory.remove()
            throw error
        }
    }
}

/// One task's clean room, from the helper's ready line until `close()`.
@MainActor
public final class Room {
    public struct Timings: Sendable {
        /// The room's folder and its disk clone.
        public var clone: Duration
        /// Virtualization's `start()`.
        public var start: Duration
        /// Time-to-ready: from `start()` until the helper reports Chromium's window.
        public var ready: Duration
        /// From the room's folder being made until ready.
        public var total: Duration
        /// Stopping the VM, once closed.
        public var stop: Duration?
        /// Deleting the clone and the room's folder, once closed.
        public var delete: Duration?
    }

    private let directory: RoomDirectory
    private var machine: CleanRoom?
    private let egress: EgressProxy
    private let watch: TrafficWatch
    private var door: DoorConnection?

    /// What the helper said when the door opened: Chromium's window and the screen's size.
    public private(set) var ready: Door.Ready
    public private(set) var timings: Timings
    /// Whether the room's folder was deleted, once closed.
    public private(set) var removed: Bool?

    init(directory: RoomDirectory, machine: CleanRoom, egress: EgressProxy, watch: TrafficWatch, door: DoorConnection, ready: Door.Ready, timings: Timings) {
        self.directory = directory
        self.machine = machine
        self.egress = egress
        self.watch = watch
        self.door = door
        self.ready = ready
        self.timings = timings
    }

    public var id: String { directory.id }
    public var folder: URL { directory.url }
    public var lockFile: URL { directory.lockURL }
    public var console: URL { folder.appending(path: "console.log") }
    /// The room's disk clone, until the room is deleted.
    public var disk: URL { folder.appending(path: "disk.raw") }
    /// Every frame the host has sent the room on the door and the DevTools relay, and how
    /// often each of the manager's `outboundPatterns` turned up in them.
    public var outbound: TrafficWatch.Snapshot { watch.snapshot }
    /// Every connection the room asked the egress proxy for, and what happened.
    public var egressLog: [String] { egress.log }
    /// The same, with each one's time, host and port.
    public var egressEntries: [EgressProxy.Entry] { egress.entries }
    /// From now on the room reaches only `endpoint`, and its open tunnels anywhere else are
    /// cut. The handoff calls it at the seal.
    @discardableResult
    public func narrowEgress(to endpoint: String) -> EgressProxy.Narrowing { egress.narrow(to: endpoint) }
    /// The narrowing, once the room has been narrowed.
    public var egressNarrowing: EgressProxy.Narrowing? { egress.narrowing }
    /// The running VM's devices; nil once closed.
    public var devices: CleanRoom.Devices? { machine?.devices }
    public var isStopped: Bool { machine?.isStopped ?? true }

    /// Opens a connection to a port the guest listens on.
    public func connect(port: UInt32) async throws -> VZVirtioSocketConnection {
        guard let machine else { throw CleanRoomError.closed }
        return try await machine.connect(port: port)
    }

    /// The screen, as a PNG at the size the helper reported in `Ready`.
    public func screenshot() async throws -> Door.Image {
        let image = try await request(Door.Screenshot(), timeout: .seconds(15)).decode(Door.Image.self)
        guard image.png.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else {
            throw CleanRoomError.helper("the screenshot isn't a PNG")
        }
        guard image.width == ready.width, image.height == ready.height else {
            throw CleanRoomError.helper("the screenshot is \(image.width)×\(image.height), not \(ready.width)×\(ready.height)")
        }
        return image
    }

    /// Performs one action. It's checked here first, and again by the helper.
    @discardableResult
    public func act(_ action: Door.Action) async throws -> Door.ActResult {
        try action.validate(width: ready.width, height: ready.height)
        let timeout = Duration.milliseconds(action.expectedMilliseconds) + .seconds(10)
        return try await request(Door.Act(action), timeout: timeout).decode(Door.ActResult.self)
    }

    /// Opens a connection to the helper's DevTools relay (`DevTools.port`). The relay serves
    /// one connection at a time: while another is open, this one gets the relay's error.
    /// Close the session when done with it.
    public func openDevTools() async throws -> DevToolsSession {
        guard let machine else { throw CleanRoomError.closed }
        let connection = try await machine.connect(port: DevTools.port)
        // A duplicate the session owns: the connection object closes its own descriptor when it goes.
        let descriptor = dup(connection.fileDescriptor)
        connection.close()
        guard descriptor >= 0 else { throw CleanRoomError.helper("dup failed: \(String(cString: strerror(errno)))") }
        return DevToolsSession(descriptor: descriptor, watch: watch)
    }

    /// Lifts the DevTools lockdown (`DevTools.liftPort`), and returns the guest's answer:
    /// "lifted", or "already lifted". Chromium applies it once its policy settles, about 5 s
    /// later, so retry the attach until then. There's no way to put the lockdown back.
    public func liftLockdown(timeout: Duration = .seconds(10)) async throws -> String {
        guard let machine else { throw CleanRoomError.closed }
        let connection = try await machine.connect(port: DevTools.liftPort)
        defer { connection.close() }
        let fd = connection.fileDescriptor
        let data = try await Task.detached { try FileDescriptorIO.readToEnd(fd, timeout: timeout) }.value
        let answer = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard answer == "lifted" || answer == "already lifted" else {
            throw CleanRoomError.helper("the lockdown's lift answered \"\(answer)\"")
        }
        return answer
    }

    /// Closes the room's door and opens a separate connection to the helper, for checking
    /// how it treats a peer that breaks the protocol. The room's next request reopens its own.
    public func openRawDoor() async throws -> DoorConnection {
        guard let machine else { throw CleanRoomError.closed }
        door?.close()
        door = nil
        return try await HelperDoor.open(machine, port: RoomManager.helperPort, until: .now + .seconds(15)).0
    }

    /// Sends a request on the door, reopening it first if it broke, and returns the answer.
    /// An `ErrorFrame` answer throws.
    private func request(_ frame: some WireFrame<Door.FrameType>, timeout: Duration) async throws -> RawFrame<Door.FrameType> {
        guard let machine else { throw CleanRoomError.closed }
        let current: DoorConnection
        if let door, !door.isBroken {
            current = door
        } else {
            let (reopened, hello) = try await HelperDoor.open(machine, port: RoomManager.helperPort, until: .now + .seconds(15))
            door = reopened
            ready = hello
            current = reopened
        }
        let answer = try await current.exchange(frame, timeout: timeout, watch: watch)
        if answer.type == .errorFrame {
            throw CleanRoomError.helper((try? answer.decode(Door.ErrorFrame.self).message) ?? "an unreadable error")
        }
        return answer
    }

    /// Closes the door, forces the VM off, lets it go, runs `beforeDelete`, and deletes the
    /// room's folder and disk clone.
    func close(beforeDelete: (@MainActor (Room) async -> Void)? = nil) async {
        guard let machine else { return }
        door?.close()
        door = nil
        let clock = ContinuousClock()
        let stopping = clock.now
        await machine.stop(grace: .zero)
        self.machine = nil
        timings.stop = stopping.duration(to: clock.now)
        await beforeDelete?(self)
        let deleting = clock.now
        removed = directory.remove()
        timings.delete = deleting.duration(to: clock.now)
    }
}
