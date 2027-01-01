import SwiftUI

/// Ranking list; the own row is highlighted and always shown.
struct BoardView: View {
    let players: [Challenge.Player]
    var me: String?
    var limit = 8

    var body: some View {
        var rows = Array(players.prefix(limit))
        if let mine = players.first(where: { $0.id == me }), !rows.contains(mine) { rows.append(mine) }
        return VStack(spacing: 4) {
            ForEach(rows) { player in
                HStack(spacing: 10) {
                    Text("\(player.rank).").bold().frame(minWidth: 28, alignment: .leading)
                    Text(player.nick).lineLimit(1)
                    Spacer()
                    Text("\(player.score)").monospacedDigit()
                }
                .fontWeight(player.id == me ? .semibold : .regular)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(player.id == me ? Color.brand.opacity(0.15) : Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

/// The question, floating above the map.
private struct PromptCard: View {
    let caption: String
    let title: String

    var body: some View {
        VStack(spacing: 2) {
            Text(caption).font(.caption).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

private func prompt(_ room: Challenge.Room) -> PromptCard? {
    guard let q = room.question else { return nil }
    if room.phase == "reveal" { return PromptCard(caption: "Richtig ist", title: q.name) }
    return q.kind == "find" ? PromptCard(caption: "Wo ist", title: q.name) : PromptCard(caption: "Wie heißt", title: "diese Straße?")
}

private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(.bar)
}

// MARK: Host

@MainActor
struct HostView: View {
    @StateObject private var model: HostModel
    @StateObject private var camera = MapCamera()
    @Environment(\.dismiss) private var dismiss
    private let geometry: MapGeometry

    init(area: Area) {
        _model = StateObject(wrappedValue: HostModel(area: area))
        geometry = MapGeometry(streets: area.activeStreets)
    }

    var body: some View {
        content
            .navigationTitle("Raum \(model.code)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let room = model.room, room.total > 0, room.phase != "end" {
                        Text("\(room.index + 1)/\(room.total)").monospacedDigit()
                    }
                }
            }
            .onAppear { model.open() }
            .onDisappear { model.close() }
            .onChange(of: model.room?.step) { _, _ in frame() }
    }

    @ViewBuilder private var content: some View {
        if let room = model.room {
            switch room.phase {
            case "lobby": lobby(room)
            case "end": final(room)
            default: game(room)
            }
        } else if model.failed {
            ContentUnavailableView("Nicht erreichbar", systemImage: "wifi.slash",
                                   description: Text("Der Online-Dienst ist nicht erreichbar. Besteht eine Internetverbindung?"))
        } else {
            ProgressView("Raum wird angelegt …")
        }
    }

    private func lobby(_ room: Challenge.Room) -> some View {
        VStack(spacing: 18) {
            Text("In der App „Challenge beitreten“ wählen und diesen Code eingeben:")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(model.code)
                .font(.system(size: 84, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.brand)
                .accessibilityIdentifier("roomcode")
            Text(room.players.isEmpty ? "Noch niemand dabei" : "\(room.players.count) dabei: " + room.players.map(\.nick).sorted().joined(separator: ", "))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("players")
            Button("Starten (\(model.questions.count) Fragen)") { model.begin() }
                .buttonStyle(BigButtonStyle(prominent: true))
                .disabled(room.players.isEmpty)
                .opacity(room.players.isEmpty ? 0.5 : 1)
                .accessibilityIdentifier("start")
            Text("\(model.area.name) · \(model.area.pool.count) Straßen · \(Int(Challenge.timeLimit)) Sekunden pro Frage")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: 560)
    }

    private func game(_ room: Challenge.Room) -> some View {
        let name = room.question?.name ?? ""
        let asking = room.phase == "ask"
        let highlights: [String: MapStyle] = asking
            ? (room.question?.kind == "name" ? [name: MapStyle(color: .ask, width: 7)] : [:])
            : [name: MapStyle(color: .right, width: 7)]
        return VStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera, highlights: highlights)
                .overlay(alignment: .top) { prompt(room) }
            panel {
                if asking {
                    VStack(spacing: 12) {
                        HStack {
                            Text("\(room.players.filter { $0.lastIndex == room.index }.count) von \(room.players.count) haben geantwortet")
                            Spacer()
                            if let deadline = model.deadline {
                                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                                    Text("\(max(0, Int(deadline.timeIntervalSince(context.date)))) s").monospacedDigit().bold()
                                }
                            }
                        }
                        Button("Auflösen") { model.reveal() }
                            .buttonStyle(BigButtonStyle())
                            .accessibilityIdentifier("reveal")
                    }
                } else {
                    VStack(spacing: 12) {
                        Text("\(room.players.filter { $0.lastIndex == room.index && $0.lastCorrect }.count) von \(room.players.count) richtig")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        BoardView(players: room.players, limit: 5)
                        Button(room.index + 1 >= room.total ? "Endstand" : "Nächste Frage") { model.next() }
                            .buttonStyle(BigButtonStyle(prominent: true))
                            .accessibilityIdentifier("next")
                    }
                }
            }
        }
    }

    private func final(_ room: Challenge.Room) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Endstand").font(.largeTitle.weight(.bold)).accessibilityIdentifier("final")
                BoardView(players: room.players, limit: 100)
                Button("Beenden") { dismiss() }.buttonStyle(BigButtonStyle(prominent: true))
            }
            .padding(20)
            .frame(maxWidth: 560)
        }
    }

