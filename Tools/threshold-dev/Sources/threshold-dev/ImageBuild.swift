// threshold-dev image build: the golden image, from Debian's cloud image and Guest/image/.
//
// Milestone 1, work item 2. The build boots a clone of the stock image with a
// cloud-init seed and no network device. Its packages come through the room's
// egress proxy, which lets it reach Debian's archive and nothing else, and the
// provisioning script's log arrives on a named virtio port.

import CleanRoom
import CryptoKit
import Foundation
import Orchestrator

/// The Debian cloud image every golden image starts from (PLAN.md, Decisions: Linux distribution).
enum BaseImage {
    static let build = "20261130-2678"
    static let name = "debian-13-genericcloud-arm64-\(build)"
    static let url = URL(string: "https://cloud.debian.org/images/cloud/trixie/\(build)/\(name).tar.xz")!
    /// From the build's SHA512SUMS.
    static let sha512 = "6cd5543611e0d68a8217a481aeb34e0b80d3183bd8ec6bc9cf6e1fde0615c8b52d750e5409b89e09164cc6e07016234105d14d9d1078313d0bf8da75b6fc143e"
    static let archive = ThresholdPaths.images.appending(path: "download/\(name).tar.xz")
    /// The stock disk. Read-only, and never booted: builds boot clones of it.
    static let disk = ThresholdPaths.images.appending(path: "\(name).raw")

    /// The stock disk, downloaded, checked and extracted first if it isn't here yet.
    static func prepare() async throws -> URL {
        let files = FileManager.default
        if files.fileExists(atPath: disk.path) {
            say("base image \(disk.lastPathComponent)")
            return disk
        }
        try files.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !files.fileExists(atPath: archive.path) {
            say("downloading \(url.absoluteString)")
            let (downloaded, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw ImageBuildError("downloading \(url.absoluteString) failed: \(response)")
            }
            try files.moveItem(at: downloaded, to: archive)
        }
        let digest = try FileDigest.hex(SHA512.self, of: archive)
        guard digest == sha512 else {
            throw ImageBuildError("\(archive.path) has SHA512 \(digest), expected \(sha512). Delete it to download it again.")
        }
        say("verified \(archive.lastPathComponent) against its SHA512")

        // The archive holds one file, disk.raw.
        let unpack = archive.deletingLastPathComponent().appending(path: "unpack-\(UUID().uuidString)")
        try files.createDirectory(at: unpack, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: unpack) }
        try Subprocess.run("/usr/bin/tar", ["-xf", archive.path, "-C", unpack.path, "disk.raw"])
        chmod(unpack.appending(path: "disk.raw").path, 0o444)
        try files.moveItem(at: unpack.appending(path: "disk.raw"), to: disk)
        say("extracted \(disk.lastPathComponent)")
        return disk
    }
}

/// What a golden image was built from, written beside it.
struct ImageRecord: Codable {
    var builtAt: Date
    var buildSeconds: Int
    var base: String
    var baseSHA512: String
    var helperSHA256: String
    /// Over every file in the configuration folder, by relative path and contents.
    var configSHA256: String
    /// What the provisioning script reported: Chromium's and the kernel's versions.
    var reported: [String: String]
    /// Every connection the build made through the egress proxy.
    var egress: [String]
}

struct ImageBuildError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// The disk is grown to this before the build boots, and cloud-init's growpart fills it.
private let goldenDiskSize: UInt64 = 16 << 30
/// The only name an image build may reach.
private let buildHosts: Set<String> = ["deb.debian.org"]
/// The provisioning script's last line when everything it checked is in place.
private let builtMarker = "THRESHOLD-IMAGE-BUILT"

