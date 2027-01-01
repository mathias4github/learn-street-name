import MapKit
import SwiftUI

private extension Coord {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Create an area: search a district with a boundary or draw the boundary by hand, optionally add
/// a surrounding town of which only the main roads are learned.
@MainActor
struct SetupView: View {
    @EnvironmentObject private var store: Store
    @Binding var path: [Route]

    @State private var position = MapCameraPosition.region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 51.2, longitude: 10.4),
        span: MKCoordinateSpan(latitudeDelta: 9, longitudeDelta: 9)))
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var core: Place?
    @State private var drawing = false
    @State private var points: [Coord] = []
    @State private var outerQuery = ""
    @State private var outerResults: [Place] = []
    @State private var outer: Place?
    @State private var name = ""
    @State private var status = "Suche einen Ort oder zeichne die Grenze des Gebiets in die Karte."
    @State private var failed = false
    @State private var busy = false

    private var def: String? {
        let base = drawing ? (points.count >= 3 ? OSM.polygonDef(points) : nil) : core?.def
        guard let base else { return nil }
        return outer?.def.map { "\(base)!\($0)" } ?? base
    }

    var body: some View {
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $position) {
                    if let outer {
                        ForEach(Array(outer.outline.enumerated()), id: \.offset) { _, ring in
                            MapPolygon(coordinates: ring.map(\.location))
                                .foregroundStyle(Color.brand.opacity(0.05))
                                .stroke(Color.brand, lineWidth: 2)
                        }
                    }
                    if let core, !drawing {
                        ForEach(Array(core.outline.enumerated()), id: \.offset) { _, ring in
                            MapPolygon(coordinates: ring.map(\.location))
                                .foregroundStyle(Color.ask.opacity(0.1))
                                .stroke(Color.ask, lineWidth: 2)
                        }
                    }
                    if drawing {
                        if points.count >= 3 {
                            MapPolygon(coordinates: points.map(\.location))
                                .foregroundStyle(Color.ask.opacity(0.1))
                                .stroke(Color.ask, lineWidth: 2)
                        } else if points.count == 2 {
                            MapPolyline(coordinates: points.map(\.location)).stroke(Color.ask, lineWidth: 2)
                        }
                        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                            Annotation("", coordinate: point.location) {
                                Circle().fill(Color.ask).frame(width: 10, height: 10)
                            }
                        }
                    }
                }
                .onTapGesture(coordinateSpace: .local) { location in
                    guard drawing, let c = proxy.convert(location, from: .local) else { return }
                    points.append(Coord(c.latitude, c.longitude))
                    updateDrawStatus()
                }
            }
            .frame(minHeight: 220)
            .accessibilityIdentifier("setupmap")

            Form {
                Section {
                    searchField("Ortsteil suchen, z. B. Köln Ehrenfeld", text: $query) {
                        results = await search(query)
                    }
                    ForEach(results) { place in
                        Button { choose(place) } label: {
                            VStack(alignment: .leading) {
                                Text(place.label).font(.subheadline)
                                Text(place.def == nil ? "ohne Grenze – bitte selbst zeichnen" : "mit Grenze")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack {
                        Button(drawing ? "Zeichnung verwerfen" : "Grenze selbst zeichnen") { toggleDrawing() }
                            .accessibilityIdentifier("draw")
                        Spacer()
                        if drawing, !points.isEmpty {
                            Button("Punkt zurück") {
                                points.removeLast()
                                updateDrawStatus()
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    Text(status).font(.footnote).foregroundStyle(failed ? Color.wrong : Color.secondary)
                        .accessibilityIdentifier("status")
                }
                Section("Umgebung mit Hauptstraßen (optional)") {
                    if let outer {
                        HStack {
                            Text("Umgebung: \(outer.name)")
                            Spacer()
                            Button("entfernen") { self.outer = nil }.buttonStyle(.borderless)
                        }
                    } else {
                        searchField("Stadt suchen, z. B. Oberursel", text: $outerQuery) {
                            outerResults = await search(outerQuery).filter { $0.def != nil }
                        }
                        ForEach(outerResults) { place in
                            Button(place.label) {
                                outer = place
                                outerResults = []
                                show(place.bbox)
                            }
                            .font(.subheadline)
                        }
                    }
                }
                Section {
                    TextField("Name des Gebiets", text: $name)
                    Button(busy ? "Lädt …" : "Straßen laden") { load() }
                        .disabled(def == nil || busy)
                        .accessibilityIdentifier("load")
                }
            }
        }
        .navigationTitle("Neues Gebiet")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func searchField(_ prompt: String, text: Binding<String>, run: @escaping () async -> Void) -> some View {
        HStack {
            TextField(prompt, text: text)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await run() } }
            Button("Suchen") { Task { await run() } }
                .buttonStyle(.borderless)
                .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func search(_ text: String) async -> [Place] {
        failed = false
        do {
            let places = try await OSM.searchPlaces(text)
            if places.isEmpty { status = "Nichts gefunden." }
            return places
        } catch {
            failed = true
            status = "Suche fehlgeschlagen. Besteht eine Internetverbindung?"
            return []
        }
    }

    private func show(_ box: BBox) {
        position = .region(MKCoordinateRegion(
            center: box.center.location,
            span: MKCoordinateSpan(latitudeDelta: max((box.north - box.south) * 1.3, 0.005),
                                   longitudeDelta: max((box.east - box.west) * 1.3, 0.005))))
    }

    private func choose(_ place: Place) {
        results = []
        name = place.name
        drawing = false
        points = []
        failed = false
        show(place.bbox)
        if place.def != nil {
            core = place
            status = "Grenze gefunden. Passt das Gebiet? Dann Straßen laden."
        } else {
            core = nil
            status = "Für diesen Ort ist in OpenStreetMap keine Grenze hinterlegt. Bitte zeichne sie selbst."
        }
    }

    private func toggleDrawing() {
        drawing.toggle()
        points = []
        failed = false
        if drawing {
            core = nil
            updateDrawStatus()
        } else {
            status = "Zeichnung verworfen."
        }
    }

    private func updateDrawStatus() {
        status = points.count >= 3
            ? "\(points.count) Eckpunkte gesetzt. Weitere antippen oder Straßen laden."
            : "Tippe nacheinander die Eckpunkte des Gebiets in der Karte an (mindestens 3)."
    }

    private func load() {
        guard let def else { return }
        busy = true
        failed = false
        status = "Straßen werden von OpenStreetMap geladen …"
        let title = name.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                try await store.download(def: def, name: title.isEmpty ? "Mein Gebiet" : title)
                path = [.area(def)]
            } catch {
                failed = true
                status = describe(error)
            }
            busy = false
        }
    }
}
