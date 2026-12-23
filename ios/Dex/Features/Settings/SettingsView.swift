import NucleusUI
import SwiftUI

struct SettingsView: View {
    @Environment(PriceStore.self) private var prices
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(NucleusID.self) private var auth
    @Environment(CloudSync.self) private var sync
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false

    var body: some View {
        @Bindable var preferences = preferences
        NucleusPage("Settings") {
            account

            NucleusSection("Card catalog") {
                SwipeSafeButton { navigator.open(.catalog) } label: {
                    NucleusRow("Catalog on this device", subtitle: catalogLine, icon: IconTile("rectangle.stack.fill", tint: .violet)) { Chevron() }
                }
                .buttonStyle(NucleusRowButtonStyle())
            }

            NucleusSection("Prices", footer: Text(priceFooter)) {
                NucleusRow("Check prices", icon: IconTile("chart.line.uptrend.xyaxis", tint: .violet)) {
                    MenuPicker("Check prices", selection: $preferences.priceRefresh, label: Text(verbatim: preferences.priceRefresh.short)) {
                        ForEach(PriceRefresh.allCases) { Text(verbatim: $0.title).tag($0) }
                    }
                }
                NucleusRow("Currency", icon: IconTile("dollarsign.circle.fill", tint: .teal)) {
                    MenuPicker("Currency", selection: Binding(get: { Money.shared.display }, set: { Money.shared.display = $0 }),
                               label: Text(verbatim: Money.shared.display)) {
                        ForEach(Money.currencies, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                }
                SwipeSafeButton {
                    Haptics.tap()
                    Task {
                        await prices.refresh(cards: Array(store.items.keys), catalog: catalog)
                        if let result = prices.lastResult { navigator.show(result, icon: "chart.line.uptrend.xyaxis") }
                    }
                } label: {
                    NucleusRow("Check now", icon: IconTile("arrow.clockwise", tint: .indigo)) {
                        if case .refreshing(let done, let total) = prices.status {
                            HStack(spacing: 8) {
                                SwiftUI.ProgressView().controlSize(.small)
                                Text(verbatim: "\(done)/\(total)").monospacedDigit().foregroundStyle(Nucleus.secondaryText)
                            }
                        }
                    }
                }
                .buttonStyle(NucleusRowButtonStyle())
            }
            .onChange(of: preferences.priceRefresh) { _, r in PriceStore.schedule(r) }

            NucleusSection("Collection", footer: Text("Preferred prices: whose price Dex shows when a card has both.")) {
                NucleusRow("Preferred prices", icon: IconTile("eurosign.circle.fill", tint: .emerald)) {
                    MenuPicker("Preferred prices", selection: setting(\.preferredPriceSource),
                               label: Text(verbatim: store.settings.preferredPriceSource == .tcgplayer ? "TCGplayer" : "Cardmarket")) {
                        Text(verbatim: "Cardmarket").tag(PriceSource.cardmarket)
                        Text(verbatim: "TCGplayer").tag(PriceSource.tcgplayer)
                    }
                }
                NucleusRow("New binders", icon: IconTile("book.closed.fill", tint: .orange)) {
                    MenuPicker("New binders", selection: setting(\.defaultBinderLayout),
                               label: Text(verbatim: store.settings.defaultBinderLayout == .twoByTwo ? "2 × 2" : "3 × 3")) {
                        Text(verbatim: "2 × 2").tag(BinderLayout.twoByTwo)
                        Text(verbatim: "3 × 3").tag(BinderLayout.threeByThree)
                    }
                }
                NucleusRow("Grey out missing cards", icon: IconTile("circle.lefthalf.filled", tint: .slate)) {
                    Toggle("Grey out missing cards", isOn: setting(\.showUnowned)).labelsHidden()
                }
                NucleusRow("Prices in card grids", icon: IconTile("tag.fill", tint: .teal)) {
                    Toggle("Prices in card grids", isOn: setting(\.showPricesInGrid)).labelsHidden()
                }
            }

            NucleusSection("Appearance") {
                NucleusRow("Appearance", icon: IconTile("circle.lefthalf.filled", tint: .indigo)) {
                    MenuPicker("Appearance", selection: $preferences.appearance, label: Text(preferences.appearance.title)) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                }
                NucleusAccentPicker("Accent")
                NucleusRow("Card size", icon: IconTile("square.grid.3x3.fill", tint: .sky)) {
                    MenuPicker("Card size", selection: $preferences.density, label: preferences.density == .dense ? Text("Dense") : Text("Large")) {
                        Text("Large").tag(CardDensity.comfortable)
                        Text("Dense").tag(CardDensity.dense)
                    }
                }
            }

            NucleusSection {
                SwipeSafeButton { openURL(NucleusID.privacyURL) } label: {
                    NucleusRow("Privacy policy", icon: IconTile("hand.raised.fill", tint: .slate)) {
                        Image(systemName: "arrow.up.right").foregroundStyle(Nucleus.secondaryText)
                    }
                }
                .buttonStyle(NucleusRowButtonStyle())
            }
        }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out, keep my collection here") { Task { await auth.signOut(clean: false) } }
            Button("Sign out and remove it from this device", role: .destructive) { Task { await auth.signOut(clean: true) } }
        } message: {
            Text(sync.hasUnsentChanges ? "Some changes haven't reached the server yet. Dex tries to send them first." : "Your collection stays on the server either way.")
        }
    }

    @ViewBuilder
    private var account: some View {
        if let user = auth.user {
            NucleusSection("Nucleus ID", footer: Text(syncLine + (sync.deviceOnlyCount > 0 ? " " + String(localized: "\(sync.deviceOnlyCount) cards stay on this iPhone because your server's catalog doesn't have them yet.") : ""))) {
                SwipeSafeButton { navigator.open(.profile) } label: {
                    NucleusRow(verbatim: user.name, subtitle: Text(verbatim: NucleusID.origin.host() ?? ""), icon: IconTile("person.crop.circle.fill", tint: .indigo)) { Chevron() }
                }
                .buttonStyle(NucleusRowButtonStyle())
                SwipeSafeButton { Task { await sync.syncNow() } } label: {
                    NucleusRow("Sync now", icon: IconTile("arrow.triangle.2.circlepath", tint: .violet)) {
                        if sync.status == .syncing { SwiftUI.ProgressView() }
                    }
                }
                .buttonStyle(NucleusRowButtonStyle())
                .disabled(sync.status == .syncing)
                SwipeSafeButton { confirmSignOut = true } label: { NucleusRow("Sign out", titleColor: Nucleus.danger) }
                    .buttonStyle(NucleusRowButtonStyle())
            }
        } else {
            NucleusSection("Nucleus ID", footer: auth.error.flatMap(Self.message).map { Text(verbatim: $0) }
                           ?? Text("Your collection is kept on this iPhone. Sign in to sync it with your Nucleus server and your other devices.")) {
                SwipeSafeButton { navigator.present(.signIn(nil)) } label: {
                    NucleusRow("Connect to your server", icon: IconTile("server.rack", tint: .indigo)) { Chevron() }
                }
                .buttonStyle(NucleusRowButtonStyle())
            }
        }
    }

    private static func message(_ error: NucleusID.AuthError) -> String? {
        switch error {
        case .expired: String(localized: "You were signed out. Sign in again to sync your collection.")
        case .offline: String(localized: "Couldn't reach Nucleus ID. Check your connection.")
        case .cancelled: nil
        case .keptUnsynced: String(localized: "Some changes hadn't reached your account yet, so your collection was kept on this device.")
        case .failed(let reason): String(localized: "Sign-in failed: \(reason)")
        }
    }

    private var syncLine: String {
        switch sync.status {
        case .syncing: return String(localized: "Syncing…")
        case .offline: return String(localized: "Offline. Your changes are saved here and sync when the server is back.")
        case .error(let message): return String(localized: "Couldn't sync: \(message)")
        case .idle:
            guard let at = sync.lastSyncedAt else { return String(localized: "Not synced yet.") }
            let pending = sync.hasUnsentChanges ? " " + String(localized: "Some changes are waiting to be sent.") : ""
            return String(localized: "Synced \(at.formatted(.relative(presentation: .named))).") + pending
        }
    }

    private var priceFooter: String {
        var parts = [String(localized: "Prices come straight from pokemontcg.io and TCGdex, so charts keep updating while your server is down. Intervals also run in the background when iOS allows it.")]
        parts.append(String(localized: "Euro and dollar prices are converted at the European Central Bank's daily rate."))
        if let result = prices.lastResult { parts.append(result) }
        if let at = prices.lastRefresh { parts.append(String(localized: "Last checked \(at.formatted(.relative(presentation: .named))).")) }
        if case .failed(let m) = prices.status { parts.append(m) }
        return parts.joined(separator: " ")
    }

    private var catalogLine: Text {
        if catalog.isDownloading { return Text("Downloading…") }
        if catalog.isEmpty { return Text("Not downloaded") }
        return Text("\(catalog.totalCards) cards")
    }

    private func setting<T>(_ key: WritableKeyPath<DexSettings, T>) -> Binding<T> {
        Binding(get: { store.settings[keyPath: key] }, set: { v in store.updateSettings { $0[keyPath: key] = v } })
    }
}

/// The catalog copy: what's here, updating it, and freeing the space.
struct CatalogSettingsView: View {
    @Environment(Preferences.self) private var preferences
    @Environment(CatalogStore.self) private var catalog
    @Environment(DexStore.self) private var store
    @Environment(NucleusID.self) private var auth
    @Environment(CloudSync.self) private var sync
    @State private var catalogSize: Int64 = 0
    @State private var imageSize: Int64 = 0
    @State private var prefetching: (done: Int, total: Int)?
    @State private var confirmDelete = false

