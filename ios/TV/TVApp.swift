import SwiftUI

/// An entry of data/index.json: an area prepared in advance.
struct PreparedArea: Decodable, Identifiable {
    var def: String
    var name: String
    var level: Int?
    var streets: Int?
    var id: String { def }
}

@main
struct StrassenLernenTVApp: App {
    var body: some Scene {
        WindowGroup { TVRootView() }
    }
}

/// Apple TV runs challenges on the big screen: pick a prepared area, then host the room.
@MainActor
struct TVRootView: View {
    @State private var prepared: [PreparedArea] = []
    @State private var status = "Gebiete werden geladen …"
    @State private var busy = false
    @State private var area: Area?

    var body: some View {
        if let area {
            TVHostView(area: area) { self.area = nil }
        } else {
            VStack(spacing: 30) {
                Text("Straßennamen lernen").font(.largeTitle.weight(.bold))
                Text("Challenge für alle im Raum").font(.title3).foregroundStyle(.secondary)
                if !Live.enabled {
                    Text("Der Online-Dienst für die Challenge ist noch nicht eingerichtet.")
                } else {
                    ForEach(prepared) { item in
                        Button { load(item) } label: {
                            Text(item.streets.map { "\(item.name) · \($0) Straßen" } ?? item.name).frame(minWidth: 700)
                        }
                        .disabled(busy)
                    }
                    Text(status).foregroundStyle(.secondary)
                }
            }
            .padding(80)
            .task { await start() }
        }
    }

    private func start() async {
        if ProcessInfo.processInfo.arguments.contains("-uitest") {
            area = DemoData.area()
            return
        }
        guard Live.enabled, prepared.isEmpty, let url = URL(string: AreaLink.webBase + "data/index.json") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            prepared = try JSONDecoder().decode([PreparedArea].self, from: data).filter { OSM.isValidDef($0.def) }
            status = prepared.isEmpty ? "Es ist noch kein Gebiet vorbereitet." : "Gebiet auswählen"
        } catch {
            status = "Die Gebiete konnten nicht geladen werden. Besteht eine Internetverbindung?"
        }
    }

    private func load(_ item: PreparedArea) {
        busy = true
        status = "\(item.name) wird geladen …"
        Task {
            defer { busy = false }
            do {
                let result = try await OSM.fetchArea(def: item.def)
                area = Area(def: item.def, name: item.name, streets: result.streets, numbers: [:],
                            fetchedAt: Date(), level: item.level ?? 2)
            } catch {
                status = "\(item.name) konnte nicht geladen werden."
            }
        }
    }
}

/// Room code with QR code, then the questions with the live ranking beside the map.
@MainActor
struct TVHostView: View {
    @StateObject private var model: HostModel
    @StateObject private var camera = MapCamera()
    private let geometry: MapGeometry
    private let onClose: () -> Void

