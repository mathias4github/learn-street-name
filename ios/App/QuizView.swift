import SwiftUI

@MainActor
struct QuizView: View {
    @StateObject private var model: QuizModel
    @StateObject private var camera = MapCamera()
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @FocusState private var typing: Bool
    private let geometry: MapGeometry

    init(area: Area, mode: QuizMode, store: Store) {
        _model = StateObject(wrappedValue: QuizModel(area: area, mode: mode, store: store))
        geometry = MapGeometry(streets: area.activeStreets)
    }

    var body: some View {
        VStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera, highlights: highlights) { street in
                if case .asking(let question) = model.phase, question.kind == .find, let street {
                    model.answer(street.name)
                }
            }
            Divider()
            panel
                .padding(12)
                .frame(maxWidth: 640)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.phase != .finished { Text("\(model.asked)/\(model.total)").monospacedDigit() }
            }
        }
        .onAppear { frame(model.phase) }
        .onChange(of: model.phase) { _, phase in frame(phase) }
    }

    private var title: String {
        switch model.phase {
        case .asking(let q), .answered(let q, _, _):
            return q.kind == .find ? "Wo ist: \(q.name)?" : "Wie heißt diese Straße?"
        case .finished:
            return "Runde geschafft"
        }
    }

    private var highlights: [String: MapStyle] {
        switch model.phase {
        case .asking(let q):
            return q.kind == .name ? [q.name: MapStyle(color: .ask, width: 7)] : [:]
        case .answered(let q, let correct, let picked):
            var styles = [q.name: MapStyle(color: correct || q.kind == .find ? .right : .wrong, width: 7)]
            if q.kind == .find, let picked { styles[picked] = MapStyle(color: .wrong, width: 7) }
            return styles
        case .finished:
            return [:]
        }
    }

    /// Moves the map to what the current step is about.
    private func frame(_ phase: QuizModel.Phase) {
        switch phase {
        case .asking(let q):
            typed = ""
            if q.kind == .find {
                // Do not give the answer away: show the core for core streets, otherwise everything.
                let core = model.area.coreStreets
                let outer = model.street(q.name)?.outer ?? false
                camera.fit(outer || core.isEmpty ? geometry.bounds : geometry.rect(of: core.map(\.name)))
            } else {
                camera.fit(geometry.rect(of: [q.name]).insetBy(dx: -120, dy: -120), padding: 40, maxScale: 2)
            }
        case .answered(let q, let correct, let picked):
            if q.kind == .find, !correct {
                camera.fit(geometry.rect(of: [q.name, picked ?? q.name]).insetBy(dx: -80, dy: -80), padding: 40, maxScale: 2)
            }
        case .finished:
            camera.fit(geometry.rect(of: model.pool.map(\.name)))
        }
    }

    @ViewBuilder private var panel: some View {
        switch model.phase {
        case .asking(let q) where q.kind == .find:
            Text("Tippe die Straße in der Karte an.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .asking(let q):
            if store.typing {
                HStack {
                    TextField("Straßenname", text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .onSubmit { model.answer(typed) }
                        .accessibilityIdentifier("guess")
                    Button("OK") { model.answer(typed) }.buttonStyle(.borderedProminent)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(q.options, id: \.self) { option in
                        Button { model.answer(option) } label: {
                            Text(option).frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("option")
                    }
                }
            }
        case .answered(let q, let correct, let picked):
            VStack(alignment: .leading, spacing: 10) {
                feedback(q, correct: correct, picked: picked)
                    .foregroundStyle(correct ? Color.right : Color.wrong)
                    .accessibilityIdentifier("feedback")
                HStack {
                    if let street = model.street(q.name) {
                        Link("Street View", destination: StreetView.url(street.midpoint))
                            .buttonStyle(.bordered)
                    }
                    Button { model.next() } label: { Text("Weiter").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("next")
                }
            }
        case .finished:
            VStack(alignment: .leading, spacing: 10) {
                Text("\(model.rightFirst) von \(model.total) auf Anhieb richtig · \(model.stats.learned) von \(model.stats.total) Straßen gelernt")
                    .accessibilityIdentifier("summary")
                Button { dismiss() } label: { Text("Fertig").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func feedback(_ q: QuizModel.Question, correct: Bool, picked: String?) -> Text {
        if q.kind == .find {
            if correct { return Text("Richtig!") }
            guard let picked else { return Text("Die gesuchte Straße ist grün markiert.") }
            return Text("Das war ") + Text(picked).bold() + Text(". Die gesuchte Straße ist grün markiert.")
        }
        return Text(correct ? "Richtig: " : "Richtig wäre: ") + Text(q.name).bold()
    }
}

/// Browse the map: tap a street to see its name, coloured by learning progress.
@MainActor
struct ExploreView: View {
    let area: Area
    @EnvironmentObject private var store: Store
    @StateObject private var camera = MapCamera()
    @State private var selected: Street?
    private let geometry: MapGeometry

    init(area: Area) {
        self.area = area
        geometry = MapGeometry(streets: area.activeStreets)
    }

    var body: some View {
        let progress = store.progress(for: area.def)
        let colors = Dictionary(area.activeStreets.map { ($0.name, Color.box(progress[$0.name]?.box ?? 0)) },
                                uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera,
                      highlights: selected.map { [$0.name: MapStyle(color: .brand, width: 7)] } ?? [:],
                      baseColors: colors) { street in selected = street }
            Divider()
            Group {
                if let selected {
                    HStack {
                        Text(selected.name).font(.headline).accessibilityIdentifier("selected")
                        Spacer()
                        Link("Street View", destination: StreetView.url(selected.midpoint)).buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 12) {
                        legend("neu", 0)
                        legend("unsicher", 1)
                        legend("in Arbeit", 2)
                        legend("gelernt", 4)
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: 640, minHeight: 56)
        }
        .navigationTitle("Tippe eine Straße an")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { camera.fit(geometry.bounds) }
    }

    private func legend(_ text: String, _ box: Int) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(Color.box(box)).frame(width: 18, height: 5)
            Text(text)
        }
    }
}
