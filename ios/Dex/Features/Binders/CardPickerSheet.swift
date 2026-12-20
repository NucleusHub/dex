import NucleusUI
import SwiftUI

/// Picks a card for a binder pocket: your collection first, any card by search.
struct CardPickerSheet: View {
    let binderID: String
    let position: Int
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var everything = false
    @State private var results: [CardSummary] = []

    var body: some View {
        NucleusSheetPage("Put a card here", onCancel: { dismiss() }) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Nucleus.secondaryText)
                TextField("Name or number", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            .nucleusGlass(in: Capsule())
            .padding(.bottom, 12)
            NucleusSegmented(selection: $everything, items: [(false, "My collection"), (true, "All cards")], fill: true)
                .padding(.bottom, 16)
            if results.isEmpty {
                NucleusEmptyState("rectangle.portrait.on.rectangle.portrait", title: everything ? "Search for a card" : "No cards",
                                  message: everything ? "Type a name, a number or a code like PRE 124." : "Nothing in your collection matches.")
            } else {
                LazyVGrid(columns: cardGrid(columns: 3), spacing: 14) {
                    ForEach(results) { s in
                        Button {
                            store.setSlot(binderID, position: position, cardId: s.cardId)
                            Haptics.success()
                            dismiss()
                        } label: { CardTile(card: s, item: store.item(s.cardId), dimUnowned: false) }
                            .buttonStyle(NucleusPressStyle())
                    }
                }
            }
        }
        .task(id: "\(query)|\(everything)") {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            results = find()
        }
    }

    private func find() -> [CardSummary] {
        if everything {
            return catalog.search(CatalogStore.Filter(query: query), owned: store.isOwned, limit: 150).results
        }
        let q = Normalize.name(query)
        let inBinder = Set(store.binder(binderID)?.slots.map(\.cardId) ?? [])
        return store.items.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap { catalog.summary($0.cardId) }
            .filter { !inBinder.contains($0.cardId) }
            .filter { q.isEmpty || $0.searchName.contains(q) || $0.number.lowercased() == query.lowercased() }
    }
}
