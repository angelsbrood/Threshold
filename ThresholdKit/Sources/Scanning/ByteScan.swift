import Foundation

// Byte scans for values that must not be somewhere: a run's files, Threshold's own folder,
// a room's disk clone. Every pattern is sought in one pass, in UTF-8 and in UTF-16LE.
//
// This target is built with optimization even in Debug builds (Package.swift): the clone
// holds about 2.6 GB of data, which this loop reads in under a second optimized and in
// about 17 s without. One memmem pass per needle took about 1.2 s each (milestone 2,
// probe 6), and a run seeks over twenty needles.

/// Patterns to look for, each in UTF-8 and in UTF-16LE.
public struct NeedleSet: Sendable {
    public enum Encoding: String, Sendable, Codable, CaseIterable {
        case utf8
        case utf16le = "UTF-16LE"
    }

    struct Needle: Sendable {
        let pattern: Int
        let encoding: Encoding
        let bytes: [UInt8]
    }

    public let patterns: [String]
    let needles: [Needle]
    /// For each two-byte key (first byte low), whether some needle starts with it.
    let starts: [Bool]
    /// The needles that start with each key that has any.
    let byKey: [Int: [Int]]
    /// The longest needle, in bytes.
    let longest: Int

    /// `patterns` must each be at least two bytes long, and none may repeat.
    public init(_ patterns: [String]) {
        precondition(Set(patterns).count == patterns.count, "a pattern repeats")
        precondition(patterns.allSatisfy { $0.utf8.count >= 2 }, "a pattern is shorter than two bytes")
        self.patterns = patterns
        var needles: [Needle] = []
        for (index, pattern) in patterns.enumerated() {
            needles.append(Needle(pattern: index, encoding: .utf8, bytes: Array(pattern.utf8)))
            needles.append(Needle(pattern: index, encoding: .utf16le, bytes: pattern.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }))
        }
        var starts = [Bool](repeating: false, count: 1 << 16)
        var byKey: [Int: [Int]] = [:]
        for (index, needle) in needles.enumerated() {
            let key = Int(needle.bytes[0]) | Int(needle.bytes[1]) << 8
            starts[key] = true
            byKey[key, default: []].append(index)
        }
        self.needles = needles
        self.starts = starts
        self.byKey = byKey
        longest = needles.map(\.bytes.count).max() ?? 2
    }
}

/// What a scan found: how often each pattern turned up, in each encoding, and where.
public struct ScanResult: Sendable, Equatable {
    public struct Count: Sendable, Equatable {
        public var utf8 = 0
        public var utf16le = 0
        public var total: Int { utf8 + utf16le }

        public init(utf8: Int = 0, utf16le: Int = 0) {
            self.utf8 = utf8
            self.utf16le = utf16le
        }
    }

    /// Every pattern sought, with its count (zero when it wasn't found).
    public var hits: [String: Count]
    /// The files that held a match, with the patterns they held, by path. Empty for a
    /// scan of bytes in memory.
    public var found: [String: [String]] = [:]
    /// Bytes of data read: a file's holes aren't read.
    public var bytes = 0
    public var files = 0
    /// Files a scan with `changedSince` didn't read: unchanged since then (milestone 8, A6).
    public var unchanged = 0
    public var took: Duration = .zero

    init(_ needles: NeedleSet) {
        hits = Dictionary(uniqueKeysWithValues: needles.patterns.map { ($0, Count()) })
    }

    /// How often any of `patterns` turned up.
    public func total(of patterns: [String]) -> Int {
        patterns.reduce(0) { $0 + (hits[$1]?.total ?? 0) }
    }

    /// The patterns that turned up, each with its counts.
    public var summary: String {
        let found = hits.filter { $0.value.total > 0 }.sorted { $0.key < $1.key }
            .map { "\($0.key) ×\($0.value.utf8) UTF-8, ×\($0.value.utf16le) UTF-16LE" }
        return found.isEmpty ? "nothing found" : found.joined(separator: "; ")
    }

    mutating func add(_ counts: [Int], of needles: NeedleSet, file: String?) {
        var patterns: Set<String> = []
        for (index, count) in counts.enumerated() where count > 0 {
            let needle = needles.needles[index]
            let pattern = needles.patterns[needle.pattern]
            switch needle.encoding {
            case .utf8: hits[pattern]!.utf8 += count
            case .utf16le: hits[pattern]!.utf16le += count
            }
            patterns.insert(pattern)
        }
        if let file, !patterns.isEmpty { found[file] = patterns.sorted() }
    }
}

public enum ByteScan {
    /// How much of a file is read at a time.
    public static let chunk = 16 << 20

