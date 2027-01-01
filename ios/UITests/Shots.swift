import XCTest

/// Saves a screenshot where the CI job can pick it up (the simulator shares the host file system).
func saveShot(_ name: String) {
    let dir = URL(fileURLWithPath: "/tmp/lsn-shots")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let png = XCUIScreen.main.screenshot().pngRepresentation
    try? png.write(to: dir.appendingPathComponent(name + ".png"))
}

final class ScreenshotTests: XCTestCase {
    func testLaunch() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["hello"].waitForExistence(timeout: 20))
        saveShot("01-start")
    }
}
