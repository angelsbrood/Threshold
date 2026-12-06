import ArgumentParser
import CleanRoom
import Darwin
import Foundation
import Orchestrator

// MARK: - vm

struct VM: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vm",
        abstract: "Start, stop or cycle clean rooms by hand, for debugging.",
        subcommands: [Up.self, Down.self, Cycle.self, DoorCheck.self, DevToolsCheck.self]
    )

    /// What every room needs: the golden image and the VM's size.
    struct RoomOptions: ParsableArguments {
        @Option(help: "The golden image the room clones.")
        var golden: String = ThresholdPaths.images.appending(path: "golden.raw").path
        @Option(help: "Virtual CPUs.") var cpus: Int = 4
        @Option(name: .customLong("memory-gib"), help: "Memory, in GiB.") var memoryGiB: UInt64 = 4
        @Option(help: "Seconds to wait for the guest helper's Ready frame.") var readyTimeout: Int = 60

        /// The rooms' settings, with no egress and no outbound patterns: a run sets its own.
        var settings: RoomManager.Settings {
            RoomManager.Settings(
                golden: URL(filePath: golden),
                rooms: ThresholdPaths.rooms,
                cpuCount: cpus,
                memorySize: memoryGiB << 30,
                readyTimeout: .seconds(readyTimeout)
            )
        }

        @MainActor
        func manager(egress: EgressPolicy = EgressPolicy(), outboundPatterns: [String] = []) -> RoomManager {
            var settings = settings
            settings.egress = egress
            settings.outboundPatterns = outboundPatterns
            let manager = RoomManager(settings: settings)
            if !manager.swept.isEmpty { say("swept rooms whose owners had gone: \(manager.swept.joined(separator: ", "))") }
            return manager
        }
    }

    struct Up: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Clone the golden image, boot it headless and wait for the guest helper.",
            discussion: "The room stays up, printing its egress and console lines, until Ctrl-C or `threshold-dev vm down`. Then it's stopped and deleted."
        )
        @OptionGroup var room: RoomOptions
        @Flag(help: "Map shop.threshold.test to the storefront of the shop `threshold-dev shop start` is running.") var shop = false

        func run() async throws {
            let (room, shop) = (room, shop)
            try await Interrupt.cancelling { try await vmUp(room, shop: shop) }
        }
    }

    struct Down: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Stop the clean rooms that `vm up` and `vm cycle` hold, and delete any whose owner has gone."
        )
        @Option(help: "Seconds to wait for each room's owner to stop it.") var timeout: Int = 30

        func run() async throws { try await vmDown(timeout: .seconds(timeout)) }
    }

    struct Cycle: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Create, ready, stop and delete rooms in turn, and check that none leaves anything behind.",
            discussion: "Fails if a room's folder, a VM process or a file descriptor outlives its cycle. Prints each timing's spread at the end."
        )
        @OptionGroup var room: RoomOptions
        @Option(help: "How many rooms.") var count: Int = 50

        func run() async throws { try await Interrupt.cancelling { try await vmCycle(room, count: count) } }
    }
}

// MARK: - vm up

@MainActor
private func vmUp(_ options: VM.RoomOptions, shop: Bool) async throws {
    var egress = EgressPolicy()
    if shop {
        let running = try RunningShop.find()
        egress = EgressPolicy(demoEndpoints: [DemoShop.host: UInt16(running.storefrontPort)])
        say("\(DemoShop.host) → 127.0.0.1:\(running.storefrontPort), the shop in process \(running.pid)")
    }
    let manager = options.manager(egress: egress)
    var last: Room?
    do {
        try await manager.withRoom { room in
            last = room
            say("room \(room.id) ready in \(room.timings.ready) (\(room.timings.total) with the clone): Chromium window \(room.ready.window), screen \(room.ready.width)×\(room.ready.height)")
            say("devices: \(room.devices.map { "\($0)" } ?? "none")")
            say("console log: \(room.console.path)")
            say("up. Ctrl-C or `threshold-dev vm down` stops it.")
            var egressSeen = 0
            var console = LogTail(file: room.console)
            while true {
                let log = room.egressLog
                for line in log.dropFirst(egressSeen) { say("egress: \(line)") }
                egressSeen = log.count
                for line in console.newLines() { say("console: \(line.trimmingCharacters(in: .whitespacesAndNewlines))") }
                guard !room.isStopped else { throw CleanRoomError.stopped("the guest stopped on its own") }
                try await Task.sleep(for: .seconds(1))
            }
        }
    } catch is CancellationError {
        // Ctrl-C or `vm down`: the usual way down.
    }
    if let last {
        say("stopped in \(last.timings.stop.map { "\($0)" } ?? "?"), deleted: \(last.removed ?? false)")
    }
}

