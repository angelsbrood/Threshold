import CryptoKit
import Foundation

/// oMLX as one served configuration (PLAN-M5 decision 8): its version, and a hash over each
/// model's folder. Every number comes from the pinned configuration, and a sealed pass refuses
/// any other.
public struct OMLXPin: Codable, Sendable, Equatable {
    /// oMLX's version, from its `Info.plist`.
    public var omlx: String
    /// Each model's folder name, and `FileDigest.folder` over it.
    public var models: [String: String]

    public init(omlx: String, models: [String: String]) {
        self.omlx = omlx
        self.models = models
    }

    public static let app = URL(filePath: "/Applications/oMLX.app")
    public static let modelsRoot = URL(filePath: NSHomeDirectory()).appending(path: ".omlx/models")

    public static func file(_ folder: EvalFolder) -> URL { folder.root.appending(path: "omlx-pin.json") }

    /// oMLX as installed now. The version is read from the app's `Info.plist`, never by running
    /// anything in its bundle (lesson, 2026-12-07). Each model is found by its folder's name, one
    /// level below `modelsRoot` (`Jundot/clef-oQ4e`).
    public static func current(models names: [String], app: URL = app, modelsRoot: URL = modelsRoot) throws -> OMLXPin {
        let plist = app.appending(path: "Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist), let version = info["CFBundleShortVersionString"] as? String
        else { throw PinError.noVersion(plist.path) }
        var models: [String: String] = [:]
        for name in names {
            models[name] = try FileDigest.folder(try folder(of: name, in: modelsRoot))
        }
        return OMLXPin(omlx: version, models: models)
    }

    static func folder(of name: String, in root: URL) throws -> URL {
        let owners = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let found = owners.map { $0.appending(path: name) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard found.count == 1 else { throw PinError.model(name, found.count) }
        return found[0]
    }

    public static func load(_ folder: EvalFolder) throws -> OMLXPin? {
        guard let data = try? Data(contentsOf: file(folder)) else { return nil }
        return try JSONDecoder().decode(OMLXPin.self, from: data)
    }

    public func write(_ folder: EvalFolder) throws {
        try (EvalFolder.encoder.encode(self) + Data("\n".utf8)).write(to: Self.file(folder), options: .atomic)
    }

    /// What differs, in words: the version, or a model changed, missing or added.
    public func differences(from other: OMLXPin) -> [String] {
        var differences: [String] = []
        if omlx != other.omlx { differences.append("oMLX \(other.omlx), pinned \(omlx)") }
        for name in Set(models.keys).union(other.models.keys).sorted() {
            switch (models[name], other.models[name]) {
            case let (pinned?, now?) where pinned != now: differences.append("\(name)'s files changed")
            case (nil, _?): differences.append("\(name) isn't pinned")
            case (_?, nil): differences.append("\(name) is pinned but wasn't checked")
            default: break
            }
        }
        return differences
    }
}

public enum PinError: Error, Equatable, CustomStringConvertible {
    case noVersion(String)
    case model(String, Int)

    public var description: String {
        switch self {
        case .noVersion(let path): "oMLX's version isn't in \(path)"
        case .model(let name, let count): count == 0 ? "\(name) isn't under ~/.omlx/models" : "\(name) is in \(count) folders under ~/.omlx/models"
        }
    }
}

/// File hashes, moved from threshold-dev's image build (milestone 1) for the pin.
public enum FileDigest {
    public static func hex<H: HashFunction>(_ function: H.Type, of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = H()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Digest.hex(hasher.finalize())
    }

    /// SHA-256 over every regular file below `folder`, in path order, each as its relative path,
    /// a NUL, then its bytes, read in chunks so a model's gigabytes never sit in memory. The
    /// enumerator gives each path relative to `folder`: reached through a symbolic link (a
    /// worktree's `Eval/sealed`), it returns the link's target, which a prefix cut by the
    /// folder's own path turned into nonsense.
    public static func folder(_ folder: URL) throws -> String {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.producesRelativePathURLs])
        var paths: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                paths.append(url.relativePath)
            }
        }
        var hasher = SHA256()
        for path in paths.sorted() {
            hasher.update(data: Data(path.utf8) + Data([0]))
            let handle = try FileHandle(forReadingFrom: folder.appending(path: path))
            defer { try? handle.close() }
            while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        }
        return Digest.hex(hasher.finalize())
    }
}
