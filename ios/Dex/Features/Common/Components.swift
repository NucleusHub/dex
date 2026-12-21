import NucleusUI
import SwiftUI

enum Format {
    /// In the currency picked in Settings, converted from the price's own currency.
    @MainActor
    static func money(_ amount: Double, _ currency: String) -> String {
        let money = Money.shared
        let v = money.convert(amount, from: currency)
        // Cents only matter on small amounts.
        return v.formatted(.currency(code: money.display).precision(.fractionLength(v >= 100 ? 0...0 : 0...2)))
    }

    @MainActor
    static func money(_ value: MarketValue?) -> String {
        value.map { money($0.amount, $0.currency) } ?? "—"
    }

    static func year(_ iso: String?) -> String {
        guard let iso, iso.count >= 4 else { return "" }
        return String(iso.prefix(4))
    }

    static func longDate(_ iso: String?) -> String {
        guard let iso, let date = Timestamp.date(iso) ?? Timestamp.date(String(iso.prefix(10)) + "T00:00:00Z") else { return "" }
        return date.formatted(date: .long, time: .omitted)
    }

    static func cardNumber(_ card: Card, in set: CardSet?) -> String {
        guard !card.number.isEmpty else { return "" }
        guard let total = set?.printedTotal, total > 0 else { return card.number }
        return "\(card.number) / \(total)"
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}

/// A thin capsule filling with the accent; green once complete.
struct ProgressBar: View {
    let progress: Progress
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Nucleus.well)
                Capsule()
                    .fill(progress.complete ? AnyShapeStyle(Nucleus.success) : AnyShapeStyle(Nucleus.primaryGradient))
                    .frame(width: max(progress.owned > 0 ? height : 0, geo.size.width * progress.fraction))
            }
        }
        .frame(height: height)
        .animation(NucleusMotion.ease, value: progress.owned)
        .accessibilityElement()
        .accessibilityLabel(Text("\(progress.owned) of \(progress.total) collected"))
    }
}

/// "203 / 207 · 98%".
struct ProgressLabel: View {
    let progress: Progress

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: "\(progress.owned.formatted()) / \(progress.total.formatted())")
                .foregroundStyle(Nucleus.primaryText)
            Text(verbatim: "· \(progress.pct)%")
                .foregroundStyle(progress.complete ? Nucleus.success : Nucleus.secondaryText)
        }
        .font(.system(size: 13, weight: .semibold).monospacedDigit())
    }
}

/// The card-shaped empty frame shown while art loads or when it can't.
struct CardPlaceholder: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Nucleus.well)
            .aspectRatio(63.0 / 88.0, contentMode: .fit)
            .overlay(Image(systemName: "rectangle.portrait").foregroundStyle(Nucleus.secondaryText))
    }
}

/// One card in a grid: dimmed until owned, with a quantity badge and optionally its price.
struct CardTile: View {
    let card: CardSummary
    var item: CollectionItem?
    var price: String?
    var dimUnowned = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CachedImage(url: item?.photo.flatMap(CoverFiles.displayURL) ?? card.image.flatMap(URL.init(string:))) { CardPlaceholder() }
                .aspectRatio(63.0 / 88.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .saturation(item == nil && dimUnowned ? 0 : 1)
                .opacity(item == nil && dimUnowned ? 0.45 : 1)
                .overlay(alignment: .topTrailing) {
                    if let item {
                        Text(verbatim: item.quantity > 1 ? "×\(item.quantity)" : "")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, item.quantity > 1 ? 6 : 0)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Capsule().fill(Nucleus.primaryGradient))
                            .overlay {
                                if item.quantity <= 1 { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white) }
                            }
                            .padding(5)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if item?.favorite == true {
                        Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(.pink).padding(6)
                    }
                }
            HStack(spacing: 4) {
                Text(verbatim: card.number).foregroundStyle(Nucleus.secondaryText)
                Text(verbatim: card.name).foregroundStyle(Nucleus.primaryText).lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium))
            if let price {
                Text(verbatim: price).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.accent)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(item == nil ? Text("Missing") : Text("In collection"))
    }
}

/// A round glass header button; `NucleusPage` gives the back one.
struct HeaderButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        GlassCircleButton(systemImage, action: action).accessibilityLabel(label)
    }
}