// MARK: - vm down

@MainActor
private func vmDown(timeout: Duration) async throws {
    let rooms = ThresholdPaths.rooms
    let owners = RoomDirectory.owners(in: rooms)
    let mine = owners.filter { $0.id.hasPrefix(RoomManager.roomPrefix) }
    for owner in owners where !owner.id.hasPrefix(RoomManager.roomPrefix) {
        say("left alone: \(owner.id), process \(owner.pid) (not a task room)")
    }
    for owner in mine {
        say("asking process \(owner.pid) to stop \(owner.id)")
        kill(owner.pid, SIGTERM)
    }
    let deadline = ContinuousClock.now + timeout
    var waiting = mine
    while !waiting.isEmpty, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(250))
        waiting = waiting.filter { FileManager.default.fileExists(atPath: rooms.appending(path: "\($0.id).lock").path) }
    }
    for owner in mine where !waiting.contains(owner) { say("\(owner.id) stopped and deleted by its owner") }
    for owner in waiting { say("\(owner.id) is still up after \(timeout); process \(owner.pid) didn't stop it") }
    let swept = RoomDirectory.sweep(rooms)
    say(swept.isEmpty ? "no orphaned rooms" : "swept rooms whose owners had gone: \(swept.joined(separator: ", "))")
    if !waiting.isEmpty { throw ExitCode.failure }
}

// MARK: - vm cycle

@MainActor
private func vmCycle(_ options: VM.RoomOptions, count: Int) async throws {
    let manager = options.manager()
    let vmBaseline = VMProcesses.pids()
    let descriptorBaseline = openDescriptors()
    say("before: \(vmBaseline.count) VM processes, \(descriptorBaseline) open file descriptors")
    var timings: [Room.Timings] = []
    var resident: [UInt64] = []
    var problems: [String] = []
    var descriptorsAfterFirst = 0

    for cycle in 1...count {
        var last: Room?
        try await manager.withRoom { room in
            last = room
            if room.devices != .taskRoom { problems.append("cycle \(cycle): devices \(room.devices.map { "\($0)" } ?? "none")") }
            let new = VMProcesses.pids().subtracting(vmBaseline)
            if new.count == 1, let pid = new.first, let bytes = VMProcesses.residentBytes(pid) { resident.append(bytes) }
        }
        guard let room = last else { continue }
        timings.append(room.timings)
        let leftovers = [room.folder, room.lockFile].filter { FileManager.default.fileExists(atPath: $0.path) }
        if room.removed != true || !leftovers.isEmpty {
            problems.append("cycle \(cycle): left \(leftovers.map(\.lastPathComponent))")
        }
        // The VM's process exits once the VM is released. Give it a moment.
        var lingering = VMProcesses.pids().subtracting(vmBaseline)
        let deadline = ContinuousClock.now + .seconds(10)
        while !lingering.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            lingering = VMProcesses.pids().subtracting(vmBaseline)
        }
        if !lingering.isEmpty { problems.append("cycle \(cycle): VM processes still running: \(lingering.sorted())") }
        let descriptors = openDescriptors()
        if cycle == 1 { descriptorsAfterFirst = descriptors }
        say(String(format: "cycle %2d: clone %@, start %@, ready %@, stop %@, delete %@, descriptors %d",
                   cycle, ms(room.timings.clone), ms(room.timings.start), seconds(room.timings.ready),
                   ms(room.timings.stop), ms(room.timings.delete), descriptors))
    }

    let ownRooms = RoomDirectory.owners(in: ThresholdPaths.rooms).filter { $0.pid == getpid() }
    if !ownRooms.isEmpty { problems.append("rooms still held: \(ownRooms.map(\.id))") }
    let vmAfter = VMProcesses.pids()
    if vmAfter.subtracting(vmBaseline).count > 0 { problems.append("VM processes left: \(vmAfter.subtracting(vmBaseline).sorted())") }
    let descriptorsAfter = openDescriptors()
    if descriptorsAfter > descriptorsAfterFirst {
        problems.append("file descriptors grew from \(descriptorsAfterFirst) after the first cycle to \(descriptorsAfter)")
    }

    say("after \(timings.count) cycles: \(vmAfter.count) VM processes, \(descriptorsAfter) open file descriptors (\(descriptorsAfterFirst) after the first cycle, \(descriptorBaseline) before)")
    say("time-to-ready  " + spread(timings.map(\.ready), seconds))
    say("with the clone " + spread(timings.map(\.total), seconds))
    say("clone          " + spread(timings.map(\.clone), ms))
    say("start()        " + spread(timings.map(\.start), ms))
    say("stop           " + spread(timings.compactMap(\.stop), ms))
    say("delete         " + spread(timings.compactMap(\.delete), ms))
    if !resident.isEmpty {
        let sorted = resident.sorted()
        say("VM process resident memory once ready: min \(sorted.first! >> 20) MiB, median \(sorted[sorted.count / 2] >> 20) MiB, max \(sorted.last! >> 20) MiB")
    }
    if problems.isEmpty {
        say("\(timings.count) of \(count) cycles clean: no room, VM process or file descriptor left behind")
    } else {
        for problem in problems { say("problem: \(problem)") }
        throw ExitCode.failure
    }
}

