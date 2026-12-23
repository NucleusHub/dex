import XCTest
@testable import Dex

@MainActor
final class CatalogSearchTests: XCTestCase {
    private var catalog: CatalogStore!
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        catalog = CatalogStore(root: root)
        let sets = [
            CardSet(setId: "sv8pt5", name: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", printedTotal: 131, total: 180, releaseDate: "2025/01/17", ptcgoCode: "PRE"),
            CardSet(setId: "sv1", name: "Scarlet & Violet", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", printedTotal: 198, total: 258, releaseDate: "2023/03/31", ptcgoCode: "SVI"),
            CardSet(setId: "ja:M2", name: "インフェルノX", seriesId: "ja-m", seriesName: "M", printedTotal: 80, total: 116, releaseDate: "2025/09/26", source: .tcgdex, language: "ja"),
            CardSet(setId: "ja:S12a", name: "VSTARユニバース", seriesId: "ja:S", seriesName: "S", printedTotal: 172, total: 258, releaseDate: "2022/12/02", ptcgoCode: "S12a", source: .tcgdex, language: "ja"),
            CardSet(setId: "en:mep", name: "MEP Black Star Promos", seriesId: "mega-evolution", seriesName: "Mega Evolution", printedTotal: 0, total: 119, releaseDate: "2025/09/26", ptcgoCode: "mep", source: .tcgdex),
        ]
        let cards = [
            Card(cardId: "sv8pt5-124", name: "Umbreon ex", setId: "sv8pt5", setName: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "124"),
            Card(cardId: "sv8pt5-1", name: "Exeggcute", setId: "sv8pt5", setName: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "1"),
            Card(cardId: "sv1-1", name: "Pineco", setId: "sv1", setName: "Scarlet & Violet", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "1"),
            Card(cardId: "sv1-124", name: "Fidough", setId: "sv1", setName: "Scarlet & Violet", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "124"),
            Card(cardId: "ja:M2-013", name: "メガリザードンXex", setId: "ja:M2", setName: "インフェルノX", seriesId: "ja-m", seriesName: "M", number: "013", language: "ja"),
            Card(cardId: "ja:S12a-201", name: "リオル", setId: "ja:S12a", setName: "VSTARユニバース", seriesId: "ja:S", seriesName: "S", number: "201", language: "ja"),
            Card(cardId: "en:mep-117", name: "Kyogre", setId: "en:mep", setName: "MEP Black Star Promos", seriesId: "mega-evolution", seriesName: "Mega Evolution", number: "117"),
        ]
        await catalog.install(series: [], sets: sets, cards: cards)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func ids(_ query: String) -> [String] {
        catalog.search(.init(query: query), owned: { _ in false }).results.map(\.cardId).sorted()
    }

    func testSetCodeAndNumber() {
        XCTAssertEqual(ids("pre 124"), ["sv8pt5-124"])
        XCTAssertEqual(ids("PRE 124"), ["sv8pt5-124"])
        XCTAssertEqual(ids("svi 001"), ["sv1-1"])
    }

    func testNumberOverPrintedTotal() {
        XCTAssertEqual(ids("1/198"), ["sv1-1"])
        XCTAssertEqual(ids("124/131"), ["sv8pt5-124"])
        XCTAssertEqual(ids("SVI 124/198"), ["sv1-124"])
    }

    func testBareNumberMatchesEverySet() {
        XCTAssertEqual(ids("124"), ["sv1-124", "sv8pt5-124"])
    }

    func testInternationalCodeIgnoresLeadingZeros() {
        XCTAssertEqual(ids("m2 13"), ["ja:M2-013"])
        XCTAssertEqual(ids("M2 013"), ["ja:M2-013"])
    }

    func testNameStillWorks() {
        XCTAssertEqual(ids("umbreon"), ["sv8pt5-124"])
        XCTAssertEqual(ids("リザードン"), ["ja:M2-013"])
    }

    func testInternationalCardsFoundByEnglishName() {
        XCTAssertEqual(ids("riolu"), ["ja:S12a-201"])
        XCTAssertEqual(ids("charizard"), ["ja:M2-013"])
        XCTAssertEqual(ids("201/172"), ["ja:S12a-201"])
    }

    func testEnglishSetsFromTCGdex() {
        XCTAssertEqual(ids("kyogre"), ["en:mep-117"])
        XCTAssertEqual(ids("mep 117"), ["en:mep-117"])
        XCTAssertFalse(catalog.isServerCard("en:mep-117"))
        XCTAssertEqual(TCGdex.ref("en:mep-117")?.language, "en")
        XCTAssertEqual(TCGdex.ref("en:mep-117")?.id, "mep-117")
        XCTAssertNil(TCGdex.ref("sv1-1"))
        XCTAssertTrue(TCGdex.isPocket("A1"))
        XCTAssertTrue(TCGdex.isPocket("B2a"))
        XCTAssertFalse(TCGdex.isPocket("base1"))
        XCTAssertEqual(TCGdex.url("ja", "sets", "SM1+").absoluteString, "https://api.tcgdex.net/v2/ja/sets/SM1%2B")
        XCTAssertEqual(TCGdex.url("en", "cards", "mep-117").absoluteString, "https://api.tcgdex.net/v2/en/cards/mep-117")
    }

    func testSpeciesNames() {
        XCTAssertEqual(SpeciesNames.english(in: "リオル"), ["Riolu"])
        XCTAssertEqual(SpeciesNames.english(in: "メガルカリオex"), ["Lucario"])
        XCTAssertEqual(SpeciesNames.english(in: "ミュウツーGX"), ["Mewtwo"])
        XCTAssertEqual(SpeciesNames.english(in: "리오르"), ["Riolu"])
        XCTAssertEqual(SpeciesNames.english(in: "Riolu"), [])
    }

    func testScannerFindsJapaneseAndPromoCards() {
        let ja = CardMatcher(catalog: catalog).match(["リオル", "201/172 AR"], thorough: false).first
        XCTAssertEqual(ja?.card.cardId, "ja:S12a-201")
        XCTAssertGreaterThanOrEqual(ja?.score ?? 0, CardMatcher.confident)
        let r = CardMatcher.read(["Kyogre", "MEP EN 117"])
        XCTAssertEqual(r.number, "117")
        XCTAssertTrue(r.codes.contains("mep"))
        let promo = CardMatcher(catalog: catalog).match(["Kyogre", "HP 130", "MEP EN 117"], thorough: false).first
        XCTAssertEqual(promo?.card.cardId, "en:mep-117")
        XCTAssertGreaterThanOrEqual(promo?.score ?? 0, CardMatcher.confident)
    }

    func testDeviceOnlyCards() {
        XCTAssertTrue(catalog.isServerCard("sv1-1"))
        XCTAssertFalse(catalog.isServerCard("ja:M2-013"))
    }

    func testScannerReadsNumberAndTotal() {
        let r = CardMatcher.read(["Umbreon ex", "HP 280", "PRE EN 124/131"])
        XCTAssertEqual(r.number, "124")
        XCTAssertEqual(r.printedTotal, 131)
        XCTAssertTrue(r.codes.contains("pre"))
        let best = CardMatcher(catalog: catalog).match(["Umbreon ex", "124/131"]).first
        XCTAssertEqual(best?.card.cardId, "sv8pt5-124")
        XCTAssertGreaterThanOrEqual(best?.score ?? 0, CardMatcher.confident)
    }

    func testPictureCandidatesInOrder() {
        let riolu = Card(cardId: "ja:M7-085", name: "リオル", setId: "ja:M7", setName: "", seriesId: "ja:M", seriesName: "", number: "085", supertype: "", language: "ja")
        XCTAssertEqual(TCGdex.imageCandidates(riolu, product: nil).compactMap(\.small), [
            "https://assets.tcgdex.net/ja/M/M7/085/low.webp",
            "https://limitlesstcg.nyc3.cdn.digitaloceanspaces.com/tpc/M7/M7_85_R_JP_SM.png",
            "https://limitlesstcg.nyc3.cdn.digitaloceanspaces.com/tpc/M7/M7_085_R_JP_SM.png",
        ])
        let promo = Card(cardId: "en:mep-060", name: "Froakie", setId: "en:mep", setName: "", seriesId: "mega-evolution", seriesName: "", number: "060", supertype: "", language: "en")
        XCTAssertEqual(TCGdex.imageCandidates(promo, product: 42).compactMap(\.small), [
            "https://limitlesstcg.nyc3.cdn.digitaloceanspaces.com/tpci/MEP/MEP_060_R_EN_SM.png",
            "https://tcgplayer-cdn.tcgplayer.com/product/42_200w.jpg",
        ])
    }

    func testPicturesAreGuessedOnlyUntilFilledIn() throws {
        func decode(enriched: Bool) throws -> Card {
            let json = #"{"cardId":"ja:SM8b-006","name":"x","setId":"ja:SM8b","seriesId":"ja:SM","number":"006","language":"ja","images":{},"enriched":\#(enriched)}"#
            return try JSONDecoder().decode(Card.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(enriched: false).smallImage?.absoluteString, "https://assets.tcgdex.net/ja/SM/SM8b/006/low.webp")
        XCTAssertNil(try decode(enriched: true).smallImage, "a filled-in card without a picture had none anywhere")
    }

    func testPriceHistorySeedsFromAverages() {
        let file = root.appending(path: "prices-test.json")
        let prices = PriceStore(fileURL: file)
        let json: JSONValue = ["cardmarket": ["trendPrice": 10, "avg30": 8, "avg7": 9, "avg1": 9.5]]
        let today = PriceStore.dayFormatter.string(from: Date())
        prices.record("x", prices: json, day: today)
        let pts = prices.points("x")
        XCTAssertEqual(pts.count, 4)
        XCTAssertEqual(pts.filter(\.estimated).count, 3)
        XCTAssertEqual(pts.last?.cardmarket, 10)
        // A second check on the same day replaces that day's point instead of adding one.
        prices.record("x", prices: ["cardmarket": ["trendPrice": 11]], day: today)
        XCTAssertEqual(prices.points("x").count, 4)
        XCTAssertEqual(prices.points("x").last?.cardmarket, 11)
    }

    func testTCGdexEnglishCardsAreNotTheServersEvenWhenUnknown() {
        XCTAssertFalse(catalog.isServerCard("en:gone-1"))
        XCTAssertTrue(catalog.isServerCard("sv99-1"))
    }

    func testPriceRefreshesLeaveTheCatalogsAgeAlone() async throws {
        let old = Date(timeIntervalSinceNow: -100_000)
        for name in ["series.json", "index.json"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: root.appending(path: name).path())
        }
        let loaded = await catalog.card("sv1-1")
        var card = try XCTUnwrap(loaded)
        card.prices = ["cardmarket": ["trendPrice": 2]]
        await catalog.replace([card])

        let again = CatalogStore(root: root)
        await again.load()
        XCTAssertEqual(try XCTUnwrap(again.updatedAt).timeIntervalSince(old), 0, accuracy: 1)
        let index = try FileManager.default.attributesOfItem(atPath: root.appending(path: "index.json").path())
        XCTAssertEqual(try XCTUnwrap(index[.modificationDate] as? Date).timeIntervalSince(old), 0, accuracy: 1, "nothing in the index changed")
    }

    func testTwoReplacesAtOnceBothSurvive() async throws {
        let fresh = CatalogStore(root: root)
        await fresh.load()
        let both = await fresh.cards(["sv8pt5-1", "sv8pt5-124"])
        var first = try XCTUnwrap(both["sv8pt5-1"]), second = try XCTUnwrap(both["sv8pt5-124"])
        first.rarity = "Common"
        second.rarity = "Rare"
        let cold = CatalogStore(root: root)
        await cold.load()
        async let a: Void = cold.replace([first])
        async let b: Void = cold.replace([second])
        _ = await (a, b)

        let disk = CatalogStore(root: root)
        await disk.load()
        let saved = await disk.cards(["sv8pt5-1", "sv8pt5-124"])
        XCTAssertEqual(saved["sv8pt5-1"]?.rarity, "Common")
        XCTAssertEqual(saved["sv8pt5-124"]?.rarity, "Rare")
    }

    func testARunningDownloadOnlyAnswersForWhatItFetches() {
        let signedOut = CatalogStore.Request(server: false, languages: [], force: false)
        XCTAssertFalse(signedOut.covers(.init(server: true, languages: [], force: false)))
        XCTAssertFalse(signedOut.covers(.init(server: false, languages: [.ja], force: false)))
        XCTAssertFalse(signedOut.covers(.init(server: false, languages: [], force: true)))
        XCTAssertTrue(CatalogStore.Request(server: true, languages: [], force: true).covers(signedOut))
    }
}

final class ScanStabilizerTests: XCTestCase {
    func testLocksOnlyAfterAgreementAndIgnoresFlicker() {
        var s = ScanStabilizer()
        let t = Date()
        XCTAssertFalse(s.feed("a", at: t))
        XCTAssertFalse(s.feed("b", at: t + 0.1))
        XCTAssertFalse(s.feed("a", at: t + 0.2))
        XCTAssertTrue(s.feed("a", at: t + 0.3))
        XCTAssertEqual(s.locked, "a")
        // A stray reading of another card doesn't move the lock.
        XCTAssertFalse(s.feed("b", at: t + 0.4))
        XCTAssertFalse(s.feed("a", at: t + 0.5))
        XCTAssertEqual(s.locked, "a")
    }

    func testAnotherCardHeldSteadyTakesOver() {
        var s = ScanStabilizer()
        let t = Date()
        for i in 0..<4 { _ = s.feed("a", at: t + Double(i) * 0.1) }
        for i in 0..<6 { _ = s.feed("b", at: t + 2 + Double(i) * 0.1) }
        XCTAssertEqual(s.locked, "b")
    }

    func testEmptyFrameReleasesAfterAWhile() {
        var s = ScanStabilizer()
        let t = Date()
        for i in 0..<4 { _ = s.feed("a", at: t + Double(i) * 0.1) }
        XCTAssertFalse(s.feed(nil, at: t + 1))
        XCTAssertEqual(s.locked, "a")
        XCTAssertTrue(s.feed(nil, at: t + 3.5))
        XCTAssertNil(s.locked)
    }
}
