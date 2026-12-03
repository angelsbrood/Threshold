import Foundation
import Virtualization

/// Gives each task its own clean room: an APFS clone of the golden disk, booted with no
/// network device, whose only way out is the egress proxy across the virtio socket.
/// `withRoom` runs the room's whole life, and its cleanup runs on every exit path.
@MainActor
public final class RoomManager {
    /// The guest helper's vsock port. Until work item 4 it answers each connection with
    /// one line, `threshold-guest ready window=<id>`, once Chromium's window is mapped.
    public static let helperPort: UInt32 = 6000

    public struct Settings: Sendable {
        public var golden: URL
        public var rooms: URL
        public var cpuCount: Int
        public var memorySize: UInt64
        public var egress: EgressPolicy
        public var readyTimeout: Duration

        public init(
            golden: URL,
            rooms: URL,
            cpuCount: Int = 4,
            memorySize: UInt64 = 4 << 30,
            egress: EgressPolicy = EgressPolicy(),
            readyTimeout: Duration = .seconds(60)
        ) {
            self.golden = golden
            self.rooms = rooms
            self.cpuCount = cpuCount
            self.memorySize = memorySize
            self.egress = egress
            self.readyTimeout = readyTimeout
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
    /// deletes it, whether `body` returns, throws or is cancelled.
    public func withRoom<T>(_ body: @MainActor (Room) async throws -> T) async throws -> T {
        let room = try await open()
        do {
            let result = try await body(room)
            await room.close()
            return result
        } catch {
            await room.close()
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
            let line = try await HelperReadiness.wait(vm, port: Self.helperPort, until: opened + settings.readyTimeout)
            let ready = clock.now
            return Room(
                directory: directory,
                machine: vm,
                egress: egress,
                readyLine: line,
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

    public let readyLine: String
    public private(set) var timings: Timings
    /// Whether the room's folder was deleted, once closed.
    public private(set) var removed: Bool?

    init(directory: RoomDirectory, machine: CleanRoom, egress: EgressProxy, readyLine: String, timings: Timings) {
        self.directory = directory
        self.machine = machine
        self.egress = egress
        self.readyLine = readyLine
        self.timings = timings
    }

    public var id: String { directory.id }
    public var folder: URL { directory.url }
    public var lockFile: URL { directory.lockURL }
    public var console: URL { folder.appending(path: "console.log") }
    /// Every connection the room asked the egress proxy for, and what happened.
    public var egressLog: [String] { egress.log }
    /// The running VM's devices; nil once closed.
    public var devices: CleanRoom.Devices? { machine?.devices }
    public var isStopped: Bool { machine?.isStopped ?? true }

    /// Opens a connection to a port the guest listens on.
    public func connect(port: UInt32) async throws -> VZVirtioSocketConnection {
        guard let machine else { throw CleanRoomError.closed }
        return try await machine.connect(port: port)
    }

    /// Forces the VM off, lets it go, and deletes the room's folder and disk clone.
    func close() async {
        guard let machine else { return }
        let clock = ContinuousClock()
        let stopping = clock.now
        await machine.stop(grace: .zero)
        self.machine = nil
        let deleting = clock.now
        removed = directory.remove()
        timings.stop = stopping.duration(to: deleting)
        timings.delete = deleting.duration(to: clock.now)
    }
}

/// Waits for the guest helper's ready line. Item 4 replaces the line with the Envelope `Ready` frame.
enum HelperReadiness {
    @MainActor
    static func wait(_ vm: CleanRoom, port: UInt32, until deadline: ContinuousClock.Instant) async throws -> String {
        while true {
            try Task.checkCancellation()
            if vm.isStopped { throw CleanRoomError.stopped(vm.stopError.map { "\($0)" } ?? "the guest shut down before it was ready") }
            if let connection = try? await vm.connect(port: port) {
                defer { connection.close() }
                let line = try await readLine(connection.fileDescriptor, vm: vm, until: deadline)
                if line.hasPrefix("threshold-guest ready") { return line }
                if !line.isEmpty { throw CleanRoomError.notReady(line) }
            }
            guard ContinuousClock.now < deadline else { throw CleanRoomError.timedOut("the guest helper on vsock port \(port)") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Reads until the helper closes the connection, in short slices so cancellation and a stopped VM are noticed.
    @MainActor
    private static func readLine(_ fd: Int32, vm: CleanRoom, until deadline: ContinuousClock.Instant) async throws -> String {
        var data = Data()
        while ContinuousClock.now < deadline, !vm.isStopped {
            try Task.checkCancellation()
            guard let chunk = try await Task.detached(operation: { try FileDescriptorIO.read(fd, timeout: .milliseconds(250)) }).value else {
                break
            }
            data.append(chunk)
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
