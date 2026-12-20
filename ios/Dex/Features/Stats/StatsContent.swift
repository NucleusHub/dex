import Charts
import NucleusUI
import SwiftUI

/// The Stats tab: what the collection is worth and how that moved, how complete it is, and what it's made of.
struct StatsContent: View {
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(PriceStore.self) private var prices
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences
    @State private var model: StatsModel?

    private var counted: Set<String> { preferences.countedLanguages(in: catalog.languages) }

    var body: some View {
        Group {
            if store.items.isEmpty {
                NucleusEmptyState("chart.bar.xaxis", title: "No stats yet", message: "Add cards to your collection and Dex shows what it's worth, how it moves and how complete it is.")
            } else if let model {
                VStack(alignment: .leading, spacing: 20) {
                    valueCard(model)
                    if model.valueSeries.count >= 2 { valueChart(model) }
                    if !model.almostThere.isEmpty { almostThere(model) }
                    if !model.movers.isEmpty { movers(model) }
                    if !model.topCards.isEmpty { topCards(model) }
                    breakdown(title: "By rarity", rows: model.byRarity)
                    if !model.byType.isEmpty { typeDonut(model) }
                    if model.addedByMonth.count >= 2 { activity(model) }
                    refreshFooter
                }
            } else {
                SwiftUI.ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            }
        }
        .task(id: "\(store.items.count)-\(store.totalCopies)-\(prices.lastRefresh?.timeIntervalSince1970 ?? 0)-\(store.settings.preferredPriceSource.rawValue)-\(Money.shared.display)-\(counted.sorted())") {
            model = await StatsModel.build(store: store, catalog: catalog, prices: prices, languages: counted)
        }
    }

    // MARK: Sections

