import Foundation
import Scanning
import Testing

@Suite("Byte scans")
struct ByteScanTests {
    let needles = NeedleSet(["Port Quillmere", "sk-ant-", "ab"])

    private func utf16le(_ text: String) -> Data {
        Data(text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
    }

    @Test func findsEachPatternInBothEncodings() {
        let data = Data("x Port Quillmere y sk-ant-z".utf8) + utf16le("--Port Quillmere--") + Data("Port Quillmer".utf8)
        let result = ByteScan.data(data, for: needles)
        #expect(result.hits["Port Quillmere"] == .init(utf8: 1, utf16le: 1))
        #expect(result.hits["sk-ant-"] == .init(utf8: 1, utf16le: 0))
        #expect(result.hits["ab"]?.total == 0)
        #expect(result.total(of: ["Port Quillmere", "sk-ant-"]) == 3)
        #expect(result.bytes == data.count)
    }

    @Test func countsOverlappingMatchesAndOnesAtTheEdges() {
        let result = ByteScan.data(Data("ababab".utf8), for: needles)
        #expect(result.hits["ab"]?.utf8 == 3)
        #expect(ByteScan.data(Data("sk-ant-".utf8), for: needles).hits["sk-ant-"]?.utf8 == 1)
        #expect(ByteScan.data(Data("a".utf8), for: needles).summary == "nothing found")
    }

    @Test func findsAMatchAcrossTwoReadsOnce() throws {
        let folder = try Folder()
        defer { folder.remove() }
        // With 8-byte reads, "Port Quillmere" crosses a boundary wherever it lands.
        for prefix in 0..<10 {
            let url = folder.url.appending(path: "f\(prefix)")
            try (Data(repeating: 0x2E, count: prefix) + Data("Port Quillmere".utf8) + Data(repeating: 0x2E, count: 3)).write(to: url)
            let result = try ByteScan.file(url, for: needles, chunk: 8)
            #expect(result.hits["Port Quillmere"]?.utf8 == 1, "prefix \(prefix)")
            #expect(result.found[url.path] == ["Port Quillmere"])
        }
    }

    @Test func readsOnlyASparseFilesData() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let url = folder.url.appending(path: "disk.raw")
        let handle = try FileHandle(forWritingTo: { FileManager.default.createFile(atPath: url.path, contents: nil); return url }())
        try handle.write(contentsOf: Data("sk-ant-at-the-start".utf8))
        try handle.seek(toOffset: 512 << 20)
        try handle.write(contentsOf: utf16le("Port Quillmere") + Data(repeating: 1, count: 4096))
        try handle.close()
        let result = try ByteScan.file(url, for: needles)
        #expect(result.hits["sk-ant-"]?.utf8 == 1)
        #expect(result.hits["Port Quillmere"]?.utf16le == 1)
        // Two small extents read, not half a gigabyte of hole.
        #expect(result.bytes < 8 << 20)
    }

    @Test func walksATreeSkippingWhatItsToldAndSymbolicLinks() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let fm = FileManager.default
        try fm.createDirectory(at: folder.url.appending(path: "runs/a"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.url.appending(path: "claude-config"), withIntermediateDirectories: true)
        try Data("Port Quillmere".utf8).write(to: folder.url.appending(path: "runs/a/requests.jsonl"))
        try Data("Port Quillmere".utf8).write(to: folder.url.appending(path: "runs/a/shop.jsonl"))
        try Data("sk-ant-".utf8).write(to: folder.url.appending(path: "claude-config/x"))
        let outside = try Folder()
        defer { outside.remove() }
        try Data("sk-ant-".utf8).write(to: outside.url.appending(path: "y"))
        try fm.createSymbolicLink(at: folder.url.appending(path: "link"), withDestinationURL: outside.url)
        try fm.createSymbolicLink(at: folder.url.appending(path: "file-link"), withDestinationURL: outside.url.appending(path: "y"))

        let result = try ByteScan.tree(folder.url, for: needles) { $0 == "claude-config" || $0.hasSuffix("/shop.jsonl") }
        #expect(result.files == 1)
        #expect(result.found == ["runs/a/requests.jsonl": ["Port Quillmere"]])
        #expect(result.hits["sk-ant-"]?.total == 0)
        #expect(try ByteScan.tree(folder.url, for: needles).hits["sk-ant-"]?.total == 1)
    }

    @Test("Changed since a time (milestone 8, A6): a file last modified before it isn't read, only counted; one written or appended to after it is read")
    func changedSince() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let fm = FileManager.default
        let old = folder.url.appending(path: "old.jsonl"), appended = folder.url.appending(path: "appended.jsonl"), new = folder.url.appending(path: "new.txt")
        try Data("Port Quillmere".utf8).write(to: old)
        try Data("nothing".utf8).write(to: appended)
        let earlier = Date().addingTimeInterval(-3600)
        try fm.setAttributes([.modificationDate: earlier], ofItemAtPath: old.path)
        try fm.setAttributes([.modificationDate: earlier], ofItemAtPath: appended.path)
        let since = Date().addingTimeInterval(-60)
        try Data("Port Quillmere".utf8).write(to: new)
        let handle = try FileHandle(forWritingTo: appended)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" Port Quillmere".utf8))
        try handle.close()
        let result = try ByteScan.tree(folder.url, for: needles, changedSince: since)
        #expect(result.files == 2 && result.unchanged == 1)
        #expect(result.found == ["appended.jsonl": ["Port Quillmere"], "new.txt": ["Port Quillmere"]])
        // The control: with no time, the old file is read too.
        #expect(try ByteScan.tree(folder.url, for: needles).found["old.jsonl"] == ["Port Quillmere"])
    }
}

/// A temporary folder.
private struct Folder {
    let url = URL.temporaryDirectory.appending(path: "scan-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
