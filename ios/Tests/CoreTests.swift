import PDFKit
import XCTest
@testable import StrassenLernen

final class CoreTests: XCTestCase {
    func testPolylineRoundTrip() {
        let points = [Coord(50.94, 6.92), Coord(50.95123, 6.93456), Coord(-12.5, -70.25)]
        XCTAssertEqual(Geo.decodePolyline(Geo.encodePolyline(points)), points)
        XCTAssertEqual(Geo.encodePolyline([Coord(38.5, -120.2), Coord(40.7, -120.95), Coord(43.252, -126.453)]),
                       "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    }

    func testDistances() {
        let line = [[CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)]]
        XCTAssertEqual(Geo.distToLines(CGPoint(x: 5, y: 5), line), 5, accuracy: 0.001)
        XCTAssertEqual(Geo.distToLines(CGPoint(x: 20, y: 0), line), 10, accuracy: 0.001)
        XCTAssertEqual(Geo.distMeters(Coord(50, 7), Coord(50.001, 7)), 111.2, accuracy: 0.5)
        let proj = Projector(center: Coord(50, 7))
        let back = proj.inverse(proj(Coord(50.01, 7.02)))
        XCTAssertEqual(back.lat, 50.01, accuracy: 1e-9)
        XCTAssertEqual(back.lon, 7.02, accuracy: 1e-9)
    }

    func testAreaDefinitionsAndQueries() {
        XCTAssertTrue(OSM.isValidDef("r62578"))
        XCTAssertFalse(OSM.isValidDef("x1"))
        XCTAssertFalse(OSM.isValidDef("r12;drop"))
        let def = OSM.polygonDef([Coord(50, 7), Coord(50.01, 7), Coord(50.01, 7.01)])
        XCTAssertTrue(OSM.isValidDef(def))
        XCTAssertTrue(OSM.buildQuery(def).contains("way(poly:\"50 7 50.01 7 50.01 7.01\")[highway~"))
        XCTAssertTrue(OSM.buildQuery("r42").contains("area(3600000042)->.a;way(area.a)"))
        XCTAssertTrue(OSM.buildQuery("w7").hasPrefix("[out:json][timeout:90];area(2400000007)->.a"))
        XCTAssertTrue(OSM.isValidDef("r42!r7"))
        XCTAssertTrue(OSM.isValidDef(def + "!r7"))
        XCTAssertFalse(OSM.isValidDef("r42!p_abc"))
        XCTAssertFalse(OSM.isValidDef("r42!r7!r8"))
        XCTAssertFalse(OSM.buildQuery("r42").contains("area.b"))
        XCTAssertTrue(OSM.buildQuery("r42!r7").hasSuffix(
            "out count;area(3600000007)->.b;way(area.b)[highway~\"^(trunk|primary|secondary|tertiary)$\"][name];out geom;"))
    }

    private func way(_ id: Int, _ name: String, _ highway: String) -> [String: Any] {
        ["type": "way", "id": id, "tags": ["name": name, "highway": highway],
         "geometry": [["lat": 50.0, "lon": 7.0], ["lat": 50.001, "lon": 7.0]]]
    }

    func testParsingStreetsNumbersAndZones() throws {
        let elements: [[String: Any]] = [
            way(1, "Ahornweg", "residential"),
            way(2, "Kurmainzer Straße", "secondary"),
            ["type": "count", "id": 0],
            ["type": "node", "id": 9, "lat": 50.0001, "lon": 7.0002, "tags": ["addr:street": "Ahornweg", "addr:housenumber": "3"]],
            ["type": "way", "id": 10, "center": ["lat": 50.0003, "lon": 7.0004], "tags": ["addr:street": "Ahornweg", "addr:housenumber": "12a"]],
            ["type": "node", "id": 11, "lat": 50.0, "lon": 7.0, "tags": ["addr:street": "Unbekannt", "addr:housenumber": "1"]],
            ["type": "count", "id": 0],
            way(2, "Kurmainzer Straße", "secondary"),
            way(3, "Kurmainzer Straße", "secondary"),
            way(4, "Hohemarkstraße", "tertiary"),
            way(5, "Nordumgehung", "trunk"),
        ]
        let data = try JSONSerialization.data(withJSONObject: ["elements": elements])
        let result = try OSM.parse(data)
        XCTAssertEqual(result.streets.map(\.name), ["Ahornweg", "Hohemarkstraße", "Kurmainzer Straße", "Nordumgehung"])
        let byName = Dictionary(uniqueKeysWithValues: result.streets.map { ($0.name, $0) })
        XCTAssertEqual(byName["Ahornweg"]?.cls, 4)
        XCTAssertEqual(byName["Ahornweg"]?.outer, false)
        XCTAssertEqual(byName["Kurmainzer Straße"]?.lines.count, 2)
        XCTAssertEqual(byName["Kurmainzer Straße"]?.outer, false)
        XCTAssertEqual(byName["Hohemarkstraße"]?.cls, 3)
        XCTAssertEqual(byName["Hohemarkstraße"]?.outer, true)
        XCTAssertEqual(byName["Nordumgehung"]?.cls, 1)
        XCTAssertEqual(result.numbers, ["Ahornweg": [House(label: "3", coord: Coord(50.0001, 7.0002)),
                                                     House(label: "12a", coord: Coord(50.0003, 7.0004))]])

        var area = Area(def: "r1!r2", name: "Test", streets: result.streets, numbers: [:], fetchedAt: Date())
        XCTAssertEqual(area.activeStreets.map(\.name), ["Ahornweg", "Kurmainzer Straße", "Nordumgehung"])
        area.level = 3
        XCTAssertEqual(area.activeStreets.count, 4)
        area.scope = .outer
        XCTAssertEqual(area.pool.map(\.name), ["Hohemarkstraße", "Nordumgehung"])
        area.scope = .core
        XCTAssertEqual(area.pool.map(\.name), ["Ahornweg", "Kurmainzer Straße"])
    }

    func testLeitnerScheduling() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var state = SRS.answer([:], name: "A", correct: true, now: t0)
        XCTAssertEqual(state["A"]?.box, 2)
        XCTAssertEqual(state["A"]?.due, t0.addingTimeInterval(SRS.day))
        state = SRS.answer(state, name: "A", correct: true, now: t0)
        XCTAssertEqual(state["A"]?.box, 3)
        state = SRS.answer(state, name: "A", correct: false, now: t0)
        XCTAssertEqual(state["A"]?.box, 1)
        XCTAssertEqual(state["A"]?.due, t0)
        XCTAssertEqual(state["A"]?.wrong, 1)
        for _ in 0..<9 { state = SRS.answer(state, name: "A", correct: true, now: t0) }
        XCTAssertEqual(state["A"]?.box, 5)
    }

