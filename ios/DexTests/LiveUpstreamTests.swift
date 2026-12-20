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
