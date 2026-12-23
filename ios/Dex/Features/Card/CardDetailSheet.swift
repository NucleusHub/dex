import NucleusUI
import SwiftUI

/// A card up close: big art, what you own of it, prices and facts. Swipes through the list it was opened from.
struct CardDetailSheet: View {
    let request: CardRequest
    @Environment(\.dismiss) private var dismiss
    @State private var current: String

    init(request: CardRequest) {
        self.request = request
        _current = State(initialValue: request.cardId)
    }

    private var ids: [String] { request.siblings.isEmpty ? [request.cardId] : request.siblings }

    var body: some View {
        ZStack(alignment: .top) {
            NucleusBackground()
            TabView(selection: $current) {
                ForEach(ids, id: \.self) { id in
                    CardDetailPage(cardId: id).tag(id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack {
                GlassCircleButton("xmark") { dismiss() }.accessibilityLabel("Close")
                Spacer()
                if ids.count > 1, let i = ids.firstIndex(of: current) {
                    Text(verbatim: "\(i + 1) / \(ids.count)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Nucleus.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .nucleusGlass(in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }
        .presentationDragIndicator(.visible)
    }
}

private struct CardDetailPage: View {
    let cardId: String
    @Environment(Navigator.self) private var navigator
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(PriceStore.self) private var prices
    @State private var card: Card?
    @State private var missing = false
    @State private var confirmRemove = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let card {
                    CachedImage(url: store.item(card.cardId)?.photo.flatMap(CoverFiles.displayURL) ?? card.largeImage) {
                        CachedImage(url: card.smallImage) { CardPlaceholder() }
                    }
                    .aspectRatio(63.0 / 88.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                    .frame(maxWidth: 320)
                    .padding(.top, 8)

                    titleBlock(card)
                    if HandAdded.contains(card.cardId) { handAdded(card) }
                    ownership(card)
                    PriceChart(cardId: card.cardId)
                    if store.item(card.cardId) == nil { trackToggle(card) }
                    priceList(card)
                    facts(card)
                } else if missing {
                    NucleusEmptyState("questionmark.square.dashed", title: "Card not found", message: "The catalog on this device doesn't have this card. Update the catalog and try again.")
                } else {
                    SwiftUI.ProgressView().padding(.top, 120)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 64)
            .padding(.bottom, 40)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: cardId) {
            card = await catalog.card(cardId)
            missing = card == nil
            guard let loaded = card else { return }
            prices.seed(from: [loaded])
            // International cards arrive slim; their details and prices come once, when first opened.
            let full = await catalog.enriched(loaded)
            if full != loaded {
                card = full
                prices.seed(from: [full])
            }
            await prices.checkToday(full, catalog: catalog)
        }
    }

    private func titleBlock(_ card: Card) -> some View {
        VStack(spacing: 6) {
            Text(verbatim: card.name)
                .font(.system(size: 26, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundStyle(Nucleus.primaryText)
            Text(verbatim: [card.setName, catalog.set(card.setId).map { "\($0.code) \(Format.cardNumber(card, in: $0))" } ?? card.number, card.rarity].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 14))
                .foregroundStyle(Nucleus.secondaryText)
                .multilineTextAlignment(.center)
            if let value = card.value(preferring: store.settings.preferredPriceSource) {
                Text(verbatim: Format.money(value))
                    .font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Nucleus.accent)
            }
        }
    }

    @ViewBuilder
    private func ownership(_ card: Card) -> some View {
        if let item = store.item(card.cardId) {
            NucleusSection("In your collection") {
                NucleusRow("Copies", icon: IconTile("square.stack.fill", tint: .indigo)) {
                    Stepper(value: Binding(get: { item.quantity }, set: { q in store.updateItem(card.cardId) { $0.quantity = q } }), in: 1...999) {
                        Text(verbatim: "\(item.quantity)").font(.system(size: 16, weight: .semibold).monospacedDigit())
                    }
                    .fixedSize()
                }
                NucleusRow("Condition", icon: IconTile("sparkles", tint: .amber)) {
                    MenuPicker("Condition", selection: Binding(get: { item.condition }, set: { c in store.updateItem(card.cardId) { $0.condition = c } }),
                               label: Text(verbatim: item.condition.title), maxWidth: 190) {
                        ForEach(Condition.allCases) { Text(verbatim: "\($0.title) (\($0.short))").tag($0) }
                    }
                }
                NucleusRow("Language", icon: IconTile("globe", tint: .sky)) {
                    MenuPicker("Language", selection: Binding(get: { item.language }, set: { l in store.updateItem(card.cardId) { $0.language = l } }),
                               label: Text(verbatim: Self.languageName(item.language)), maxWidth: 190) {
                        ForEach(Self.languages, id: \.self) { code in Text(verbatim: Self.languageName(code)).tag(code) }
                    }
                }
                NucleusRow("Favorite", icon: IconTile("heart.fill", tint: .pink)) {
                    Toggle("Favorite", isOn: Binding(get: { item.favorite }, set: { f in store.updateItem(card.cardId) { $0.favorite = f } })).labelsHidden()
                }
                PhotoRow(cardId: card.cardId, photo: item.photo)
                NotesRow(text: item.notes) { notes in store.updateItem(card.cardId) { $0.notes = notes } }
                PurchaseRows(purchase: item.purchase) { p in store.updateItem(card.cardId) { $0.purchase = p } }
            }
            HStack(spacing: 10) {
                Button {
                    store.add(card)
                    Haptics.success()
                } label: { Label("Add a copy", systemImage: "plus") }
                    .buttonStyle(NucleusSecondaryButtonStyle())
                Button(role: .destructive) { confirmRemove = true } label: { Label("Remove", systemImage: "trash") }
                    .buttonStyle(NucleusSecondaryButtonStyle())
                    .foregroundStyle(Nucleus.danger)
            }
            .confirmationDialog("Remove \(card.name) from your collection?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    store.remove(card.cardId)
                    Haptics.warning()
                    // A hand-added card goes with its copy, so there's nothing left to show.
                    if HandAdded.contains(card.cardId) { navigator.sheet = nil }
                }
            } message: {
                Text("Binders keep showing it as an empty pocket until you take it out.")
            }
        } else {
            Button {
                store.add(card)
                Haptics.success()
            } label: { Label("Add to collection", systemImage: "plus.circle.fill") }
                .buttonStyle(NucleusPrimaryButtonStyle())
        }
    }

    @ViewBuilder
    private func priceList(_ card: Card) -> some View {
        let rows = card.priceRows
        if !rows.isEmpty {
            NucleusSection("Prices", footer: Text("Converted to your currency at the European Central Bank's daily rate.")) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    NucleusRow(verbatim: row.label) {
                        Text(verbatim: Format.money(row.amount, row.currency)).font(.system(size: 15, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
                    }
                }
            }
        }
    }

    private func trackToggle(_ card: Card) -> some View {
        NucleusSection(footer: Text("Cards in your collection are always tracked.")) {
            NucleusRow("Track price", icon: IconTile("chart.line.uptrend.xyaxis", tint: .violet)) {
                Toggle("Track price", isOn: Binding(get: { prices.isTracked(card.cardId) }, set: { on in
                    prices.setTracked(card.cardId, on)
                    if on {
                        prices.seed(from: [card])
                        Task { await prices.checkToday(card, catalog: catalog) }
                    }
                })).labelsHidden()
            }
        }
    }

    @ViewBuilder
    private func handAdded(_ card: Card) -> some View {
        NucleusSection(footer: Text("No catalog has this card yet. Once one does, your copy moves to it, with its photo, notes and binder pockets.")) {
            Button { navigator.present(.handAdded(cardId: card.cardId)) } label: {
                NucleusRow("Added by hand", icon: IconTile("square.and.pencil", tint: .orange)) {
                    Text("Edit").foregroundStyle(.tint)
                }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func facts(_ card: Card) -> some View {
        NucleusSection("Details") {
            if !card.supertype.isEmpty { fact("Card type", ([card.supertype] + card.subtypes).joined(separator: " · ")) }
            if !card.types.isEmpty { fact("Energy type", card.types.map(EnergyName.of).joined(separator: ", ")) }
            if !card.artist.isEmpty { fact("Illustrator", card.artist) }
            if !card.nationalPokedexNumbers.isEmpty { fact("Pokédex", card.nationalPokedexNumbers.map { "#\($0)" }.joined(separator: ", ")) }
            if let set = catalog.set(card.setId) { fact("Released", Format.longDate(set.releaseDate)) }
        }
        if !card.flavorText.isEmpty {
            Text(verbatim: card.flavorText)
                .font(.system(size: 14).italic())
                .foregroundStyle(Nucleus.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        NucleusRow(title) {
            Text(verbatim: value).font(.system(size: 15)).foregroundStyle(Nucleus.secondaryText).multilineTextAlignment(.trailing)
        }
    }

    static let languages = ["en", "ja", "de", "fr", "it", "es", "pt", "ko", "zh", "cs", "pl", "nl", "ru"]

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code
    }
}

/// Notes, saved when editing ends rather than on every keystroke.
private struct NotesRow: View {
    let text: String
    let save: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes").font(.system(size: 13, weight: .medium)).foregroundStyle(Nucleus.secondaryText)
            TextField("Where it's from, its story…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .font(.system(size: 16))
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: NucleusRadius.field, style: .continuous).fill(Nucleus.well))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .onAppear { draft = text }
        .onChange(of: text) { _, t in if !focused { draft = t } }
        .onChange(of: focused) { _, f in if !f, draft != text { save(draft) } }
        .onDisappear { if draft != text { save(draft) } }
    }
}

/// The price field's text. No grouping: "1,500" would read back as one and a half.
enum PurchaseText {
    static func string(_ price: Double?) -> String {
        price.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? ""
    }

    static func price(_ text: String) -> Double? {
        Double(text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")).map { max(0, $0) }
    }
}

/// What you paid: price, currency, date and where from. Off until switched on.
private struct PurchaseRows: View {
    let purchase: Purchase?
    let save: (Purchase?) -> Void
    @State private var price = ""
    @State private var source = ""

    var body: some View {
        NucleusRow("Purchase", icon: IconTile("tag.fill", tint: .emerald)) {
            Toggle("Purchase", isOn: Binding(get: { purchase != nil }, set: { on in save(on ? Purchase(date: Timestamp.now()) : nil) })).labelsHidden()
        }
        .onAppear(perform: fill)
        .onChange(of: purchase) { _, _ in fill() }
        .onDisappear(perform: commit)
        if let purchase {
            HStack(spacing: 10) {
                TextField("Price", text: $price)
                    .keyboardType(.decimalPad)
                    .onSubmit(commit)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: NucleusRadius.field, style: .continuous).fill(Nucleus.well))
                Picker("Currency", selection: Binding(get: { purchase.currency }, set: { c in var p = typed(purchase); p.currency = c; save(p) })) {
                    ForEach(["EUR", "USD", "CZK", "GBP", "JPY"], id: \.self) { Text(verbatim: $0).tag($0) }
                }
                .labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            DatePicker("Bought on", selection: Binding(
                get: { Timestamp.date(purchase.date) ?? Date() },
                set: { d in var p = typed(purchase); p.date = Timestamp.string(d); save(p) }
            ), displayedComponents: .date)
            .font(.system(size: 16))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            TextField("Bought from", text: $source)
                .onSubmit(commit)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: NucleusRadius.field, style: .continuous).fill(Nucleus.well))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    private func fill() {
        price = PurchaseText.string(purchase?.price)
        source = purchase?.source ?? ""
    }

    /// With what's in the fields, which a number pad never submits.
    private func typed(_ purchase: Purchase) -> Purchase {
        var p = purchase
        p.price = PurchaseText.price(price)
        p.source = source.trimmingCharacters(in: .whitespaces)
        return p
    }

    private func commit() {
        guard let purchase else { return }
        let p = typed(purchase)
        if p != purchase { save(p) }
    }
}
