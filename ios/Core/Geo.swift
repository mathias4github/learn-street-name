import CoreGraphics
import Foundation

/// A geographic position. Stored as a two-element array `[lat, lon]` to keep saved areas small.
struct Coord: Codable, Hashable {
    var lat: Double
    var lon: Double

    init(_ lat: Double, _ lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        lat = try container.decode(Double.self)
        lon = try container.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(lat)
        try container.encode(lon)
    }
}

struct BBox: Codable, Hashable {
    var south: Double
    var west: Double
    var north: Double
    var east: Double

    var center: Coord { Coord((south + north) / 2, (west + east) / 2) }

    func union(_ other: BBox) -> BBox {
        BBox(south: min(south, other.south), west: min(west, other.west),
             north: max(north, other.north), east: max(east, other.east))
    }
}

/// Local equirectangular projection to metres; y grows southwards (screen-friendly).
struct Projector {
    let lat0: Double
    let lon0: Double
    private let k: Double

    init(center: Coord) {
        lat0 = center.lat
        lon0 = center.lon
        k = cos(center.lat * .pi / 180)
    }

    func callAsFunction(_ c: Coord) -> CGPoint {
        CGPoint(x: (c.lon - lon0) * .pi / 180 * Geo.earthRadius * k,
                y: -(c.lat - lat0) * .pi / 180 * Geo.earthRadius)
    }

    func inverse(_ p: CGPoint) -> Coord {
        Coord(lat0 - Double(p.y) / Geo.earthRadius * 180 / .pi,
              lon0 + Double(p.x) / (Geo.earthRadius * k) * 180 / .pi)
    }
}

enum Geo {
    static let earthRadius = 6_371_000.0

    static func bbox(of lines: [[Coord]]) -> BBox {
        var box = BBox(south: 90, west: 180, north: -90, east: -180)
        for line in lines {
            for c in line {
                box.south = min(box.south, c.lat)
                box.north = max(box.north, c.lat)
                box.west = min(box.west, c.lon)
                box.east = max(box.east, c.lon)
            }
        }
        return box
    }

    static func distMeters(_ a: Coord, _ b: Coord) -> Double {
        let proj = Projector(center: Coord((a.lat + b.lat) / 2, a.lon))
        let p = proj(a)
        let q = proj(b)
        return Double(hypot(q.x - p.x, q.y - p.y))
    }

    /// Distance from point `p` to segment `a`–`b`, all in the same planar units.
    static func distToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        var t = len2 > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2 : 0
        t = max(0, min(1, t))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func distToLines(_ p: CGPoint, _ lines: [[CGPoint]]) -> CGFloat {
        var best = CGFloat.infinity
        for line in lines {
            if line.count == 1 { best = min(best, hypot(p.x - line[0].x, p.y - line[0].y)) }
            for i in line.indices.dropFirst() {
                best = min(best, distToSegment(p, line[i - 1], line[i]))
            }
        }
        return best
    }

    // Google polyline encoding (precision 5) – keeps hand-drawn areas short in share links.
    static func encodePolyline(_ points: [Coord]) -> String {
        var bytes: [UInt8] = []
        func encode(_ value: Int) {
            var v = value < 0 ? ~(value << 1) : value << 1
            while v >= 0x20 {
                bytes.append(UInt8((0x20 | (v & 0x1f)) + 63))
                v >>= 5
            }
            bytes.append(UInt8(v + 63))
        }
        var prevLat = 0
        var prevLon = 0
        for p in points {
            let lat = Int((p.lat * 1e5).rounded())
            let lon = Int((p.lon * 1e5).rounded())
            encode(lat - prevLat)
            encode(lon - prevLon)
            prevLat = lat
            prevLon = lon
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func decodePolyline(_ string: String) -> [Coord] {
        let bytes = Array(string.utf8)
        var index = 0
        func decode() -> Int {
            var result = 0
            var shift = 0
            while index < bytes.count {
                let b = Int(bytes[index]) - 63
                index += 1
                result |= (b & 0x1f) << shift
                shift += 5
                if b < 0x20 { break }
            }
            return (result & 1) != 0 ? ~(result >> 1) : result >> 1
        }
        var points: [Coord] = []
        var lat = 0
        var lon = 0
        while index < bytes.count {
            lat += decode()
            lon += decode()
            points.append(Coord(Double(lat) / 1e5, Double(lon) / 1e5))
        }
        return points
    }
}