private func spread(_ values: [Duration], _ format: (Duration?) -> String) -> String {
    guard !values.isEmpty else { return "none" }
    let sorted = values.sorted()
    let p95 = sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.95).rounded(.up)) - 1)]
    return "min \(format(sorted.first)), median \(format(sorted[sorted.count / 2])), p95 \(format(p95)), max \(format(sorted.last))"
}

private func seconds(_ duration: Duration?) -> String {
    guard let duration else { return "?" }
    return String(format: "%.2f s", Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
}

private func ms(_ duration: Duration?) -> String {
    guard let duration else { return "?" }
    return String(format: "%.0f ms", (Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18) * 1000)
}

/// This process's open file descriptors.
private func openDescriptors() -> Int {
    (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
}

/// Virtualization runs each VM in its own XPC service process.
enum VMProcesses {
    static let marker = "com.apple.Virtualization.VirtualMachine"

    static func pids() -> Set<pid_t> {
        let capacity = proc_listallpids(nil, 0) + 64
        var pids = [pid_t](repeating: 0, count: Int(capacity))
        let count = proc_listallpids(&pids, capacity * Int32(MemoryLayout<pid_t>.size))
        var found = Set<pid_t>()
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 {
            let length = proc_pidpath(pid, &path, UInt32(path.count))
            if length > 0, String(decoding: path.prefix(Int(length)), as: UTF8.self).contains(marker) {
                found.insert(pid)
            }
        }
        return found
    }

    static func residentBytes(_ pid: pid_t) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return info.pti_resident_size
    }
}

// MARK: - Signals

/// Turns SIGINT and SIGTERM into cancellation of the command's work, so a room's cleanup runs before the process exits.
enum Interrupt {
    @MainActor
    static func cancelling(tag: String = "vm", _ work: @escaping @MainActor () async throws -> Void) async throws {
        // Line by line, so progress shows even when the output goes to a file.
        setvbuf(stdout, nil, _IOLBF, 0)
        let task = Task { @MainActor in try await work() }
        let sources = [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                print("[\(tag)] \(number == SIGINT ? "SIGINT" : "SIGTERM"): stopping")
                task.cancel()
            }
            source.resume()
            return source
        }
        defer {
            for source in sources { source.cancel() }
            signal(SIGINT, SIG_DFL)
            signal(SIGTERM, SIG_DFL)
        }
        do {
            try await task.value
        } catch is RoomCheck.ChecksFailed {
            // The report has said which checks failed; the command exits non-zero, as it always has.
            throw ExitCode.failure
        }
    }
}

private func say(_ line: String) {
    print("[vm] \(line)")
}