@MainActor
func buildImage(_ options: Image.Build) async throws {
    // Line by line, so the build log streams even when the output goes to a file.
    setvbuf(stdout, nil, _IOLBF, 0)
    let clock = ContinuousClock()
    let started = clock.now
    let files = FileManager.default
    let config = URL(filePath: options.config)
    let output = URL(filePath: options.output)
    for required in ["user-data", "meta-data", "provision", "root"] where !files.fileExists(atPath: config.appending(path: required).path) {
        throw ImageBuildError("\(config.path) has no \(required)")
    }
    // Made now rather than found missing at the end of a long build.
    try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

    let base = try await BaseImage.prepare()
    let helper = try options.helper.map { URL(filePath: $0) } ?? buildHelper()
    // Taken before the build, so the record names exactly what went into the seed.
    let helperDigest = try FileDigest.hex(SHA256.self, of: helper)
    let configDigest = try FileDigest.folder(config)

    let folder = try RoomDirectory.create(in: ThresholdPaths.rooms, prefix: "image-")
    let directory = folder.url
    say("room \(folder.id)")
    defer { say("room deleted: \(folder.remove())") }
    var room: CleanRoom?
    var failure: (any Error)?
    let egress = EgressProxy(policy: EgressPolicy(allowedHosts: buildHosts))
    let log = directory.appending(path: "build.log")
    do {
        // The seed: cloud-init's files, the provisioning script, the helper, and root/
        // as a tar archive. hdiutil's Joliet names drop the dots from folder names
        // (modules-load.d arrives as modules-loadd), so root/ can't travel as a folder.
        let seedFolder = directory.appending(path: "seed")
        try files.createDirectory(at: seedFolder, withIntermediateDirectories: true)
        for name in ["user-data", "meta-data", "provision"] {
            try files.copyItem(at: config.appending(path: name), to: seedFolder.appending(path: name))
        }
        try files.copyItem(at: helper, to: seedFolder.appending(path: "threshold-guest"))
        try RootArchive.make(from: config.appending(path: "root"), at: seedFolder.appending(path: "root.tar"))
        let seed = directory.appending(path: "seed.iso")
        try Subprocess.run("/usr/bin/hdiutil", [
            "makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "cidata", "-o", seed.path, seedFolder.path,
        ])

        let disk = directory.appending(path: "disk.raw")
        try DiskClone.make(from: base, at: disk, size: goldenDiskSize)
        let building = try CleanRoom(configuration: RoomConfiguration(
            disk: disk,
            seed: seed,
            efiVariableStore: directory.appending(path: "efi-vars"),
            console: directory.appending(path: "console.log"),
            provisioningLog: log
        ))
        room = building
        try building.listen(port: EgressProxy.vsockPort) { egress.serve($0) }
        try await building.start()
        say("booted; the build's log follows")

        var tail = LogTail(file: log)
        let deadline = started + .seconds(options.timeout * 60)
        while !building.isStopped {
            for line in tail.newLines() { print("  │ " + line) }
            guard clock.now < deadline else { throw CleanRoomError.timedOut("the build, after \(options.timeout) minutes") }
            try await Task.sleep(for: .seconds(1))
        }
        for line in tail.newLines(flush: true) { print("  │ " + line) }
    } catch {
        failure = error
    }
    await room?.stop()

    let refused = egress.log.filter { !$0.hasPrefix("connected") }
    say("egress: \(egress.log.count - refused.count) connections, \(refused.count) refused or failed"
        + (refused.isEmpty ? "" : "\n" + refused.joined(separator: "\n")))

    let text = String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self)
    let marker = text.split(separator: "\n").last { $0.hasPrefix(builtMarker) }
    // A failed build's logs are kept apart, so they never stand beside an older golden image as its own.
    // The serial console is kept too: if the provisioning script never ran, cloud-init says why there.
    let suffix = failure == nil && marker != nil ? "" : "-failed"
    let keptLog = output.deletingPathExtension().appendingPathExtension("build\(suffix).log")
    let keptConsole = output.deletingPathExtension().appendingPathExtension("console\(suffix).log")
    for (from, to) in [(log, keptLog), (directory.appending(path: "console.log"), keptConsole)] {
        try? files.removeItem(at: to)
        try? files.copyItem(at: from, to: to)
    }
    say("build log: \(keptLog.path)")

    if let failure { throw failure }
    guard let marker else {
        throw ImageBuildError("the build stopped without \(builtMarker)")
    }
    let disk = directory.appending(path: "disk.raw")
    let record = ImageRecord(
        builtAt: .now,
        buildSeconds: Int(started.duration(to: clock.now).components.seconds),
        base: BaseImage.name,
        baseSHA512: BaseImage.sha512,
        helperSHA256: helperDigest,
        configSHA256: configDigest,
        reported: Dictionary(marker.split(separator: " ").dropFirst().compactMap { field in
            field.firstIndex(of: "=").map { (String(field[..<$0]), String(field[field.index(after: $0)...])) }
        }, uniquingKeysWith: { $1 }),
        egress: egress.log
    )
    // Read-only before it takes the golden image's name, and moved there in one rename.
    chmod(disk.path, 0o444)
    guard rename(disk.path, output.path) == 0 else {
        throw ImageBuildError("moving the image to \(output.path) failed: \(String(cString: strerror(errno)))")
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(record).write(to: output.deletingPathExtension().appendingPathExtension("json"))
    let allocated = (try? output.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
    say("built \(output.path) in \(record.buildSeconds) s (\(allocated / 1_000_000) MB allocated): \(marker)")
}

/// Builds the guest helper with the repository's build script, and returns its path.
private func buildHelper() throws -> URL {
    say("building the guest helper (scripts/build.sh guest)")
    let printed = try Subprocess.run("/bin/zsh", [Repository.root.appending(path: "scripts/build.sh").path, "guest"])
    guard let path = printed.split(separator: "\n").last else { throw ImageBuildError("scripts/build.sh guest printed no path") }
    return URL(filePath: String(path))
}

/// The files under the configuration's root/, as a plain ustar archive for the guest's GNU tar:
/// files only (so extracting it never touches the modes of / or /etc), owned by root, with no
/// macOS metadata or extended attributes.
enum RootArchive {
    static func make(from root: URL, at archive: URL) throws {
        let base = root.standardizedFileURL.path + "/"
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        var paths: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                paths.append(String(url.standardizedFileURL.path.dropFirst(base.count)))
            }
        }
        guard !paths.isEmpty else { throw ImageBuildError("\(root.path) has no files") }
        try Subprocess.run("/usr/bin/tar", [
            "-c", "-f", archive.path, "-C", root.path, "--format", "ustar",
            "--uid", "0", "--gid", "0", "--uname", "root", "--gname", "root",
            "--no-mac-metadata", "--no-xattrs", "--no-acls", "--no-fflags",
        ] + paths.sorted())
    }
}

