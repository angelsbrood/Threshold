import Foundation
import Virtualization

/// What one clean room's VM is made of.
///
/// The configuration is deliberately narrow:
/// - EFI boot
/// - virtio block storage on the room's own disk clone, plus an optional read-only cloud-init seed
/// - no network device: the room's only way out is the egress proxy across the virtio socket
///   (image builds use it too; NAT remains only for the milestone 1 probe image)
/// - one virtio socket device, the narrow door
/// - a virtio console written to a file, as a debug artifact
/// - no graphics device: the guest's display is Xvfb, internal to the VM
/// - for image builds only, a named virtio console port the provisioning script writes its log to
public struct RoomConfiguration: Sendable {
    public enum Network: Sendable {
        /// No network device. The default, and the only choice for task rooms.
        case none
        /// Virtualization's NAT. The milestone 1 probe image only; it goes with the probes.
        case nat
    }

    /// The guest sees the provisioning log's port as `/dev/virtio-ports/threshold.build`.
    public static let provisioningPortName = "threshold.build"

    public var disk: URL
    public var seed: URL?
    public var efiVariableStore: URL
    public var console: URL
    /// Where the provisioning port is written, for image builds. Task rooms have no such port.
    public var provisioningLog: URL?
    public var cpuCount: Int
    public var memorySize: UInt64
    public var network: Network

    public init(
        disk: URL,
        seed: URL? = nil,
        efiVariableStore: URL,
        console: URL,
        provisioningLog: URL? = nil,
        cpuCount: Int = 4,
        memorySize: UInt64 = 4 << 30,
        network: Network = .none
    ) {
        self.disk = disk
        self.seed = seed
        self.efiVariableStore = efiVariableStore
        self.console = console
        self.provisioningLog = provisioningLog
        self.cpuCount = cpuCount
        self.memorySize = memorySize
        self.network = network
    }

    /// Builds and validates the Virtualization configuration. Creates a fresh EFI variable store.
    func makeVirtualMachineConfiguration() throws -> VZVirtualMachineConfiguration {
        let configuration = try buildVirtualMachineConfiguration()
        try configuration.validate()
        return configuration
    }

    /// Builds the configuration without validating it. Validation needs the virtualization
    /// entitlement, which test binaries don't carry, so the tests check what's built here.
    func buildVirtualMachineConfiguration() throws -> VZVirtualMachineConfiguration {
        let configuration = VZVirtualMachineConfiguration()
        configuration.platform = VZGenericPlatformConfiguration()
        configuration.cpuCount = cpuCount
        configuration.memorySize = memorySize

        let bootLoader = VZEFIBootLoader()
        bootLoader.variableStore = try VZEFIVariableStore(
            creatingVariableStoreAt: efiVariableStore,
            options: [.allowOverwrite]
        )
        configuration.bootLoader = bootLoader

        // Cached with full synchronization: the setting Linux guests need to
        // keep ext4 consistent across a guest-initiated poweroff.
        var storage: [VZStorageDeviceConfiguration] = [
            VZVirtioBlockDeviceConfiguration(attachment: try VZDiskImageStorageDeviceAttachment(
                url: disk, readOnly: false, cachingMode: .cached, synchronizationMode: .full
            )),
        ]
        if let seed {
            storage.append(VZVirtioBlockDeviceConfiguration(attachment: try VZDiskImageStorageDeviceAttachment(
                url: seed, readOnly: true
            )))
        }
        configuration.storageDevices = storage

        switch network {
        case .none:
            configuration.networkDevices = []
        case .nat:
            let device = VZVirtioNetworkDeviceConfiguration()
            device.attachment = VZNATNetworkDeviceAttachment()
            device.macAddress = .randomLocallyAdministered()
            configuration.networkDevices = [device]
        }

        configuration.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        configuration.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]

        let console = VZVirtioConsoleDeviceSerialPortConfiguration()
        console.attachment = try VZFileSerialPortAttachment(url: self.console, append: false)
        configuration.serialPorts = [console]

        // A named port rather than a second hvc console: the guest finds it by name, and
        // no getty attaches to it (one on hvc0 overwrote the probe build's output).
        if let provisioningLog {
            let port = VZVirtioConsolePortConfiguration()
            port.name = Self.provisioningPortName
            port.isConsole = false
            port.attachment = try VZFileSerialPortAttachment(url: provisioningLog, append: false)
            let device = VZVirtioConsoleDeviceConfiguration()
            device.ports[0] = port
            configuration.consoleDevices = [device]
        }

        return configuration
    }
}
