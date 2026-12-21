import NucleusUI
import PhotosUI
import SwiftUI

/// A card no catalog has yet, entered by hand. It moves onto the real card once the catalog gets it.
struct HandAddedCardSheet: View {
    let query: String
    let cardId: String?
    @Environment(DexStore.self) private var store
    @Environment(CatalogStore.self) private var catalog
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var language = "en"
    @State private var setCode = ""
    @State private var number = ""
    @State private var rarity = ""
    @State private var photo: String?
    @State private var picked: PhotosPickerItem?
    @State private var showCamera = false
    @State private var found: CardSummary?
    @State private var loaded = false

    private var existing: Card? { cardId.flatMap { store.customCards[$0] } }
    private var canSave: Bool { ![name, setCode, number].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        NucleusSheetPage(cardId == nil ? "Add a card by hand" : "Card details", confirmTitle: cardId == nil ? "Add" : "Save",
                         canConfirm: canSave, onCancel: { dismiss() }, onConfirm: save) {
            NucleusSection(footer: Text("Set code and number as printed at the bottom of the card, like M7 and 085. Once the catalog has this card, your copy moves to it.")) {
                NucleusField("Name", text: $name, prompt: String(localized: "Riolu"))
                NucleusField("Set code", text: $setCode, prompt: "M7")
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                NucleusField("Number", text: $number, prompt: "085")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                NucleusRow("Language", icon: IconTile("globe", tint: .sky)) {
                    MenuPicker("Language", selection: $language, label: Text(verbatim: CountedLanguagesMenu.name(language)), maxWidth: 190) {
                        ForEach(["en"] + CatalogLanguage.allCases.map(\.rawValue), id: \.self) { Text(verbatim: CountedLanguagesMenu.name($0)).tag($0) }
                    }
                }
                NucleusField("Rarity", text: $rarity, prompt: String(localized: "Optional"))
            }
            if cardId == nil {
                NucleusSection("Your photo") {
                    if let photo, let url = CoverFiles.displayURL(photo) {
                        CachedImage(url: url) { CardPlaceholder() }
                            .aspectRatio(63.0 / 88.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .frame(maxWidth: 160)
                            .frame(maxWidth: .infinity)
                            .padding(12)
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: {
                            NucleusRow("Take photo", icon: IconTile("camera.fill", tint: .teal)) { Chevron() }
                        }
                        .buttonStyle(.plain)
                    }
                    PhotosPicker(selection: $picked, matching: .images) {
                        NucleusRow("Choose from library", icon: IconTile("photo.fill", tint: .pink)) { Chevron() }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear(perform: fill)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in keep(data) }.ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                keep(try? await item.loadTransferable(type: Data.self))
                picked = nil
            }
        }
        .alert("This card is in the catalog", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }), presenting: found) { real in
            Button("Open it") { navigator.present(.card(CardRequest(cardId: real.cardId))) }
            Button("Cancel", role: .cancel) {}
        } message: { real in
            Text("\(real.name) · \(real.number) is already there, so there's no need to add it by hand.")
        }
    }

    private func fill() {
        guard !loaded else { return }
        loaded = true
        if let c = existing {
            name = c.name
            language = c.language
            setCode = c.setName
            number = c.number
            rarity = c.rarity
            return
        }
        language = catalog.languages.contains(preferences.browseLanguage) ? preferences.browseLanguage : "en"
        let parsed = Self.parse(query)
        name = parsed.name
        setCode = parsed.setCode
        number = parsed.number
    }

    /// "riolu M7 085/078" → name, set code, number. Words without digits are the name.
    static func parse(_ query: String) -> (name: String, setCode: String, number: String) {
        var words: [String] = [], code = "", number = ""
        for token in query.split(whereSeparator: \.isWhitespace).map(String.init) {
            if token.contains("/") {
                number = String(token.split(separator: "/").first ?? "")
            } else if token.allSatisfy(\.isNumber) {
                number = token
            } else if token.contains(where: \.isNumber) || (token.count <= 4 && token == token.uppercased() && token.contains(where: \.isLetter)) {
                code = token.uppercased()
            } else {
                words.append(token)
            }
        }
        let name = words.joined(separator: " ")
        return (name.prefix(1).uppercased() + name.dropFirst(), code, number)
    }

    private func keep(_ data: Data?) {
        guard let data, let local = CoverFiles.save(data) else {
            navigator.show(String(localized: "Couldn't use that picture."), icon: "exclamationmark.triangle.fill")
            return
        }
        photo = local
    }

    private func save() {
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespaces) }
        if cardId == nil, let real = catalog.catalogMatch(language: language, setCode: trim(setCode), number: trim(number)) {
            found = real
            return
        }
        var card = existing ?? Card(cardId: HandAdded.prefix + UUID().uuidString, name: "", setId: HandAdded.setId, setName: "",
                                    seriesId: HandAdded.setId, seriesName: "", number: "", supertype: "")
        card.name = trim(name)
        card.language = language
        card.setName = trim(setCode).uppercased()
        card.number = trim(number)
        card.rarity = trim(rarity)
        if cardId == nil {
            store.addHandAdded(card, photo: photo)
            Haptics.success()
            navigator.present(.card(CardRequest(cardId: card.cardId)))
        } else {
            store.saveHandAdded(card)
            navigator.present(.card(CardRequest(cardId: card.cardId)))
        }
    }
}
