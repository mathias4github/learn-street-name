import XCTest

/// Saves a screenshot where the CI job can pick it up (the simulator shares the host file system).
func saveShot(_ name: String) {
    let dir = URL(fileURLWithPath: "/tmp/lsn-shots")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let png = XCUIScreen.main.screenshot().pngRepresentation
    try? png.write(to: dir.appendingPathComponent(name + ".png"))
}

final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        return app
    }

    func testWalkthrough() {
        let app = launch()
        let area = app.buttons["area"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 30))
        saveShot("01-home")
        area.tap()

        XCTAssertTrue(app.buttons["Markierte Straße benennen"].waitForExistence(timeout: 10))
        saveShot("02-area")

        // Name the highlighted street.
        app.buttons["Markierte Straße benennen"].tap()
        let option = app.buttons["option"].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 10))
        saveShot("03-name-question")
        option.tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 5))
        saveShot("04-name-answer")
        app.navigationBars.buttons.firstMatch.tap()

        // Find a street on the map.
        XCTAssertTrue(app.buttons["Straße auf der Karte finden"].waitForExistence(timeout: 10))
        app.buttons["Straße auf der Karte finden"].tap()
        let map = app.otherElements["map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        saveShot("05-find-question")
        // Tap spots across the map until one hits a street.
        for (dx, dy) in [(0.5, 0.5), (0.45, 0.42), (0.55, 0.58), (0.4, 0.5), (0.6, 0.45)] where !app.buttons["next"].exists {
            map.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
            _ = app.buttons["next"].waitForExistence(timeout: 2)
        }
        XCTAssertTrue(app.buttons["next"].exists)
        saveShot("06-find-answer")
        app.navigationBars.buttons.firstMatch.tap()

        // Explore.
        XCTAssertTrue(app.buttons["Karte erkunden"].waitForExistence(timeout: 10))
        app.buttons["Karte erkunden"].tap()
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        for (dx, dy) in [(0.5, 0.5), (0.45, 0.42), (0.55, 0.58), (0.4, 0.5)] where !app.staticTexts["selected"].exists {
            map.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
            _ = app.staticTexts["selected"].waitForExistence(timeout: 2)
        }
        saveShot("07-explore")
    }

    func testCardsAndSetup() {
        let app = launch()
        XCTAssertTrue(app.buttons["area"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["area"].firstMatch.tap()
        app.buttons["Karteikarten drucken"].tap()
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        saveShot("09-cards")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        // Draw a boundary by hand.
        app.buttons["Neues Gebiet anlegen"].tap()
        let draw = app.buttons["draw"]
        XCTAssertTrue(draw.waitForExistence(timeout: 10))
        draw.tap()
        let map = app.otherElements["setupmap"].firstMatch
        for (dx, dy) in [(0.3, 0.3), (0.7, 0.35), (0.6, 0.75)] {
            map.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
            usleep(400_000)
        }
        sleep(2)
        saveShot("10-setup-drawing")
        let status = app.staticTexts["status"]
        XCTAssertTrue(status.label.contains("3 Eckpunkte"), status.label)
        XCTAssertTrue(app.buttons["load"].isEnabled)
    }

    /// A whole round can be played to the end and is reflected in the progress.
    func testFullRound() {
        let app = launch()
        XCTAssertTrue(app.buttons["area"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["area"].firstMatch.tap()
        app.buttons["Markierte Straße benennen"].tap()
        for _ in 0..<80 {
            if app.staticTexts["summary"].exists { break }
            let option = app.buttons["option"].firstMatch
            if option.waitForExistence(timeout: 3) { option.tap() }
            let next = app.buttons["next"]
            if next.waitForExistence(timeout: 3) { next.tap() }
        }
        XCTAssertTrue(app.staticTexts["summary"].waitForExistence(timeout: 5))
        saveShot("08-round-finished")
    }
}
