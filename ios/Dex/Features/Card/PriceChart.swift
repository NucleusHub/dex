import Charts
import NucleusUI
import SwiftUI

/// A card's price over time in the preferred feed, with the change across the picked range.
struct PriceChart: View {
    enum Range: Int, CaseIterable, Identifiable {
        case week = 7, month = 30, quarter = 90, all = 0
        var id: Int { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .week: "7D"
            case .month: "30D"
            case .quarter: "90D"
            case .all: "All"
            }
        }
    }

    let cardId: String
    @Environment(PriceStore.self) private var prices
    @Environment(DexStore.self) private var store
    @State private var range: Range = .month
    @State private var selected: PricePoint?

    var body: some View {
        let source = store.settings.preferredPriceSource
        let shown = filtered(prices.points(cardId).filter { $0.value(source) != nil })
        VStack(alignment: .leading, spacing: 12) {
            header(shown, source: source)
            if shown.count >= 2 {
                Chart(shown) { p in
                    let v = p.value(source) ?? 0
                    AreaMark(x: .value("Day", p.date, unit: .day), y: .value("Price", v))
                        .foregroundStyle(LinearGradient(colors: [Nucleus.accent.opacity(0.35), Nucleus.accent.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Day", p.date, unit: .day), y: .value("Price", v))
                        .foregroundStyle(Nucleus.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: p.estimated ? [4, 3] : []))
                        .interpolationMethod(.monotone)
                    if let selected, selected.day == p.day {
                        RuleMark(x: .value("Day", p.date, unit: .day)).foregroundStyle(Nucleus.secondaryText.opacity(0.4))
                        PointMark(x: .value("Day", p.date, unit: .day), y: .value("Price", v)).foregroundStyle(Nucleus.accent).symbolSize(70)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { g in
                                    guard let plot = proxy.plotFrame else { return }
                                    let x = g.location.x - geo[plot].origin.x
                                    guard let date: Date = proxy.value(atX: x) else { return }
                                    let nearest = shown.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                                    if nearest != selected { selected = nearest; Haptics.selection() }
                                }
                                .onEnded { _ in selected = nil })
                    }
                }
                .frame(height: 170)
                NucleusSegmented(selection: $range, items: Range.allCases.map { ($0, $0.title) }, fill: true)
                if shown.contains(where: \.estimated) {
                    Text("Dashed: estimated from Cardmarket's 30, 7 and 1-day averages until Dex has checked the price itself.")
                        .font(.system(size: 11))
                        .foregroundStyle(Nucleus.secondaryText)
                }
            } else if shown.count == 1 {
                Text("Dex checks this card's price each day you open it, and every refresh while it's in your collection or tracked. The chart starts tomorrow.")
                    .font(.system(size: 13))
                    .foregroundStyle(Nucleus.secondaryText)
            } else if prices.checking.contains(cardId) {
                Text("Checking the price…")
                    .font(.system(size: 13))
                    .foregroundStyle(Nucleus.secondaryText)
            } else {
                Text("No price is known for this card yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(Nucleus.secondaryText)
            }
        }
        .padding(16)
        .nucleusGlass(cornerRadius: NucleusRadius.card)
    }

    @ViewBuilder
    private func header(_ shown: [PricePoint], source: PriceSource) -> some View {
        let focus = selected ?? shown.last
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Price history").font(.system(size: 13, weight: .semibold)).textCase(.uppercase).foregroundStyle(Nucleus.secondaryText)
                if let focus, let v = focus.value(source) {
                    Text(verbatim: Format.money(v, Money.shared.display)).font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(Nucleus.primaryText)
                    Text(verbatim: focus.date.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 11)).foregroundStyle(Nucleus.secondaryText)
                }
            }
            Spacer()
            if prices.checking.contains(cardId) {
                SwiftUI.ProgressView().controlSize(.small)
            }
            if let first = shown.first?.value(source), let last = shown.last?.value(source), first > 0, shown.count >= 2 {
                ChangeBadge(change: (last - first) / first)
            }
        }
    }

    private func filtered(_ points: [PricePoint]) -> [PricePoint] {
        guard range != .all, let since = Calendar.current.date(byAdding: .day, value: -range.rawValue, to: Date()) else { return points }
        let inRange = points.filter { $0.date >= since }
        // Carry the last point before the range in, so a quiet card still draws a line.
        if let before = points.last(where: { $0.date < since }) { return [before] + inRange }
        return inRange
    }
}

/// "+12.4 %" in green or "−3.1 %" in red.
struct ChangeBadge: View {
    let change: Double

    var body: some View {
        let up = change >= 0
        Label {
            Text(verbatim: change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())))
        } icon: {
            Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
        }
        .font(.system(size: 13, weight: .bold).monospacedDigit())
        .foregroundStyle(up ? Nucleus.success : Nucleus.danger)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill((up ? Nucleus.success : Nucleus.danger).opacity(0.12)))
    }
}
