import XCTest
@testable import Dex

@MainActor
final class HandAddedTests: XCTestCase {
    private var root: URL!
    private var catalog: CatalogStore!
    private var store: DexStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        catalog = CatalogStore(root: root.appending(path: "catalog"))
        store = DexStore(fileURL: root.appending(path: "dex.json"))
        let sets = [
            CardSet(setId: "ja:S12a", name: "VSTARユニバース", seriesId: "ja:S", seriesName: "S", printedTotal: 172, total: 258, ptcgoCode: "S12a", source: .tcgdex, language: "ja"),
            CardSet(setId: "sv8pt5", name: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", printedTotal: 131, total: 180, ptcgoCode: "PRE"),
        ]
        let cards = [
            Card(cardId: "ja:S12a-201", name: "リオル", setId: "ja:S12a", setName: "VSTARユニバース", seriesId: "ja:S", seriesName: "S", number: "201", language: "ja"),
            Card(cardId: "sv8pt5-124", name: "Umbreon ex", setId: "sv8pt5", setName: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "124"),
        ]
        await catalog.install(series: [], sets: sets, cards: cards)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func riolu(set: String = "M7", number: String = "085") -> Card {
        Card(cardId: HandAdded.prefix + UUID().uuidString, name: "Riolu", setId: HandAdded.setId, setName: set,
             seriesId: HandAdded.setId, seriesName: "", number: number, supertype: "", language: "ja")
    }

    func testPrefillFromSearch() {
        XCTAssertTrue(HandAddedCardSheet.parse("riolu M7 085/078") == ("Riolu", "M7", "085"))
        XCTAssertTrue(HandAddedCardSheet.parse("PRE 124") == ("", "PRE", "124"))
        XCTAssertTrue(HandAddedCardSheet.parse("mew 151") == ("Mew", "", "151"), "a lowercase word stays a name")
        XCTAssertTrue(HandAddedCardSheet.parse("mega riolu") == ("Mega riolu", "", ""))
    }

    func testFindsTheRealCardByCodeAndNumber() {
        XCTAssertEqual(catalog.catalogMatch(language: "ja", setCode: "s12a", number: "201")?.cardId, "ja:S12a-201")
        XCTAssertEqual(catalog.catalogMatch(language: "en", setCode: "PRE", number: "124")?.cardId, "sv8pt5-124", "the printed code works too")
        XCTAssertNil(catalog.catalogMatch(language: "en", setCode: "S12a", number: "201"), "another language is another card")
        XCTAssertNil(catalog.catalogMatch(language: "ja", setCode: "M7", number: "085"))
    }

    func testHandAddedCardsAreSearchableButNeverSynced() async {
        let card = riolu()
        store.addHandAdded(card, photo: nil)
        catalog.setCustom(store.customCards)
        XCTAssertEqual(catalog.search(.init(query: "m7 85"), owned: { _ in false }).results.map(\.cardId), [card.cardId])
        XCTAssertEqual(Set(catalog.search(.init(query: "riolu"), owned: { _ in false }).results.map(\.cardId)), ["ja:S12a-201", card.cardId])
        XCTAssertTrue(catalog.search(.init(query: "m6 85"), owned: { _ in false }).results.isEmpty)
        XCTAssertFalse(catalog.isServerCard(card.cardId))
        let loaded = await catalog.card(card.cardId)
        XCTAssertEqual(loaded?.name, "Riolu")
        XCTAssertEqual(store.item(card.cardId)?.quantity, 1)
    }

    func testRemovingTakesTheCardAlongWithoutATombstone() {
        let card = riolu()
        store.addHandAdded(card, photo: nil)
        store.remove(card.cardId)
        XCTAssertNil(store.customCards[card.cardId])
        XCTAssertNil(store.item(card.cardId))
        XCTAssertNil(store.document.deleted[DexDocument.Key.item(card.cardId)])
        XCTAssertFalse(store.document.pending.contains(DexDocument.Key.item(card.cardId)))
    }

    func testHandOverMovesCopiesDetailsAndPockets() throws {
        let card = riolu(set: "S12a", number: "201")
        store.addHandAdded(card, photo: "local:riolu.jpg")
        store.updateItem(card.cardId) { $0.quantity = 2; $0.notes = "from a booster"; $0.favorite = true }
        let binder = store.createBinder(name: "Riolu", layout: .threeByThree, pageCount: 1, cover: BinderCover())
        store.setSlot(binder, position: 4, cardId: card.cardId)
        catalog.setCustom(store.customCards)

        let real = try XCTUnwrap(catalog.catalogMatch(language: card.language, setCode: card.setName, number: card.number))
        store.handOver(card.cardId, to: real)

        let item = try XCTUnwrap(store.item("ja:S12a-201"))
        XCTAssertEqual(item.quantity, 2)
        XCTAssertEqual(item.notes, "from a booster")
        XCTAssertTrue(item.favorite)
        XCTAssertEqual(item.photo, "local:riolu.jpg")
        XCTAssertEqual(item.setId, "ja:S12a")
        XCTAssertNil(store.item(card.cardId))
        XCTAssertNil(store.customCards[card.cardId])
        XCTAssertEqual(store.binder(binder)?.slots.first?.cardId, "ja:S12a-201")
        XCTAssertTrue(store.document.pending.contains(DexDocument.Key.item("ja:S12a-201")), "the real card syncs")
        XCTAssertFalse(store.document.pending.contains(DexDocument.Key.item(card.cardId)))
    }

    func testOlderSavesStillLoad() throws {
        // A save from before hand-added cards: today's document without the key.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(DexDocument())) as? [String: Any])
        old["customCards"] = nil
        let doc = try JSONDecoder().decode(DexDocument.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(doc.customCards)
    }

    func testRemovingAHandAddedCardEmptiesItsPockets() {
        let card = riolu()
        store.addHandAdded(card, photo: nil)
        let binder = store.createBinder(name: "B", layout: .threeByThree, pageCount: 1, cover: BinderCover())
        store.setSlot(binder, position: 2, cardId: card.cardId)
        store.remove(card.cardId)
        XCTAssertEqual(store.document.binders.first?.slots, [])
    }

    func testHandAddedCardsAreNotPriceChecked() async {
        let prices = PriceStore(fileURL: root.appending(path: "prices.json"))
        await prices.refresh(cards: [riolu().cardId], catalog: catalog)
        XCTAssertEqual(prices.status, .idle)
    }
}
