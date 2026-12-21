import NucleusUI
import SwiftUI

/// Every card ever released, searched on the device: name or collector number, with filters.
struct SearchPage: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var filter = CatalogStore.Filter()
    @State private var results: [CardSummary] = []
    @State private var total = 0
    @FocusState private var focused: Bool

    var body: some View {
        NucleusPage("Search") {
            if catalog.isEmpty {
                CatalogEmptyView()
            } else {
                searchField.padding(.bottom, 12)
                filters.padding(.bottom, 16)
                if filter.isEmpty {
                    NucleusEmptyState("magnifyingglass", title: "Find any card", message: "Search by name, by number, or by code like PRE 124 or 4/102.")
                } else if results.isEmpty {
                    NucleusEmptyState("questionmark.square.dashed", title: "No cards found", message: "Try another name or fewer filters.")
                    addByHand.padding(.top, 8)
                } else {
                    Text(total > results.count ? "Showing \(results.count) of \(total)" : "\(total) cards")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(Nucleus.secondaryText)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 10)
                    LazyVGrid(columns: cardGrid(columns: preferences.density.columns), spacing: 14) {
                        ForEach(results) { s in
                            SwipeSafeButton {
                                navigator.present(.card(CardRequest(cardId: s.cardId, siblings: results.map(\.cardId))))
                            } label: {
                                CardTile(card: s, item: store.item(s.cardId), dimUnowned: false)
                            }
                            .buttonStyle(NucleusPressStyle())
                        }
                    }
                    addByHand.padding(.top, 24)
                }
            }
        }
        .task(id: filter) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = catalog.search(filter, owned: store.isOwned)
            results = found.results
            total = found.total
        }
        .onAppear { focused = filter.isEmpty }
    }

    /// For cards no catalog has yet, like a set released days ago.
    private var addByHand: some View {
        Button { navigator.present(.handAdded(query: filter.query)) } label: {
            Label("Not here? Add it by hand", systemImage: "square.and.pencil")
        }
        .buttonStyle(NucleusSecondaryButtonStyle())
        .frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Nucleus.secondaryText)
            TextField("Pikachu, PRE 124, 4/102…", text: $filter.query)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !filter.query.isEmpty {
                Button { filter.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Nucleus.secondaryText) }
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .nucleusGlass(in: Capsule())
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 10) {
            NucleusSegmented(selection: $filter.owned, items: [(.all, "All"), (.owned, "Owned"), (.missing, "Missing")], fill: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    menu(title: filter.seriesId.flatMap { catalog.seriesInfo($0)?.name } ?? String(localized: "All series"), active: filter.seriesId != nil) {
                        Button("All series") { filter.seriesId = nil }
                        ForEach(catalog.series) { s in Button(s.name) { filter.seriesId = s.seriesId } }
                    }
                    menu(title: filter.rarity ?? String(localized: "All rarities"), active: filter.rarity != nil) {
                        Button("All rarities") { filter.rarity = nil }
                        ForEach(catalog.rarities, id: \.self) { r in Button(r) { filter.rarity = r } }
                    }
                    menu(title: filter.type.map(EnergyName.of) ?? String(localized: "All types"), active: filter.type != nil) {
                        Button("All types") { filter.type = nil }
                        ForEach(catalog.types, id: \.self) { t in Button(EnergyName.of(t)) { filter.type = t } }
                    }
                    if filter.seriesId != nil || filter.rarity != nil || filter.type != nil {
                        Button("Clear filters") { filter.seriesId = nil; filter.rarity = nil; filter.type = nil }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Nucleus.accent)
                    }
                }
            }
        }
    }

    private func menu<Items: View>(title: String, active: Bool, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: title).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(active ? Nucleus.accent : Nucleus.primaryText)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(Nucleus.well))
        }
    }
}
