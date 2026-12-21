import NucleusUI
import SwiftUI

@main
struct DexApp: App {
    @State private var store: DexStore
    @State private var catalog: CatalogStore
    @State private var preferences: Preferences
    @State private var auth: NucleusID
    @State private var sync: CloudSync
    @State private var navigator = Navigator()
    @State private var prices: PriceStore

    init() {
        let preferences = Preferences()
        let store = DexStore()
        let catalog = CatalogStore()
        DebugLaunch.prepare(store: store, preferences: preferences)
        let auth = NucleusID()
        _store = State(initialValue: store)
        _catalog = State(initialValue: catalog)
        _preferences = State(initialValue: preferences)
        _auth = State(initialValue: auth)
        _sync = State(initialValue: CloudSync(store: store, catalog: catalog, auth: auth, preferences: preferences))
        let prices = PriceStore()
        _prices = State(initialValue: prices)
        Background.prices = { [store, catalog, prices, preferences] in
            await prices.refresh(cards: Array(store.items.keys), catalog: catalog)
            PriceStore.schedule(preferences.priceRefresh)
        }
        Haptics.warmUp()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(catalog)
                .environment(preferences)
                .environment(auth)
                .environment(sync)
                .environment(navigator)
                .environment(prices)
                .preferredColorScheme(preferences.appearance.colorScheme)
                .nucleusAccentTint()
        }
        .backgroundTask(.appRefresh(PriceStore.taskID)) {
            await Background.runPrices()
        }
    }
}

/// Work iOS wakes the app for; set up once the stores exist.
@MainActor
enum Background {
    static var prices: (() async -> Void)?

    static func runPrices() async { await prices?() }
}

/// Launch arguments for UI tests and screenshots. Debug builds only.
enum DebugLaunch {
    private static func has(_ flag: String) -> Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(flag)
        #else
        false
        #endif
    }

    private static func value(_ flag: String) -> String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
        #else
        nil
        #endif
    }

    static var skipWelcome: Bool { has("-skipWelcome") }
    /// A small made-up catalog and collection instead of a server.
    static var sampleData: Bool { has("-sampleData") }

    @MainActor
    static func prepare(store: DexStore, preferences: Preferences) {
        #if DEBUG
        if has("-resetAll") {
            store.replace(with: DexDocument(), silent: true)
            preferences.hasSeenWelcome = false
            preferences.appearance = .dark
            NucleusSession.clear()
            SyncBook.clear()
            try? FileManager.default.removeItem(at: CatalogStore.defaultRoot)
            try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "prices.json"))
        }
        if has("-sampleData"), store.document.isEmpty { store.replace(with: SampleData.document, silent: true) }
        if let a = value("-appearance") { preferences.appearance = AppearanceMode(rawValue: a) ?? .dark }
        #endif
    }

    @MainActor
    static func setUp(catalog: CatalogStore, prices: PriceStore) async {
        #if DEBUG
        if sampleData, catalog.isEmpty { await catalog.install(series: SampleData.series, sets: SampleData.sets, cards: SampleData.cards) }
        if sampleData, prices.history.isEmpty {
            // Two months of a gentle random walk per card, so charts and stats have something to draw.
            for card in SampleData.cards {
                guard let base = card.marketValue?.amount else { continue }
                var v = base * 0.8
                for daysAgo in stride(from: 60, through: 0, by: -1) {
                    v = max(0.1, v * (1 + Double.random(in: -0.03...0.04)))
                    let day = PriceStore.dayFormatter.string(from: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!)
                    prices.record(card.cardId, prices: ["cardmarket": ["trendPrice": .number(daysAgo == 0 ? base : v)]], day: day)
                }
            }
        }
        #endif
    }

    @MainActor
    static func route(_ navigator: Navigator, store: DexStore) {
        #if DEBUG
        if let tab = value("-tab").flatMap(Tab.init(rawValue:)) { navigator.tab = tab }
        if let id = value("-card") { navigator.sheet = .card(CardRequest(cardId: id, siblings: [id])) }
        guard let route = value("-route") else { return }
        switch route {
        case "settings": navigator.path = [.settings]
        case "catalog": navigator.path = [.settings, .catalog]
        case "search": navigator.path = [.search]
        case "series": navigator.path = [.series(SampleData.series[0].seriesId)]
        case "set": navigator.path = [.set(SampleData.sets[0].setId)]
        case "card": navigator.sheet = .card(CardRequest(cardId: SampleData.cards[0].cardId, siblings: SampleData.cards.map(\.cardId)))
        case "binder": if let b = store.binders.first { navigator.path = [.binder(b.id)] }
        case "newbinder": navigator.sheet = .newBinder
        case "handadded": navigator.sheet = .handAdded(query: "riolu M7 085/078")
        case "signin": navigator.sheet = .signIn(nil)
        default: break
        }
        #endif
    }
}
