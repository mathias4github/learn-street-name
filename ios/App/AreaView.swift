import SwiftUI

enum Route: Hashable {
    case area(String)
    case quiz(String, QuizMode)
    case explore(String)
    case cards(String)
    case setup
}

let levelNames = [
    1: "nur Bundes- und Schnellstraßen",
    2: "dazu Landesstraßen und Hauptachsen",
    3: "dazu Kreis- und Sammelstraßen",
]

@MainActor
struct AreaView: View {
    let def: String
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var status: String?
    @State private var loading = false
    @State private var confirmDelete = false

    var body: some View {
        if let area = store.area(def) {
            content(area)
        } else {
            Text("Gebiet nicht gefunden").foregroundStyle(.secondary)
        }
    }

    private func content(_ area: Area) -> some View {
        let names = area.activeStreets.map(\.name)
        let stats = SRS.stats(names: names, state: store.progress(for: def))
        let core = area.coreStreets.count
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(area.isCombined
                         ? "\(core) Straßen im Kerngebiet · \(stats.total - core) Hauptstraßen in der Umgebung"
                         : "\(stats.total) Straßen")
                    Text("\(stats.learned) sicher gelernt · \(stats.boxes[0]) noch neu").foregroundStyle(.secondary)
                    ProgressBar(stats: stats)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("stats")
            }
            Section("Lernen") {
                NavigationLink("Lernen (gemischt)", value: Route.quiz(def, .mix))
                NavigationLink("Straße auf der Karte finden", value: Route.quiz(def, .find))
                NavigationLink("Markierte Straße benennen", value: Route.quiz(def, .name))
                NavigationLink("Karte erkunden", value: Route.explore(def))
                Toggle("Namen eintippen statt auswählen", isOn: $store.typing)
            }
            if area.isCombined {
                Section("Umgebung") {
                    Picker("Hauptstraßen", selection: binding(area, \.level)) {
                        ForEach(1...3, id: \.self) { level in
                            Text("\(levelNames[level] ?? "") (\(area.outerCount(level: level)))").tag(level)
                        }
                    }
                    Picker("Abfragen", selection: binding(area, \.scope)) {
                        Text("Alles gemischt (\(stats.total))").tag(Scope.all)
                        Text("Nur Kerngebiet (\(core))").tag(Scope.core)
                        Text("Nur Hauptstraßen der Umgebung (\(stats.total - core))").tag(Scope.outer)
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Section {
                if let url = AreaLink(def: area.def, name: area.name, level: area.level).webURL {
                    ShareLink("Link zum Teilen", item: url, message: Text("Straßennamen lernen: \(area.name)"))
                }
                NavigationLink("Karteikarten drucken", value: Route.cards(def))
                Button(loading ? "Lädt …" : "Straßen neu laden") { reload(area) }.disabled(loading)
                Button("Gebiet löschen", role: .destructive) { confirmDelete = true }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let status { Text(status).foregroundStyle(Color.wrong) }
                    Text("Kartendaten © OpenStreetMap-Mitwirkende")
                }
            }
        }
        .navigationTitle(area.name)
        .confirmationDialog("„\(area.name)“ samt Lernstand von diesem Gerät löschen?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                store.delete(def)
                dismiss()
            }
        }
    }

    /// Level and scope are plain settings on the stored area: no new download, progress stays.
    private func binding<Value>(_ area: Area, _ keyPath: WritableKeyPath<Area, Value>) -> Binding<Value> {
        Binding(get: { area[keyPath: keyPath] }, set: { value in
            var changed = area
            changed[keyPath: keyPath] = value
            store.save(changed)
        })
    }

    private func reload(_ area: Area) {
        loading = true
        status = nil
        Task {
            do {
                try await store.download(def: area.def, name: area.name)
            } catch {
                status = describe(error)
            }
            loading = false
        }
    }
}

func describe(_ error: Error) -> String {
    guard let osm = error as? OSMError else { return error.localizedDescription }
    return ([osm.errorDescription ?? ""] + osm.details).joined(separator: "\n")
}
