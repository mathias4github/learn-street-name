import CryptoKit
import Foundation

/// A search result from Nominatim. `def` is set if the place has a usable boundary.
struct Place: Identifiable, Hashable {
    var label: String
    var name: String
    var def: String?
    var center: Coord
    var bbox: BBox
    /// Outer rings of the boundary, for drawing.
    var outline: [[Coord]]

    var id: String { label + (def ?? "") }
}

struct OSMError: LocalizedError {
    enum Kind { case empty, unreachable }
    var kind: Kind
    var details: [String] = []

    var errorDescription: String? {
        switch kind {
        case .empty:
            return "In diesem Gebiet wurden keine benannten Straßen gefunden."
        case .unreachable:
            return "Laden fehlgeschlagen. Die Kartenserver sind gerade nicht erreichbar oder überlastet – bitte in ein paar Minuten noch einmal versuchen."
        }
    }
}

/// OpenStreetMap access: place search (Nominatim) and street download (Overpass).
enum OSM {
    static let overpassServers = [
        "https://overpass-api.de/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    ]
    static let nominatim = "https://nominatim.openstreetmap.org/search"

    /// Named roads open to vehicles, plus pedestrian zones. Footpaths, tracks etc. are left out.
    static let highwayClasses = [
        "trunk", "primary", "secondary", "tertiary", "unclassified",
        "residential", "living_street", "pedestrian", "service", "road",
    ]
    static let mainClasses = ["trunk", "primary", "secondary", "tertiary"]

    // MARK: Area definitions

    static func polygonDef(_ points: [Coord]) -> String { "p" + Geo.encodePolyline(points) }

    private static func matches(_ string: String, _ pattern: String) -> Bool {
        string.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isSimpleDef(_ def: String) -> Bool {
        if matches(def, "^[rw][0-9]+$") { return true }
        return def.hasPrefix("p") && def.count >= 5 && Geo.decodePolyline(String(def.dropFirst())).count >= 3
    }

    /// "core" or "core!outer": the outer part is a boundary of which only main roads are learned.
    static func isValidDef(_ def: String) -> Bool {
        let parts = def.components(separatedBy: "!")
        guard parts.count <= 2, isSimpleDef(parts[0]) else { return false }
        return parts.count == 1 || matches(parts[1], "^[rw][0-9]+$")
    }

    private static func areaId(_ def: String) -> Int {
        (def.hasPrefix("r") ? 3_600_000_000 : 2_400_000_000) + (Int(def.dropFirst()) ?? 0)
    }

    /// One request with three parts, separated by "out count" markers: streets of the core area,
    /// its house numbers, and (optionally) the main roads of the surrounding area.
    static func buildQuery(_ def: String) -> String {
        let parts = def.components(separatedBy: "!")
        let core = parts[0]
        func named(_ classes: [String]) -> String { "[highway~\"^(\(classes.joined(separator: "|")))$\"][name]" }
        let addr = "[\"addr:housenumber\"][\"addr:street\"]"
        var setup = ""
        var within = "(area.a)"
        if core.hasPrefix("p") {
            let poly = Geo.decodePolyline(String(core.dropFirst())).map { "\(fmt($0.lat)) \(fmt($0.lon))" }
            within = "(poly:\"\(poly.joined(separator: " "))\")"
        } else {
            setup = "area(\(areaId(core)))->.a;"
        }
        var query = "[out:json][timeout:90];\(setup)way\(within)\(named(highwayClasses));out geom;out count;"
        query += "nwr\(within)\(addr);out tags center;out count;"
        if parts.count == 2 {
            query += "area(\(areaId(parts[1])))->.b;way(area.b)\(named(mainClasses));out geom;"
        }
        return query
    }

    /// Shortest decimal form, e.g. 50.0 → "50", matching the web app's links and queries.
    private static func fmt(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    // MARK: Parsing

    private static func round5(_ v: Double) -> Double { (v * 1e5).rounded() / 1e5 }
    private static func classOf(_ highway: String) -> Int {
        ["trunk": 1, "primary": 1, "secondary": 2, "tertiary": 3][highway] ?? 4
    }

    static func parse(_ data: Data) throws -> (streets: [Street], numbers: [String: [House]]) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OSMError(kind: .unreachable)
        }
        let elements = root["elements"] as? [[String: Any]] ?? []
        struct Draft { var lines: [[Coord]] = []; var cls = 4; var outer = true }
        var drafts: [String: Draft] = [:]
        var numbers: [String: [House]] = [:]
        var seen = Set<Int64>()
        var part = 0 // 0 core streets, 1 house numbers, 2 main roads of the surrounding area

        for el in elements {
            let type = el["type"] as? String
            if type == "count" { part += 1; continue }
            let tags = el["tags"] as? [String: String] ?? [:]
            let geometry = el["geometry"] as? [[String: Any]]

            if type == "way", let geometry, let name = tags["name"], let highway = tags["highway"] {
                if let id = (el["id"] as? NSNumber)?.int64Value {
                    if seen.contains(id) { continue } // core ways show up again in the outer part
                    seen.insert(id)
                }
                let line = geometry.compactMap { g -> Coord? in
                    guard let lat = g["lat"] as? Double, let lon = g["lon"] as? Double else { return nil }
                    return Coord(round5(lat), round5(lon))
                }
                guard line.count >= 2 else { continue }
                var draft = drafts[name.trimmingCharacters(in: .whitespaces)] ?? Draft()
                draft.lines.append(line)
                draft.cls = min(draft.cls, classOf(highway))
                if part < 2 { draft.outer = false }
                drafts[name.trimmingCharacters(in: .whitespaces)] = draft
            } else if geometry == nil, let number = tags["addr:housenumber"], let street = tags["addr:street"] {
                let pos = el["center"] as? [String: Any] ?? el
                guard let lat = pos["lat"] as? Double, let lon = pos["lon"] as? Double else { continue }
                numbers[street.trimmingCharacters(in: .whitespaces), default: []]
                    .append(House(label: number.trimmingCharacters(in: .whitespaces), coord: Coord(round5(lat), round5(lon))))
            }
        }

        let streets = drafts.map { name, draft in
            Street(name: name, lines: draft.lines, bbox: Geo.bbox(of: draft.lines), cls: draft.cls, outer: draft.outer)
        }.sorted { $0.name.compare($1.name, locale: Locale(identifier: "de")) == .orderedAscending }
        // Only the house numbers of streets we teach are kept.
        let known = Set(streets.map(\.name))
        return (streets, numbers.filter { known.contains($0.key) })
    }

    // MARK: Network

    static var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.httpAdditionalHeaders = ["User-Agent": "StrassenLernen-iOS/0.1"]
        return URLSession(configuration: config)
    }()

