import Foundation

/// Learning state of one street. Box 0 = never asked, 1…5 = stages with growing pauses.
struct Card: Codable, Equatable {
    var box = 0
    var due = Date(timeIntervalSince1970: 0)
    var right = 0
    var wrong = 0
}

typealias LearnState = [String: Card]

struct SRSStats: Equatable {
    var boxes: [Int]
    var total: Int
    var learned: Int { boxes[4] + boxes[5] }
}

/// Spaced repetition with Leitner boxes.
enum SRS {
    static let day: TimeInterval = 86_400
    static let intervals: [TimeInterval] = [0, 0, 1 * day, 3 * day, 7 * day, 21 * day]
    static let maxBox = 5
    static let sessionSize = 10
    static let newPerSession = 5

    static func answer(_ state: LearnState, name: String, correct: Bool, now: Date = Date()) -> LearnState {
        var state = state
        var card = state[name] ?? Card()
        if correct {
            card.box = card.box == 0 ? 2 : min(maxBox, card.box + 1)
            card.right += 1
        } else {
            card.box = 1
            card.wrong += 1
        }
        card.due = now.addingTimeInterval(intervals[card.box])
        state[name] = card
        return state
    }

    /// Streets for one round: due repetitions first (weakest first), then a few new streets,
    /// then – so that learning is always possible – whatever is weakest overall.
    static func buildSession<G: RandomNumberGenerator>(
        names: [String], state: LearnState, now: Date = Date(), using rng: inout G
    ) -> [String] {
        let shuffled = names.shuffled(using: &rng)
        func card(_ name: String) -> Card { state[name] ?? Card() }
        let due = shuffled.filter { card($0).box > 0 && card($0).due <= now }
            .stableSorted { card($0).box < card($1).box }
        let fresh = shuffled.filter { card($0).box == 0 }
        let later = shuffled.filter { card($0).box > 0 && card($0).due > now }
            .stableSorted { card($0).box < card($1).box }

        var picked = Array(due.prefix(sessionSize - min(newPerSession, fresh.count)))
        for group in [fresh, due, later] {
            for name in group where picked.count < sessionSize && !picked.contains(name) {
                picked.append(name)
            }
        }
        return picked.shuffled(using: &rng)
    }

    static func buildSession(names: [String], state: LearnState, now: Date = Date()) -> [String] {
        var rng = SystemRandomNumberGenerator()
        return buildSession(names: names, state: state, now: now, using: &rng)
    }

    static func stats(names: [String], state: LearnState) -> SRSStats {
        var boxes = Array(repeating: 0, count: maxBox + 1)
        for name in names { boxes[(state[name] ?? Card()).box] += 1 }
        return SRSStats(boxes: boxes, total: names.count)
    }

    /// Tolerant comparison for typed answers: case, ß/ss, "Str."/"Straße", spaces and hyphens.
    static func normalizeName(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "strasse|str\\.", with: "str", options: .regularExpression)
            .replacingOccurrences(of: "[\\s.\\-–']", with: "", options: .regularExpression)
    }
}

extension Array {
    /// Sort that keeps the existing order of equal elements.
    func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated().sorted { a, b in
            if areInIncreasingOrder(a.element, b.element) { return true }
            if areInIncreasingOrder(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }
}
