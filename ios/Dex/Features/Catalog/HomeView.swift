import NucleusUI
import SwiftUI

/// The start: your progress, then every series, your binders or your collection.
struct HomeView: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(CloudSync.self) private var sync
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences

    var body: some View {
        ZStack {
            NucleusBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    switch navigator.tab {
                    case .dex:
                        if !catalog.isEmpty { StatsCard().padding(.bottom, 20) }
                        languagePicker
                        seriesGrid
                    case .collection: CollectionList()
                    case .binders: BindersGrid()
                    case .stats: StatsContent()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 120)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                await sync.syncNow()
                await sync.refreshCatalog(force: false, ifStale: false)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(Nucleus.primaryText)
                Text("\(store.totalOwned) cards in your collection")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(Nucleus.secondaryText)
            }
            Spacer()
            SyncBadge()
            HeaderButton(systemImage: "magnifyingglass", label: "Search") { navigator.open(.search) }
            HeaderButton(systemImage: "gearshape.fill", label: "Settings") { navigator.open(.settings) }
        }
        .padding(.bottom, 20)
    }

    private var title: LocalizedStringKey {
        switch navigator.tab {
        case .dex: "Dex"
        case .collection: "Collection"
        case .binders: "Binders"
        case .stats: "Stats"
        }
    }

    /// Chips for each catalog language, once there's more than English.
    @ViewBuilder
    private var languagePicker: some View {
        let langs = catalog.languages
        if langs.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(langs, id: \.self) { lang in
                        let active = currentLanguage == lang
                        Button {
                            Haptics.selection()
                            preferences.browseLanguage = lang
                        } label: {
                            Text(verbatim: lang == "en" ? "English" : CatalogLanguage(rawValue: lang)?.native ?? lang)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(active ? .white : Nucleus.primaryText)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(Capsule().fill(active ? AnyShapeStyle(Nucleus.primaryGradient) : AnyShapeStyle(Nucleus.well)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private var currentLanguage: String {
        catalog.languages.contains(preferences.browseLanguage) ? preferences.browseLanguage : "en"
    }

    @ViewBuilder
    private var seriesGrid: some View {
        if catalog.isEmpty {
            CatalogEmptyView()
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Array(catalog.series(language: currentLanguage).enumerated()), id: \.element.id) { i, s in
                    SwipeSafeButton { navigator.open(.series(s.seriesId)) } label: {
                        SeriesTile(series: s, progress: Progress(owned: store.ownedBySeries[s.seriesId] ?? 0, total: s.cardCount))
                    }
                    .buttonStyle(NucleusPressStyle(scale: 0.97))
                    .nucleusAppear(i)
                }
            }
        }
    }
}

/// Owned out of everything ever released, and what the collection is worth.
private struct StatsCard: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(PriceStore.self) private var prices
    @Environment(Preferences.self) private var preferences
    @State private var totals: [(currency: String, amount: Double)] = []

    var body: some View {
        let counted = preferences.countedLanguages(in: catalog.languages)
        let series = catalog.series.filter { counted.contains($0.language) }
        let items = store.items.filter { counted.contains(CatalogLanguage.code($0.key)) }
        // Hand-added cards aren't in the catalog's total, so they don't count as collected yet.
        let progress = Progress(owned: items.keys.filter { !HandAdded.contains($0) }.count, total: series.reduce(0) { $0 + $1.cardCount })
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Collected").font(.system(size: 13, weight: .semibold)).textCase(.uppercase).foregroundStyle(Nucleus.secondaryText)
                Spacer()
                CountedLanguagesMenu()
            }
            ProgressLabel(progress: progress)
            ProgressBar(progress: progress, height: 8)
            HStack(spacing: 16) {
                stat("\(items.values.reduce(0) { $0 + $1.quantity }.formatted())", "copies")
                stat("\(series.count)", "series")
                stat("\(series.reduce(0) { $0 + $1.setCount })", "sets")
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(totals, id: \.currency) { t in
                        Text(verbatim: Format.money(t.amount, t.currency)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                    }
                    if !totals.isEmpty { Text("value").font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText) }
                }
                .foregroundStyle(Nucleus.primaryText)
            }
        }
        .padding(16)
        .nucleusGlass(cornerRadius: NucleusRadius.card)
        .task(id: "\(store.items.count)-\(store.totalCopies)-\(prices.lastRefresh?.timeIntervalSince1970 ?? 0)-\(Money.shared.display)-\(prices.history.count)-\(counted.sorted())") { totals = await value(items) }
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value).font(.system(size: 17, weight: .bold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
            Text(label).font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText)
        }
    }

    /// The whole collection in the display currency.
    private func value(_ items: [String: CollectionItem]) async -> [(currency: String, amount: Double)] {
        let cards = await catalog.cards(Array(items.keys))
        var sum = 0.0, any = false
        for (id, item) in items {
            guard let card = cards[id], let v = prices.value(of: card, source: store.settings.preferredPriceSource) else { continue }
            sum += v * Double(item.quantity)
            any = true
        }
        return any ? [(Money.shared.display, sum)] : []
    }
}

struct SeriesTile: View {
    let series: Series
    let progress: Progress

    private var years: String {
        let first = Format.year(series.firstRelease), last = Format.year(series.lastRelease)
        return first == last ? first : "\(first)–\(last)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // A fixed frame the art fills from its centre, so differently sized art never changes the tile.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 110)
                .overlay {
                    CachedImage(url: series.artwork, contentMode: .fill) {
                        ZStack {
                            Rectangle().fill(Nucleus.primaryGradient.opacity(0.3))
                            Image(systemName: "rectangle.stack.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                }
                .clipped()
                .overlay(alignment: .topTrailing) {
                if progress.complete {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.white, Nucleus.success).font(.system(size: 20)).padding(8)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: series.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Nucleus.primaryText)
                    .lineLimit(1)
                HStack(spacing: 0) {
                    Text("\(series.setCount) sets")
                    Text(verbatim: " · \(years)")
                }
                    .font(.system(size: 11))
                    .foregroundStyle(Nucleus.secondaryText)
                    .lineLimit(1)
                ProgressBar(progress: progress, height: 4)
                ProgressLabel(progress: progress).font(.system(size: 11))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .nucleusGlass(cornerRadius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// A small sync state glyph beside the header buttons, only when there's something to say.
private struct SyncBadge: View {
    @Environment(CloudSync.self) private var sync
    @Environment(NucleusID.self) private var auth
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if auth.isSignedIn {
            switch sync.status {
            case .syncing: SwiftUI.ProgressView().frame(width: 28)
            case .offline:
                Button { navigator.open(.settings) } label: {
                    Image(systemName: "icloud.slash").foregroundStyle(Nucleus.secondaryText).frame(width: 28, height: 40)
                }
                .accessibilityLabel("Offline. Changes sync when the server is back.")
            case .error:
                Button { navigator.open(.settings) } label: {
                    Image(systemName: "exclamationmark.icloud").foregroundStyle(Nucleus.danger).frame(width: 28, height: 40)
                }
                .accessibilityLabel("Sync problem")
            case .idle: EmptyView()
            }
        }
    }
}
