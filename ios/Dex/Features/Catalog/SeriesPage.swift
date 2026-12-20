import NucleusUI
import SwiftUI

/// A series' sets, newest first, each with its progress.
struct SeriesPage: View {
    let seriesId: String
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var preferences = preferences
        let series = catalog.seriesInfo(seriesId)
        let sets = catalog.sets(in: seriesId)
        let shown = preferences.hideCompleteSets ? sets.filter { !progress($0).complete } : sets
        DexPage(series?.name ?? "", subtitle: String(localized: "\(sets.count) sets")) {
            if let series {
                let p = Progress(owned: store.ownedBySeries[seriesId] ?? 0, total: series.cardCount)
                VStack(alignment: .leading, spacing: 8) {
                    ProgressLabel(progress: p)
                    ProgressBar(progress: p, height: 8)
                }
                .padding(16)
                .nucleusGlass(cornerRadius: NucleusRadius.card)
                .padding(.bottom, 16)
            }
            Toggle("Hide complete sets", isOn: $preferences.hideCompleteSets)
                .font(.system(size: 15))
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            if sets.isEmpty {
                NucleusEmptyState("rectangle.stack", title: "No sets", message: "This series has no sets yet.")
            } else if shown.isEmpty {
                NucleusEmptyState("checkmark.seal.fill", title: "All complete", message: "You've completed every set in this series.")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, set in
                        SwipeSafeButton { navigator.open(.set(set.setId)) } label: { SetRow(set: set, progress: progress(set)) }
                            .buttonStyle(NucleusPressStyle(scale: 0.98))
                            .nucleusAppear(i)
                    }
                }
            }
        }
    }

    private func progress(_ set: CardSet) -> Progress { Progress(owned: store.ownedBySet[set.setId] ?? 0, total: set.total) }
}

struct SetRow: View {
    let set: CardSet
    let progress: Progress

    var body: some View {
        HStack(spacing: 14) {
            CachedImage(url: set.logoUrl.flatMap(URL.init(string:))) {
                Image(systemName: "rectangle.stack").foregroundStyle(Nucleus.secondaryText)
            }
            .frame(width: 72, height: 40)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    CachedImage(url: set.symbolUrl.flatMap(URL.init(string:))) { EmptyView() }.frame(width: 14, height: 14)
                    Text(verbatim: set.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                    if progress.complete { Image(systemName: "checkmark.seal.fill").foregroundStyle(Nucleus.success).font(.system(size: 13)) }
                }
                Text(verbatim: Format.longDate(set.releaseDate)).font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText)
                ProgressBar(progress: progress, height: 4)
            }
            ProgressLabel(progress: progress).font(.system(size: 11))
        }
        .padding(12)
        .nucleusGlass(cornerRadius: 18)
        .accessibilityElement(children: .combine)
    }
}