    var body: some View {
        NucleusPage("Card catalog") {
            if catalog.isEmpty, !catalog.isDownloading {
                CatalogEmptyView().padding(.bottom, 28)
            } else {
                NucleusSection(footer: Text("Dex keeps the whole catalog on this iPhone, so browsing and search work offline and while the server is down. It checks for new sets once a day.")) {
                    info("Series", "\(catalog.series.count)")
                    info("Sets", "\(catalog.setCount)")
                    info("Cards", catalog.totalCards.formatted())
                    if let at = catalog.updatedAt { info("Updated", at.formatted(.dateTime.day().month(.abbreviated).hour().minute())) }
                    if catalog.upstreamOnlyCount > 0 { info("Sets newer than your server", "\(catalog.upstreamOnlyCount)") }
                    info("Space used", Format.bytes(catalogSize))
                }
            }

            NucleusSection("Languages", footer: Text("English comes from your Nucleus server, with anything it's missing straight from pokemontcg.io. Other languages come from TCGdex and stay on this iPhone; your server doesn't know them yet.")) {
                NucleusRow(verbatim: "English", icon: IconTile("character.book.closed.fill", tint: .indigo)) {
                    Image(systemName: "checkmark").foregroundStyle(Nucleus.accent)
                }
                ForEach(CatalogLanguage.allCases) { lang in
                    NucleusRow(verbatim: lang.native, subtitle: Text(verbatim: lang.title)) {
                        Toggle(lang.title, isOn: Binding(get: { preferences.catalogLanguages.contains(lang) }, set: { on in toggle(lang, on) })).labelsHidden()
                    }
                }
            }
            .disabled(catalog.isDownloading)

            NucleusSection(footer: statusFooter) {
                SwipeSafeButton { Task { await sync.refreshCatalog(force: false, ifStale: false); measure() } } label: {
                    NucleusRow("Check for new cards", icon: IconTile("arrow.down.circle.fill", tint: .violet)) {
                        if case .downloading(let done, let total) = catalog.status {
                            Text(verbatim: total > 0 ? "\(done)/\(total)" : "…").monospacedDigit().foregroundStyle(Nucleus.secondaryText)
                        }
                    }
                }
                .buttonStyle(NucleusRowButtonStyle())
                SwipeSafeButton { Task { await sync.refreshCatalog(force: true); measure() } } label: {
                    NucleusRow("Download everything again", subtitle: Text("Also refreshes prices"), icon: IconTile("arrow.clockwise.circle.fill", tint: .indigo))
                }
                .buttonStyle(NucleusRowButtonStyle())
            }
            .disabled(catalog.isDownloading)

            NucleusSection("Card pictures", footer: Text("Pictures are saved as you look at them. Save your collection's ahead of time to see them offline too.")) {
                info("Space used", Format.bytes(imageSize))
                SwipeSafeButton(action: prefetchOwned) {
                    NucleusRow("Save my collection's pictures", icon: IconTile("photo.stack.fill", tint: .teal)) {
                        if let p = prefetching { Text(verbatim: "\(p.done)/\(p.total)").monospacedDigit().foregroundStyle(Nucleus.secondaryText) }
                    }
                }
                .buttonStyle(NucleusRowButtonStyle())
                .disabled(prefetching != nil)
                SwipeSafeButton { Task { await ImageCache.shared.clear(); measure() } } label: { NucleusRow("Clear saved pictures") }
                    .buttonStyle(NucleusRowButtonStyle())
            }

            if !catalog.isEmpty {
                Button(role: .destructive) { confirmDelete = true } label: { Text("Remove catalog from this iPhone") }
                    .buttonStyle(NucleusPrimaryButtonStyle(destructive: true))
                    .confirmationDialog("Remove the catalog?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Remove catalog", role: .destructive) { catalog.deleteCopy(); measure() }
                    } message: {
                        Text("Your collection and binders stay. Browsing needs the catalog downloaded again.")
                    }
            }
        }
        .onAppear(perform: measure)
    }

