import UIKit
import XCTest
@testable import Dex

final class SyncPlanTests: XCTestCase {
    private struct R: Equatable { var id: String; var at: String }

    private func plan(local: [R] = [], server: [R] = [], tombstones: [String: String] = [:], pending: Set<String> = [],
                      synced: [String: String] = [:], initialized: Bool = true) -> SyncPlan<R> {
        SyncPlan.make(local: Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) }), localUpdatedAt: \.at,
                      server: Dictionary(uniqueKeysWithValues: server.map { ($0.id, Remote(record: $0, updatedAt: $0.at)) }),
                      tombstones: tombstones, pending: pending, synced: synced, initialized: initialized)
    }

    func testNewLocalRecordIsCreated() {
        let p = plan(local: [R(id: "a", at: "2")], pending: ["a"])
        XCTAssertEqual(p.create, [R(id: "a", at: "2")])
    }

    func testServerOnlyRecordIsPulled() {
        XCTAssertEqual(plan(server: [R(id: "a", at: "1")]).pull.map(\.record), [R(id: "a", at: "1")])
    }

    func testLocalEditIsPushedWhenServerUnchanged() {
        let p = plan(local: [R(id: "a", at: "3")], server: [R(id: "a", at: "1")], pending: ["a"], synced: ["a": "1"])
        XCTAssertEqual(p.update.map(\.id), ["a"])
        XCTAssertTrue(p.pull.isEmpty)
    }

    func testServerEditIsPulledWhenNotPending() {
        let p = plan(local: [R(id: "a", at: "1")], server: [R(id: "a", at: "2")], synced: ["a": "1"])
        XCTAssertEqual(p.pull.map(\.record.at), ["2"])
    }

    func testConflictLaterWins() {
        let serverNewer = plan(local: [R(id: "a", at: "2")], server: [R(id: "a", at: "3")], pending: ["a"], synced: ["a": "1"])
        XCTAssertEqual(serverNewer.pull.map(\.record.at), ["3"])
        let localNewer = plan(local: [R(id: "a", at: "4")], server: [R(id: "a", at: "3")], pending: ["a"], synced: ["a": "1"])
        XCTAssertEqual(localNewer.update.map(\.at), ["4"])
    }

    func testDeletedOnServerIsRemovedHere() {
        let p = plan(local: [R(id: "a", at: "1")], synced: ["a": "1"])
        XCTAssertEqual(p.remove, ["a"])
    }

    func testDeletedHereIsDeletedOnServer() {
        let p = plan(server: [R(id: "a", at: "1")], tombstones: ["a": "5"], pending: ["a"], synced: ["a": "1"])
        XCTAssertEqual(p.delete, ["a"])
    }

    func testServerEditAfterLocalDeleteWins() {
        let p = plan(server: [R(id: "a", at: "6")], tombstones: ["a": "5"], pending: ["a"], synced: ["a": "1"])
        XCTAssertEqual(p.pull.map(\.record.at), ["6"])
        XCTAssertTrue(p.delete.isEmpty)
    }

    func testFirstSyncNeverDeletesOnServer() {
        let p = plan(server: [R(id: "a", at: "1")], tombstones: ["a": "5"], pending: ["a"], initialized: false)
        XCTAssertTrue(p.delete.isEmpty)
        XCTAssertEqual(p.pull.count, 1)
        XCTAssertEqual(p.forget, ["a"])
    }

    func testProgressRounding() {
        XCTAssertEqual(Progress(owned: 206, total: 207).pct, 99)
        XCTAssertEqual(Progress(owned: 1, total: 500).pct, 1)
        XCTAssertTrue(Progress(owned: 3, total: 3).complete)
    }

    func testNormalizeMatchesServer() {
        XCTAssertEqual(Normalize.name("Pokémon  Center—Pikachu!"), "pokemon center pikachu")
    }

    private func copy(_ quantity: Int, at: String) -> CollectionItem {
        CollectionItem(cardId: "a", setId: "s", seriesId: "x", quantity: quantity, addedAt: at, updatedAt: at)
    }

    func testAServerCopyThatWinsAConflictReplacesThePendingOne() {
        var before = DexDocument()
        before.items["a"] = copy(1, at: "2026-01-01")
        before.pending = ["item:a"]
        var doc = before
        XCTAssertTrue(doc.adopt(copy(3, at: "2026-02-01"), since: before))
        XCTAssertEqual(doc.items["a"]?.quantity, 3)
        XCTAssertTrue(doc.pending.isEmpty)
    }

    func testAnEditMadeDuringTheRoundBeatsTheServerCopy() {
        var before = DexDocument()
        before.items["a"] = copy(1, at: "2026-01-01")
        var doc = before
        doc.items["a"] = copy(2, at: "2026-03-01")
        doc.pending = ["item:a"]
        XCTAssertFalse(doc.adopt(copy(3, at: "2026-02-01"), since: before))
        XCTAssertEqual(doc.items["a"]?.quantity, 2)
        XCTAssertEqual(doc.pending, ["item:a"])
    }

    func testAServerEditAfterALocalDeleteBringsTheBinderBack() {
        var before = DexDocument()
        before.deleted = ["binder:b": "2026-01-01"]
        before.pending = ["binder:b"]
        var doc = before
        XCTAssertTrue(doc.adopt(Binder(id: "b", name: "Back", createdAt: "2026", updatedAt: "2026-02-01"), since: before))
        XCTAssertEqual(doc.binders.map(\.id), ["b"])
        XCTAssertTrue(doc.deleted.isEmpty && doc.pending.isEmpty)
    }

    func testPurchasePriceSurvivesTheFieldsRoundTrip() {
        for price in [0.5, 12, 1500, 1234567.89] {
            XCTAssertEqual(PurchaseText.price(PurchaseText.string(price)), price)
        }
        XCTAssertEqual(PurchaseText.price("1\u{00a0}500,50"), 1500.5)
        XCTAssertNil(PurchaseText.price(""))
    }

    func testPickedPicturesAreShrunkInPixelsNotPoints() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1600), format: format).pngData { _ in }
        let ref = try XCTUnwrap(CoverFiles.save(big))
        let file = try XCTUnwrap(CoverFiles.file(ref))
        defer { try? FileManager.default.removeItem(at: file) }
        let saved = try XCTUnwrap(UIImage(data: Data(contentsOf: file))?.cgImage)
        XCTAssertEqual([saved.width, saved.height], [1200, 800])
    }
}
