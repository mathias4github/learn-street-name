import Foundation

struct Street: Codable, Hashable, Identifiable {
    var name: String
    var lines: [[Coord]]
    var bbox: BBox
    /// Importance: 1 trunk/primary, 2 secondary, 3 tertiary, 4 everything else.
    var cls: Int
    /// True if the street lies only in the surrounding area, not in the core.
    var outer: Bool

    var id: String { name }
    var center: Coord { bbox.center }
    var isMainRoad: Bool { cls <= 3 }

    /// A point on the street itself (middle of its longest piece).
    var midpoint: Coord {
        let longest = lines.max { $0.count < $1.count } ?? []
        return longest.isEmpty ? center : longest[longest.count / 2]
    }
}

struct House: Codable, Hashable {
    var label: String
    var coord: Coord
}

/// Which streets are asked in a round of a combined area.
enum Scope: String, Codable, CaseIterable {
    case all, core, outer
}

struct Area: Codable, Identifiable {
    /// "r123", "w123", "p<polyline>", optionally followed by "!r456" for a surrounding boundary.
    var def: String
    var name: String
    var streets: [Street]
    var numbers: [String: [House]]
    var fetchedAt: Date
    /// Highest road class of the surroundings that is learned (1…3).
    var level: Int = 2
    var scope: Scope = .all

    var id: String { def }
    var isCombined: Bool { def.contains("!") }

    /// The streets learned right now: surrounding main roads filtered by `level`.
    var activeStreets: [Street] { streets.filter { !$0.outer || $0.cls <= level } }
    var coreStreets: [Street] { activeStreets.filter { !$0.outer } }

    /// Streets asked in a round, according to `scope`.
    var pool: [Street] {
        let active = activeStreets
        let chosen = active.filter { scope == .all || (scope == .outer) == $0.outer }
        return chosen.isEmpty ? active : chosen
    }

    func outerCount(level: Int) -> Int { streets.filter { $0.outer && $0.cls <= level }.count }
}

/// A shared area as carried by a link: definition, display name and level.
struct AreaLink: Equatable {
    var def: String
    var name: String?
    var level: Int?

    static let webBase = "https://mathias4github.github.io/learn-street-name/"

    /// Accepts the web app's links ("…#area=r1&n=Name&l=2") and the app's own scheme.
    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hash = trimmed.range(of: "#").map({ String(trimmed[$0.upperBound...]) })
                ?? trimmed.range(of: "?").map({ String(trimmed[$0.upperBound...]) }) else { return nil }
        var values: [String: String] = [:]
        for pair in hash.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { values[parts[0]] = parts[1].removingPercentEncoding ?? parts[1] }
        }
        guard let def = values["area"], OSM.isValidDef(def) else { return nil }
        self.def = def
        name = values["n"]
        level = values["l"].flatMap(Int.init)
    }

    init(def: String, name: String?, level: Int?) {
        self.def = def
        self.name = name
        self.level = level
    }

    var webURL: URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._!")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        var hash = "area=\(enc(def))"
        if let name { hash += "&n=\(enc(name))" }
        if let level, def.contains("!") { hash += "&l=\(level)" }
        return URL(string: AreaLink.webBase + "#" + hash)
    }
}