/// Shown where the catalog should be: why it isn't, and the way to get it.
struct CatalogEmptyView: View {
    @Environment(CatalogStore.self) private var catalog
    @Environment(NucleusID.self) private var auth
    @Environment(CloudSync.self) private var sync
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: 40))
                .foregroundStyle(Nucleus.primaryGradient)
            switch catalog.status {
            case .downloading(let done, let total):
                Text("Downloading the card catalog…").font(.system(size: 18, weight: .semibold))
                if total > 0 {
                    SwiftUI.ProgressView(value: Double(done), total: Double(total)).frame(maxWidth: 220)
                    Text("\(done) of \(total) sets").font(.system(size: 13).monospacedDigit()).foregroundStyle(Nucleus.secondaryText)
                } else {
                    SwiftUI.ProgressView()
                }
            default:
                if !auth.isSignedIn {
                    Text("No card catalog yet").font(.system(size: 18, weight: .semibold))
                    Text("Download every card to this iPhone. Connect your Nucleus server to sync your collection too; without one, Dex fetches the catalog straight from the public card database.")
                        .multilineTextAlignment(.center)
                    if case .failed(let message) = catalog.status {
                        Text(verbatim: message).multilineTextAlignment(.center).foregroundStyle(Nucleus.danger)
                    }
                    Button("Connect to your server") { navigator.present(.signIn(nil)) }
                        .buttonStyle(NucleusPrimaryButtonStyle())
                        .frame(maxWidth: 280)
                    Button("Download without a server") { Task { await sync.refreshCatalog(force: false, ifStale: false) } }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Nucleus.accent)
                } else if catalog.serverEmpty {
                    Text("The server has no cards yet").font(.system(size: 18, weight: .semibold))
                    Text("An admin fills the card database from Dex's settings on the web. Check again once it's done.")
                        .multilineTextAlignment(.center)
                    retry
                } else {
                    Text("No card catalog yet").font(.system(size: 18, weight: .semibold))
                    if case .failed(let message) = catalog.status {
                        Text(verbatim: message).multilineTextAlignment(.center).foregroundStyle(Nucleus.danger)
                    }
                    retry
                }
            }
        }
        .font(.system(size: 15))
        .foregroundStyle(Nucleus.secondaryText)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .nucleusGlass(cornerRadius: NucleusRadius.card)
    }

    private var retry: some View {
        Button("Download catalog") { Task { await sync.refreshCatalog(force: false, ifStale: false) } }
            .buttonStyle(NucleusPrimaryButtonStyle())
            .frame(maxWidth: 280)
    }
}

extension View {
    /// The grid every card list uses.
    func cardGrid(columns: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columns)
    }
}

/// `NucleusPage` with a title from data (a set or series name) and a line above it.
struct DexPage<Content: View, Actions: View>: View {
    let title: String
    var subtitle: String?
    let actions: Actions
    let content: Content
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, subtitle: String? = nil, @ViewBuilder actions: () -> Actions = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
        self.content = content()
    }

    var body: some View {
        ZStack {
            NucleusBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        GlassCircleButton("chevron.left") { dismiss() }.accessibilityLabel("Back")
                        Spacer()
                        actions
                    }
                    .frame(height: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        if let subtitle {
                            Text(verbatim: subtitle)
                                .font(.system(size: 13, weight: .semibold))
                                .textCase(.uppercase)
                                .tracking(0.5)
                                .foregroundStyle(Nucleus.secondaryText)
                        }
                        Text(verbatim: title)
                            .font(.system(size: 30, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(Nucleus.primaryText)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 16)
                    .padding(.bottom, 20)
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// A row's dropdown whose value stays on one line; the system menu picker wraps long values.
struct MenuPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let label: Text
    /// Long values (set names) truncate at this width; short ones size to fit.
    var maxWidth: CGFloat?
    let options: Options

    init(_ title: LocalizedStringKey, selection: Binding<Value>, label: Text, maxWidth: CGFloat? = nil, @ViewBuilder options: () -> Options) {
        self.title = title
        self._selection = selection
        self.label = label
        self.maxWidth = maxWidth
        self.options = options()
    }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { options }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                label.lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 16))
            .foregroundStyle(.tint)
            .frame(maxWidth: maxWidth, alignment: .trailing)
            .fixedSize(horizontal: maxWidth == nil, vertical: false)
        }
        .layoutPriority(1)
        .accessibilityLabel(Text(title))
        .accessibilityValue(label)
    }
}

/// The catalog's English energy types ("Fire") in the app's language.
enum EnergyName {
    static func of(_ raw: String) -> String { String(localized: String.LocalizationValue(raw)) }
}

/// Checkboxes for which catalog languages the collected totals count; hidden while the catalog is English only.
struct CountedLanguagesMenu: View {
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences

    static func name(_ lang: String) -> String {
        lang == "en" ? "English" : CatalogLanguage(rawValue: lang)?.native ?? lang
    }

    var body: some View {
        let langs = catalog.languages
        if langs.count > 1 {
            let counted = preferences.countedLanguages(in: langs)
            Menu {
                Section("Count in totals") {
                    ForEach(langs, id: \.self) { lang in
                        Toggle(isOn: Binding(
                            get: { counted.contains(lang) },
                            set: { on in
                                var next = counted
                                // At least one language stays counted.
                                if on { next.insert(lang) } else if next.count > 1 { next.remove(lang) }
                                preferences.statsLanguages = langs.filter(next.contains)
                            }
                        )) { Text(verbatim: Self.name(lang)) }
                    }
                }
                .menuActionDismissBehavior(.disabled)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                    Group {
                        if counted.count == 1, let only = counted.first { Text(verbatim: Self.name(only)) } else { Text("\(counted.count) languages") }
                    }
                    .lineLimit(1)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tint)
                .fixedSize()
            }
            .accessibilityLabel("Languages counted in totals")
        }
    }
}