    init(area: Area, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: HostModel(area: area))
        geometry = MapGeometry(streets: area.activeStreets)
        self.onClose = onClose
    }

    var body: some View {
        content
            .onAppear { model.open() }
            .onDisappear { model.close() }
            .onChange(of: model.room?.step) { _, _ in frame() }
            .onExitCommand { onClose() }
    }

    @ViewBuilder private var content: some View {
        if let room = model.room {
            switch room.phase {
            case "lobby": lobby(room)
            case "end": final(room)
            case "race": raceScreen(room)
            default: game(room)
            }
        } else if model.failed {
            Text("Der Online-Dienst ist nicht erreichbar. Besteht eine Internetverbindung?")
        } else {
            ProgressView("Raum wird angelegt …")
        }
    }

    private func lobby(_ room: Challenge.Room) -> some View {
        HStack(spacing: 90) {
            QRCodeView(text: Challenge.joinLink(model.code)).frame(width: 460, height: 460)
            VStack(alignment: .leading, spacing: 24) {
                Text("QR-Code scannen – oder in der App „Challenge beitreten“ wählen und den Code eingeben")
                    .font(.title3).foregroundStyle(.secondary)
                Text(model.code)
                    .font(.system(size: 190, weight: .heavy, design: .rounded)).monospacedDigit()
                    .accessibilityIdentifier("roomcode")
                Text(room.players.isEmpty ? "Noch niemand dabei" : "\(room.players.count) dabei: " + room.players.map(\.nick).sorted().joined(separator: ", "))
                    .font(.title2)
                    .accessibilityIdentifier("players")
                // Never disabled: a disabled button cannot take the remote's focus once players arrive.
                HStack(spacing: 30) {
                    Button("Frage für Frage starten") { if !room.players.isEmpty { model.begin() } }
                        .accessibilityIdentifier("action")
                    Button("Wettrennen starten") { if !room.players.isEmpty { model.begin(race: true) } }
                        .accessibilityIdentifier("race")
                }
                .opacity(room.players.isEmpty ? 0.4 : 1)
                Text("\(model.area.name) · \(model.area.pool.count) Straßen · \(Int(Challenge.timeLimit)) Sekunden pro Frage")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 900, alignment: .leading)
        }
        .padding(80)
    }

    private func game(_ room: Challenge.Room) -> some View {
        let q = room.question
        let name = q?.name ?? ""
        let asking = room.phase == "ask"
        let highlights: [String: MapStyle] = asking
            ? (q?.kind == "name" ? [name: MapStyle(color: .ask, width: 10)] : [:])
            : [name: MapStyle(color: .right, width: 10)]
        let done = room.players.filter { $0.lastIndex == room.index }
        return HStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera, highlights: highlights)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 26) {
                Text("Frage \(room.index + 1) von \(room.total) · Raum \(model.code)")
                    .font(.callout).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(asking ? (q?.kind == "find" ? "Wo ist" : "Wie heißt") : "Richtig ist")
                        .font(.title3).foregroundStyle(.secondary)
                    Text(asking && q?.kind == "name" ? "diese Straße?" : name)
                        .font(.system(size: 64, weight: .bold)).minimumScaleFactor(0.5).lineLimit(2)
                        .accessibilityIdentifier("prompt")
                }
                HStack {
                    if asking {
                        Text("\(done.count) von \(room.players.count) haben geantwortet")
                        Spacer()
                        if let deadline = model.deadline {
                            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                                Text("\(max(0, Int(deadline.timeIntervalSince(context.date)))) s").monospacedDigit().bold()
                            }
                        }
                    } else {
                        Text("\(done.filter(\.lastCorrect).count) von \(room.players.count) richtig")
                            .accessibilityIdentifier("result")
                        Spacer()
                    }
                }
                .font(.title3)
                BoardView(players: room.players, limit: 8).font(.title3)
                Spacer()
                // One button for every step, so the focus never has to move.
                Button(asking ? "Auflösen" : room.index + 1 >= room.total ? "Endstand" : "Nächste Frage") {
                    if asking { model.reveal() } else { model.next() }
                }
                .accessibilityIdentifier("action")
            }
            .padding(50)
            .frame(width: 720)
        }
    }

    private func raceScreen(_ room: Challenge.Room) -> some View {
        HStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera)
                .ignoresSafeArea()
                .onAppear { camera.fit(geometry.rect(of: model.area.pool.map(\.name)), padding: 60) }
            VStack(alignment: .leading, spacing: 26) {
                Text("Wettrennen · Raum \(model.code)").font(.callout).foregroundStyle(.secondary)
                Text("Wer zuerst alle \(room.total) richtig hat, gewinnt")
                    .font(.system(size: 48, weight: .bold)).minimumScaleFactor(0.5).lineLimit(3)
                if let started = model.raceStarted {
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        Text(String(Challenge.clock(Int(context.date.timeIntervalSince(started) * 1000)).dropLast(2)))
                            .font(.title2).monospacedDigit().bold()
                    }
                }
                BoardView(players: room.players, limit: 8).font(.title3)
                Spacer()
                Button("Beenden") { model.finish() }.accessibilityIdentifier("stop")
            }
            .padding(50)
            .frame(width: 720)
        }
    }

    private func final(_ room: Challenge.Room) -> some View {
        VStack(spacing: 30) {
            Text("Endstand").font(.system(size: 80, weight: .bold)).accessibilityIdentifier("final")
            BoardView(players: room.players, limit: 10).font(.title2).frame(maxWidth: 1000)
            Button("Beenden") { onClose() }
        }
        .padding(80)
    }

    private func frame() {
        guard let room = model.room, let q = room.question, room.phase == "ask" || room.phase == "reveal" else { return }
        if room.phase == "ask", q.kind == "find" {
            camera.fit(geometry.rect(of: model.area.pool.map(\.name)), padding: 60)
        } else {
            camera.fit(geometry.rect(of: [q.name]).insetBy(dx: -150, dy: -150), padding: 60, maxScale: 3)
        }
    }
}
