// Milestone 1 probes: the smallest tests that settle PLAN.md's "Probe these first".
// Diagnostics only. They're removed when the milestone lands.

import ArgumentParser
import CleanRoom
import Foundation

struct Probe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Milestone 1 probes (diagnostics, removed when the milestone lands).",
        subcommands: [Boot.self, Exec.self, Claude.self]
    )

    struct Boot: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Clone a disk, boot it headless, and wait for a console marker or for the guest to power off."
        )

        @Option(help: "Image to clone. The image itself is never booted.") var disk: String
        @Option(help: "cloud-init seed (ISO).") var seed: String?
        @Option(name: .customLong("grow-gib"), help: "Grow the clone to this many GiB before booting.") var growGiB: UInt64?
        @Option(help: "Marker to wait for on the serial console.") var until: String?
        @Flag(help: "Wait for the guest to power off instead of a marker.") var untilPoweroff = false
        @Option(help: "Seconds to wait.") var timeout: Int = 300
        @Option(help: "Keep the room's disk at this path afterwards (for provisioning).") var keepAs: String?
        @Option(help: "Copy the serial console log here afterwards.") var console: String?
        @Flag(help: "Give the VM Virtualization's NAT network. Building probe images only.") var nat = false
        @Option(help: "Offer an HTTPS CONNECT proxy on the host's VM-network address at this port, for image builds (needs --nat).")
        var buildProxy: UInt16?
        @Option(help: "A host the build proxy lets through, on port 443. Repeatable.") var buildProxyAllow: [String] = ["deb.debian.org"]

        func validate() throws {
            guard (until != nil) != untilPoweroff else {
                throw ValidationError("Give exactly one of --until or --until-poweroff.")
            }
            if buildProxy != nil, !nat {
                throw ValidationError("--build-proxy needs --nat.")
            }
        }

        func run() async throws {
            try await bootProbe(self)
        }
    }

    struct Exec: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Clone a probe image, boot it, and run commands through the vsock probe shell."
        )

        @Option(help: "Probe image to clone.") var disk: String
        @Option(help: "A disk image to attach read-only, such as an ISO with files for the commands.") var seed: String?
        @Option(help: "Directory for each command's output.") var out: String
        @Option(name: .customLong("run"), help: "A command for the probe shell. Repeatable. {gateway} expands to the host's VM-network address.")
        var commands: [String] = []
        @Flag(help: "Give the VM Virtualization's NAT network (milestone 1's NAT probes). Without it the VM has no network device.")
        var nat = false
        @Option(help: "Serve a test page on the host's VM-network address at this port (needs --nat).") var servePort: UInt16?
        @Option(help: "Run the egress proxy for connections the guest opens to the host on this vsock port.") var egressPort: UInt32?
        @Option(help: "Serve the test page on the host's loopback at this port, as the egress proxy's demo endpoint.") var serveLoopback: UInt16?
        @Option(help: "The demo endpoint's name inside the room.") var demoName: String = "shop.threshold.test"
        @Option(help: "After the commands, connect to this vsock port and save what it sends. Repeatable.") var readPort: [UInt32] = []
        @Option(help: "The probe shell's vsock port.") var shellPort: UInt32 = 6999
        @Option(help: "Wait for the guest helper's ready line on this vsock port instead of the probe shell (images without one).")
        var readyPort: UInt32?
        @Option(help: "Seconds to wait for the probe shell or the helper.") var readyTimeout: Int = 180
        @Option(help: "Seconds each command may take.") var commandTimeout: Int = 60
        @Option(help: "Seconds to leave the room idle after the commands, then report its egress.") var idle: Int = 0

        func validate() throws {
            if servePort != nil, !nat { throw ValidationError("--serve-port needs --nat.") }
            if serveLoopback != nil, egressPort == nil { throw ValidationError("--serve-loopback needs --egress-port.") }
        }

        func run() async throws {
            try await execProbe(self)
        }
    }
}

// MARK: - Rooms for probes

/// A probe's room directory: its disk clone, EFI variable store and console log. Deleted on every exit path.
@MainActor
private struct ProbeRoom {
    let directory: URL
    let room: CleanRoom

