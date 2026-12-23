import XCTest

/// Every page must scroll only vertically, and swiping right on a pushed page must go back.
final class LayoutTests: XCTestCase {
    private var app: XCUIApplication!

    private func shoot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-resetAll", "-skipWelcome", "-sampleData"] + extra
        app.launch()
    }

    /// Drags sideways across the middle of the screen; the anchor must not move horizontally.
    private func assertNoHorizontalScroll(_ anchor: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(anchor.waitForExistence(timeout: 10), "\(name): anchor missing", file: file, line: line)
        let before = anchor.frame.minX
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -220, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let during = anchor.frame.minX
        Thread.sleep(forTimeInterval: 0.6)
        shoot("hscroll-\(name)")
        XCTAssertEqual(before, during, accuracy: 1, "\(name): the page scrolled sideways", file: file, line: line)
        XCTAssertEqual(before, anchor.frame.minX, accuracy: 1, "\(name): the page stayed shifted", file: file, line: line)
    }

    func testPagesDoNotScrollSideways() {
        for (name, args, anchor) in [
            ("settings", ["-route", "settings"], "Settings"),
            ("catalog", ["-route", "catalog"], "Card catalog"),
            ("stats", ["-tab", "stats"], "Stats"),
            ("dex", ["-tab", "dex"], "Dex"),
            ("collection", ["-tab", "collection"], "Collection"),
            ("binders", ["-tab", "binders"], "Binders"),
            ("set", ["-route", "set"], "Base"),
            ("search", ["-route", "search"], "Search"),
            ("cs-settings", ["-route", "settings", "-AppleLanguages", "(cs)", "-AppleLocale", "cs_CZ"], "Nastavení"),
            ("cs-stats", ["-tab", "stats", "-AppleLanguages", "(cs)", "-AppleLocale", "cs_CZ"], "Statistiky"),
        ] {
            launch(args)
            assertNoHorizontalScroll(app.staticTexts[anchor].firstMatch, name)
            app.terminate()
        }
    }

    /// From the middle of the page, over rows and over the title: that's how people swipe.
    func testSwipingRightGoesBack() {
        for (name, args, title, landsOn) in [
            ("settings-rows", ["-route", "settings"], "Settings", "Dex"),
            ("settings-title", ["-route", "settings"], "Settings", "Dex"),
            ("catalog", ["-route", "catalog"], "Card catalog", "Settings"),
            ("set", ["-route", "set"], "Base", "Dex"),
            ("series", ["-route", "series"], "Base", "Dex"),
            ("search", ["-route", "search"], "Search", "Dex"),
            ("binder", ["-route", "binder"], "Kanto starters", "Dex"),
        ] {
            launch(args)
            let heading = app.staticTexts[title].firstMatch
            XCTAssertTrue(heading.waitForExistence(timeout: 10), name)
            let y = name.hasSuffix("title") ? 0.09 : 0.45
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 260, dy: 0)), withVelocity: .default, thenHoldForDuration: 0)
            Thread.sleep(forTimeInterval: 1.2)
            shoot("back-\(name)")
            XCTAssertTrue(app.staticTexts[landsOn].firstMatch.exists, "\(name): didn't land back on \(landsOn)")
            XCTAssertEqual(app.navigationBars.count, 0, "\(name)")
            app.terminate()
        }
    }

    /// The binder's pages turn leftwards with a swipe, but a pager never keeps a right swipe: that goes back.
    func testSwipingRightLeavesTheBinderFromAnyPage() {
        launch(["-route", "binder"])
        XCTAssertTrue(app.staticTexts["Page 1 of 2"].waitForExistence(timeout: 10))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -250, dy: 0)), withVelocity: .default, thenHoldForDuration: 0)
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 3), "swiping left turns the page")
        let back = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
        back.press(forDuration: 0.05, thenDragTo: back.withOffset(CGVector(dx: 250, dy: 0)), withVelocity: .default, thenHoldForDuration: 0)
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForNonExistence(timeout: 3), "swiping right on page two goes back")
        XCTAssertFalse(app.staticTexts["Page 1 of 2"].exists, "out of the binder, not a page back")
    }

    /// A drag that starts on a row must never open it.
    func testDraggingLeftOverRowsOpensNothing() {
        for (name, args, title) in [("settings", ["-route", "settings"], "Settings"), ("dex", ["-tab", "dex"], "Dex"), ("stats", ["-tab", "stats"], "Stats")] {
            launch(args)
            XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 10), name)
            for y in [0.3, 0.45, 0.6] {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -250, dy: 0)), withVelocity: .default, thenHoldForDuration: 0)
                Thread.sleep(forTimeInterval: 0.8)
            }
            shoot("left-\(name)")
            XCTAssertTrue(app.staticTexts[title].firstMatch.isHittable, "\(name): a drag opened something")
            app.terminate()
        }
    }
}