    func testSessions() {
        let names = (0..<30).map { "S\($0)" }
        let t0 = Date(timeIntervalSince1970: 0)
        var state: LearnState = [:]
        for i in 0..<12 { state = SRS.answer(state, name: "S\(i)", correct: false, now: t0) } // 12 due
        for i in 12..<15 { state = SRS.answer(state, name: "S\(i)", correct: true, now: t0) } // 3 not due yet
        let session = SRS.buildSession(names: names, state: state, now: t0.addingTimeInterval(1))
        let indices = session.map { Int($0.dropFirst())! }
        XCTAssertEqual(session.count, 10)
        XCTAssertEqual(Set(session).count, 10)
        XCTAssertEqual(indices.filter { $0 < 12 }.count, 5)
        XCTAssertEqual(indices.filter { $0 >= 15 }.count, 5)
        XCTAssertEqual(SRS.buildSession(names: ["A", "B"], state: [:]).count, 2)
        let later = SRS.answer(SRS.answer([:], name: "A", correct: true, now: t0), name: "B", correct: true, now: t0)
        XCTAssertEqual(SRS.buildSession(names: ["A", "B"], state: later, now: t0.addingTimeInterval(1)).count, 2)
        XCTAssertEqual(SRS.stats(names: names, state: state).boxes, [15, 12, 3, 0, 0, 0])
    }

