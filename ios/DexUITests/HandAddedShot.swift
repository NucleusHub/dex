import XCTest

/// Just the hand-added card screens, for a quick look.
final class HandAddedShot: XCTestCase {
    func testForm() throws {
        let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] ?? NSTemporaryDirectory()
        for (name, extra) in [("handadded", [String]()), ("cs-handadded", ["-AppleLanguages", "(cs)", "-AppleLocale", "cs_CZ"])] {
            let app = XCUIApplication()
            app.launchArguments = ["-resetAll", "-skipWelcome", "-sampleData", "-route", "handadded"] + extra
            app.launch()
            Thread.sleep(forTimeInterval: 3)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            if name == "handadded" {
                app.buttons["Add"].tap()
                Thread.sleep(forTimeInterval: 2)
                try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("handadded-card.png"))
            }
            app.terminate()
        }
    }
}
