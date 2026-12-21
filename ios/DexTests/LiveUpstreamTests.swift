import XCTest
@testable import Dex

/// Hits the real pokemontcg.io and TCGdex. Run with `TEST_RUNNER_DEX_LIVE=1 xcodebuild test …`.
final class LiveUpstreamTests: XCTestCase {
    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DEX_LIVE"] == "1", "Live API tests are opt-in.")
    }

    func testPokemonTCGHasTheNewestSets() async throws {
        let sets = try await PokemonTCG.sets()
        XCTAssertGreaterThan(sets.count, 150)
        let names = Set(sets.map(\.name))
        XCTAssertTrue(names.contains("Delta Reign"), "Newest sets: \(sets.sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }.prefix(5).map(\.name))")
        let me6 = try XCTUnwrap(sets.first { $0.setId == "me6" })
        let cards = try await PokemonTCG.cards(in: me6)
        XCTAssertEqual(cards.count, me6.total)
        XCTAssertNotNil(cards.first?.smallImage)
        let prices = await PokemonTCG.prices(Array(cards.prefix(3).map(\.cardId))).prices
        XCTAssertFalse(prices.isEmpty)
    }

    /// A collection-sized refresh: many sets, many cards, through the flaky API.
    func testBulkPrices() async throws {
        let ids = (1...60).map { "sv1-\($0)" } + (1...40).map { "swsh1-\($0)" } + (1...30).map { "sv3pt5-\($0)" }
            + (1...20).map { "base1-\($0)" } + ["me6-1", "sm1-1", "xy1-1", "bw1-1", "dp1-1"]
        let start = Date()
        let result = await PokemonTCG.prices(ids)
        print("bulk: \(result.prices.count)/\(ids.count) priced, \(result.failed.count) failed, \(Int(Date().timeIntervalSince(start)))s")
        XCTAssertGreaterThan(result.prices.count, ids.count * 9 / 10)
    }

    /// The whole refresh path the app runs: every card gets today's price and the catalog copy is updated.
    @MainActor
    func testPriceStoreRefreshesACollection() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = CatalogStore(root: root)
        let groups: [(String, Int)] = [("sv1", 40), ("swsh1", 30), ("sv3pt5", 25), ("base1", 20), ("sm1", 10), ("me6", 15)]
        let names = ["me6": "Delta Reign"]
        let sets = groups.map { CardSet(setId: $0.0, name: names[$0.0] ?? $0.0, seriesId: "x", seriesName: "x", printedTotal: $0.1, total: $0.1) }
        let cards = groups.flatMap { set, n in (1...n).map { Card(cardId: "\(set)-\($0)", name: "c", setId: set, setName: set, seriesId: "x", seriesName: "x", number: "\($0)") } }
        await catalog.install(series: [], sets: sets, cards: cards)
        let prices = PriceStore(fileURL: root.appending(path: "prices.json"))
        let start = Date()
        await prices.refresh(cards: cards.map(\.cardId), catalog: catalog)
        let today = PriceStore.dayFormatter.string(from: Date())
        let priced = cards.filter { prices.points($0.cardId).last?.day == today }.count
        print("refresh: \(priced)/\(cards.count) in \(Int(Date().timeIntervalSince(start)))s — \(prices.lastResult ?? "-") \(prices.status)")
        XCTAssertGreaterThan(priced, cards.count * 95 / 100)
        let updated = await catalog.card("sv1-1")
        XCTAssertNotNil(updated?.marketValue, "catalog copy gets the fresh price")
    }

    /// pokemontcg.io has no prices for the newest sets; TCGdex's English ones fill in.
    func testNewestSetsGetPricesFromTCGdex() async throws {
        let got = await TCGdex.englishPrices(["me6-1": ("Delta Reign", "1"), "me6-50": ("Delta Reign", "50"), "me55-1": ("30th Celebration", "1")])
        print("tcgdex en:", got.keys.sorted(), got["me6-1"].flatMap(PriceMath.headline) as Any)
        XCTAssertEqual(Set(got.keys), ["me6-1", "me6-50", "me55-1"])
    }

    /// pokemontcg.io has no MEP promos at all; TCGdex's English copy fills them in, prices included.
    func testMEPPromosFromTCGdex() async throws {
        let (set, cards) = try await TCGdex.set(code: "en", "mep", series: ["mega evolution": (id: "mega-evolution", name: "Mega Evolution")])
        XCTAssertEqual(set.setId, "en:mep")
        XCTAssertEqual(set.seriesId, "mega-evolution")
        let kyogre = try XCTUnwrap(cards.first { $0.cardId == "en:mep-117" })
        XCTAssertEqual(kyogre.name, "Kyogre")
        XCTAssertEqual(kyogre.language, "en")
        // The newest promos have no price anywhere yet; older ones do.
        let prices = try await TCGdex.prices("en:mep-110")
        XCTAssertNotNil(prices.flatMap(PriceMath.headline))
        let (_, pocket) = try await TCGdex.set(code: "en", "A1")
        XCTAssertTrue(pocket.isEmpty, "TCG Pocket sets stay out")
    }

    @MainActor
    func testMEPCardGetsChartPoints() async throws {
        let (_, cards) = try await TCGdex.set(code: "en", "mep", series: [:])
        let store = PriceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "mep-prices-\(UUID()).json"))
        let catalog = CatalogStore(root: FileManager.default.temporaryDirectory.appending(path: "mep-cat-\(UUID())"))
        for id in ["en:mep-001", "en:mep-060", "en:mep-110"] {
            let card = try XCTUnwrap(cards.first { $0.cardId == id })
            await store.checkToday(card, catalog: catalog)
            print("MEP", id, store.points(id).map { "\($0.day) cm=\($0.cardmarket ?? -1) tcg=\($0.tcgplayer ?? -1)" })
            XCTAssertFalse(store.points(id).isEmpty, id)
        }
    }

    func testMEPCardsGetPictures() async throws {
        let (_, cards) = try await TCGdex.set(code: "en", "mep", series: [:])
        XCTAssertTrue(cards.allSatisfy { $0.smallImage == nil }, "TCGdex lists MEP without pictures")
        let umbreon = try await TCGdex.card("en:mep-110", base: try XCTUnwrap(cards.first { $0.cardId == "en:mep-110" }))
        XCTAssertEqual(umbreon.smallImage?.absoluteString, "https://limitlesstcg.nyc3.cdn.digitaloceanspaces.com/tpci/MEP/MEP_110_R_EN_SM.png")
        XCTAssertNotNil(umbreon.marketValue)
        XCTAssertTrue(umbreon.enriched)
        // Froakie has no TCGplayer listing on TCGdex; Limitless still has it.
        let froakie = try await TCGdex.card("en:mep-060", base: try XCTUnwrap(cards.first { $0.cardId == "en:mep-060" }))
        XCTAssertEqual(froakie.smallImage?.absoluteString, "https://limitlesstcg.nyc3.cdn.digitaloceanspaces.com/tpci/MEP/MEP_060_R_EN_SM.png")
    }

    func testJapanesePictureFallbacks() async throws {
        let (_, cards) = try await TCGdex.set(.ja, "SM8b")
        // Listed without a picture, but TCGdex's image server has it at the usual path.
        let full = try await TCGdex.card("ja:SM8b-006", base: try XCTUnwrap(cards.first { $0.cardId == "ja:SM8b-006" }))
        XCTAssertEqual(full.smallImage?.absoluteString, "https://assets.tcgdex.net/ja/SM/SM8b/006/low.webp")
    }

    func testJapaneseGuessedPictures() async throws {
        let (_, cards) = try await TCGdex.set(.ja, "SV8")
        let card = try XCTUnwrap(cards.first { $0.cardId == "ja:SV8-120" })
        XCTAssertEqual(card.smallImage?.absoluteString, "https://assets.tcgdex.net/ja/SV/SV8/120/low.webp")
    }

    func testTCGdexJapanese() async throws {
        let briefs = try await TCGdex.sets(.ja)
        XCTAssertTrue(briefs.contains { $0.id == "M2" })
        let (set, cards) = try await TCGdex.set(.ja, "M2")
        XCTAssertEqual(set.setId, "ja:M2")
        XCTAssertEqual(set.language, "ja")
        XCTAssertFalse(cards.isEmpty)
        XCTAssertTrue(cards[0].cardId.hasPrefix("ja:M2-"))
        let full = try await TCGdex.card(cards[0].cardId, base: cards[0])
        XCTAssertTrue(full.enriched)
        print("M2 first card:", full.name, full.rarity, full.marketValue as Any)
    }
}

