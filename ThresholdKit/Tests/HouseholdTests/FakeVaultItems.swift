import Foundation
import Household
import Synchronization

/// A Keychain that behaves as the iPhone's does (probe 2): a listing that would touch an item
/// behind Face ID is refused, a guarded item's data can't be read without Face ID, a quiet
/// lookup says only present or gone, and deleting needs nothing. It can be told to fail at the
/// n-th change, to cut a step short.
final class FakeVaultItems: VaultItems {
    struct Item: Equatable {
        var data: Data
        var seed: Bool
        var guarded: Bool
    }

    enum Refused: Error {
        /// errSecInteractionNotAllowed: the item is behind Face ID.
        case behindFaceID
        /// The step was cut short here.
        case cutShort
    }

    private struct Store {
        var services: [String: [String: Item]] = [:]
        var changes = 0
        var failAt: Int?
        var deleteSeededWipes = false
    }

    private let store = Mutex(Store())

    /// Fails the n-th change from now (0 is the next).
    func failAt(_ change: Int?) {
        store.withLock { state in state.failAt = change.map { $0 + state.changes } }
    }

    /// A mutation for the checks' tests: deleting the seed deletes everything, as deleting by
    /// service does.
    func makeDeleteSeededWipe() {
        store.withLock { $0.deleteSeededWipes = true }
    }

    /// What a service holds, guarded or not: for the tests' own checks only.
    func items(_ service: String) -> [String: Item] {
        store.withLock { $0.services[service] ?? [:] }
    }

    func put(_ data: Data, service: String, account: String, seed: Bool = false, guarded: Bool = false) {
        store.withLock { $0.services[service, default: [:]][account] = Item(data: data, seed: seed, guarded: guarded) }
    }

    func remove(service: String, account: String) {
        store.withLock { _ = $0.services[service]?.removeValue(forKey: account) }
    }

    private func change(_ body: (inout Store) -> Void) throws {
        try store.withLock { store in
            defer { store.changes += 1 }
            if store.failAt == store.changes { throw Refused.cutShort }
            body(&store)
        }
    }

    func write(_ data: Data, service: String, account: String, seed: Bool, guarded: Bool) throws {
        try change { $0.services[service, default: [:]][account] = Item(data: data, seed: seed, guarded: guarded) }
    }

    func read(service: String, account: String) throws -> Data? {
        try store.withLock { store in
            guard let item = store.services[service]?[account] else { return nil }
            if item.guarded { throw Refused.behindFaceID }
            return item.data
        }
    }

    func all(service: String) throws -> [VaultItem] {
        try store.withLock { store in
            let items = store.services[service] ?? [:]
            if items.values.contains(where: \.guarded) { throw Refused.behindFaceID }
            return items.map { VaultItem(account: $0.key, data: $0.value.data, seed: $0.value.seed) }
        }
    }

    func present(service: String, account: String) throws -> Bool {
        store.withLock { $0.services[service]?[account] != nil }
    }

    func delete(service: String, account: String) throws {
        try change { _ = $0.services[service]?.removeValue(forKey: account) }
    }

    func deleteSeeded(service: String) throws {
        try change { store in
            if store.deleteSeededWipes {
                store.services[service] = [:]
            } else {
                store.services[service] = store.services[service]?.filter { !$0.value.seed }
            }
        }
    }

    func deleteAll(service: String) throws {
        try change { $0.services[service] = nil }
    }
}
