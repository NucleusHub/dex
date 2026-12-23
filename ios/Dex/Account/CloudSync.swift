import Foundation
import Observation
import UIKit

/// Keeps the device's collection, binders and settings in step with the Dex server through its REST API.
/// The device is the working copy: everything works offline, and pending changes go up whenever the
/// server can be reached. Also keeps the catalog copy fresh.
@MainActor
@Observable
final class CloudSync {
    enum Status: Equatable { case idle, syncing, offline, error(String) }

    private(set) var status: Status = .idle
    private(set) var lastSyncedAt: Date?

    private let store: DexStore
    private let catalog: CatalogStore
    private let auth: NucleusID
    private let preferences: Preferences
    @ObservationIgnored private var book: SyncBook
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false

    private static let pushDelay: Duration = .milliseconds(1500)
    /// The catalog changes a few times a year; a quiet check once a day is plenty.
    private static let catalogInterval: TimeInterval = 24 * 3600

    init(store: DexStore, catalog: CatalogStore, auth: NucleusID, preferences: Preferences) {
        self.store = store
        self.catalog = catalog
        self.auth = auth
        self.preferences = preferences
        book = SyncBook.load()
        lastSyncedAt = Timestamp.date(book.lastSyncedAt)
        store.onLocalChange { [weak self] in self?.schedulePush() }
        auth.onSignedIn = { [weak self] mode in await self?.signedIn(mode) }
        auth.onSignedOut = { [weak self] clean in await self?.signedOut(clean: clean) ?? true }
        auth.onExpired = { [weak self] in self?.reset() }
    }

    var api: DexAPI { DexAPI(auth: auth) }
    /// Pending changes the server can take; cards it doesn't know stay on the device and don't count.
    var hasUnsentChanges: Bool {
        store.document.pending.contains { key in
            guard key.hasPrefix("item:") else { return true }
            return catalog.isServerCard(String(key.dropFirst(5)))
        }
    }

    /// Cards in the collection that only this device can keep (international, or sets the server lacks).
    var deviceOnlyCount: Int { store.items.keys.filter { !catalog.isServerCard($0) }.count }

    // MARK: Triggers

    private func schedulePush() {
        guard auth.isSignedIn else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: Self.pushDelay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    private func signedIn(_ mode: NucleusID.Mode) async {
        book = SyncBook()
        if mode == .clean { store.clearData() }
        await syncNow()
        await refreshCatalog(force: false, ifStale: false)
    }

    /// With `clean`, the device is emptied only once everything here reached the account;
    /// otherwise it keeps the collection and says so (false).
    private func signedOut(clean: Bool) async -> Bool {
        await syncNow()
        let synced = status == .idle && !hasUnsentChanges
        if clean && synced { store.clearData() }
        reset()
        return !clean || synced
    }

    private func reset() {
        pushTask?.cancel()
        book = SyncBook()
        SyncBook.clear()
        lastSyncedAt = nil
        status = .idle
    }

    func flushInBackground() {
        guard hasUnsentChanges, auth.isSignedIn else { return }
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask { task.end() }
        Task {
            await syncNow()
            task.end()
        }
    }

    /// Downloads the catalog when there's none yet or it's a day old; `force` re-fetches every set.
    /// Works without an account too: English then comes from pokemontcg.io.
    func refreshCatalog(force: Bool, ifStale: Bool = true) async {
        if ifStale, !force, !catalog.isEmpty, let at = catalog.updatedAt, Date().timeIntervalSince(at) < Self.catalogInterval { return }
        await catalog.download(api: auth.isSignedIn ? api : nil, languages: preferences.catalogLanguages, force: force)
    }

    // MARK: Syncing

    /// One run at a time; a call during a run asks for another, and returns only after that one too.
    func syncNow() async {
        guard auth.isSignedIn else { return }
        pushTask?.cancel()
        if let running {
            again = true
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                again = false
                await runOnce()
            } while again && auth.isSignedIn
            // Cleared in the same step as the last check, so no caller can wait on a finished run.
            running = nil
        }
        running = task
        await task.value
    }

    private func runOnce() async {
        status = .syncing
        defer { book.save() }
        do {
            try await round()
            book.initialized = true
            book.lastSyncedAt = Timestamp.now()
            lastSyncedAt = Date()
            status = .idle
        } catch {
            if !auth.isSignedIn { status = .idle } else if error is URLError { status = .offline } else { status = .error(error.dexMessage) }
        }
    }

    // MARK: One round

