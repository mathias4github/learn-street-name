import Foundation

/// Challenge mode: everyone in the room answers the same questions at the same time on their own
/// device. The data model matches the web app, so both can play in the same room.
enum Challenge {
    static let timeLimit = 20.0 // seconds per question
    static let questionCount = 10

    /// The link behind the QR code of a room. Phones without the app open the web app with it.
    static func joinLink(_ code: String) -> String { "\(AreaLink.webBase)#join=\(code)" }

    /// The room code in a scanned or pasted text: a join link or the bare four digits.
    static func code(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count == 4, trimmed.allSatisfy(\.isNumber) { return trimmed }
        guard let range = trimmed.range(of: #"join=\d{4}(?!\d)"#, options: .regularExpression) else { return nil }
        return String(trimmed[range].dropFirst(5))
    }

    /// 500 points for a correct answer plus up to 500 for speed; nothing for a wrong one.
    static func points(correct: Bool, seconds: Double) -> Int {
        correct ? 500 + Int((500 * max(0, 1 - seconds / timeLimit)).rounded()) : 0
    }

    struct Player: Identifiable, Equatable {
        var id: String
        var nick: String
        var score: Int
        var lastIndex: Int?
        var lastCorrect = false
        /// Race: streets answered correctly so far, and the time in milliseconds once all are done.
        var done = 0
        var ms = 0
        var rank = 0
        /// What the ranking shows for this player: points, or in a race the time or the progress.
        var text = ""
    }

    struct Question: Equatable {
        var kind: String // "find" or "name"
        var name: String
        var options: [String] = []

        var json: [String: Any] {
            kind == "name" ? ["kind": kind, "name": name, "options": options] : ["kind": kind, "name": name]
        }

        init(kind: String, name: String, options: [String] = []) {
            self.kind = kind
            self.name = name
            self.options = options
        }

        init?(json: Any?) {
            guard let q = json as? [String: Any], let kind = q["kind"] as? String, let name = q["name"] as? String else { return nil }
            self.init(kind: kind, name: name, options: Challenge.list(q["options"]).compactMap { $0 as? String })
        }
    }

    /// Lists come back as arrays, or as objects with numeric keys if they had gaps.
    static func list(_ json: Any?) -> [Any] {
        if let array = json as? [Any] { return array }
        guard let keyed = json as? [String: Any] else { return [] }
        return keyed.sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }.map(\.value)
    }

    /// Race times as m:ss,t
    static func clock(_ ms: Int) -> String {
        let tenths = Int((Double(ms) / 100).rounded())
        return "\(tenths / 600):" + String(format: "%02d", (tenths / 10) % 60) + ",\(tenths % 10)"
    }

    struct Room {
        var def: String
        var name: String
        var level: Int
        var phase: String // lobby, ask, reveal, race, end
        var index: Int
        var total: Int
        var question: Question?
        /// Race mode: all questions at once. Stays set after the race has ended.
        var race: [Question] = []
        var players: [Player] // ranked, best first

        var isRace: Bool { !race.isEmpty }

        /// Changes whenever the screen has to show something new.
        var step: String { phase == "ask" || phase == "reveal" ? "\(phase)\(index)" : phase }

        init?(_ json: Any?) {
            guard let root = json as? [String: Any], let meta = root["meta"] as? [String: Any],
                  let def = meta["def"] as? String, OSM.isValidDef(def) else { return nil }
            self.def = def
            name = meta["name"] as? String ?? "Gebiet"
            level = meta["level"] as? Int ?? 2
            let q = root["q"] as? [String: Any] ?? [:]
            phase = q["phase"] as? String ?? "lobby"
            index = q["i"] as? Int ?? 0
            total = q["total"] as? Int ?? 0
            question = Question(json: q)
            race = Challenge.list(q["list"]).compactMap { Question(json: $0) }
            let list = (root["players"] as? [String: Any] ?? [:]).compactMap { id, value -> Player? in
                guard let player = value as? [String: Any], let nick = player["nick"] as? String else { return nil }
                let last = player["last"] as? [String: Any]
                return Player(id: id, nick: nick, score: player["score"] as? Int ?? 0,
                              lastIndex: last?["i"] as? Int, lastCorrect: last?["ok"] as? Bool ?? false,
                              done: player["done"] as? Int ?? 0, ms: player["ms"] as? Int ?? 0)
            }
            players = Challenge.ranking(list, race: !race.isEmpty, total: total)
        }
    }

    /// Players in ranking order; equal results share a rank. In a race, those who have finished come
    /// first, fastest first, then the others by the number of streets they have got right.
    static func ranking(_ players: [Player], race: Bool = false, total: Int = 0) -> [Player] {
        func key(_ p: Player) -> Int { race ? (p.ms > 0 ? 1_000_000_000 - p.ms : p.done) : p.score }
        var list = players.sorted { key($0) != key($1) ? key($0) > key($1) : $0.nick < $1.nick }
        for i in list.indices {
            list[i].rank = i > 0 && key(list[i - 1]) == key(list[i]) ? list[i - 1].rank : i + 1
            list[i].text = race ? (list[i].ms > 0 ? clock(list[i].ms) : "\(list[i].done)/\(total)") : "\(list[i].score)"
        }
        return list
    }

    /// The questions of one game: streets in random order, each with its kind and answer options.
    static func buildQuestions(pool: [Street], all: [Street], count: Int = questionCount) -> [Question] {
        pool.shuffled().prefix(count).map { street in
            if Bool.random() { return Question(kind: "find", name: street.name) }
            // Wrong options come from the neighbourhood, so guessing by location does not help.
            let near = all.filter { $0.name != street.name }
                .sorted { Geo.distMeters($0.center, street.center) < Geo.distMeters($1.center, street.center) }
                .prefix(8)
            return Question(kind: "name", name: street.name,
                            options: ([street.name] + near.shuffled().prefix(3).map(\.name)).shuffled())
        }
    }
}