    private func valueCard(_ m: StatsModel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Collection value").font(.system(size: 13, weight: .semibold)).textCase(.uppercase).foregroundStyle(Nucleus.secondaryText)
                Spacer()
                CountedLanguagesMenu()
            }
            ForEach(m.totals, id: \.currency) { t in
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: Format.money(t.value, t.currency)).font(.system(size: 30, weight: .bold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Spacer()
                    if let c = t.change7 { ChangeBadge(change: c) }
                }
                if let spent = t.spent, spent > 0 {
                    let gain = t.value - spent
                    HStack {
                        Text("Spent \(Format.money(spent, t.currency))").foregroundStyle(Nucleus.secondaryText)
                        Spacer()
                        Text(verbatim: (gain >= 0 ? "+" : "−") + Format.money(abs(gain), t.currency))
                            .foregroundStyle(gain >= 0 ? Nucleus.success : Nucleus.danger)
                    }
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                }
            }
            if m.totals.isEmpty {
                Text("None of your cards has a price yet.").font(.system(size: 14)).foregroundStyle(Nucleus.secondaryText)
            }
            Divider().overlay(Nucleus.separator)
            HStack(spacing: 18) {
                stat("\(m.cardCount.formatted())", "cards")
                stat("\(m.copies.formatted())", "copies")
                stat("\(m.completeSets)", "sets complete")
                stat("\(m.favorites)", "favorites")
            }
        }
        .padding(16)
        .nucleusGlass(cornerRadius: NucleusRadius.card)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value).font(.system(size: 17, weight: .bold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
            Text(label).font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText).lineLimit(1)
        }
    }

    private func valueChart(_ m: StatsModel) -> some View {
        card("Value over time", footer: "From the prices Dex has checked; days without a check keep the last price.") {
            Chart(m.valueSeries) { p in
                AreaMark(x: .value("Day", p.date, unit: .day), y: .value("Value", p.value))
                    .foregroundStyle(LinearGradient(colors: [Nucleus.accent.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Day", p.date, unit: .day), y: .value("Value", p.value))
                    .foregroundStyle(Nucleus.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 180)
        }
    }

    private func almostThere(_ m: StatsModel) -> some View {
        card("Almost there", footer: "The sets you're closest to completing.") {
            VStack(spacing: 12) {
                ForEach(m.almostThere, id: \.set.setId) { row in
                    SwipeSafeButton { navigator.open(.set(row.set.setId)) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(verbatim: row.set.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                                Spacer()
                                Text("\(row.progress.total - row.progress.owned) to go").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.accent)
                            }
                            ProgressBar(progress: row.progress, height: 5)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func movers(_ m: StatsModel) -> some View {
        card("Movers this week") {
            VStack(spacing: 10) {
                ForEach(m.movers, id: \.card.cardId) { row in
                    SwipeSafeButton { navigator.present(.card(CardRequest(cardId: row.card.cardId, siblings: m.movers.map(\.card.cardId)))) } label: {
                        cardRow(row.card) { ChangeBadge(change: row.change) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func topCards(_ m: StatsModel) -> some View {
        card("Most valuable") {
            VStack(spacing: 10) {
                ForEach(m.topCards, id: \.card.cardId) { row in
                    SwipeSafeButton { navigator.present(.card(CardRequest(cardId: row.card.cardId, siblings: m.topCards.map(\.card.cardId)))) } label: {
                        cardRow(row.card) {
                            Text(verbatim: Format.money(row.value)).font(.system(size: 15, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func cardRow<Trailing: View>(_ card: Card, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            CachedImage(url: card.smallImage) { CardPlaceholder() }
                .frame(width: 40, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: card.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                Text(verbatim: "\(card.setName) · \(card.number)").font(.system(size: 12)).foregroundStyle(Nucleus.secondaryText).lineLimit(1)
            }
            Spacer()
            trailing()
        }
        .contentShape(Rectangle())
    }

    private func breakdown(title: LocalizedStringKey, rows: [(label: String, count: Int)]) -> some View {
        let most = max(1, rows.map(\.count).max() ?? 1)
        return card(title) {
            VStack(spacing: 12) {
                ForEach(rows, id: \.label) { r in
                    VStack(spacing: 5) {
                        HStack {
                            Text(verbatim: r.label).font(.system(size: 14)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                            Spacer()
                            Text(verbatim: "\(r.count)").font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.secondaryText)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Nucleus.well)
                                Capsule().fill(Nucleus.primaryGradient).frame(width: max(6, g.size.width * CGFloat(r.count) / CGFloat(most)))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
    }

    private func typeDonut(_ m: StatsModel) -> some View {
        card("By energy type") {
            HStack(spacing: 16) {
                Chart(m.byType, id: \.label) { r in
                    SectorMark(angle: .value("Cards", r.count), innerRadius: .ratio(0.6), angularInset: 1.5)
                        .foregroundStyle(EnergyColor.of(r.label))
                        .cornerRadius(3)
                }
                .frame(width: 130, height: 130)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(m.byType.prefix(7), id: \.label) { r in
                        HStack(spacing: 8) {
                            Circle().fill(EnergyColor.of(r.label)).frame(width: 9, height: 9)
                            Text(verbatim: EnergyName.of(r.label)).font(.system(size: 13)).foregroundStyle(Nucleus.primaryText).lineLimit(1)
                            Spacer()
                            Text(verbatim: "\(r.count)").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.secondaryText)
                        }
                    }
                }
            }
        }
    }

    private func activity(_ m: StatsModel) -> some View {
        card("Cards added") {
            Chart(m.addedByMonth, id: \.month) { r in
                BarMark(x: .value("Month", r.month, unit: .month), y: .value("Cards", r.count))
                    .foregroundStyle(Nucleus.primaryGradient)
                    .cornerRadius(4)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
            .frame(height: 150)
        }
    }

    private var refreshFooter: some View {
        HStack {
            if case .refreshing(let done, let total) = prices.status {
                SwiftUI.ProgressView()
                Text("Checking prices… \(done)/\(total)")
            } else if let at = prices.lastRefresh {
                Text("Prices checked \(at.formatted(.relative(presentation: .named))).")
            }
            Spacer()
            Button("Check now") {
                Task {
                    await prices.refresh(cards: Array(store.items.keys), catalog: catalog)
                    if let result = prices.lastResult { navigator.show(result, icon: "chart.line.uptrend.xyaxis") }
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Nucleus.secondaryText)
        .padding(.horizontal, 4)
    }

    private func card<Content: View>(_ title: LocalizedStringKey, footer: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold)).textCase(.uppercase).foregroundStyle(Nucleus.secondaryText)
            content()
            if let footer { Text(footer).font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nucleusGlass(cornerRadius: NucleusRadius.card)
    }
}

/// The energy colours, as the web's type tints.
enum EnergyColor {
    static func of(_ type: String) -> Color {
        switch type {
        case "Fire": .orange
        case "Water": Color(hex: 0x38BDF8)
        case "Grass": Color(hex: 0x34D399)
        case "Lightning": Color(hex: 0xFBBF24)
        case "Psychic": Color(hex: 0xE879F9)
        case "Fighting": Color(hex: 0xF87171)
        case "Darkness": Color(hex: 0x64748B)
        case "Metal": Color(hex: 0xA1A1AA)
        case "Fairy": Color(hex: 0xF472B6)
        case "Dragon": Color(hex: 0xEAB308)
        default: Color(hex: 0xCBD5E1)
        }
    }
}

/// Everything the Stats tab shows, computed once per change of the collection or prices.
struct StatsModel {
    struct Total { var currency: String; var value: Double; var spent: Double?; var change7: Double? }
    struct ValuePoint: Identifiable { var date: Date; var value: Double; var id: Date { date } }

    var totals: [Total] = []
    var valueSeries: [ValuePoint] = []
    var cardCount = 0
    var copies = 0
    var completeSets = 0
    var favorites = 0
    var almostThere: [(set: CardSet, progress: Progress)] = []
    var topCards: [(card: Card, value: MarketValue)] = []
    var movers: [(card: Card, change: Double)] = []
    var byRarity: [(label: String, count: Int)] = []
    var byType: [(label: String, count: Int)] = []
    var addedByMonth: [(month: Date, count: Int)] = []

    @MainActor
    static func build(store: DexStore, catalog: CatalogStore, prices: PriceStore, languages: Set<String>) async -> StatsModel {
        var m = StatsModel()
        let source = store.settings.preferredPriceSource
        let items = store.items.filter { languages.contains(CatalogLanguage.code($0.key)) }
        m.cardCount = items.count
        m.copies = items.values.reduce(0) { $0 + $1.quantity }
        let cards = await catalog.cards(Array(items.keys))

        // Everything in the display currency, so it adds up.
        let display = Money.shared.display
        var total = 0.0, spent = 0.0, anyValue = false
        var valued: [(Card, MarketValue)] = []
        for (id, item) in items {
            if let p = item.purchase, let price = p.price { spent += Money.shared.convert(price, from: p.currency) }
            guard let card = cards[id], let v = prices.value(of: card, source: source) else { continue }
            total += v * Double(item.quantity)
            anyValue = true
            valued.append((card, MarketValue(amount: v, currency: display, source: source.rawValue)))
        }

        // Value over the last 90 days, carrying each card's last known price forward.
        let cal = Calendar.current
        let days = (0..<90).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: cal.startOfDay(for: Date())) }
        var series: [ValuePoint] = []
        for day in days {
            let key = PriceStore.dayFormatter.string(from: day)
            var sum = 0.0, any = false
            for (id, item) in items {
                guard let v = prices.points(id).last(where: { $0.day <= key })?.value(source) else { continue }
                sum += v * Double(item.quantity)
                any = true
            }
            if any { series.append(ValuePoint(date: day, value: sum)) }
        }
        // Flat stretches before the first check say nothing; start where the line starts moving.
        if let firstChange = series.indices.first(where: { $0 + 1 < series.count && series[$0 + 1].value != series[$0].value }) {
            series = Array(series[max(0, firstChange - 1)...])
        }
        m.valueSeries = series
        let weekAgo = series.first { $0.date >= (cal.date(byAdding: .day, value: -7, to: Date()) ?? Date()) }
        if anyValue {
            let change = weekAgo.flatMap { $0.value > 0 && series.count > 1 ? (total - $0.value) / $0.value : nil }
            m.totals = [Total(currency: display, value: total, spent: spent > 0 ? spent : nil, change7: change)]
        }

        // Completion.
        var nearly: [(CardSet, Progress)] = []
        for (setId, owned) in store.ownedBySet {
            guard let set = catalog.set(setId), set.total > 0, languages.contains(set.language) else { continue }
            let p = Progress(owned: owned, total: set.total)
            if p.complete { m.completeSets += 1 } else if p.pct >= 30 { nearly.append((set, p)) }
        }
        m.almostThere = nearly.sorted { $0.1.fraction > $1.1.fraction }.prefix(5).map { ($0.0, $0.1) }
        m.favorites = items.values.filter(\.favorite).count

        m.topCards = valued.sorted { $0.1.amount > $1.1.amount }.prefix(5).map { ($0.0, $0.1) }
        let movers = cards.values.compactMap { c in prices.change(c.cardId, days: 7, source: source).map { (c, $0) } }.filter { abs($0.1) >= 0.01 }
        m.movers = movers.sorted { abs($0.1) > abs($1.1) }.prefix(5).map { ($0.0, $0.1) }

        let rarities = Dictionary(grouping: cards.values.map { $0.rarity.isEmpty ? String(localized: "Unknown") : $0.rarity }, by: { $0 })
        m.byRarity = rarities.map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }.prefix(8).map { ($0.0, $0.1) }
        let types = Dictionary(grouping: cards.values.flatMap(\.types), by: { $0 })
        m.byType = types.map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }

        // Cards added per month, the last 12.
        let months = Dictionary(grouping: items.values.compactMap { Timestamp.date($0.addedAt) }) { cal.date(from: cal.dateComponents([.year, .month], from: $0)) ?? $0 }
        let start = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()) ?? Date()
        m.addedByMonth = (0..<12).compactMap { cal.date(byAdding: .month, value: $0, to: start) }.map { ($0, months[$0]?.count ?? 0) }
        return m
    }
}