/// Runs a real catalog update on a copy of a phone's catalog folder: TEST_RUNNER_DEX_PHONE_CATALOG=/path/to/catalog.
@MainActor
final class PhoneCatalogTests: XCTestCase {
    func testUpdateAddsTCGdexEnglishSetsAndAliases() async throws {
        let path = ProcessInfo.processInfo.environment["DEX_PHONE_CATALOG"]
        try XCTSkipIf(path == nil, "set TEST_RUNNER_DEX_PHONE_CATALOG")
        let source = URL(fileURLWithPath: path!)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = CatalogStore(root: root)
        await catalog.load()
        let before = catalog.summaries.count
        func ids(_ q: String) -> [String] { catalog.search(.init(query: q), owned: { _ in false }).results.map(\.cardId) }
        XCTAssertTrue(ids("riolu").contains("ja:S12a-201"), "aliases fill in on load")

        let started = Date()
        await catalog.download(api: nil, languages: catalog.languages.compactMap(CatalogLanguage.init(rawValue:)))
        let added = catalog.setsByID.values.filter { $0.setId.hasPrefix(TCGdex.englishPrefix) }.sorted { $0.setId < $1.setId }
        print("phone update: \(before) -> \(catalog.summaries.count) cards in \(Int(Date().timeIntervalSince(started)))s, status \(catalog.status)")
        print("added:", added.map { "\($0.setId) (\($0.name), \($0.total), series \($0.seriesName))" }.joined(separator: "; "))
        XCTAssertGreaterThan(catalog.summaries.count, before, "nothing the phone had is lost")
        XCTAssertNotNil(catalog.summary("en:mep-117"))
        XCTAssertTrue(ids("kyogre").contains("en:mep-117"))
        XCTAssertTrue(ids("mep 117").contains("en:mep-117"))
        XCTAssertTrue(ids("riolu").contains("ja:S12a-201"))
        XCTAssertFalse(added.contains { TCGdex.isPocket(CatalogLanguage.bare($0.setId)) })
        XCTAssertNil(catalog.set("en:base1"), "a set we already have under another name isn't added twice")
    }
}
