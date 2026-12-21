import NucleusUI
import SwiftUI

/// Every card in a set, in collector-number order, filterable by owned/missing, element and name or number.
struct SetPage: View {
    let setId: String
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @Environment(PriceStore.self) private var prices
    @State private var cards: [Card]?
    @State private var owned: CatalogStore.Filter.Owned = .all
    @State private var query = ""
    /// An energy type, or a non-Pokémon supertype ("Trainer", "Energy") for cards without one.
    @State private var element: String?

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
            if let cards { elementChips(cards) }
            if let cards {
                let shown = filtered(cards)
                if shown.isEmpty {
                    NucleusEmptyState("line.3.horizontal.decrease.circle", title: "No matches", message: "No card matches these filters.")
                } else {
                    LazyVGrid(columns: cardGrid(columns: preferences.density.columns), spacing: 14) {
                        ForEach(shown) { card in
                            SwipeSafeButton {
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
        .task(id: setId) {
            cards = await catalog.cards(in: setId) ?? []
            if let full = await catalog.enrichSet(setId) {
                cards = full
                prices.seed(from: full)
            }
        }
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
            if let element, !Self.elements(of: card).contains(element) { return false }
            if !q.isEmpty {
                let number = query.trimmingCharacters(in: .whitespaces).lowercased()
                return Normalize.name(card.name).contains(q) || card.number.lowercased() == number
            }
            return true
        }
    }

    private static func elements(of card: Card) -> [String] {
        card.types.isEmpty && !card.supertype.isEmpty && !card.supertype.hasPrefix("Pok") ? [card.supertype] : card.types
    }

    /// One chip per element the set has, in the usual energy order; tapping the active one clears it.
    @ViewBuilder
    private func elementChips(_ cards: [Card]) -> some View {
        let order = ["Grass", "Fire", "Water", "Lightning", "Psychic", "Fighting", "Darkness", "Metal", "Fairy", "Dragon", "Colorless", "Trainer", "Energy"]
        let present = Set(cards.flatMap(Self.elements(of:)))
        let chips = present.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
        // TCGdex set listings carry no types, so a filter there would hide every card not yet opened.
        let known = cards.filter { !Self.elements(of: $0).isEmpty }.count
        if chips.count > 1, known * 10 >= cards.count * 9 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { chip in
                        let active = element == chip
                        Button {
                            Haptics.selection()
                            withAnimation(NucleusMotion.quick) { element = active ? nil : chip }
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(EnergyColor.of(chip)).frame(width: 9, height: 9)
                                Text(verbatim: EnergyName.of(chip)).lineLimit(1)
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(active ? .white : Nucleus.primaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Capsule().fill(active ? AnyShapeStyle(Nucleus.primaryGradient) : AnyShapeStyle(Nucleus.well)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
            .padding(.bottom, 16)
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
