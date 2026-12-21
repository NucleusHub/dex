import NucleusUI
import SwiftUI

/// A binder, page by page. Tap an empty pocket to fill it, drag a card onto another pocket to swap them.
struct BinderPage: View {
    let binderID: String
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    var body: some View {
        if let binder = store.binder(binderID) {
            content(binder)
        } else {
            // Deleted here or on another device.
            Color.clear.onAppear { dismiss() }
        }
    }

    private func content(_ binder: Binder) -> some View {
        ZStack {
            NucleusBackground()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    GlassCircleButton("chevron.left") { dismiss() }.accessibilityLabel("Back")
                    Spacer()
                    if binder.canEditBinder {
                        HeaderButton(systemImage: "slider.horizontal.3", label: "Edit binder") { navigator.present(.editBinder(binderID)) }
                    }
                }
                .frame(height: 40)
                .padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: binder.name).font(.system(size: 30, weight: .bold)).tracking(-0.5).foregroundStyle(Nucleus.primaryText)
                    Text(ownedLine(binder)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Nucleus.secondaryText)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)

                TabView(selection: $page) {
                    ForEach(0..<binder.pages, id: \.self) { p in
                        PocketGrid(binder: binder, page: p).tag(p).padding(.horizontal, 16)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeOut(duration: 0.24), value: page)

                pager(binder).padding(.horizontal, 16).padding(.vertical, 12)
            }
            .padding(.top, 12)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: binder.pages) { _, pages in page = min(page, pages - 1) }
    }

    private func ownedLine(_ binder: Binder) -> String {
        let owned = binder.slots.filter { store.isOwned($0.cardId) }.count
        return String(localized: "\(binder.slots.count) cards · \(owned) in your collection")
    }

    private func pager(_ binder: Binder) -> some View {
        HStack(spacing: 12) {
            GlassCircleButton("chevron.left") { page = max(0, page - 1) }
                .disabled(page == 0).opacity(page == 0 ? 0.4 : 1).accessibilityLabel("Previous page")
            Spacer()
            Text("Page \(page + 1) of \(binder.pages)").font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(Nucleus.secondaryText)
                // The menu hangs off the label's side so the label itself stays centred.
                .overlay(alignment: .trailing) { pagesMenu(binder).offset(x: 38) }
            Spacer()
            GlassCircleButton("chevron.right") { page = min(binder.pages - 1, page + 1) }
                .disabled(page >= binder.pages - 1).opacity(page >= binder.pages - 1 ? 0.4 : 1).accessibilityLabel("Next page")
        }
    }

    @ViewBuilder
    private func pagesMenu(_ binder: Binder) -> some View {
            if binder.canEditBinder {
                Menu {
                    Button { store.updateBinder(binderID) { $0.pageCount = $0.pages + 1 }; page = binder.pages } label: { Label("Add a page", systemImage: "plus") }
                    if binder.pages > 1, lastPageEmpty(binder) {
                        Button(role: .destructive) { store.updateBinder(binderID) { $0.pageCount = $0.pages - 1 } } label: { Label("Remove the last page", systemImage: "minus") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 20)).foregroundStyle(Nucleus.glyph)
                }
                .accessibilityLabel("Pages")
            }
    }

    private func lastPageEmpty(_ binder: Binder) -> Bool {
        let start = (binder.pages - 1) * binder.layout.perPage
        return !binder.slots.contains { $0.position >= start }
    }
}

private struct PocketGrid: View {
    let binder: Binder
    let page: Int
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let cols = binder.layout.columns
        let start = page * binder.layout.perPage
        VStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: cols), spacing: 10) {
                ForEach(start..<(start + binder.layout.perPage), id: \.self) { position in
                    pocket(position)
                }
            }
            .padding(12)
            .nucleusGlass(cornerRadius: 22)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func pocket(_ position: Int) -> some View {
        let cardId = binder.card(at: position)
        let summary = cardId.flatMap { catalog.summary($0) }
        let picture = cardId.flatMap { store.item($0)?.photo }.flatMap(CoverFiles.displayURL) ?? summary?.image.flatMap(URL.init(string:))
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Nucleus.separator, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Nucleus.well))
            if let cardId {
                CachedImage(url: picture) { CardPlaceholder() }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .saturation(store.isOwned(cardId) ? 1 : 0)
                    .opacity(store.isOwned(cardId) ? 1 : 0.5)
            } else if binder.canEditCards {
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Nucleus.secondaryText)
            }
        }
        .aspectRatio(63.0 / 88.0, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture {
            if let cardId {
                let ids = binder.slots.map(\.cardId)
                navigator.present(.card(CardRequest(cardId: cardId, siblings: ids)))
            } else if binder.canEditCards {
                navigator.present(.pickCard(binderID: binder.id, position: position))
            }
        }
        .contextMenu {
            if binder.canEditCards {
                Button { navigator.present(.pickCard(binderID: binder.id, position: position)) } label: {
                    Label(cardId == nil ? "Put a card here" : "Replace card", systemImage: "rectangle.portrait.on.rectangle.portrait")
                }
                if cardId != nil {
                    Button(role: .destructive) { store.setSlot(binder.id, position: position, cardId: nil) } label: { Label("Take out", systemImage: "rectangle.portrait.slash") }
                }
            }
        }
        .draggable(String(position)) {
            CachedImage(url: picture) { CardPlaceholder() }.frame(width: 80)
        }
        .dropDestination(for: String.self) { values, _ in
            guard binder.canEditCards, let from = values.first.flatMap(Int.init) else { return false }
            store.moveSlot(binder.id, from: from, to: position)
            Haptics.soft()
            return true
        }
        .accessibilityLabel(summary.map { Text(verbatim: $0.name) } ?? Text("Empty pocket"))
    }
}
