import NucleusUI
import PhotosUI
import SwiftUI

/// New binder, or a binder's name, layout, pages and cover.
struct BinderFormSheet: View {
    let binderID: String?
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var layout: BinderLayout = .threeByThree
    @State private var pages = 1
    @State private var cover = BinderCover()
    @State private var confirmDelete = false
    @State private var loaded = false
    @State private var photo: PhotosPickerItem?

    private var existing: Binder? { binderID.flatMap { store.binder($0) } }

    var body: some View {
        NucleusSheetPage(binderID == nil ? "New binder" : "Binder", confirmTitle: binderID == nil ? "Create" : "Save",
                         canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty, onCancel: { dismiss() }, onConfirm: save) {
            NucleusSection {
                NucleusField("Name", text: $name, prompt: String(localized: "Base Set binder"))
            }
            NucleusSection("Layout", footer: Text("Changing the layout re-flows the same cards onto the new pages.")) {
                NucleusSegmented(selection: $layout, items: [(.twoByTwo, "2 × 2"), (.threeByThree, "3 × 3")], fill: true)
                    .padding(12)
                NucleusRow("Pages") {
                    Stepper(value: $pages, in: minPages...200) { Text(verbatim: "\(pages)").monospacedDigit() }.fixedSize()
                }
            }
            NucleusSection("Cover") {
                NucleusSegmented(selection: coverKind, items: Self.coverKinds, fill: true)
                .padding(12)
                if cover.kind == .set {
                    NucleusRow("Set") {
                        MenuPicker("Set", selection: $cover.refId, label: coverLabel(catalog.set(cover.refId)?.name), maxWidth: 200) {
                            Text("Choose…").tag("")
                            ForEach(catalog.series) { s in
                                Section(s.name) {
                                    ForEach(catalog.sets(in: s.seriesId)) { Text(verbatim: $0.name).tag($0.setId) }
                                }
                            }
                        }
                    }
                }
                if cover.kind == .card {
                    NucleusRow("Card") {
                        MenuPicker("Card", selection: $cover.refId, label: coverLabel(catalog.summary(cover.refId).map { "\($0.name) · \($0.number)" }), maxWidth: 200) {
                            Text("Choose…").tag("")
                            ForEach(coverCards) { s in Text(verbatim: "\(s.name) · \(s.number)").tag(s.cardId) }
                        }
                    }
                }
                if cover.kind == .upload {
                    BinderCoverImage(binder: Binder(id: "preview", name: name, cover: cover, createdAt: "", updatedAt: ""))
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.vertical, 6)
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    NucleusRow(cover.kind == .upload ? "Choose another picture" : "Choose a picture", icon: IconTile("photo.fill", tint: .pink)) { Chevron() }
                }
                .buttonStyle(NucleusRowButtonStyle())
            }
            if let existing, existing.isOwner {
                Button(role: .destructive) { confirmDelete = true } label: { Text("Delete binder") }
                    .buttonStyle(NucleusPrimaryButtonStyle(destructive: true))
                    .confirmationDialog("Delete \(existing.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete binder", role: .destructive) {
                            store.deleteBinder(existing.id)
                            dismiss()
                            navigator.path.removeAll { $0 == .binder(existing.id) }
                        }
                    } message: {
                        Text("The cards stay in your collection.")
                    }
            }
        }
        .onAppear(perform: fill)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let local = CoverFiles.save(data) {
                    cover = BinderCover(kind: .upload, url: local, refId: "")
                } else {
                    navigator.show(String(localized: "Couldn't use that picture."), icon: "exclamationmark.triangle.fill")
                }
                photo = nil
            }
        }
    }

    private static let coverKinds: [(value: BinderCover.Kind, title: LocalizedStringKey)] = [(.none, "None"), (.set, "Set logo"), (.card, "Card"), (.upload, "Picture")]

    private var coverKind: Binding<BinderCover.Kind> {
        Binding(get: { cover.kind }, set: { kind in
            guard kind != cover.kind else { return }
            cover = BinderCover(kind: kind, url: kind == .upload ? (existing?.cover.kind == .upload ? existing!.cover.url : "") : "", refId: "")
        })
    }

    /// Cards in the binder first, then the collection, for the cover picker.
    private func coverLabel(_ name: String?) -> Text {
        name.map { Text(verbatim: $0) } ?? Text("Choose…")
    }

    private var coverCards: [CardSummary] {
        var ids = existing?.slots.map(\.cardId) ?? []
        ids += store.items.keys.sorted()
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.prefix(400).compactMap { catalog.summary($0) }
    }

    /// Never fewer pages than the cards need.
    private var minPages: Int {
        guard let existing else { return 1 }
        return max(1, (existing.slots.map(\.position).max() ?? -1) / layout.perPage + 1)
    }

    private func fill() {
        guard !loaded else { return }
        loaded = true
        if let b = existing {
            name = b.name
            layout = b.layout
            pages = b.pages
            cover = b.cover
        } else {
            layout = store.settings.defaultBinderLayout
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let finalCover = (cover.kind == .set || cover.kind == .card) && cover.refId.isEmpty || cover.kind == .upload && cover.url.isEmpty ? BinderCover() : cover
        if let binderID {
            store.updateBinder(binderID) {
                $0.name = trimmed
                $0.layout = layout
                $0.pageCount = max(pages, minPages)
                $0.cover = finalCover
            }
        } else {
            let id = store.createBinder(name: trimmed, layout: layout, pageCount: pages, cover: finalCover)
            navigator.open(.binder(id))
        }
        Haptics.success()
        dismiss()
    }
}