    func testTolerantNames() {
        let n = SRS.normalizeName
        XCTAssertEqual(n("Kölner Str."), n("kölner straße"))
        XCTAssertEqual(n("Kölner Strasse"), n("Kölner Straße"))
        XCTAssertEqual(n("Hauptstr."), n("Hauptstraße"))
        XCTAssertEqual(n("Karl Marx Allee"), n("Karl-Marx-Allee"))
        XCTAssertNotEqual(n("Ahornweg"), n("Ahornstraße"))
    }

    func testLinks() {
        let link = AreaLink("https://mathias4github.github.io/learn-street-name/#area=r3342139!r417461&n=Wei%C3%9Fkirchen%20%2B%20Oberursel&l=3")
        XCTAssertEqual(link, AreaLink(def: "r3342139!r417461", name: "Weißkirchen + Oberursel", level: 3))
        XCTAssertEqual(AreaLink("strassenlernen://open?area=r42&n=Test")?.def, "r42")
        XCTAssertNil(AreaLink("https://example.org/#area=oops"))
        XCTAssertNil(AreaLink("kein link"))
        XCTAssertEqual(AreaLink(link!.webURL!.absoluteString), link)
    }

    @MainActor
    func testStoreRoundTrip() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let street = Street(name: "Ahornweg", lines: [[Coord(50, 7), Coord(50.001, 7)]],
                            bbox: BBox(south: 50, west: 7, north: 50.001, east: 7), cls: 4, outer: false)
        let store = Store(directory: dir)
        store.save(Area(def: "r1", name: "Test", streets: [street], numbers: ["Ahornweg": [House(label: "1", coord: Coord(50, 7))]],
                        fetchedAt: Date(), level: 3, scope: .core))
        store.setProgress(SRS.answer([:], name: "Ahornweg", correct: true), for: "r1")

        let again = Store(directory: dir)
        XCTAssertEqual(again.areas.count, 1)
        XCTAssertEqual(again.area("r1")?.streets, [street])
        XCTAssertEqual(again.area("r1")?.level, 3)
        XCTAssertEqual(again.area("r1")?.scope, .core)
        XCTAssertEqual(again.progress(for: "r1")["Ahornweg"]?.box, 2)
        again.delete("r1")
        XCTAssertTrue(Store(directory: dir).areas.isEmpty)
    }
}

final class CardTests: XCTestCase {
    private func area() -> Area {
        // Three parallel east-west streets, 110 m apart; street A has 24 houses, even ones to the north.
        let streets = ["A", "B", "C"].enumerated().map { i, name -> Street in
            let line = [Coord(50 + Double(i) * 0.001, 7), Coord(50 + Double(i) * 0.001, 7.002)]
            return Street(name: name, lines: [line], bbox: Geo.bbox(of: [line]), cls: 4, outer: false)
        }
        let houses = (0..<24).map { i in
            House(label: "\(i + 1)", coord: Coord(50 + (i % 2 == 1 ? 0.0001 : -0.0001), 7 + Double(i) * 0.00008))
        }
        return Area(def: "r1", name: "Test", streets: streets, numbers: ["A": houses], fetchedAt: Date())
    }

