import Foundation

/// The device that runs a challenge: creates the room, sends the questions and decides when to reveal.
@MainActor
final class HostModel: ObservableObject {
    let area: Area
    let code = String(Int.random(in: 1000...9999))
    let questions: [Challenge.Question]
    @Published private(set) var room: Challenge.Room?
    @Published private(set) var failed = false
    @Published private(set) var deadline: Date?

    private var step = ""
    private var revealed = -1
    private var listener: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var path: String { "rooms/\(code)" }

    init(area: Area) {
        self.area = area
        questions = Challenge.buildQuestions(pool: area.pool, all: area.activeStreets)
    }

    func open() {
        guard listener == nil else { return }
        let meta: [String: Any] = ["def": area.def, "name": area.name, "level": area.level,
                                   "created": Int(Date().timeIntervalSince1970 * 1000)]
        listener = Task {
            do {
                try await Live.send("PUT", path, ["meta": meta, "q": ["phase": "lobby"]])
            } catch {
                failed = true
                return
            }
            for await value in Live.listen(path) {
                handle(Challenge.Room(value))
            }
        }
    }

    private func handle(_ new: Challenge.Room?) {
        guard let new else { return }
        room = new
        if new.step != step {
            step = new.step
            timer?.cancel()
            deadline = nil
            if new.phase == "ask" {
                let index = new.index
                let limit = Challenge.timeLimit + 1
                deadline = Date().addingTimeInterval(limit)
                timer = Task {
                    try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                    if !Task.isCancelled { reveal(index) }
                }
            }
        }
        // Everyone has answered: no need to wait for the clock.
        if new.phase == "ask", !new.players.isEmpty, new.players.allSatisfy({ $0.lastIndex == new.index }) {
            reveal(new.index)
        }
    }

    private func ask(_ index: Int) {
        var q = questions[index].json
        q["i"] = index
        q["phase"] = "ask"
        q["total"] = questions.count
        Task { try? await Live.send("PATCH", path, ["q": q]) }
    }

    func begin() { ask(0) }

    func reveal(_ index: Int? = nil) {
        guard let room, room.phase == "ask", index == nil || index == room.index, revealed != room.index else { return }
        revealed = room.index
        Task { try? await Live.send("PATCH", "\(path)/q", ["phase": "reveal"]) }
    }

    func next() {
        guard let room else { return }
        if room.index + 1 >= questions.count {
            Task { try? await Live.send("PATCH", "\(path)/q", ["phase": "end"]) }
        } else {
            ask(room.index + 1)
        }
    }

    /// The room is only needed while the game runs.
    func close() {
        listener?.cancel()
        timer?.cancel()
        let path = path
        Task { try? await Live.send("DELETE", path) }
    }
}

/// A device that plays in someone else's room.
@MainActor
final class PlayerModel: ObservableObject {
    struct Given: Equatable {
        var index: Int
        var correct: Bool
        var points: Int
        var picked: String?
    }

    let code: String
    let nick: String
    let area: Area
    let id: String
    @Published private(set) var room: Challenge.Room?
    @Published private(set) var closed = false
    @Published private(set) var given: Given?
    private(set) var score = 0

    private var started = Date()
    private var step = ""
    private var listener: Task<Void, Never>?
    private var path: String { "rooms/\(code)" }

    init(code: String, nick: String, area: Area) {
        self.code = code
        self.nick = nick
        self.area = area
        // The same identity again after rejoining the same room.
        let key = "player.\(code)"
        if let known = UserDefaults.standard.string(forKey: key) {
            id = known
        } else {
            id = String(UUID().uuidString.prefix(8)).lowercased()
            UserDefaults.standard.set(id, forKey: key)
        }
    }

    var me: Challenge.Player? { room?.players.first { $0.id == id } }

    func open() {
        guard listener == nil else { return }
        listener = Task {
            for await value in Live.listen(path) {
                handle(Challenge.Room(value))
            }
        }
    }

    private func handle(_ new: Challenge.Room?) {
        guard let new else {
            if room != nil { closed = true }
            return
        }
        let first = room == nil
        room = new
        if first {
            score = me?.score ?? 0
            let entry: [String: Any] = ["nick": nick, "score": score]
            Task { try? await Live.send("PATCH", "\(path)/players/\(id)", entry) }
        }
        if new.step != step {
            step = new.step
            if new.phase == "ask" {
                started = Date()
                given = nil
            }
        }
    }

    /// `name` is the chosen option or the tapped street.
    func answer(_ name: String) {
        guard let room, room.phase == "ask", given == nil, let question = room.question else { return }
        let correct = name == question.name
        let points = Challenge.points(correct: correct, seconds: Date().timeIntervalSince(started))
        score += points
        given = Given(index: room.index, correct: correct, points: points, picked: question.kind == "find" ? name : nil)
        let entry: [String: Any] = ["nick": nick, "score": score,
                                    "last": ["i": room.index, "ok": correct, "pts": points]]
        Task { try? await Live.send("PATCH", "\(path)/players/\(id)", entry) }
    }

    func close() { listener?.cancel() }
}
