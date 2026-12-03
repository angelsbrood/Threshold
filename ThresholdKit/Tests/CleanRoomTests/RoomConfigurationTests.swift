import Foundation
import Testing
import Virtualization
@testable import CleanRoom

/// What a task room's VM is made of. Validating needs the virtualization entitlement, so this checks the configuration as built.
@Suite struct RoomConfigurationTests {
    @Test func aTaskRoomHasOnlyTheNarrowDoor() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = folder.appending(path: "disk.raw")
        FileManager.default.createFile(atPath: disk.path, contents: nil)
        let handle = try FileHandle(forWritingTo: disk)
        try handle.truncate(atOffset: 64 << 20)
        try handle.close()

        let configuration = try RoomConfiguration(
            disk: disk,
            efiVariableStore: folder.appending(path: "efi-vars"),
            console: folder.appending(path: "console.log"),
            cpuCount: 2,
            memorySize: 2 << 30
        ).buildVirtualMachineConfiguration()

        #expect(configuration.networkDevices.isEmpty)
        #expect(configuration.graphicsDevices.isEmpty)
        #expect(configuration.socketDevices.count == 1)
        #expect(configuration.storageDevices.count == 1)
        #expect(configuration.consoleDevices.isEmpty)
        #expect(configuration.serialPorts.count == 1)
        #expect(configuration.cpuCount == 2)
        #expect(configuration.memorySize == 2 << 30)
    }
}