    func testLabelsAndBadges() {
        let area = area()
        let geometry = MapGeometry(streets: area.streets)
        let plain = CardLayout.cards(geometry: geometry, numbers: area.numbers, withLabels: false, withNumbers: false)
        XCTAssertEqual(plain.count, 3)
        XCTAssertTrue(plain.allSatisfy { $0.labels.isEmpty && $0.badges.isEmpty })

        let cards = CardLayout.cards(geometry: geometry, numbers: area.numbers, withLabels: true, withNumbers: true)
        // A card names its neighbours but never the street it asks for.
        XCTAssertTrue(cards[0].labels.contains { $0.text == "B" })
        XCTAssertFalse(cards[0].labels.contains { $0.text == "A" })
        // House numbers: only first and last of each side, on the side where the houses stand.
        XCTAssertEqual(cards[0].badges.map(\.number).sorted(), [1, 2, 23, 24])
        let evenY = cards[0].badges.filter { !$0.odd }.map(\.center.y)
        let oddY = cards[0].badges.filter { $0.odd }.map(\.center.y)
        XCTAssertLessThan(evenY.max()!, oddY.min()!) // even houses lie north, so above
        XCTAssertTrue(cards[0].frame.hasKey)
        XCTAssertTrue(cards[1].badges.isEmpty)
        XCTAssertFalse(cards[1].frame.hasKey)
    }

    func testBranchingStreetShowsNumbersAtEveryEnd() {
        let p = { (x: CGFloat, y: CGFloat) in CGPoint(x: x, y: y) }
        let runs = CardLayout.chain([[p(0, 0), p(100, 0)], [p(100, 0), p(200, 0)], [p(100, 0), p(100, 150)]])
        XCTAssertEqual(CardLayout.streetEnds(runs).count, 3)
        let frame = CardLayout.Frame(center: p(100, 60), halfW: 220, halfH: 155)
        let houses: [(label: String, point: CGPoint)] = [
            ("1", p(5, 12)), ("3", p(60, 12)), ("5", p(195, 12)), ("7", p(112, 145)),
            ("2", p(5, -12)), ("4", p(195, -12)),
        ]
        let numbers = CardLayout.badges(houses: houses, runs: runs, frame: frame).badges.map(\.number).sorted()
        XCTAssertEqual(numbers, [1, 2, 4, 5, 7])
    }

    @MainActor
    func testPDF() throws {
        let area = DemoData.area()
        let duplex = CardRenderer.pdf(area: area, layout: .duplex, withLabels: true, withNumbers: true)
        let fold = CardRenderer.pdf(area: area, layout: .fold, withLabels: true, withNumbers: true)
        let count = area.activeStreets.count
        let document = try XCTUnwrap(PDFDocument(data: duplex))
        XCTAssertEqual(document.pageCount, Int(ceil(Double(count) / 8)) * 2)
        XCTAssertEqual(PDFDocument(data: fold)?.pageCount, Int(ceil(Double(count) / 4)))
        XCTAssertTrue(document.string?.contains("Hauptstraße") ?? false)

        // Keep a picture of the first two pages for review.
        let dir = URL(fileURLWithPath: "/tmp/lsn-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for index in 0..<2 {
            let image = document.page(at: index)?.thumbnail(of: CGSize(width: 1240, height: 1754), for: .mediaBox)
            try? image?.pngData()?.write(to: dir.appendingPathComponent("pdf-page\(index + 1).png"))
        }
    }
}

final class ChallengeTests: XCTestCase {
    func testJoinCodes() {
        XCTAssertEqual(Challenge.code(in: Challenge.joinLink("4821")), "4821")
        XCTAssertEqual(Challenge.code(in: " 0042\n"), "0042")
        XCTAssertNil(Challenge.code(in: "https://example.org/#join=12345"))
        XCTAssertNil(Challenge.code(in: "hallo"))
        XCTAssertNotNil(QRCodeView.image(Challenge.joinLink("4821")))
    }

    func testPreparedFileName() {
        // Must match preparedFile() in the web app's js/osm.js.
        XCTAssertEqual(OSM.preparedFile("r3342139!r417461"), "6f941ad0a91fd73c.json")
    }