    private struct ServerItem: Decodable {
        struct CardRef: Decodable { var setId: String; var seriesId: String }
        var cardId: String
        var quantity: Int?
        var condition: String?
        var language: String?
        var notes: String?
        var favorite: Bool?
        var purchase: Purchase?
        var photo: String?
        var addedAt: String?
        var updatedAt: String?
        var card: CardRef?
    }

    private struct ItemPage: Decodable {
        var items: [ServerItem]
        var total: Int
    }

    private struct ServerBinder: Decodable {
        var id: String
        var name: String
        var layout: String?
        var pageCount: Int?
        var cover: BinderCover?
        var role: String?
        var canEditCards: Bool?
        var canEditBinder: Bool?
        var shared: Bool?
        var createdAt: String?
        var updatedAt: String?
    }

    private struct BinderList: Decodable { var binders: [ServerBinder] }

    private struct BinderDetail: Decodable {
        struct Pocket: Decodable {
            struct CardRef: Decodable { var cardId: String }
            var position: Int
            var card: CardRef?
        }
        var binder: ServerBinder
        var pages: [[Pocket]]
    }

    private func round() async throws {
        let api = api
        async let itemsFetch = fetchItems(api)
        async let bindersFetch = api.get(BinderList.self, "binders")
        async let settingsFetch = api.get(DexSettings.self, "settings")
        let (serverItems, serverBinders, serverSettings) = try await (itemsFetch, bindersFetch.binders, settingsFetch)
        let before = store.document
        let initialized = book.initialized

        // Collection, keyed on card id.
        var remoteItems: [String: Remote<CollectionItem>] = [:]
        for s in serverItems {
            guard let item = collectionItem(s) else { continue }
            remoteItems[s.cardId] = Remote(record: item, updatedAt: s.updatedAt ?? "")
        }
        let itemPlan = SyncPlan.make(local: before.items, localUpdatedAt: \.updatedAt, server: remoteItems,
                                     tombstones: ids(before.deleted, "item:"), pending: Set(ids(before.pending, "item:")),
                                     synced: book.synced.compactMapKeys("item:"), initialized: initialized)
        var pushedItems: [String: String] = [:]
        var uploadedPhotos: [String: (local: String, remote: String)] = [:]
        for var item in itemPlan.create + itemPlan.update where catalog.isServerCard(item.cardId) {
            // A photo taken on this device goes up first; if that fails the item waits for the next round.
            if let photo = item.photo, CoverFiles.isLocal(photo) {
                guard let remote = try? await CoverFiles.upload(photo, auth: auth) else { continue }
                item.photo = remote
                uploadedPhotos[item.cardId] = (photo, remote)
            }
            let isNew = remoteItems[item.cardId] == nil
            let written = isNew
                ? try await api.json("POST", "collection", body: itemBody(item, includeCard: true), missingOK: true)
                : try await api.json("PATCH", "collection/\(CatalogStore.path(item.cardId))", body: itemBody(item, includeCard: false), missingOK: true)
            if let at = written?.object?["updatedAt"]?.string {
                book.synced[DexDocument.Key.item(item.cardId)] = at
                pushedItems[item.cardId] = item.updatedAt
            }
        }
        for cardId in itemPlan.delete {
            _ = try await api.call("DELETE", "collection/\(CatalogStore.path(cardId))", missingOK: true)
            book.synced[DexDocument.Key.item(cardId)] = nil
        }

        // Binders, keyed on the local id; a binder first seen on the server keeps its server id here.
        var remoteBinders: [String: Remote<Binder>] = [:]
        var serverIDOf: [String: String] = [:]
        for s in serverBinders {
            let local = book.localBinderID(forServer: s.id) ?? s.id
            serverIDOf[local] = s.id
            remoteBinders[local] = Remote(record: binder(s, id: local, slots: before.binders.first { $0.id == local }?.slots ?? []), updatedAt: s.updatedAt ?? "")
        }
        let localBinders = Dictionary(before.binders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let binderPlan = SyncPlan.make(local: localBinders, localUpdatedAt: \.updatedAt, server: remoteBinders,
                                       tombstones: ids(before.deleted, "binder:"), pending: Set(ids(before.pending, "binder:")),
                                       synced: book.synced.compactMapKeys("binder:"), initialized: initialized)
        var pushedBinders: [String: String] = [:]
        for var b in binderPlan.create + binderPlan.update {
            // A cover picked on this device goes up first; if that fails the binder waits for the next round.
            if b.cover.kind == .upload, CoverFiles.isLocal(b.cover.url) {
                guard let remote = try? await CoverFiles.upload(b.cover.url, auth: auth) else { continue }
                let local = b.cover.url
                b.cover.url = remote
                store.updateBinder(b.id, silent: true) { if $0.cover.url == local { $0.cover.url = remote } }
            }
            var sid = serverIDOf[b.id]
            var written: JSONValue?
            if let existing = sid, b.canEditBinder {
                written = try await api.json("PATCH", "binders/\(existing)", body: binderBody(b), missingOK: true)
                if written == nil { sid = nil }
            }
            if sid == nil {
                written = try await api.json("POST", "binders", body: binderBody(b))
                sid = written?.object?["id"]?.string
                if let sid { book.binderIDs[b.id] = sid }
                book.save()
            }
            guard let sid else { continue }
            if b.canEditCards {
                // Cards the server doesn't know stay in this device's copy of the binder only.
                let slots: JSONValue = .array(b.slots.filter { catalog.isServerCard($0.cardId) }.map { ["position": .number(Double($0.position)), "cardId": .string($0.cardId)] })
                written = try await api.json("PUT", "binders/\(sid)/slots", body: ["slots": slots], missingOK: true) ?? written
            }
            if let at = written?.object?["updatedAt"]?.string {
                book.synced[DexDocument.Key.binder(b.id)] = at
                pushedBinders[b.id] = b.updatedAt
            }
        }
        for local in binderPlan.delete {
            if let sid = serverIDOf[local] { _ = try await api.call("DELETE", "binders/\(sid)", missingOK: true) }
            book.synced[DexDocument.Key.binder(local)] = nil
            book.binderIDs[local] = nil
        }
        // Pulled binders need their pockets, which only the detail has.
        var pulledBinders: [Remote<Binder>] = []
        for remote in binderPlan.pull {
            guard let sid = serverIDOf[remote.record.id],
                  let data = try await api.call("GET", "binders/\(sid)", missingOK: true),
                  let detail = try? JSONDecoder().decode(BinderDetail.self, from: data) else { continue }
            var slots = detail.pages.flatMap { $0 }.compactMap { p in p.card.map { BinderSlot(position: p.position, cardId: $0.cardId) } }
            // Keep this device's own cards where the server's copy left their pockets empty.
            let taken = Set(slots.map(\.position))
            slots += (localBinders[remote.record.id]?.slots ?? []).filter { !catalog.isServerCard($0.cardId) && !taken.contains($0.position) }
            slots.sort { $0.position < $1.position }
            var b = binder(detail.binder, id: remote.record.id, slots: slots)
            b.pageCount = detail.binder.pageCount ?? b.pageCount
            pulledBinders.append(Remote(record: b, updatedAt: remote.updatedAt))
            if remote.record.id != sid { book.binderIDs[remote.record.id] = sid }
        }

        // Settings: one record.
        let settingsKey = DexDocument.Key.settings
        var pulledSettings: DexSettings?
        if before.pending.contains(settingsKey) {
            _ = try await api.json("PUT", "settings", body: settingsBody(before.settings))
        } else if serverSettings != before.settings {
            pulledSettings = serverSettings
        }

        // Back on the device. Anything edited while the requests ran stays pending for the next round.
        var doc = store.document
        for (cardId, p) in uploadedPhotos where doc.items[cardId]?.photo == p.local { doc.items[cardId]?.photo = p.remote }
        for (cardId, sentAt) in pushedItems where doc.items[cardId]?.updatedAt == sentAt { doc.pending.remove(DexDocument.Key.item(cardId)) }
        for remote in itemPlan.pull where doc.adopt(remote.record, since: before) {
            book.synced[DexDocument.Key.item(remote.record.cardId)] = remote.updatedAt
        }
        for cardId in itemPlan.remove where !doc.pending.contains(DexDocument.Key.item(cardId)) {
            doc.items[cardId] = nil
            book.synced[DexDocument.Key.item(cardId)] = nil
        }
        for cardId in itemPlan.delete + itemPlan.forget where doc.items[cardId] == nil {
            doc.deleted[DexDocument.Key.item(cardId)] = nil
            doc.pending.remove(DexDocument.Key.item(cardId))
        }

        for (id, sentAt) in pushedBinders where doc.binders.first(where: { $0.id == id })?.updatedAt == sentAt { doc.pending.remove(DexDocument.Key.binder(id)) }
        for remote in pulledBinders where doc.adopt(remote.record, since: before) {
            book.synced[DexDocument.Key.binder(remote.record.id)] = remote.updatedAt
        }
        for id in binderPlan.remove where !doc.pending.contains(DexDocument.Key.binder(id)) {
            doc.binders.removeAll { $0.id == id }
            book.synced[DexDocument.Key.binder(id)] = nil
            book.binderIDs[id] = nil
        }
        for id in binderPlan.delete + binderPlan.forget where !doc.binders.contains(where: { $0.id == id }) {
            doc.deleted[DexDocument.Key.binder(id)] = nil
            doc.pending.remove(DexDocument.Key.binder(id))
        }

        if before.pending.contains(settingsKey), doc.settings == before.settings { doc.pending.remove(settingsKey) }
        if let pulledSettings, doc.settings == before.settings, !doc.pending.contains(settingsKey) { doc.settings = pulledSettings }

        if doc != store.document { store.replace(with: doc, silent: true) }
    }

    private func fetchItems(_ api: DexAPI) async throws -> [ServerItem] {
        var all: [ServerItem] = []
        var page = 1
        while true {
            let p = try await api.get(ItemPage.self, "collection", query: ["page": "\(page)", "pageSize": "200"])
            all += p.items
            if p.items.isEmpty || all.count >= p.total { return all }
            page += 1
        }
    }

    // MARK: Shapes

    private func collectionItem(_ s: ServerItem) -> CollectionItem? {
        // The copy here fills in for a card neither side's catalog has, or the plan would delete it.
        let summary = catalog.summary(s.cardId), local = store.items[s.cardId]
        guard let setId = s.card?.setId ?? summary?.setId ?? local?.setId,
              let seriesId = s.card?.seriesId ?? summary?.seriesId ?? local?.seriesId else { return nil }
        let now = Timestamp.now()
        return CollectionItem(cardId: s.cardId, setId: setId, seriesId: seriesId, quantity: max(1, s.quantity ?? 1),
                              condition: Condition(rawValue: s.condition ?? "") ?? .near_mint, language: s.language ?? "en",
                              notes: s.notes ?? "", favorite: s.favorite ?? false, purchase: s.purchase,
                              addedAt: s.addedAt ?? now, updatedAt: s.updatedAt ?? now, photo: s.photo?.isEmpty == false ? s.photo : nil)
    }

    private func binder(_ s: ServerBinder, id: String, slots: [BinderSlot]) -> Binder {
        let now = Timestamp.now()
        return Binder(id: id, name: s.name, layout: BinderLayout(rawValue: s.layout ?? "") ?? .threeByThree, pageCount: max(1, s.pageCount ?? 1),
                      cover: s.cover ?? BinderCover(), slots: slots, role: s.role ?? "owner", canEditCards: s.canEditCards ?? true,
                      canEditBinder: s.canEditBinder ?? true, shared: s.shared ?? false, createdAt: s.createdAt ?? now, updatedAt: s.updatedAt ?? now)
    }

    private func itemBody(_ item: CollectionItem, includeCard: Bool) -> JSONValue {
        var o: [String: JSONValue] = [
            "quantity": .number(Double(item.quantity)), "condition": .string(item.condition.rawValue),
            "language": .string(item.language), "notes": .string(item.notes), "favorite": .bool(item.favorite),
        ]
        // A photo still only on this device isn't sent; the sync uploads it first.
        if !CoverFiles.isLocal(item.photo ?? "") { o["photo"] = .string(item.photo ?? "") }
        if let p = item.purchase {
            o["purchase"] = ["price": JSONValue(p.price), "currency": .string(p.currency), "date": JSONValue(p.date), "source": .string(p.source)]
        } else {
            o["purchase"] = .null
        }
        if includeCard { o["cardId"] = .string(item.cardId) }
        return .object(o)
    }

    private func binderBody(_ b: Binder) -> JSONValue {
        ["name": .string(b.name), "layout": .string(b.layout.rawValue), "pageCount": .number(Double(b.pageCount)),
         "cover": ["kind": .string(b.cover.kind.rawValue), "url": .string(b.cover.url), "refId": .string(b.cover.refId)]]
    }

    private func settingsBody(_ s: DexSettings) -> JSONValue {
        ["preferredPriceSource": .string(s.preferredPriceSource.rawValue), "defaultBinderLayout": .string(s.defaultBinderLayout.rawValue),
         "showUnowned": .bool(s.showUnowned), "showPricesInGrid": .bool(s.showPricesInGrid)]
    }

    private func ids<S: Sequence>(_ keys: S, _ prefix: String) -> [String] where S.Element == String {
        keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    private func ids(_ dict: [String: String], _ prefix: String) -> [String: String] {
        dict.compactMapKeys(prefix)
    }
}

/// The expiration handler has to end the task it belongs to, so the id lives in a box.
@MainActor
private final class BackgroundTask {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

private extension Dictionary where Key == String, Value == String {
    /// The entries whose key starts with `prefix`, with the prefix taken off.
    func compactMapKeys(_ prefix: String) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in self where k.hasPrefix(prefix) { out[String(k.dropFirst(prefix.count))] = v }
        return out
    }
}