    /// Scans bytes in memory.
    public static func data(_ data: Data, for needles: NeedleSet) -> ScanResult {
        let started = ContinuousClock.now
        var result = ScanResult(needles)
        var counts = [Int](repeating: 0, count: needles.needles.count)
        data.withUnsafeBytes { match($0, count: $0.count, carried: 0, needles, &counts) }
        result.add(counts, of: needles, file: nil)
        result.bytes = data.count
        result.took = started.duration(to: .now)
        return result
    }

    /// Scans a file's data, skipping its holes, so a sparse disk image is read only where
    /// it holds data. A match across two reads is found once.
    public static func file(_ url: URL, for needles: NeedleSet, chunk: Int = chunk) throws -> ScanResult {
        let started = ContinuousClock.now
        var result = ScanResult(needles)
        var counts = [Int](repeating: 0, count: needles.needles.count)
        result.bytes = try read(url, needles, chunk: chunk, &counts)
        result.add(counts, of: needles, file: url.path)
        result.files = 1
        result.took = started.duration(to: .now)
        return result
    }

    /// Scans every regular file under `root`, without following symbolic links: the walk
    /// doesn't enter a linked folder, and a link isn't a regular file. `skip` is given each
    /// item's path relative to `root` ("runs/x/shop.jsonl"); a skipped folder isn't entered.
    /// With `changedSince`, a file last modified before then isn't read, only counted
    /// (`unchanged`) (milestone 8, A6): a run's scan of Threshold's folder looks for what the run
    /// wrote, and every byte written since then has a later modification time. The run's own
    /// plant is written then, so its control still reads.
    public static func tree(_ root: URL, for needles: NeedleSet, changedSince: Date? = nil, skip: (String) -> Bool = { _ in false }) throws -> ScanResult {
        let started = ContinuousClock.now
        var result = ScanResult(needles)
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]
        guard let walk = FileManager.default.enumerator(at: URL(filePath: base), includingPropertiesForKeys: keys) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: base])
        }
        for case let url as URL in walk {
            let path = url.standardizedFileURL.path
            let relative = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
            let values = try url.resourceValues(forKeys: Set(keys))
            if skip(relative) {
                if values.isDirectory == true { walk.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true else { continue }
            if let changedSince, let modified = values.contentModificationDate, modified < changedSince {
                result.unchanged += 1
                continue
            }
            var counts = [Int](repeating: 0, count: needles.needles.count)
            result.bytes += try read(url, needles, chunk: chunk, &counts)
            result.add(counts, of: needles, file: relative)
            result.files += 1
        }
        result.took = started.duration(to: .now)
        return result
    }

    // MARK: - The pass

    private static func read(_ url: URL, _ needles: NeedleSet, chunk: Int, _ counts: inout [Int]) throws -> Int {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO, userInfo: [NSFilePathErrorKey: url.path]) }
        defer { close(fd) }
        let overlap = needles.longest - 1
        var buffer = [UInt8](repeating: 0, count: chunk + overlap)
        var bytes = 0
        var offset: off_t = 0
        while true {
            let dataStart = lseek(fd, offset, SEEK_DATA)
            if dataStart < 0 { break }  // ENXIO: no data past `offset`
            let dataEnd = lseek(fd, dataStart, SEEK_HOLE)
            guard dataEnd > dataStart else { break }
            var position = dataStart
            var carried = 0
            while position < dataEnd {
                let want = min(chunk, Int(dataEnd - position))
                let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + carried, want, position) }
                if count < 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO, userInfo: [NSFilePathErrorKey: url.path]) }
                if count == 0 { break }
                let length = carried + count
                buffer.withUnsafeBytes { match($0, count: length, carried: carried, needles, &counts) }
                bytes += count
                // Keep the tail, so a match across two reads is still found.
                carried = min(overlap, length)
                buffer.withUnsafeMutableBytes { $0.baseAddress!.copyMemory(from: $0.baseAddress! + length - carried, byteCount: carried) }
                position += off_t(count)
            }
            offset = dataEnd
        }
        return bytes
    }

    /// Counts every needle that starts in the first `count` bytes and ends past `carried`
    /// (one wholly inside the carried tail was counted by the read before).
    private static func match(_ raw: UnsafeRawBufferPointer, count: Int, carried: Int, _ needles: NeedleSet, _ counts: inout [Int]) {
        guard count >= 2, let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        needles.starts.withUnsafeBufferPointer { starts in
            var index = 0
            while index < count - 1 {
                let key = Int(base[index]) | Int(base[index + 1]) << 8
                if starts[key] {
                    for candidate in needles.byKey[key]! {
                        let needle = needles.needles[candidate].bytes
                        let end = index + needle.count
                        if end <= count, end > carried, memcmp(base + index, needle, needle.count) == 0 {
                            counts[candidate] += 1
                        }
                    }
                }
                index += 1
            }
        }
    }
}
