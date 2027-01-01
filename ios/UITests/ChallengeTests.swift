import XCTest

/// Plays the challenge mode against the stand-in service that the CI job starts on localhost:8124.
/// The other devices in the room are simulated by plain requests from the test.
final class ChallengeUITests: XCTestCase {
    private let service = "http://localhost:8124"

    override func setUp() {
        continueAfterFailure = false
    }

    @discardableResult
    private func rest(_ method: String, _ path: String, _ json: String? = nil) -> Any? {
        var request = URLRequest(url: URL(string: "\(service)/\(path).json")!)
        request.httpMethod = method
        request.httpBody = json?.data(using: .utf8)
        let done = DispatchSemaphore(value: 0)
        var result: Any?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data { result = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        return result
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-liveURL", service]
        app.launch()
        return app
    }

    func testHostRunsAGame() {
        let app = launch()
        XCTAssertTrue(app.buttons["area"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["area"].firstMatch.tap()
        XCTAssertTrue(app.buttons["host"].waitForExistence(timeout: 10))
        app.buttons["host"].tap()

        let codeLabel = app.staticTexts["roomcode"]
        XCTAssertTrue(codeLabel.waitForExistence(timeout: 15))
        let room = "rooms/\(codeLabel.label)"
        rest("PATCH", "\(room)/players/p1", #"{"nick":"Anna","score":0}"#)
        rest("PATCH", "\(room)/players/p2", #"{"nick":"Ben","score":0}"#)
        XCTAssertTrue(app.staticTexts["2 dabei: Anna, Ben"].waitForExistence(timeout: 10))
        saveShot("11-host-lobby")
        app.buttons["start"].tap()

        // First question: both answer, so the host reveals without waiting for the clock.
        XCTAssertTrue(app.buttons["reveal"].waitForExistence(timeout: 10))
        saveShot("12-host-question")
        rest("PATCH", "\(room)/players/p1", #"{"score":900,"last":{"i":0,"ok":true,"pts":900}}"#)
        rest("PATCH", "\(room)/players/p2", #"{"score":0,"last":{"i":0,"ok":false,"pts":0}}"#)
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["1 von 2 richtig"].exists)
        saveShot("13-host-reveal")

        // Remaining questions: nobody answers, the host resolves by hand.
        for _ in 0..<12 where !app.staticTexts["final"].exists {
            app.buttons["next"].tap()
            if app.buttons["reveal"].waitForExistence(timeout: 5) { app.buttons["reveal"].tap() }
            _ = app.buttons["next"].waitForExistence(timeout: 5)
        }
        XCTAssertTrue(app.staticTexts["final"].waitForExistence(timeout: 5))
        saveShot("14-host-final")
    }

    func testPlayerJoinsAndAnswers() {
        let room = "rooms/4242"
        rest("PUT", room, #"{"meta":{"def":"r1!r2","name":"Musterviertel","level":2},"q":{"phase":"lobby"}}"#)
        let app = launch()
        XCTAssertTrue(app.buttons["join"].waitForExistence(timeout: 30))
        app.buttons["join"].tap()
        let code = app.textFields["code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("4242")
        if (app.textFields["nick"].value as? String ?? "") != "Tester" {
            app.textFields["nick"].tap()
            app.textFields["nick"].typeText("Tester")
        }
        app.buttons["joinbutton"].tap()
        XCTAssertTrue(app.staticTexts["waiting"].waitForExistence(timeout: 15))

        rest("PATCH", room, #"{"q":{"phase":"ask","i":0,"total":2,"kind":"name","name":"Gartenstraße","options":["Ahornweg","Gartenstraße","Fliederweg","Jahnstraße"]}}"#)
        let right = app.buttons["Gartenstraße"]
        XCTAssertTrue(right.waitForExistence(timeout: 10))
        saveShot("15-player-question")
        right.tap()
        XCTAssertTrue(app.staticTexts["saved"].waitForExistence(timeout: 5))

        // The answer and its points have arrived at the service.
        var score = 0
        for _ in 0..<20 where score == 0 {
            let players = rest("GET", "\(room)/players") as? [String: Any] ?? [:]
            score = (players.values.first as? [String: Any])?["score"] as? Int ?? 0
            if score == 0 { usleep(250_000) }
        }
        XCTAssertGreaterThanOrEqual(score, 500)

        rest("PATCH", "\(room)/players/other", #"{"nick":"Anna","score":1900}"#)
        rest("PATCH", "\(room)/q", #"{"phase":"reveal"}"#)
        let result = app.staticTexts["result"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.contains("Richtig") && result.label.contains("Platz 2 von 2"), result.label)
        saveShot("16-player-reveal")

        rest("PATCH", room, #"{"q":{"phase":"ask","i":1,"total":2,"kind":"find","name":"Hauptstraße"}}"#)
        XCTAssertTrue(app.staticTexts["Tippe die Straße in der Karte an."].waitForExistence(timeout: 10))
        saveShot("17-player-find")
        rest("PATCH", "\(room)/q", #"{"phase":"end"}"#)
        XCTAssertTrue(app.staticTexts["final"].waitForExistence(timeout: 10))
        saveShot("18-player-final")

        rest("DELETE", room)
        XCTAssertTrue(app.staticTexts["closed"].waitForExistence(timeout: 10))
    }

    func testPlayerRunsARace() {
        let room = "rooms/5151"
        rest("PUT", room, #"{"meta":{"def":"r1!r2","name":"Musterviertel","level":2},"q":{"phase":"lobby"}}"#)
        let app = launch()
        XCTAssertTrue(app.buttons["join"].waitForExistence(timeout: 30))
        app.buttons["join"].tap()
        let code = app.textFields["code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("5151")
        if (app.textFields["nick"].value as? String ?? "") != "Tester" {
            app.textFields["nick"].tap()
            app.textFields["nick"].typeText("Tester")
        }
        app.buttons["joinbutton"].tap()
        XCTAssertTrue(app.staticTexts["waiting"].waitForExistence(timeout: 15))

        rest("PATCH", room, #"{"q":{"phase":"race","total":2,"list":[{"kind":"name","name":"Gartenstraße","options":["Ahornweg","Gartenstraße","Fliederweg","Jahnstraße"]},{"kind":"name","name":"Kirchgasse","options":["Kirchgasse","Lindenstraße","Im Winkel","Dorfplatz"]}]}}"#)
        // A wrong answer first: the street has to come back later.
        XCTAssertTrue(app.buttons["Ahornweg"].waitForExistence(timeout: 10))
        sleep(1)
        saveShot("19-race-question")
        app.buttons["Ahornweg"].tap()
        XCTAssertTrue(app.buttons["Kirchgasse"].waitForExistence(timeout: 10))
        app.buttons["Kirchgasse"].tap()
        XCTAssertTrue(app.buttons["Gartenstraße"].waitForExistence(timeout: 10))
        app.buttons["Gartenstraße"].tap()
        XCTAssertTrue(app.staticTexts["racedone"].waitForExistence(timeout: 10))
        saveShot("20-race-done")

        var time = 0
        for _ in 0..<20 where time == 0 {
            let players = rest("GET", "\(room)/players") as? [String: Any] ?? [:]
            time = (players.values.first as? [String: Any])?["ms"] as? Int ?? 0
            if time == 0 { usleep(250_000) }
        }
        XCTAssertGreaterThan(time, 2000) // includes the pause after the wrong answer
        rest("DELETE", room)
    }
}