    static func open(cloning source: String, seed: String?, growGiB: UInt64?, network: RoomConfiguration.Network) throws -> ProbeRoom {
        let directory = ThresholdPaths.rooms.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let disk = directory.appending(path: "disk.raw")
            try DiskClone.make(from: URL(filePath: source), at: disk, size: growGiB.map { $0 << 30 })
            let room = try CleanRoom(configuration: RoomConfiguration(
                disk: disk,
                seed: seed.map { URL(filePath: $0) },
                efiVariableStore: directory.appending(path: "efi-vars"),
                console: directory.appending(path: "console.log"),
                network: network
            ))
            return ProbeRoom(directory: directory, room: room)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    var consoleText: String {
        (try? String(contentsOf: room.configuration.console, encoding: .utf8)) ?? ""
    }

    /// Stops the VM, keeps what was asked for, and deletes the room directory.
    func close(keepDiskAs: String? = nil, consoleTo: String? = nil) async {
        await room.stop()
        if let keepDiskAs {
            do {
                try FileManager.default.moveItem(at: room.configuration.disk, to: URL(filePath: keepDiskAs))
                report("kept disk at \(keepDiskAs)")
            } catch {
                report("could not keep disk: \(error)")
            }
        }
        if let consoleTo {
            try? FileManager.default.removeItem(atPath: consoleTo)
            try? FileManager.default.copyItem(at: room.configuration.console, to: URL(filePath: consoleTo))
        }
        try? FileManager.default.removeItem(at: directory)
        report("room deleted: \(!FileManager.default.fileExists(atPath: directory.path))")
    }

    /// Sends one command to the probe shell, and returns everything it prints until it closes the connection.
    func shell(_ command: String, port: UInt32, timeout: Duration = .seconds(60)) async throws -> Data {
        let connection = try await room.connect(port: port)
        defer { connection.close() }
        let fd = connection.fileDescriptor
        return try await Task.detached {
            try FileDescriptorIO.write(Data((command + "\n").utf8), to: fd)
            return try FileDescriptorIO.readToEnd(fd, timeout: timeout)
        }.value
    }

    /// Connects to a vsock port and returns what the guest sends before closing, or before `timeout`.
    func read(port: UInt32, timeout: Duration = .seconds(5)) async throws -> Data {
        let connection = try await room.connect(port: port)
        defer { connection.close() }
        let fd = connection.fileDescriptor
        return try await Task.detached { try FileDescriptorIO.readToEnd(fd, timeout: timeout, allowTimeout: true) }.value
    }
}

func report(_ line: String) {
    print("[probe] \(line)")
}

// MARK: - probe boot

@MainActor
private func bootProbe(_ options: Probe.Boot) async throws {
    let clock = ContinuousClock()
    let probe = try ProbeRoom.open(cloning: options.disk, seed: options.seed, growGiB: options.growGiB, network: options.nat ? .nat : .none)
    report("room \(probe.directory.lastPathComponent)")
    var proxy: BuildProxy?
    var failure: (any Error)?
    do {
        let started = clock.now
        try await probe.room.start()
        report("started in \(started.duration(to: clock.now))")
        if let port = options.buildProxy {
            // The VM network's bridge only exists once a VM is running.
            var bridges: [VMNetwork.Interface] = []
            for _ in 0..<60 where bridges.isEmpty {
                bridges = VMNetwork.bridgeAddresses()
                if bridges.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
            }
            guard bridges.count == 1, let bridge = bridges.first else {
                throw ValidationError("expected one VM-network bridge for the build proxy, found \(bridges)")
            }
            proxy = try await BuildProxy.start(host: bridge.address, port: port, allowing: Set(options.buildProxyAllow))
            report("build proxy on \(bridge.name) \(bridge.address):\(port), allowing \(options.buildProxyAllow)")
        }
        if options.untilPoweroff {
            try await probe.room.waitUntilStopped(timeout: .seconds(options.timeout))
            report("guest powered off after \(started.duration(to: clock.now)); stop error: \(probe.room.stopError.map { "\($0)" } ?? "none")")
        } else if let marker = options.until {
            let deadline = clock.now + .seconds(options.timeout)
            while !probe.consoleText.contains(marker) {
                guard clock.now < deadline, !probe.room.isStopped else {
                    throw CleanRoomError.timedOut("console marker \(marker)")
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            report("marker \(marker) after \(started.duration(to: clock.now))")
        }
    } catch {
        failure = error
    }
    if let proxy {
        proxy.stop()
        let log = proxy.log
        let refused = log.filter { $0.hasPrefix("refused") || $0.hasPrefix("upstream") }
        report("build proxy: \(log.count - refused.count) tunnels, \(refused.count) refused or failed" + (refused.isEmpty ? "" : "\n" + refused.joined(separator: "\n")))
    }
    await probe.close(keepDiskAs: failure == nil ? options.keepAs : nil, consoleTo: options.console)
    if let failure { throw failure }
}

// MARK: - probe exec

@MainActor
private func execProbe(_ options: Probe.Exec) async throws {
    let clock = ContinuousClock()
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let probe = try ProbeRoom.open(cloning: options.disk, seed: options.seed, growGiB: nil, network: options.nat ? .nat : .none)
    report("room \(probe.directory.lastPathComponent), network: \(options.nat ? "NAT" : "none")")
    var page: GatewayPage?
    var egress: EgressProxy?
    var failure: (any Error)?
    do {
        let started = clock.now
        try await probe.room.start()
        if let port = options.egressPort {
            if let local = options.serveLoopback {
                page = try await GatewayPage.start(host: "127.0.0.1", port: local)
                report("serving the test page on 127.0.0.1:\(local) as \(options.demoName)")
            }
            let proxy = EgressProxy(policy: EgressPolicy(demoEndpoints: options.serveLoopback.map { [options.demoName: $0] } ?? [:]))
            try probe.room.listen(port: port) { descriptor in proxy.serve(descriptor) }
            egress = proxy
            report("egress proxy on vsock port \(port)")
        }

        // Time-to-ready: from start until the probe shell answers across the virtio socket,
        // or, on an image without one, until the helper says Chromium's window is up.
        let deadline = clock.now + .seconds(options.readyTimeout)
        if let readyPort = options.readyPort {
            var line = ""
            while line.isEmpty {
                if let answer = try? await probe.read(port: readyPort, timeout: .seconds(90)) {
                    line = String(decoding: answer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard line.isEmpty else { break }
                guard clock.now < deadline, !probe.room.isStopped else { throw CleanRoomError.timedOut("the helper on vsock port \(readyPort)") }
                try await Task.sleep(for: .milliseconds(100))
            }
            report("time-to-ready \(started.duration(to: clock.now)): \(line)")
        } else {
            while true {
                if let answer = try? await probe.shell("echo ready", port: options.shellPort, timeout: .seconds(5)),
                   String(decoding: answer, as: UTF8.self).contains("ready") { break }
                guard clock.now < deadline, !probe.room.isStopped else { throw CleanRoomError.timedOut("the probe shell") }
                try await Task.sleep(for: .milliseconds(500))
            }
            report("time-to-ready \(started.duration(to: clock.now))")
        }

        // The egress each command (and the idle time) caused, from the proxy's log.
        var egressSeen = egress?.log.count ?? 0
        func newEgress() -> String {
            guard let log = egress?.log else { return "" }
            defer { egressSeen = log.count }
            let lines = log.dropFirst(egressSeen)
            return lines.isEmpty ? "\n  egress: none" : lines.map { "\n  egress: \($0)" }.joined()
        }

        // The gateway is looked up just before the first command that needs it,
        // so earlier commands can bring the guest's network up.
        var gateway: String?
        func resolveGateway() async throws -> String {
            if let gateway { return gateway }
            let route = String(decoding: try await probe.shell("ip -4 route show default", port: options.shellPort), as: UTF8.self)
            let words = route.split(separator: " ")
            let found = words.firstIndex(of: "via").map { String(words[words.index(after: $0)]) } ?? ""
            let bridges = VMNetwork.bridgeAddresses()
            report("guest default route: \(route.trimmingCharacters(in: .whitespacesAndNewlines))")
            report("host bridges: \(bridges)")
            guard bridges.contains(where: { $0.address == found }) else {
                throw ValidationError("the guest's gateway \(found) is not a host bridge address")
            }
            if let port = options.servePort {
                page = try await GatewayPage.start(host: found, port: port)
                report("serving the test page on \(found):\(port)")
            }
            gateway = found
            return found
        }

        for (index, template) in options.commands.enumerated() {
            let command = template.contains("{gateway}")
                ? template.replacingOccurrences(of: "{gateway}", with: try await resolveGateway())
                : template
            let commandStarted = clock.now
            let output = try await probe.shell(command, port: options.shellPort, timeout: .seconds(options.commandTimeout))
            let took = commandStarted.duration(to: clock.now)
            let name = String(format: "%02d", index + 1)
            if let start = PNG.start(in: output), let size = PNG.dimensions(output[start...]) {
                // Any text before the image is kept apart from it.
                let png = output[start...]
                try png.write(to: out.appending(path: "\(name).png"))
                let text = String(decoding: output[..<start], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { try Data(text.utf8).write(to: out.appending(path: "\(name).txt")) }
                report("\(name) [\(took)] png \(size.width)x\(size.height), \(png.count) bytes: \(command)" + (text.isEmpty ? "" : "\n\(text)") + newEgress())
            } else {
                try output.write(to: out.appending(path: "\(name).txt"))
                let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                report("\(name) [\(took)] \(command)\n\(text)" + newEgress())
            }
        }

        if options.idle > 0 {
            report("idle for \(options.idle) s")
            try await Task.sleep(for: .seconds(options.idle))
            report("idle done" + newEgress())
        }

        for port in options.readPort {
            let output = try await probe.read(port: port)
            try output.write(to: out.appending(path: "port-\(port).txt"))
            report("vsock port \(port) sent \(output.count) bytes: \(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    } catch {
        failure = error
    }
    if let page {
        page.stop()
        report("test page requests:\n" + page.log.joined(separator: "\n"))
    }
    if let egress {
        report("egress proxy log:\n" + egress.log.joined(separator: "\n"))
    }
    await probe.close(consoleTo: out.appending(path: "console.log").path)
    if let failure { throw failure }
}

// MARK: - Small helpers

enum PNG {
    static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    /// Where a PNG starts in `data`, if one does.
    static func start(in data: Data) -> Data.Index? {
        data.range(of: signature)?.lowerBound
    }

    /// Width and height from the IHDR chunk, if `data` is a PNG.
    static func dimensions(_ data: Data) -> (width: UInt32, height: UInt32)? {
        guard data.count >= 24, data.prefix(8) == signature else { return nil }
        func be32(_ offset: Int) -> UInt32 {
            data.dropFirst(offset).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
        }
        return (be32(16), be32(20))
    }
}
