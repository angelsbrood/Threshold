// CleanRoom: one disposable Linux VM per task.
//
// Clones the golden disk (APFS clonefile), boots it through Virtualization with
// EFI, virtio block storage on the clone, a virtio socket device, and no network
// or graphics device. Waits for the guest helper's Ready frame, and on every
// exit path stops the VM and deletes the clone.
//
// Milestone 1, work item 3. What's here so far is what the probes need.

import Foundation
import Virtualization

public enum CleanRoomError: Error, CustomStringConvertible {
    case noSocketDevice
    case timedOut(String)

    public var description: String {
        switch self {
        case .noSocketDevice: "the VM has no virtio socket device"
        case .timedOut(let what): "timed out waiting for \(what)"
        }
    }
}

/// A running clean room. Virtualization operates the VM on the main queue, so this type lives on the main actor.
@MainActor
public final class CleanRoom: NSObject {
    private let machine: VZVirtualMachine
    private let watcher: StopWatcher
    private var listeners: [UInt32: Listener] = [:]
    public let configuration: RoomConfiguration

    public init(configuration: RoomConfiguration) throws {
        self.configuration = configuration
        machine = VZVirtualMachine(configuration: try configuration.makeVirtualMachineConfiguration())
        watcher = StopWatcher()
        super.init()
        machine.delegate = watcher
    }

    public var isStopped: Bool { watcher.stopped }
    public var stopError: (any Error)? { watcher.error }

    public func start() async throws {
        try await machine.start()
    }

    /// Waits for the guest to stop on its own, for example a provisioning run that powers off.
    public func waitUntilStopped(timeout: Duration) async throws {
        let deadline = ContinuousClock.now + timeout
        while !watcher.stopped {
            guard ContinuousClock.now < deadline else { throw CleanRoomError.timedOut("the guest to stop") }
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Asks the guest to shut down, and forces the VM off if it hasn't stopped within `grace`.
    public func stop(grace: Duration = .seconds(15)) async {
        guard !watcher.stopped else { return }
        if machine.canRequestStop, (try? machine.requestStop()) != nil {
            try? await waitUntilStopped(timeout: grace)
        }
        if !watcher.stopped, machine.canStop {
            try? await machine.stop()
            watcher.stopped = true
        }
    }

    /// Opens a connection to a port the guest listens on, across the virtio socket.
    public func connect(port: UInt32) async throws -> VZVirtioSocketConnection {
        guard let device = machine.socketDevices.first as? VZVirtioSocketDevice else {
            throw CleanRoomError.noSocketDevice
        }
        return try await device.connect(toPort: port)
    }

    /// Accepts connections the guest opens to the host on `port`. Each one is handed
    /// over as its own file descriptor, which the handler owns and must close.
    public func listen(port: UInt32, accept: @escaping @Sendable (Int32) -> Void) throws {
        guard let device = machine.socketDevices.first as? VZVirtioSocketDevice else {
            throw CleanRoomError.noSocketDevice
        }
        let listener = Listener(accept: accept)
        device.setSocketListener(listener.socketListener, forPort: port)
        listeners[port] = listener
    }
}

/// Hands each accepted guest connection over as a duplicate file descriptor, so it
/// outlives the connection object, which closes its own descriptor when it goes.
private final class Listener: NSObject, VZVirtioSocketListenerDelegate {
    let socketListener = VZVirtioSocketListener()
    private let accept: @Sendable (Int32) -> Void

    init(accept: @escaping @Sendable (Int32) -> Void) {
        self.accept = accept
        super.init()
        socketListener.delegate = self
    }

    func listener(
        _ listener: VZVirtioSocketListener,
        shouldAcceptNewConnection connection: VZVirtioSocketConnection,
        from socketDevice: VZVirtioSocketDevice
    ) -> Bool {
        let descriptor = dup(connection.fileDescriptor)
        guard descriptor >= 0 else { return false }
        accept(descriptor)
        return true
    }
}

/// Records how the VM stopped. Virtualization calls the delegate on the VM's queue, which is the main queue.
@MainActor
private final class StopWatcher: NSObject, VZVirtualMachineDelegate {
    var stopped = false
    var error: (any Error)?

    nonisolated func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        MainActor.assumeIsolated { stopped = true }
    }

    nonisolated func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: any Error) {
        MainActor.assumeIsolated {
            self.error = error
            stopped = true
        }
    }
}