    private func frame() {
        guard let room = model.room, let q = room.question, room.phase == "ask" || room.phase == "reveal" else { return }
        if room.phase == "ask", q.kind == "find" {
            camera.fit(geometry.rect(of: model.area.pool.map(\.name)))
        } else {
            camera.fit(geometry.rect(of: [q.name]).insetBy(dx: -120, dy: -120), padding: 40, maxScale: 2)
        }
    }
}

// MARK: Player

@MainActor
struct JoinView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("nick") private var nick = ""
    @State private var code = ""
    @State private var status = ""
    @State private var failed = false
    @State private var busy = false
    @State private var model: PlayerModel?

    var body: some View {
        if let model {
            PlayerView(model: model)
        } else {
            Form {
                Section {
                    TextField("Raumcode", text: $code)
                        .keyboardType(.numberPad)
                        .font(.title2.monospacedDigit())
                        .accessibilityIdentifier("code")
                    TextField("Dein Name", text: $nick)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("nick")
                    Button(busy ? "Verbinde …" : "Beitreten") { join() }
                        .disabled(busy || code.count != 4 || nick.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("joinbutton")
                } footer: {
                    Text(status).foregroundStyle(failed ? Color.wrong : Color.secondary)
                }
            }
            .navigationTitle("Challenge beitreten")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func join() {
        let room = code
        let name = String(nick.trimmingCharacters(in: .whitespaces).prefix(20))
        busy = true
        failed = false
        status = "Verbinde …"
        Task {
            defer { busy = false }
            let meta: [String: Any]?
            do {
                meta = try await Live.send("GET", "rooms/\(room)/meta") as? [String: Any]
            } catch {
                return fail("Der Online-Dienst ist nicht erreichbar. Besteht eine Internetverbindung?")
            }
            guard let meta, let def = meta["def"] as? String, OSM.isValidDef(def) else {
                return fail("Diesen Raum gibt es nicht (mehr). Stimmt der Code?")
            }
            let level = meta["level"] as? Int ?? 2
            if store.area(def) == nil {
                status = "Straßen werden von OpenStreetMap geladen …"
                do {
                    try await store.download(def: def, name: meta["name"] as? String ?? "Gebiet", level: level)
                } catch {
                    return fail("Die Straßen konnten nicht geladen werden. Bitte noch einmal versuchen.")
                }
            }
            guard var area = store.area(def) else { return fail("Die Straßen konnten nicht geladen werden.") }
            // Everyone plays on the host's selection of streets.
            area.level = level
            area.scope = .all
            let player = PlayerModel(code: room, nick: name, area: area)
            player.open()
            model = player
        }
    }

    private func fail(_ text: String) {
        failed = true
        status = text
    }
}

@MainActor
struct PlayerView: View {
    @ObservedObject var model: PlayerModel
    @StateObject private var camera = MapCamera()
    @Environment(\.dismiss) private var dismiss
    private let geometry: MapGeometry

    init(model: PlayerModel) {
        self.model = model
        geometry = MapGeometry(streets: model.area.activeStreets)
    }

    private var known: Set<String> { Set(model.area.activeStreets.map(\.name)) }

    var body: some View {
        VStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera, highlights: highlights) { street in
                if let street, let room = model.room, room.phase == "ask", room.question?.kind == "find" {
                    model.answer(street.name)
                }
            }
            .overlay(alignment: .top) { if let room = model.room, !model.closed { prompt(room) } }
            panel { bottom }
        }
        .navigationTitle("Raum \(model.code)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let room = model.room, room.total > 0, room.phase != "end" {
                    Text("\(room.index + 1)/\(room.total)").monospacedDigit()
                }
            }
        }
        .onAppear { camera.fit(geometry.bounds) }
        .onDisappear { model.close() }
        .onChange(of: model.room?.step) { _, _ in frame() }
    }

    private var highlights: [String: MapStyle] {
        guard let room = model.room, let q = room.question, !model.closed else { return [:] }
        var styles: [String: MapStyle] = [:]
        switch room.phase {
        case "ask":
            if q.kind == "name" { styles[q.name] = MapStyle(color: .ask, width: 7) }
            if let picked = model.given?.picked { styles[picked] = MapStyle(color: .ask, width: 7) }
        case "reveal":
            if let given = model.given, given.index == room.index, !given.correct, let picked = given.picked {
                styles[picked] = MapStyle(color: .wrong, width: 7)
            }
            styles[q.name] = MapStyle(color: .right, width: 7)
        default:
            break
        }
        return styles
    }

    private func frame() {
        guard let room = model.room, let q = room.question else { return }
        switch room.phase {
        case "ask" where q.kind == "find", "end":
            camera.fit(geometry.bounds)
        case "ask", "reveal":
            if known.contains(q.name) {
                camera.fit(geometry.rect(of: [q.name]).insetBy(dx: -120, dy: -120), padding: 40, maxScale: 2)
            }
        default:
            break
        }
    }

    @ViewBuilder private var bottom: some View {
        if model.closed {
            VStack(spacing: 12) {
                Text("Der Raum wurde geschlossen.").accessibilityIdentifier("closed")
                Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle(prominent: true))
            }
        } else if let room = model.room {
            switch room.phase {
            case "ask":
                if model.given != nil {
                    Label("Antwort gespeichert. Warte auf die anderen …", systemImage: "hourglass")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("saved")
                } else if let q = room.question, q.kind == "name" {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        ForEach(q.options, id: \.self) { option in
                            Button(option) { model.answer(option) }
                                .buttonStyle(BigButtonStyle())
                                .accessibilityIdentifier("option")
                        }
                    }
                } else {
                    Label("Tippe die Straße in der Karte an.", systemImage: "hand.tap")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            case "reveal":
                let mine = model.given?.index == room.index ? model.given : nil
                VStack(alignment: .leading, spacing: 12) {
                    Text(result(mine, room))
                        .font(.body.weight(.medium))
                        .foregroundStyle(mine?.correct == true ? Color.right : Color.wrong)
                        .accessibilityIdentifier("result")
                    BoardView(players: room.players, me: model.id, limit: 3)
                }
            case "end":
                VStack(spacing: 12) {
                    Text(model.me.map { "Platz \($0.rank) von \(room.players.count) · \($0.score) Punkte" } ?? "Endstand")
                        .font(.title3.weight(.bold))
                        .accessibilityIdentifier("final")
                    BoardView(players: room.players, me: model.id, limit: 5)
                    Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle(prominent: true))
                }
            default:
                Text("Du bist dabei, \(model.nick). Gleich geht es los …")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("waiting")
            }
        } else {
            ProgressView("Verbinde …").frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func result(_ mine: PlayerModel.Given?, _ room: Challenge.Room) -> String {
        let text = mine == nil ? "Keine Antwort – 0 Punkte" : mine!.correct ? "Richtig! +\(mine!.points) Punkte" : "Falsch – 0 Punkte"
        return model.me.map { "\(text) · Platz \($0.rank) von \(room.players.count)" } ?? text
    }
}
