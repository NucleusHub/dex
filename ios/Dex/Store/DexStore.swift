import Foundation
import Observation

/// The collection, binders and settings, on the device. Works with no account and no server;
/// every local change is marked pending so `CloudSync` can send it whenever the server is reachable.
@MainActor
@Observable
final class DexStore {
    private(set) var document: DexDocument
    /// Owned card counts per set and per series, rebuilt when the collection changes.
    private(set) var ownedBySet: [String: Int] = [:]
    private(set) var ownedBySeries: [String: Int] = [:]

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var listeners: [() -> Void] = []

    init(fileURL: URL = DexStore.defaultURL) {
        self.fileURL = fileURL
        document = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(DexDocument.self, from: $0) } ?? DexDocument()
        recount()
    }

    nonisolated static var defaultURL: URL {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "dex.json")
    }

    var items: [String: CollectionItem] { document.items }
    var binders: [Binder] { document.binders.sorted { $0.updatedAt > $1.updatedAt } }
    var settings: DexSettings { document.settings }
    var totalOwned: Int { document.items.count }
    var totalCopies: Int { document.items.values.reduce(0) { $0 + $1.quantity } }

    func item(_ cardId: String) -> CollectionItem? { document.items[cardId] }
    func isOwned(_ cardId: String) -> Bool { document.items[cardId] != nil }
    func binder(_ id: String) -> Binder? { document.binders.first { $0.id == id } }

    func onLocalChange(_ listener: @escaping () -> Void) { listeners.append(listener) }

    // MARK: Collection

    /// Adds one copy, or one more of a card already owned.
    func add(_ card: Card, quantity: Int = 1) {
        let now = Timestamp.now()
        mutate(DexDocument.Key.item(card.cardId)) { doc in
            if var item = doc.items[card.cardId] {
                item.quantity += quantity
                item.updatedAt = now
                doc.items[card.cardId] = item
            } else {
                doc.items[card.cardId] = CollectionItem(cardId: card.cardId, setId: card.setId, seriesId: card.seriesId,
                                                        quantity: max(1, quantity), addedAt: now, updatedAt: now)
            }
            doc.deleted[DexDocument.Key.item(card.cardId)] = nil
        }
    }

    func updateItem(_ cardId: String, _ change: (inout CollectionItem) -> Void) {
        guard var item = document.items[cardId] else { return }
        let before = item
        change(&item)
        item.quantity = max(1, item.quantity)
        guard item != before else { return }
        item.updatedAt = Timestamp.now()
        mutate(DexDocument.Key.item(cardId)) { $0.items[cardId] = item }
    }

    func remove(_ cardId: String) {
        guard document.items[cardId] != nil else { return }
        if HandAdded.contains(cardId) { return removeHandAdded(cardId) }
        mutate(DexDocument.Key.item(cardId)) { doc in
            doc.items[cardId] = nil
            doc.deleted[DexDocument.Key.item(cardId)] = Timestamp.now()
        }
    }

    // MARK: Cards added by hand

    var customCards: [String: Card] { document.customCards ?? [:] }

    func addHandAdded(_ card: Card, photo: String?) {
        saveHandAdded(card)
        add(card)
        if let photo { updateItem(card.cardId) { $0.photo = photo } }
    }

    func saveHandAdded(_ card: Card) {
        var doc = document
        doc.customCards = (doc.customCards ?? [:]).merging([card.cardId: card]) { _, new in new }
        document = doc
        scheduleSave()
    }

    /// The card goes with its copy: it only exists to be collected. Never sent, so no tombstone.
    private func removeHandAdded(_ cardId: String) {
        var doc = document
        doc.items[cardId] = nil
        doc.customCards?[cardId] = nil
        doc.pending.remove(DexDocument.Key.item(cardId))
        for i in doc.binders.indices where doc.binders[i].slots.contains(where: { $0.cardId == cardId }) {
            doc.binders[i].slots.removeAll { $0.cardId == cardId }
            doc.binders[i].updatedAt = Timestamp.now()
            doc.pending.insert(DexDocument.Key.binder(doc.binders[i].id))
        }
        document = doc
        recount()
        scheduleSave()
        listeners.forEach { $0() }
    }

    /// Moves a hand-added card's copies, details and binder pockets onto the catalog card that has arrived.
    func handOver(_ customId: String, to real: CardSummary) {
        var doc = document
        let now = Timestamp.now()
        if let old = doc.items[customId] {
            var item = doc.items[real.cardId] ?? old
            if doc.items[real.cardId] != nil {
                item.quantity += old.quantity
                item.photo = item.photo ?? old.photo
                item.notes = item.notes.isEmpty ? old.notes : item.notes
                item.purchase = item.purchase ?? old.purchase
                item.favorite = item.favorite || old.favorite
            }
            item.cardId = real.cardId
            item.setId = real.setId
            item.seriesId = real.seriesId
            item.updatedAt = now
            doc.items[real.cardId] = item
            doc.pending.insert(DexDocument.Key.item(real.cardId))
            doc.deleted[DexDocument.Key.item(real.cardId)] = nil
        }
        doc.items[customId] = nil
        doc.customCards?[customId] = nil
        doc.pending.remove(DexDocument.Key.item(customId))
        for i in doc.binders.indices where doc.binders[i].slots.contains(where: { $0.cardId == customId }) {
            for j in doc.binders[i].slots.indices where doc.binders[i].slots[j].cardId == customId { doc.binders[i].slots[j].cardId = real.cardId }
            doc.binders[i].updatedAt = now
            doc.pending.insert(DexDocument.Key.binder(doc.binders[i].id))
        }
        document = doc
        recount()
        scheduleSave()
        listeners.forEach { $0() }
    }

    // MARK: Binders

    @discardableResult
    func createBinder(name: String, layout: BinderLayout, pageCount: Int, cover: BinderCover) -> String {
        let now = Timestamp.now()
        let binder = Binder(id: RecordID.make(), name: name, layout: layout, pageCount: max(1, pageCount), cover: cover, createdAt: now, updatedAt: now)
        mutate(DexDocument.Key.binder(binder.id)) { $0.binders.append(binder) }
        return binder.id
    }

    /// `silent` rewrites a binder without marking it changed: sync swapping a local cover for its upload.
    func updateBinder(_ id: String, silent: Bool, _ change: (inout Binder) -> Void) {
        guard silent else { return updateBinder(id, change) }
        guard let index = document.binders.firstIndex(where: { $0.id == id }) else { return }
        change(&document.binders[index])
        scheduleSave()
    }

    func updateBinder(_ id: String, _ change: (inout Binder) -> Void) {
        guard let index = document.binders.firstIndex(where: { $0.id == id }) else { return }
        var binder = document.binders[index]
        let before = binder
        change(&binder)
        binder.pageCount = max(1, binder.pageCount)
        guard binder != before else { return }
        binder.updatedAt = Timestamp.now()
        mutate(DexDocument.Key.binder(id)) { $0.binders[index] = binder }
    }

    /// Puts a card in a pocket, or empties it with nil.
    func setSlot(_ binderID: String, position: Int, cardId: String?) {
        updateBinder(binderID) { b in
            b.slots.removeAll { $0.position == position }
            if let cardId { b.slots.append(BinderSlot(position: position, cardId: cardId)) }
            b.slots.sort { $0.position < $1.position }
        }
    }

    /// Swaps two pockets, either of which may be empty.
    func moveSlot(_ binderID: String, from: Int, to: Int) {
        guard from != to else { return }
        updateBinder(binderID) { b in
            let a = b.card(at: from), c = b.card(at: to)
            b.slots.removeAll { $0.position == from || $0.position == to }
            if let a { b.slots.append(BinderSlot(position: to, cardId: a)) }
            if let c { b.slots.append(BinderSlot(position: from, cardId: c)) }
            b.slots.sort { $0.position < $1.position }
        }
    }

    /// Never touches the collection: a binder arranges cards, it doesn't own them.
    func deleteBinder(_ id: String) {
        guard document.binders.contains(where: { $0.id == id }) else { return }
        mutate(DexDocument.Key.binder(id)) { doc in
            doc.binders.removeAll { $0.id == id }
            doc.deleted[DexDocument.Key.binder(id)] = Timestamp.now()
        }
    }

    // MARK: Settings

    func updateSettings(_ change: (inout DexSettings) -> Void) {
        var next = document.settings
        change(&next)
        guard next != document.settings else { return }
        mutate(DexDocument.Key.settings) { $0.settings = next }
    }

    // MARK: Sync and lifecycle

    /// Replaces the whole document (sync, debug data). `silent` skips telling sync about it.
    func replace(with doc: DexDocument, silent: Bool = false) {
        document = doc
        recount()
        scheduleSave()
        if !silent { listeners.forEach { $0() } }
    }

    /// Starting clean: the collection goes, settings stay.
    func clearData() {
        replace(with: DexDocument(settings: document.settings), silent: true)
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        write(document)
    }

    private func mutate(_ key: String, _ change: (inout DexDocument) -> Void) {
        var doc = document
        change(&doc)
        doc.pending.insert(key)
        document = doc
        if key.hasPrefix("item:") { recount() }
        scheduleSave()
        listeners.forEach { $0() }
    }

    private func recount() {
        var bySet: [String: Int] = [:], bySeries: [String: Int] = [:]
        for item in document.items.values {
            bySet[item.setId, default: 0] += 1
            bySeries[item.seriesId, default: 0] += 1
        }
        ownedBySet = bySet
        ownedBySeries = bySeries
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.write(self.document)
        }
    }

    private func write(_ doc: DexDocument) {
        guard let data = try? JSONEncoder().encode(doc) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
