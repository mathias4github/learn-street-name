import Foundation

/// A small made-up area for automated UI tests and screenshots (no network needed).
enum DemoData {
    static func area() -> Area {
        let names = ["Ahornweg", "Birkenstraße", "Kölner Straße", "Dorfplatz", "Eichenallee", "Fliederweg",
                     "Gartenstraße", "Hauptstraße", "Im Winkel", "Jahnstraße", "Kirchgasse", "Lindenstraße"]
        var streets: [Street] = []
        var numbers: [String: [House]] = [:]
        for (i, name) in names.enumerated() {
            let horizontal = i % 2 == 0
            let k = Double(i / 2)
            var line: [Coord] = []
            for t in 0...4 {
                let t = Double(t)
                let lat = 50.0 + (horizontal ? k * 0.0012 : t * 0.0015) + sin(t + Double(i)) * 0.00012
                let lon = 7.0 + (horizontal ? t * 0.0025 : k * 0.0019 + 0.0008)
                line.append(Coord(lat, lon))
            }
            streets.append(Street(name: name, lines: [line], bbox: Geo.bbox(of: [line]), cls: name == "Hauptstraße" ? 2 : 4, outer: false))
            numbers[name] = (1...12).map { n in
                let t = Double(n - 1) / 11
                let a = line.first!, b = line.last!
                let side = n % 2 == 0 ? 0.00012 : -0.00012
                return House(label: "\(n)", coord: Coord(a.lat + (b.lat - a.lat) * t + (horizontal ? side : 0),
                                                         a.lon + (b.lon - a.lon) * t + (horizontal ? 0 : side)))
            }
        }
        let ring = [Coord(49.998, 6.996), Coord(50.009, 6.997), Coord(50.0095, 7.013), Coord(50.004, 7.016)]
        streets.append(Street(name: "Nordring", lines: [ring], bbox: Geo.bbox(of: [ring]), cls: 2, outer: true))
        let bypass = [Coord(49.997, 7.0), Coord(49.9965, 7.008), Coord(49.998, 7.016)]
        streets.append(Street(name: "Südumgehung", lines: [bypass], bbox: Geo.bbox(of: [bypass]), cls: 3, outer: true))
        return Area(def: "r1!r2", name: "Musterviertel", streets: streets, numbers: numbers, fetchedAt: Date(), level: 2)
    }
}