    func testPointsAndRanking() {
        XCTAssertEqual(Challenge.points(correct: false, seconds: 0), 0)
        XCTAssertEqual(Challenge.points(correct: true, seconds: 0), 1000)
        XCTAssertEqual(Challenge.points(correct: true, seconds: 10), 750)
        XCTAssertEqual(Challenge.points(correct: true, seconds: 60), 500)
        let ranks = Challenge.ranking([
            .init(id: "a", nick: "Ann", score: 700), .init(id: "b", nick: "Bo", score: 900), .init(id: "c", nick: "Cy", score: 700),
        ])
        XCTAssertEqual(ranks.map(\.nick), ["Bo", "Ann", "Cy"])
        XCTAssertEqual(ranks.map(\.rank), [1, 2, 2])
    }

    func testRaceRanking() {
        XCTAssertEqual(Challenge.clock(83400), "1:23,4")
        let ranks = Challenge.ranking([
            .init(id: "a", nick: "Ann", score: 0, done: 10, ms: 90000), .init(id: "b", nick: "Bo", score: 0, done: 7),
            .init(id: "c", nick: "Cy", score: 0, done: 10, ms: 61000), .init(id: "d", nick: "Di", score: 0, done: 9),
        ], race: true, total: 10)
        XCTAssertEqual(ranks.map(\.nick), ["Cy", "Ann", "Di", "Bo"])
        XCTAssertEqual(ranks.map(\.text), ["1:01,0", "1:30,0", "9/10", "7/10"])
        let questions: [[String: Any]] = [["kind": "find", "name": "A"], ["kind": "name", "name": "B", "options": ["A", "B"]]]
        let q: [String: Any] = ["phase": "race", "total": 2, "list": questions]
        let player: [String: Any] = ["nick": "Ann", "done": 1]
        let json: [String: Any] = ["meta": ["def": "r1"], "q": q, "players": ["x": player]]
        let room = Challenge.Room(json)
        XCTAssertEqual(room?.isRace, true)
        XCTAssertEqual(room?.race.map(\.name), ["A", "B"])
        XCTAssertEqual(room?.players.first?.text, "1/2")
    }

    func testQuestions() {
        let area = DemoData.area()
        let questions = Challenge.buildQuestions(pool: area.pool, all: area.activeStreets, count: 6)
        XCTAssertEqual(questions.count, 6)
        XCTAssertEqual(Set(questions.map(\.name)).count, 6)
        for q in questions where q.kind == "name" {
            XCTAssertEqual(Set(q.options).count, 4)
            XCTAssertTrue(q.options.contains(q.name))
        }
    }

    func testLiveUpdatesAndRoom() {
        var room = Live.apply(nil, type: "put", path: "/", data: ["meta": ["def": "r1", "name": "Test", "level": 3], "q": ["phase": "lobby"]])
        XCTAssertEqual(Challenge.Room(room)?.phase, "lobby")
        room = Live.apply(room, type: "patch", path: "/players/x", data: ["nick": "Ann", "score": 0])
        room = Live.apply(room, type: "patch", path: "/", data: ["q": ["phase": "ask", "i": 1, "total": 5, "kind": "name", "name": "A", "options": ["A", "B"]]])
        room = Live.apply(room, type: "put", path: "/players/x/score", data: 800)
        room = Live.apply(room, type: "patch", path: "/players/x", data: ["last": ["i": 1, "ok": true, "pts": 800]])
        let parsed = Challenge.Room(room)
        XCTAssertEqual(parsed?.step, "ask1")
        XCTAssertEqual(parsed?.level, 3)
        XCTAssertEqual(parsed?.question, Challenge.Question(kind: "name", name: "A", options: ["A", "B"]))
        XCTAssertEqual(parsed?.players.first?.score, 800)
        XCTAssertEqual(parsed?.players.first?.lastIndex, 1)
        XCTAssertEqual(parsed?.players.first?.lastCorrect, true)
        room = Live.apply(room, type: "put", path: "/players/x", data: NSNull())
        XCTAssertEqual(Challenge.Room(room)?.players.count, 0)
        XCTAssertNil(Challenge.Room(Live.apply(room, type: "put", path: "/", data: NSNull())))
    }
}