    /// File name under data/ for an area prepared in advance (see tools/build-area.mjs).
    static func preparedFile(_ def: String) -> String {
        SHA256.hash(data: Data(def.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    /// Areas prepared in advance are served next to the web app, so the map servers are not needed.
    private static func fetchPrepared(def: String) async -> (streets: [Street], numbers: [String: [House]])? {
        guard let url = URL(string: AreaLink.webBase + "data/" + preparedFile(def)) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadRevalidatingCacheData
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let result = try? parse(data), !result.streets.isEmpty else { return nil }
        return result
    }

    static func fetchArea(def: String) async throws -> (streets: [Street], numbers: [String: [House]]) {
        if let prepared = await fetchPrepared(def: def) { return prepared }
        let query = buildQuery(def).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        var failures: [String] = []
        for server in overpassServers {
            guard let url = URL(string: server) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("data=\(query)".utf8)
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { throw Failure("HTTP \(status)") }
                guard data.first == UInt8(ascii: "{") else { throw Failure("keine gültige Antwort") }
                let result = try parse(data)
                if result.streets.isEmpty { throw OSMError(kind: .empty) }
                return result
            } catch let error as OSMError where error.kind == .empty {
                throw error
            } catch {
                let reason = (error as? Failure)?.message ?? (error as? URLError)?.localizedDescription ?? "Fehler"
                failures.append("\(url.host ?? server): \(reason)")
            }
        }
        throw OSMError(kind: .unreachable, details: failures)
    }

    private struct Failure: Error {
        var message: String
        init(_ message: String) { self.message = message }
    }

    /// Search places; results with a boundary (relation / closed way) can be used directly.
    static func searchPlaces(_ text: String) async throws -> [Place] {
        var components = URLComponents(string: nominatim)!
        components.queryItems = [
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "polygon_geojson", value: "1"),
            URLQueryItem(name: "polygon_threshold", value: "0.0003"),
            URLQueryItem(name: "accept-language", value: "de"),
            URLQueryItem(name: "q", value: text),
        ]
        let (data, _) = try await session.data(from: components.url!)
        return parsePlaces(data)
    }

    static func parsePlaces(_ data: Data) -> [Place] {
        let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return list.compactMap { r in
            guard let label = r["display_name"] as? String,
                  let lat = (r["lat"] as? String).flatMap(Double.init),
                  let lon = (r["lon"] as? String).flatMap(Double.init),
                  let box = (r["boundingbox"] as? [String])?.compactMap(Double.init), box.count == 4
            else { return nil }
            let geo = r["geojson"] as? [String: Any]
            let geoType = geo?["type"] as? String ?? ""
            let osmType = r["osm_type"] as? String ?? ""
            let hasBoundary = (osmType == "relation" || osmType == "way") && geoType.hasSuffix("Polygon")
            var outline: [[Coord]] = []
            if hasBoundary, let coords = geo?["coordinates"] as? [Any] {
                let polygons: [Any] = geoType == "Polygon" ? [coords] : coords
                for polygon in polygons {
                    if let ring = (polygon as? [Any])?.first as? [[Double]] {
                        outline.append(ring.filter { $0.count >= 2 }.map { Coord($0[1], $0[0]) })
                    }
                }
            }
            let id = (r["osm_id"] as? NSNumber)?.int64Value ?? 0
            let name = (r["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? label.components(separatedBy: ",").first ?? label
            return Place(label: label, name: name,
                         def: hasBoundary ? "\(osmType.prefix(1))\(id)" : nil,
                         center: Coord(lat, lon),
                         bbox: BBox(south: box[0], west: box[2], north: box[1], east: box[3]),
                         outline: outline)
        }
    }
}