    private func toggle(_ lang: CatalogLanguage, _ on: Bool) {
        if on {
            preferences.catalogLanguages.append(lang)
            Task { await sync.refreshCatalog(force: false, ifStale: false); measure() }
        } else {
            preferences.catalogLanguages.removeAll { $0 == lang }
            Task { await catalog.removeLanguage(lang); measure() }
        }
    }

    private var statusFooter: Text? {
        if case .failed(let message) = catalog.status { return Text(verbatim: message) }
        if catalog.serverEmpty { return Text("The server's card database is empty. An admin fills it from Dex's settings on the web.") }
        return nil
    }

    private func info(_ title: LocalizedStringKey, _ value: String) -> some View {
        NucleusRow(title) { Text(verbatim: value).monospacedDigit().foregroundStyle(Nucleus.secondaryText).lineLimit(1).fixedSize() }
    }

    private func measure() {
        Task {
            catalogSize = await Task.detached { [catalog] in await catalog.diskSize }.value
            imageSize = await ImageCache.shared.diskSize()
        }
    }

    private func prefetchOwned() {
        let urls = store.items.keys.compactMap { catalog.summary($0)?.image }.compactMap(URL.init(string:))
        guard !urls.isEmpty else { return }
        prefetching = (0, urls.count)
        Task {
            await ImageCache.shared.prefetch(urls) { done in Task { @MainActor in prefetching = (done, urls.count) } }
            prefetching = nil
            measure()
        }
    }
}
