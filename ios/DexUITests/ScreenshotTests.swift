import XCTest

/// Walks every screen with sample data and saves a screenshot of each to SHOT_DIR.
final class ScreenshotTests: XCTestCase {
    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func testScreens() {
        let cs = ["-AppleLanguages", "(cs)", "-AppleLocale", "cs_CZ"]
        let screens: [(String, [String])] = [
            ("dex", ["-tab", "dex"]), ("collection", ["-tab", "collection"]), ("binders", ["-tab", "binders"]), ("stats", ["-tab", "stats"]),
            ("settings", ["-route", "settings"]), ("catalog", ["-route", "catalog"]), ("search", ["-route", "search"]),
            ("series", ["-route", "series"]), ("set", ["-route", "set"]), ("card", ["-route", "card"]), ("binder", ["-route", "binder"]),
            ("newbinder", ["-route", "newbinder"]), ("signin", ["-route", "signin"]), ("handadded", ["-route", "handadded"]),
            ("light-settings", ["-route", "settings", "-appearance", "light"]), ("light-stats", ["-tab", "stats", "-appearance", "light"]),
        ]
        for (name, args) in screens + screens.map({ ("cs-" + $0.0, $0.1 + cs) }) {
            let app = XCUIApplication()
            app.launchArguments = ["-resetAll", "-skipWelcome", "-sampleData"] + args
            app.launch()
            Thread.sleep(forTimeInterval: 3)
            shoot(name)
            // The bottom of long pages hides most problems.
            if ["settings", "stats", "card", "catalog"].contains(where: { name.hasSuffix($0) }) {
                app.swipeUp(); app.swipeUp()
                Thread.sleep(forTimeInterval: 1)
                shoot(name + "-bottom")
            }
            app.terminate()
        }
    }
}
