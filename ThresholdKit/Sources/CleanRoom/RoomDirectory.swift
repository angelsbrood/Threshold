import Darwin
import Foundation

public enum RoomDirectoryError: Error, CustomStringConvertible {
    case create(path: String, errno: Int32)

    public var description: String {
        switch self {
        case .create(let path, let code): "creating \(path) failed: \(String(cString: strerror(code)))"
        }
    }
}

/// One room's folder, and the lock that says its owner is still alive.
///
/// `rooms/<id>/` holds the room's disk clone, EFI variable store and console log. Beside
/// it, `rooms/<id>.lock` holds the owner's process ID. The lock file is created already
/// locked (`O_EXLOCK`), before the folder exists, and stays locked for the room's life.
/// The kernel releases the lock when its owner exits, however it exits, so a lock that
/// anyone can take marks an orphan, and `sweep` removes it.
public final class RoomDirectory {
    public let id: String
    public let url: URL
    public let lockURL: URL
    private var lock: Int32

    private init(id: String, url: URL, lockURL: URL, lock: Int32) {
        self.id = id
        self.url = url
        self.lockURL = lockURL
        self.lock = lock
    }

    /// Makes a new room folder under `rooms`, named `<prefix><UUID>`.
    public static func create(in rooms: URL, prefix: String = "") throws -> RoomDirectory {
        try FileManager.default.createDirectory(at: rooms, withIntermediateDirectories: true)
        let id = prefix + UUID().uuidString
        let lockURL = rooms.appending(path: "\(id).lock")
        let url = rooms.appending(path: id)
        let lock = open(lockURL.path, O_RDWR | O_CREAT | O_EXCL | O_EXLOCK | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw RoomDirectoryError.create(path: lockURL.path, errno: errno) }
        let pid = Array("\(getpid())\n".utf8)
        _ = pid.withUnsafeBytes { Darwin.write(lock, $0.baseAddress, $0.count) }
        guard mkdir(url.path, 0o700) == 0 else {
            let code = errno
            unlink(lockURL.path)
            close(lock)
            throw RoomDirectoryError.create(path: url.path, errno: code)
        }
        return RoomDirectory(id: id, url: url, lockURL: lockURL, lock: lock)
    }

    /// Deletes the folder, then the lock. Returns whether the folder is gone.
    /// If it couldn't be deleted, the released lock leaves it for the next sweep.
    @discardableResult
    public func remove() -> Bool {
        try? FileManager.default.removeItem(at: url)
        let gone = !FileManager.default.fileExists(atPath: url.path)
        if lock >= 0 {
            unlink(lockURL.path)
            close(lock)
            lock = -1
        }
        return gone
    }

    /// A room dropped without `remove()` releases its lock, like a crashed owner, and the next sweep takes it.
    deinit {
        if lock >= 0 { close(lock) }
    }

    // MARK: - Every room under a rooms folder

    public struct Owner: Sendable, Equatable {
        public let id: String
        public let pid: pid_t
    }

    /// The rooms whose owners are alive, with their process IDs.
    public static func owners(in rooms: URL) -> [Owner] {
        lockIDs(in: rooms).compactMap { id in
            let path = rooms.appending(path: "\(id).lock").path
            guard !canLock(path) else { return nil }
            guard let text = try? String(contentsOfFile: path, encoding: .utf8),
                  let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            return Owner(id: id, pid: pid)
        }
    }

    /// Removes every room whose owner is gone, and returns their IDs. Rooms with a live owner,
    /// in this process or another, are left alone. A folder with no lock file predates locks and goes too.
    @discardableResult
    public static func sweep(_ rooms: URL) -> [String] {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: rooms.path) else { return [] }
        var removed: [String] = []
        for id in lockIDs(names) {
            let path = rooms.appending(path: "\(id).lock").path
            let fd = open(path, O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }  // held by a live owner, or already gone
            try? files.removeItem(at: rooms.appending(path: id))
            unlink(path)
            close(fd)
            removed.append(id)
        }
        let locked = Set(lockIDs(names))
        for name in names where !name.hasPrefix(".") && !name.hasSuffix(".lock") && !locked.contains(name) {
            var isFolder: ObjCBool = false
            let url = rooms.appending(path: name)
            guard files.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            try? files.removeItem(at: url)
            removed.append(name)
        }
        return removed
    }

    private static func lockIDs(in rooms: URL) -> [String] {
        lockIDs((try? FileManager.default.contentsOfDirectory(atPath: rooms.path)) ?? [])
    }

    private static func lockIDs(_ names: [String]) -> [String] {
        names.filter { $0.hasSuffix(".lock") }.map { String($0.dropLast(".lock".count)) }.sorted()
    }

    private static func canLock(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }
}