/// Prints a growing log file's complete lines as they arrive.
/// Follows a growing log file, a line at a time.
struct LogTail {
    let file: URL
    private var offset: UInt64 = 0
    private var partial = Data()

    init(file: URL) { self.file = file }

    /// The complete lines written since the last call, and with `flush`, a final unfinished one.
    mutating func newLines(flush: Bool = false) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        let data = (try? handle.readToEnd()) ?? Data()
        offset += UInt64(data.count)
        partial += data
        var lines: [String] = []
        while let newline = partial.firstIndex(of: 0x0A) {
            lines.append(String(decoding: partial[partial.startIndex..<newline], as: UTF8.self))
            partial = Data(partial[partial.index(after: newline)...])
        }
        if flush, !partial.isEmpty {
            lines.append(String(decoding: partial, as: UTF8.self))
            partial = Data()
        }
        return lines
    }
}

enum FileDigest {
    static func hex<H: HashFunction>(_ function: H.Type, of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = H()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// SHA-256 over every regular file below `folder`, in path order, each as its relative path, a NUL, then its bytes.
    static func folder(_ folder: URL) throws -> String {
        let base = folder.standardizedFileURL.path + "/"
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        var paths: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                paths.append(String(url.standardizedFileURL.path.dropFirst(base.count)))
            }
        }
        var hasher = SHA256()
        for path in paths.sorted() {
            hasher.update(data: Data(path.utf8) + Data([0]))
            hasher.update(data: try Data(contentsOf: folder.appending(path: path)))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum Subprocess {
    /// Runs a tool to completion and returns its standard output. Its standard error passes through.
    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ImageBuildError("\(executable) \(arguments.joined(separator: " ")) exited with \(process.terminationStatus)")
        }
        return String(decoding: data, as: UTF8.self)
    }
}

private func say(_ line: String) {
    print("[image] \(line)")
}
