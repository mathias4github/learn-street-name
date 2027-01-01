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
        var rank = 0
    }

    struct Question: Equatable {
        var kind: String // "find" or "name"
        var name: String
        var options: [String] = []

        var json: [String: Any] {
            kind == "name" ? ["kind": kind, "name": name, "options": options] : ["kind": kind, "name": name]
        }
    }

    struct Room {
        var def: String
        var name: String
        var level: Int
        var phase: String // lobby, ask, reveal, end
        var index: Int
        var total: Int
        var question: Question?
        var players: [Player] // ranked, best first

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
            if let kind = q["kind"] as? String, let asked = q["name"] as? String {
                // Lists come back as arrays, or as objects with numeric keys if they had gaps.
                var options = q["options"] as? [String] ?? []
                if options.isEmpty, let keyed = q["options"] as? [String: Any] {
                    options = keyed.sorted { $0.key < $1.key }.compactMap { $0.value as? String }
                }
                question = Question(kind: kind, name: asked, options: options)
            }
            let list = (root["players"] as? [String: Any] ?? [:]).compactMap { id, value -> Player? in
                guard let player = value as? [String: Any], let nick = player["nick"] as? String else { return nil }
                let last = player["last"] as? [String: Any]
                return Player(id: id, nick: nick, score: player["score"] as? Int ?? 0,
                              lastIndex: last?["i"] as? Int, lastCorrect: last?["ok"] as? Bool ?? false)
            }
            players = Challenge.ranking(list)
        }
    }

    /// Players sorted by score, best first; equal scores share a rank.
    static func ranking(_ players: [Player]) -> [Player] {
        var list = players.sorted { $0.score != $1.score ? $0.score > $1.score : $0.nick < $1.nick }
        for i in list.indices {
            list[i].rank = i > 0 && list[i - 1].score == list[i].score ? list[i - 1].rank : i + 1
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
