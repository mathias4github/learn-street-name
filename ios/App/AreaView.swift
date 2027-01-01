import SwiftUI

enum Route: Hashable {
    case area(String)
    case quiz(String, QuizMode)
    case explore(String)
    case cards(String)
    case setup
    case host(String)
    case join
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
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        figure(stats.total, "Straßen")
                        figure(stats.learned, "gelernt")
                        figure(stats.boxes[0], "noch neu")
                    }
                    ProgressBar(stats: stats)
                    if area.isCombined {
                        Text("Kerngebiet: \(core) Straßen · Umgebung: \(stats.total - core) \(stats.total - core == 1 ? "Hauptstraße" : "Hauptstraßen")")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("stats")
            }
            Section("Lernen") {
                NavigationLink(value: Route.quiz(def, .mix)) {
                    Label("Lernen (gemischt)", systemImage: "graduationcap.fill").font(.body.weight(.semibold))
                }
                NavigationLink(value: Route.quiz(def, .find)) { Label("Straße auf der Karte finden", systemImage: "mappin.and.ellipse") }
                NavigationLink(value: Route.quiz(def, .name)) { Label("Markierte Straße benennen", systemImage: "character.cursor.ibeam") }
                NavigationLink(value: Route.explore(def)) { Label("Karte erkunden", systemImage: "map") }
                if Live.enabled {
                    NavigationLink(value: Route.host(def)) { Label("Challenge starten (alle im Raum)", systemImage: "trophy") }
                        .accessibilityIdentifier("host")
                }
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
                NavigationLink(value: Route.cards(def)) { Label("Karteikarten drucken", systemImage: "printer") }
                Button { reload(area) } label: { Label(loading ? "Lädt …" : "Straßen neu laden", systemImage: "arrow.clockwise") }
                    .disabled(loading)
                Button(role: .destructive) { confirmDelete = true } label: { Label("Gebiet löschen", systemImage: "trash") }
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

    private func figure(_ value: Int, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(.title.weight(.bold)).monospacedDigit()
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
