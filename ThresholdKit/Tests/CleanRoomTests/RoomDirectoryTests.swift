import Darwin
import Foundation
import Testing
@testable import CleanRoom

/// Room folders and their locks. Each test works in its own temporary rooms folder.
@Suite struct RoomDirectoryTests {
    let rooms = FileManager.default.temporaryDirectory.appending(path: "threshold-rooms-\(UUID().uuidString)")

    private func contents() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: rooms.path)) ?? []).sorted()
    }

    @Test func aLiveRoomIsNotSwept() throws {
        let room = try RoomDirectory.create(in: rooms)
        #expect(RoomDirectory.sweep(rooms) == [])
        #expect(contents() == [room.id, "\(room.id).lock"])
        room.remove()
    }

    @Test func removeLeavesNothingBehind() throws {
        let room = try RoomDirectory.create(in: rooms, prefix: "image-")
        try Data("clone".utf8).write(to: room.url.appending(path: "disk.raw"))
        #expect(room.id.hasPrefix("image-"))
        #expect(room.remove())
        #expect(contents() == [])
    }

    @Test func aRoomWhoseOwnerIsGoneIsSwept() throws {
        // Dropping the room without remove() releases its lock, as the kernel does when an owner dies.
        var id = ""
        do {
            let room = try RoomDirectory.create(in: rooms)
            id = room.id
            try Data("clone".utf8).write(to: room.url.appending(path: "disk.raw"))
        }
        #expect(contents() == [id, "\(id).lock"])
        #expect(RoomDirectory.sweep(rooms) == [id])
        #expect(contents() == [])
    }

    @Test func aFolderWithoutALockIsSwept() throws {
        try FileManager.default.createDirectory(at: rooms.appending(path: "before-locks"), withIntermediateDirectories: true)
        #expect(RoomDirectory.sweep(rooms) == ["before-locks"])
        #expect(contents() == [])
    }

    @Test func aLockWithoutAFolderIsSwept() throws {
        try FileManager.default.createDirectory(at: rooms, withIntermediateDirectories: true)
        try Data("1\n".utf8).write(to: rooms.appending(path: "stray.lock"))
        #expect(RoomDirectory.sweep(rooms) == ["stray"])
        #expect(contents() == [])
    }

    @Test func ownersNamesLiveRoomsOnly() throws {
        let live = try RoomDirectory.create(in: rooms)
        do { _ = try RoomDirectory.create(in: rooms) }  // released at once: not an owner
        #expect(RoomDirectory.owners(in: rooms) == [RoomDirectory.Owner(id: live.id, pid: getpid())])
        live.remove()
        RoomDirectory.sweep(rooms)
        #expect(contents() == [])
    }
}
