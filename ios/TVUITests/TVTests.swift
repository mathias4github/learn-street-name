import XCTest

/// Runs a challenge on Apple TV against the stand-in service that the CI job starts on localhost:8124.
final class TVTests: XCTestCase {
    private let service = "http://localhost:8124"

    private func shot(_ name: String) {
        let dir = URL(fileURLWithPath: "/tmp/lsn-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appendingPathComponent(name + ".png"))
    }

    private func rest(_ method: String, _ path: String, _ json: String) {
        var request = URLRequest(url: URL(string: "\(service)/\(path).json")!)
        request.httpMethod = method
        request.httpBody = json.data(using: .utf8)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 10)
    }

    /// Presses the remote's select button until `condition` holds.
    private func select(until condition: () -> Bool) {
        for _ in 0..<4 where !condition() {
            XCUIRemote.shared.press(.select)
            sleep(2)
        }
    }

    func testChallengeOnTV() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-liveURL", service]
        app.launch()

        let code = app.staticTexts["roomcode"]
        XCTAssertTrue(code.waitForExistence(timeout: 40))
        let room = "rooms/\(code.label)"
        rest("PATCH", "\(room)/players/p1", #"{"nick":"Anna","score":0}"#)
        rest("PATCH", "\(room)/players/p2", #"{"nick":"Ben","score":0}"#)
        rest("PATCH", "\(room)/players/p3", #"{"nick":"Carla","score":0}"#)
        XCTAssertTrue(app.staticTexts["3 dabei: Anna, Ben, Carla"].waitForExistence(timeout: 10))
        shot("21-tv-lobby")

        let prompt = app.staticTexts["prompt"]
        select { prompt.exists }
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        shot("22-tv-question")

        rest("PATCH", "\(room)/players/p1", #"{"score":940,"last":{"i":0,"ok":true,"pts":940}}"#)
        rest("PATCH", "\(room)/players/p2", #"{"score":0,"last":{"i":0,"ok":false,"pts":0}}"#)
        rest("PATCH", "\(room)/players/p3", #"{"score":710,"last":{"i":0,"ok":true,"pts":710}}"#)
        XCTAssertTrue(app.staticTexts["2 von 3 richtig"].waitForExistence(timeout: 10))
        shot("23-tv-reveal")

        // The next question starts from the remote.
        select { !app.staticTexts["result"].exists }
        XCTAssertFalse(app.staticTexts["result"].exists)
        shot("24-tv-next")
    }
}
