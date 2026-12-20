import NucleusUI
import SwiftUI

/// Home's Binders tab.
struct BindersGrid: View {
    @Environment(DexStore.self) private var store
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(spacing: 12) {
            Button { navigator.present(.newBinder) } label: { Label("New binder", systemImage: "plus") }
                .buttonStyle(NucleusPrimaryButtonStyle())
            if store.binders.isEmpty {
                NucleusEmptyState("book.closed", title: "No binders yet", message: "Arrange cards into pages of 2×2 or 3×3 pockets, the way you'd sleeve them.")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Array(store.binders.enumerated()), id: \.element.id) { i, b in
                        SwipeSafeButton { navigator.open(.binder(b.id)) } label: { BinderTile(binder: b) }
                            .buttonStyle(NucleusPressStyle(scale: 0.97))
                            .nucleusAppear(i)
                    }
                }
            }
        }
    }
}

struct BinderTile: View {
    let binder: Binder

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 130)
                .overlay { BinderCoverImage(binder: binder) }
                .clipped()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(verbatim: binder.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                    if binder.shared { Image(systemName: "person.2.fill").font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText) }
                }
                Text("\(binder.slots.count) cards · \(binder.pages) pages · \(binder.layout.rawValue)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nucleus.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .nucleusGlass(cornerRadius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// A set logo or card art from the device's catalog, so covers show offline too.
struct BinderCoverImage: View {
    let binder: Binder
    @Environment(CatalogStore.self) private var catalog

    var body: some View {
        ZStack {
            Rectangle().fill(Nucleus.primaryGradient.opacity(0.25))
            switch binder.cover.kind {
            case .set:
                CachedImage(url: catalog.set(binder.cover.refId)?.logoUrl.flatMap(URL.init(string:))) { glyph }.padding(18)
            case .card:
                CachedImage(url: catalog.summary(binder.cover.refId)?.image.flatMap(URL.init(string:)), contentMode: .fill) { glyph }
            case .upload:
                CachedImage(url: uploadURL, contentMode: .fill) { glyph }
            case .none:
                glyph
            }
        }
    }

    private var uploadURL: URL? {
        let url = binder.cover.url
        if let file = CoverFiles.file(url) ?? CoverFiles.localFor(remote: url) { return file }
        if url.hasPrefix("http") { return URL(string: url) }
        guard !url.isEmpty, ActiveServer.config != nil else { return nil }
        return URL(string: url, relativeTo: NucleusID.origin)
    }

    private var glyph: some View {
        Image(systemName: "book.closed.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.8))
    }
}

/// Home's Collection tab: what you own, newest first.
struct CollectionList: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var favoritesOnly = false

    var body: some View {
        let items = store.items.values
            .filter { !favoritesOnly || $0.favorite }
            .sorted { $0.updatedAt > $1.updatedAt }
        let summaries = items.compactMap { catalog.summary($0.cardId) }
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Favorites only", isOn: $favoritesOnly).font(.system(size: 15)).padding(.horizontal, 4)
            if store.items.isEmpty {
                NucleusEmptyState("square.stack", title: "Nothing collected yet", message: "Open a set and tap a card to add it.")
            } else if summaries.isEmpty {
                NucleusEmptyState("heart", title: "No favorites", message: "Mark a card as a favorite from its page.")
            } else {
                LazyVGrid(columns: cardGrid(columns: preferences.density.columns), spacing: 14) {
                    ForEach(summaries) { s in
                        SwipeSafeButton {
                            navigator.present(.card(CardRequest(cardId: s.cardId, siblings: summaries.map(\.cardId))))
                        } label: { CardTile(card: s, item: store.item(s.cardId), dimUnowned: false) }
                            .buttonStyle(NucleusPressStyle())
                    }
                }
                if summaries.count < items.count {
                    Text("\(items.count - summaries.count) cards aren't in this device's catalog yet. Update the catalog to see them.")
                        .font(.system(size: 13))
                        .foregroundStyle(Nucleus.secondaryText)
                }
            }
        }
    }
}
