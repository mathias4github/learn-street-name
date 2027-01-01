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
            ProgressView(value: Double(model.asked), total: Double(max(model.total, 1)))
                .tint(.brand)
            StreetMap(geometry: geometry, camera: camera, highlights: highlights) { street in
                if case .asking(let question) = model.phase, question.kind == .find, let street {
                    model.answer(street.name)
                }
            }
            .overlay(alignment: .top) { prompt }
            panel
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
        .navigationTitle(model.phase == .finished ? "Runde geschafft" : "Lernrunde")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.phase != .finished { Text("\(model.asked)/\(model.total)").monospacedDigit() }
            }
        }
        .onAppear { frame(model.phase) }
        .onChange(of: model.phase) { _, phase in frame(phase) }
    }

    /// The question, floating above the map.
    @ViewBuilder private var prompt: some View {
        switch model.phase {
        case .asking(let q), .answered(let q, _, _):
            VStack(spacing: 2) {
                Text(q.kind == .find ? "Wo ist" : "Wie heißt").font(.caption).foregroundStyle(.secondary)
                Text(q.kind == .find ? q.name : "diese Straße?").font(.title3.weight(.bold))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .padding(.top, 12)
            .padding(.horizontal, 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("prompt")
        case .finished:
            EmptyView()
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
            Label("Tippe die Straße in der Karte an.", systemImage: "hand.tap")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        case .asking(let q):
            if store.typing {
                HStack {
                    TextField("Straßenname", text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .onSubmit { model.answer(typed) }
                        .accessibilityIdentifier("guess")
                    Button("OK") { model.answer(typed) }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(q.options, id: \.self) { option in
                        Button(option) { model.answer(option) }
                        .buttonStyle(BigButtonStyle())
                        .accessibilityIdentifier("option")
                    }
                }
            }
        case .answered(let q, let correct, let picked):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                    feedback(q, correct: correct, picked: picked).accessibilityIdentifier("feedback")
                }
                .font(.body.weight(.medium))
                .foregroundStyle(correct ? Color.right : Color.wrong)
                HStack(spacing: 10) {
                    if let street = model.street(q.name) {
                        Link(destination: StreetView.url(street.midpoint)) {
                            Label("Street View", systemImage: "binoculars")
                        }
                        .buttonStyle(BigButtonStyle())
                        .frame(maxWidth: 170)
                    }
                    Button("Weiter") { model.next() }
                        .buttonStyle(BigButtonStyle(prominent: true))
                        .accessibilityIdentifier("next")
                }
            }
        case .finished:
            VStack(spacing: 12) {
                VStack(spacing: 4) {
                    Text("\(model.rightFirst) von \(model.total)").font(.largeTitle.weight(.bold)).monospacedDigit()
                    Text("auf Anhieb richtig · \(model.stats.learned) von \(model.stats.total) Straßen gelernt")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("summary")
                ProgressBar(stats: model.stats)
                Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle(prominent: true))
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
            Group {
                if let selected {
                    HStack {
                        Text(selected.name).font(.title3.weight(.bold)).accessibilityIdentifier("selected")
                        Spacer()
                        Link(destination: StreetView.url(selected.midpoint)) { Label("Street View", systemImage: "binoculars") }
                            .buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "hand.tap")
                        legend("neu", 0)
                        legend("unsicher", 1)
                        legend("in Arbeit", 2)
                        legend("gelernt", 4)
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: 640, minHeight: 60)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .navigationTitle("Karte erkunden")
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
