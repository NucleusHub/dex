import NucleusUI
import SwiftUI

/// Every card in a set, in collector-number order, filterable by owned/missing and name or number.
struct SetPage: View {
    let setId: String
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var cards: [Card]?
    @State private var owned: CatalogStore.Filter.Owned = .all
    @State private var query = ""

    var body: some View {
        let set = catalog.set(setId)
        DexPage(set?.name ?? "", subtitle: set?.seriesName) {
            HeaderButton(systemImage: preferences.density == .comfortable ? "square.grid.3x3" : "square.grid.2x2", label: "Grid size") {
                withAnimation(NucleusMotion.quick) { preferences.density = preferences.density == .comfortable ? .dense : .comfortable }
            }
        } content: {
            if let set {
                let p = Progress(owned: store.ownedBySet[setId] ?? 0, total: set.total)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        ProgressLabel(progress: p)
                        Spacer()
                        if p.complete { Label("Complete", systemImage: "checkmark.seal.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Nucleus.success) }
                    }
                    ProgressBar(progress: p, height: 8)
                }
                .padding(16)
                .nucleusGlass(cornerRadius: NucleusRadius.card)
                .padding(.bottom, 16)
            }
            filters.padding(.bottom, 16)
            if let cards {
                let shown = filtered(cards)
                if shown.isEmpty {
                    NucleusEmptyState("line.3.horizontal.decrease.circle", title: "No matches", message: "No card matches these filters.")
                } else {
                    LazyVGrid(columns: cardGrid(columns: preferences.density.columns), spacing: 14) {
                        ForEach(shown) { card in
                            Button {
                                navigator.present(.card(CardRequest(cardId: card.cardId, siblings: shown.map(\.cardId))))
                            } label: {
                                CardTile(card: CardSummary(card), item: store.item(card.cardId),
                                         price: store.settings.showPricesInGrid ? card.value(preferring: store.settings.preferredPriceSource).map(Format.money) : nil,
                                         dimUnowned: store.settings.showUnowned)
                            }
                            .buttonStyle(NucleusPressStyle())
                            .contextMenu { quickActions(card) }
                        }
                    }
                }
            } else {
                SwiftUI.ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .task(id: setId) { cards = await catalog.cards(in: setId) ?? [] }
    }

    private var filters: some View {
        VStack(spacing: 10) {
            NucleusSegmented(selection: $owned, items: [(.all, "All"), (.owned, "Owned"), (.missing, "Missing")], fill: true)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Nucleus.secondaryText)
                TextField("Name or number", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Nucleus.secondaryText) }
                        .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: NucleusRadius.field, style: .continuous).fill(Nucleus.well))
        }
    }

    private func filtered(_ cards: [Card]) -> [Card] {
        let q = Normalize.name(query)
        return cards.filter { card in
            switch owned {
            case .all: break
            case .owned: guard store.isOwned(card.cardId) else { return false }
            case .missing: guard !store.isOwned(card.cardId) else { return false }
            }
            if !q.isEmpty {
                let number = query.trimmingCharacters(in: .whitespaces).lowercased()
                return Normalize.name(card.name).contains(q) || card.number.lowercased() == number
            }
            return true
        }
    }

    @ViewBuilder
    private func quickActions(_ card: Card) -> some View {
        Button { store.add(card); Haptics.success() } label: {
            Label(store.isOwned(card.cardId) ? "Add another copy" : "Add to collection", systemImage: "plus")
        }
        if store.isOwned(card.cardId) {
            Button { store.updateItem(card.cardId) { $0.favorite.toggle() } } label: {
                Label(store.item(card.cardId)?.favorite == true ? "Unfavorite" : "Favorite", systemImage: "heart")
            }
            Button(role: .destructive) { store.remove(card.cardId) } label: { Label("Remove from collection", systemImage: "trash") }
        }
    }
}
