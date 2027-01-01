import Foundation

enum QuizMode: String, Hashable {
    case mix, find, name
}

/// One learning round: which street is asked, how it was answered, and the updated progress.
@MainActor
final class QuizModel: ObservableObject {
    enum Kind { case find, name }

    struct Question: Equatable {
        var name: String
        var first: Bool
        var kind: Kind
        var options: [String]
    }

    enum Phase: Equatable {
        case asking(Question)
        /// `picked` is the street that was tapped or chosen, if it was a wrong one.
        case answered(Question, correct: Bool, picked: String?)
        case finished
    }

    @Published private(set) var phase: Phase = .finished
    @Published private(set) var asked = 0
    @Published private(set) var rightFirst = 0
    let total: Int
    let area: Area
    let pool: [Street]

    private let store: Store
    private let mode: QuizMode
    private var queue: [(name: String, first: Bool)]
    private var progress: LearnState
    private let byName: [String: Street]

    init(area: Area, mode: QuizMode, store: Store) {
        self.area = area
        self.mode = mode
        self.store = store
        pool = area.pool
        progress = store.progress(for: area.def)
        byName = Dictionary(area.activeStreets.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        queue = SRS.buildSession(names: pool.map(\.name), state: progress).map { ($0, true) }
        total = queue.count
        next()
    }

    func street(_ name: String) -> Street? { byName[name] }

    var stats: SRSStats { SRS.stats(names: pool.map(\.name), state: progress) }

    func next() {
        guard !queue.isEmpty else {
            phase = .finished
            return
        }
        let item = queue.removeFirst()
        if item.first { asked += 1 }
        let kind: Kind = mode == .mix ? (Bool.random() ? .find : .name) : (mode == .find ? .find : .name)
        phase = .asking(Question(name: item.name, first: item.first, kind: kind,
                                 options: kind == .name ? options(for: item.name) : []))
    }

    /// Wrong options come from the neighbourhood, so guessing by location does not help.
    private func options(for name: String) -> [String] {
        guard let target = byName[name] else { return [name] }
        let near = area.activeStreets.filter { $0.name != name }
            .sorted { Geo.distMeters($0.center, target.center) < Geo.distMeters($1.center, target.center) }
            .prefix(8)
        return ([name] + near.shuffled().prefix(3).map(\.name)).shuffled()
    }

    /// `given` is the tapped street (find) or the chosen or typed name (name).
    func answer(_ given: String) {
        guard case .asking(let question) = phase else { return }
        let correct = question.kind == .find
            ? given == question.name
            : SRS.normalizeName(given) == SRS.normalizeName(question.name)
        if question.first {
            progress = SRS.answer(progress, name: question.name, correct: correct)
            store.setProgress(progress, for: area.def)
            if correct { rightFirst += 1 }
        }
        // Missed streets come back a little later in the same round.
        if !correct { queue.insert((question.name, false), at: min(3, queue.count)) }
        let picked = !correct && byName[given] != nil ? given : nil
        phase = .answered(question, correct: correct, picked: picked)
    }
}
