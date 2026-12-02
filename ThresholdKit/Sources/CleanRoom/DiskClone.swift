import Darwin
import Foundation

public enum DiskCloneError: Error, CustomStringConvertible {
    case clone(path: String, errno: Int32)
    case grow(path: String, errno: Int32)

    public var description: String {
        switch self {
        case .clone(let path, let code): "clonefile to \(path) failed: \(String(cString: strerror(code)))"
        case .grow(let path, let code): "growing \(path) failed: \(String(cString: strerror(code)))"
        }
    }
}

/// Per-task disks: APFS clones of a golden image, copy-on-write and near-instant.
public enum DiskClone {
    /// Clones `source` to `destination`, makes the clone writable, and grows it to `size` bytes when that's larger.
    /// The growth is sparse, and cloud-init's growpart expands the root partition into it on first boot.
    public static func make(from source: URL, at destination: URL, size: UInt64? = nil) throws {
        guard clonefile(source.path, destination.path, 0) == 0 else {
            throw DiskCloneError.clone(path: destination.path, errno: errno)
        }
        // clonefile carries the source's mode across, and golden images are kept read-only.
        chmod(destination.path, 0o600)
        guard let size else { return }
        let fd = open(destination.path, O_RDWR)
        guard fd >= 0 else { throw DiskCloneError.grow(path: destination.path, errno: errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw DiskCloneError.grow(path: destination.path, errno: errno) }
        if UInt64(info.st_size) < size, ftruncate(fd, off_t(size)) != 0 {
            throw DiskCloneError.grow(path: destination.path, errno: errno)
        }
    }
}
