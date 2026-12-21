import NucleusUI
import SwiftUI

struct RootView: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(NucleusID.self) private var auth
    @Environment(CloudSync.self) private var sync
    @Environment(Navigator.self) private var navigator
    @Environment(PriceStore.self) private var prices
    @Environment(\.scenePhase) private var scenePhase
    @State private var showWelcome = false
    @State private var signInAfterWelcome = false
    @State private var pendingServer: NucleusServer?
    @State private var importProblem: LocalizedStringResource?

    var body: some View {
        @Bindable var navigator = navigator
        NavigationStack(path: $navigator.path) {
            HomeView()
                .navigationDestination(for: Route.self) { route in
                    Group {
                        switch route {
                        case .series(let id): SeriesPage(seriesId: id)
                        case .set(let id): SetPage(setId: id)
                        case .binder(let id): BinderPage(binderID: id)
                        case .search: SearchPage()
                        case .settings: SettingsView()
                        case .profile: ProfileView()
                        case .catalog: CatalogSettingsView()
                        }
                    }
                    .fullSwipeBack { if !navigator.path.isEmpty { navigator.path.removeLast() } }
                }
        }
        .sheet(item: $navigator.sheet) { sheetView($0) }
        .sheet(isPresented: $showWelcome, onDismiss: {
            if signInAfterWelcome { navigator.present(.signIn(nil)) }
        }) {
            WelcomeView(onSignIn: { signInAfterWelcome = true })
                .interactiveDismissDisabled()
                .presentationDragIndicator(.hidden)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                ToastView()
                if navigator.path.isEmpty {
                    BottomBar().transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, navigator.path.isEmpty ? 4 : 24)
            .animation(NucleusMotion.quick, value: navigator.toast)
            .animation(NucleusMotion.quick, value: navigator.path.isEmpty)
        }
        .fullScreenCover(isPresented: $navigator.scanning) { ScannerView() }
        .onChange(of: store.customCards, initial: true) { _, cards in catalog.setCustom(cards) }
        .task(id: "\(catalog.summaries.count)-\(store.customCards.count)") { handOverArrivedCards() }
        .onOpenURL(perform: open)
        .confirmationDialog(Text("Use server \(pendingServer?.host ?? "")?"),
                            isPresented: Binding(get: { pendingServer != nil }, set: { if !$0 { pendingServer = nil } }),
                            titleVisibility: .visible, presenting: pendingServer) { server in
            Button("Use server") { navigator.present(.signIn(server)) }
        } message: { server in
            Text("\(server.origin.absoluteString) will be used for signing in.")
        }
        .alert(Text(importProblem ?? ""), isPresented: Binding(get: { importProblem != nil }, set: { if !$0 { importProblem = nil } })) {}
        .task {
            await catalog.load()
            await DebugLaunch.setUp(catalog: catalog, prices: prices)
            DebugLaunch.route(navigator, store: store)
            if !preferences.hasSeenWelcome, !auth.isSignedIn, !DebugLaunch.skipWelcome {
                try? await Task.sleep(for: .milliseconds(400))
                if pendingServer == nil, navigator.sheet == nil { showWelcome = true }
            }
            await auth.validate()
            await sync.syncNow()
            await Money.shared.refreshRates()
            await sync.refreshCatalog(force: false)
            await refreshPrices()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await auth.validate(); await sync.syncNow(); await refreshPrices() }
            case .background:
                store.flush()
                sync.flushInBackground()
                PriceStore.schedule(preferences.priceRefresh)
            default: break
            }
        }
    }

    private func refreshPrices() async {
        guard !catalog.isEmpty else { return }
        await prices.refreshIfDue(preferences.priceRefresh, cards: Array(store.items.keys), catalog: catalog)
    }

    /// Hand-added cards whose real card has reached the catalog move onto it.
    private func handOverArrivedCards() {
        guard catalog.loaded else { return }
        for card in store.customCards.values {
            guard let real = catalog.catalogMatch(language: card.language, setCode: card.setName, number: card.number) else { continue }
            store.handOver(card.cardId, to: real)
            navigator.show(String(localized: "\(real.name) is in the catalog now; your copy moved to it."), icon: "arrow.triangle.merge")
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: Sheet) -> some View {
        switch sheet {
        case .card(let request): CardDetailSheet(request: request)
        case .newBinder: BinderFormSheet(binderID: nil)
        case .editBinder(let id): BinderFormSheet(binderID: id)
        case .pickCard(let binderID, let position): CardPickerSheet(binderID: binderID, position: position)
        case .signIn(let prefill, let mode): ServerSignInSheet(prefill: prefill, mode: mode)
        case .handAdded(let query, let cardId): HandAddedCardSheet(query: query, cardId: cardId)
        }
    }

    /// Setup links and files from a server's administrator, and links to a card, set or binder.
    private func open(_ url: URL) {
        if url.isFileURL, url.pathExtension.lowercased() == "nucleusserver" {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            importServer { try NucleusServer.setup(fromFile: try Data(contentsOf: url)) }
            return
        }
        if url.scheme == NucleusID.callbackScheme, url.host() == "server" {
            importServer { try NucleusServer.setup(from: url) }
            return
        }
        guard let link = Navigator.link(url) else { return }
        navigator.sheet = nil
        switch link.kind {
        case "card": if catalog.summary(link.id) != nil { navigator.present(.card(CardRequest(cardId: link.id))) }
        case "set": if catalog.set(link.id) != nil { navigator.path = [.set(link.id)] }
        case "binder": if store.binder(link.id) != nil { navigator.path = [.binder(link.id)] }
        default: break
        }
    }

    private func importServer(_ read: () throws -> NucleusServer) {
        guard !auth.isSignedIn else {
            Haptics.error()
            importProblem = "Sign out to switch servers."
            return
        }
        do {
            pendingServer = try read()
        } catch {
            Haptics.error()
            importProblem = (error as? ServerProblem ?? .badSetup).message
        }
    }
}

private struct ToastView: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if let toast = navigator.toast {
            HStack(spacing: 10) {
                Image(systemName: toast.icon).foregroundStyle(Nucleus.accent)
                Text(verbatim: toast.message)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Nucleus.primaryText)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .nucleusGlass(in: Capsule())
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
    }
}
