import Foundation

/// Where sync left off, per account: the server's `updatedAt` for every record as last seen, and which
/// server binder each local binder is.
struct SyncBook: Codable, Equatable {
    var initialized = false
    var synced: [String: String] = [:]
    var binderIDs: [String: String] = [:]
    var lastSyncedAt: String?

    private static let key = "dex.syncBook"

    static func load(_ defaults: UserDefaults = .standard) -> SyncBook {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SyncBook.self, from: $0) } ?? SyncBook()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func clear(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    func localBinderID(forServer sid: String) -> String? { binderIDs.first { $0.value == sid }?.key }
}

/// A record as the server holds it, with its `updatedAt`.
struct Remote<Record> {
    var record: Record
    var updatedAt: String
}

/// What one sync round does for a kind of record. Pure, so the rules are testable on their own.
struct SyncPlan<Record> {
    var create: [Record] = []
    var update: [Record] = []
    /// Server ids (or keys) to delete there.
    var delete: [String] = []
    var pull: [Remote<Record>] = []
    /// Local ids to drop because the server no longer has them.
    var remove: [String] = []
    /// Tombstones that need no request any more.
    var forget: [String] = []

    /// The rules, per record key:
    /// - changed here only → push; changed on the server only → pull;
    /// - changed on both → the later `updatedAt` wins;
    /// - gone on the server and not changed here → gone here too;
    /// - deleted here → deleted there, unless the server changed it after the deletion.
    /// The first sync of an account never deletes anything on the server.
    static func make(local: [String: Record], localUpdatedAt: (Record) -> String,
                     server: [String: Remote<Record>], tombstones: [String: String],
                     pending: Set<String>, synced: [String: String], initialized: Bool) -> SyncPlan {
        var plan = SyncPlan()
        for (id, record) in local {
            let isPending = pending.contains(id)
            if let remote = server[id] {
                let serverChanged = synced[id] != remote.updatedAt
                if isPending {
                    if serverChanged, remote.updatedAt > localUpdatedAt(record) { plan.pull.append(remote) } else { plan.update.append(record) }
                } else if serverChanged {
                    plan.pull.append(remote)
                }
            } else if isPending || synced[id] == nil {
                plan.create.append(record)
            } else {
                plan.remove.append(id)
            }
        }
        for (id, remote) in server where local[id] == nil {
            if let deletedAt = tombstones[id], initialized {
                let serverChanged = synced[id] != nil && synced[id] != remote.updatedAt
                if serverChanged, remote.updatedAt > deletedAt { plan.pull.append(remote) } else { plan.delete.append(id) }
            } else {
                plan.pull.append(remote)
            }
        }
        for id in tombstones.keys where server[id] == nil || !initialized { plan.forget.append(id) }
        return plan
    }
}

extension DexDocument {
    /// Takes the server's copy unless it was edited here after `before`, when the round started. A pending change
    /// the plan decided against is dropped with it, or it would block that copy forever.
    mutating func adopt(_ item: CollectionItem, since before: DexDocument) -> Bool {
        let id = item.cardId, key = Key.item(id)
        guard items[id] == before.items[id], deleted[key] == before.deleted[key] else { return false }
        items[id] = item
        deleted[key] = nil
        pending.remove(key)
        return true
    }

    mutating func adopt(_ binder: Binder, since before: DexDocument) -> Bool {
        let key = Key.binder(binder.id)
        let index = binders.firstIndex { $0.id == binder.id }
        guard index.map({ binders[$0] }) == before.binders.first(where: { $0.id == binder.id }),
              deleted[key] == before.deleted[key] else { return false }
        if let index { binders[index] = binder } else { binders.append(binder) }
        deleted[key] = nil
        pending.remove(key)
        return true
    }
}
