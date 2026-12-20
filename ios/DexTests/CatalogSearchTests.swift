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
        ]
        let cards = [
            Card(cardId: "sv8pt5-124", name: "Umbreon ex", setId: "sv8pt5", setName: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "124"),
            Card(cardId: "sv8pt5-1", name: "Exeggcute", setId: "sv8pt5", setName: "Prismatic Evolutions", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "1"),
            Card(cardId: "sv1-1", name: "Pineco", setId: "sv1", setName: "Scarlet & Violet", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "1"),
            Card(cardId: "sv1-124", name: "Fidough", setId: "sv1", setName: "Scarlet & Violet", seriesId: "scarlet-violet", seriesName: "Scarlet & Violet", number: "124"),
            Card(cardId: "ja:M2-013", name: "メガリザードンXex", setId: "ja:M2", setName: "インフェルノX", seriesId: "ja-m", seriesName: "M", number: "013", language: "ja"),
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

    func testPriceHistorySeedsFromAverages() {
        let file = root.appending(path: "prices-test.json")
        let prices = PriceStore(fileURL: file)
        let json: JSONValue = ["cardmarket": ["trendPrice": 10, "avg30": 8, "avg7": 9, "avg1": 9.5]]
        prices.record("x", prices: json, day: "2026-12-20")
        let pts = prices.points("x")
        XCTAssertEqual(pts.count, 4)
        XCTAssertEqual(pts.filter(\.estimated).count, 3)
        XCTAssertEqual(pts.last?.cardmarket, 10)
        // A second check on the same day replaces that day's point instead of adding one.
        prices.record("x", prices: ["cardmarket": ["trendPrice": 11]], day: "2026-12-20")
        XCTAssertEqual(prices.points("x").count, 4)
        XCTAssertEqual(prices.points("x").last?.cardmarket, 11)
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
