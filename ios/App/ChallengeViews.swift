import SwiftUI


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
    guard let q = room.question, room.phase == "ask" || room.phase == "reveal" else { return nil }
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
    @State private var race = false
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
            case "race": raceScreen(room)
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
            Text("QR-Code scannen – oder in der App „Challenge beitreten“ wählen und den Code eingeben:")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            QRCodeView(text: Challenge.joinLink(model.code))
                .frame(width: 190, height: 190)
            Text(model.code)
                .font(.system(size: 72, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.brand)
                .accessibilityIdentifier("roomcode")
            Text(room.players.isEmpty ? "Noch niemand dabei" : "\(room.players.count) dabei: " + room.players.map(\.nick).sorted().joined(separator: ", "))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("players")
            Picker("Spielart", selection: $race) {
                Text("Frage für Frage").tag(false)
                Text("Wettrennen").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("mode")
            Text(race ? "Alle Fragen sofort – wer zuerst alle richtig hat, gewinnt." : "Alle gleichzeitig – Punkte für richtig und schnell.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Starten (\(model.questions.count) Fragen)") { model.begin(race: race) }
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

    private func raceScreen(_ room: Challenge.Room) -> some View {
        VStack(spacing: 0) {
            StreetMap(geometry: geometry, camera: camera)
                .overlay(alignment: .top) { PromptCard(caption: "Wettrennen", title: "\(room.total) Straßen") }
                .onAppear { camera.fit(geometry.rect(of: model.area.pool.map(\.name))) }
            panel {
                VStack(spacing: 12) {
                    HStack {
                        Text("Wer zuerst alle richtig hat, gewinnt")
                        Spacer()
                        if let started = model.raceStarted {
                            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                                Text(String(Challenge.clock(Int(context.date.timeIntervalSince(started) * 1000)).dropLast(2)))
                                    .monospacedDigit().bold()
                            }
                        }
                    }
                    .font(.subheadline)
                    BoardView(players: room.players, limit: 6)
                    Button("Beenden") { model.finish() }
                        .buttonStyle(BigButtonStyle())
                        .accessibilityIdentifier("stop")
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
    @State private var scanning = false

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
                    if CodeScanner.isAvailable {
                        Button { scanning = true } label: { Label("QR-Code scannen", systemImage: "qrcode.viewfinder") }
                    }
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
            .sheet(isPresented: $scanning) {
                CodeScanner { text in
                    scanning = false
                    if let found = Challenge.code(in: text) { code = found }
                }
                .ignoresSafeArea()
            }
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
                guard let street, let room = model.room else { return }
                if room.phase == "ask", room.question?.kind == "find" {
                    model.answer(street.name)
                } else if room.phase == "race", model.raceQueue.first?.kind == "find" {
                    model.raceAnswer(street.name)
                }
            }
            .overlay(alignment: .top) {
                if let room = model.room, !model.closed {
                    if room.phase == "race" { racePrompt } else { prompt(room) }
                }
            }
            panel { bottom }
        }
        .navigationTitle("Raum \(model.code)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let room = model.room, room.total > 0, room.phase != "end" {
                    Text(room.phase == "race" ? "\(model.raceDone)/\(room.total)" : "\(room.index + 1)/\(room.total)").monospacedDigit()
                }
            }
        }
        .onAppear { camera.fit(geometry.bounds) }
        .onDisappear { model.close() }
        .onChange(of: model.room?.step) { _, _ in frame() }
        .onChange(of: model.raceQueue.first) { _, _ in frame() }
        .onChange(of: model.raceFeedback) { _, _ in frame() }
    }

    private var highlights: [String: MapStyle] {
        guard let room = model.room, !model.closed else { return [:] }
        var styles: [String: MapStyle] = [:]
        if room.phase == "race" {
            if let feedback = model.raceFeedback {
                if let picked = feedback.picked { styles[picked] = MapStyle(color: .wrong, width: 7) }
                styles[feedback.name] = MapStyle(color: .right, width: 7)
            } else if let current = model.raceQueue.first, current.kind == "name", model.raceTime == nil {
                styles[current.name] = MapStyle(color: .ask, width: 7)
            }
            return styles
        }
        guard let q = room.question else { return [:] }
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

    @ViewBuilder private var racePrompt: some View {
        if let feedback = model.raceFeedback {
            PromptCard(caption: feedback.correct ? "Richtig" : "Richtig ist", title: feedback.name)
        } else if model.raceTime == nil, let current = model.raceQueue.first {
            if current.kind == "find" {
                PromptCard(caption: "Wo ist", title: current.name)
            } else {
                PromptCard(caption: "Wie heißt", title: "diese Straße?")
            }
        }
    }

    private func frame() {
        if model.room?.phase == "race" {
            let street = model.raceFeedback?.name ?? model.raceQueue.first.flatMap { $0.kind == "name" ? $0.name : nil }
            if let street, model.raceTime == nil, known.contains(street) {
                camera.fit(geometry.rect(of: [street]).insetBy(dx: -120, dy: -120), padding: 40, maxScale: 2)
            } else {
                camera.fit(geometry.bounds)
            }
            return
        }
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
            case "race":
                raceBottom(room)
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
                    Text(model.me.map { "Platz \($0.rank) von \(room.players.count) · \(room.isRace ? $0.text : "\($0.score) Punkte")" } ?? "Endstand")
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

    @ViewBuilder private func raceBottom(_ room: Challenge.Room) -> some View {
        if let time = model.raceTime {
            VStack(alignment: .leading, spacing: 12) {
                Text("Alle \(room.total) richtig in \(Challenge.clock(time)). Warte auf die anderen …")
                    .font(.body.weight(.medium)).foregroundStyle(Color.right)
                    .accessibilityIdentifier("racedone")
                BoardView(players: room.players, me: model.id, limit: 4)
            }
        } else if let feedback = model.raceFeedback {
            Label(feedback.correct ? "Richtig!" : "Falsch – kommt noch einmal",
                  systemImage: feedback.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.body.weight(.medium))
                .foregroundStyle(feedback.correct ? Color.right : Color.wrong)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("racefeedback")
        } else if let current = model.raceQueue.first, current.kind == "name" {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(current.options, id: \.self) { option in
                    Button(option) { model.raceAnswer(option) }
                        .buttonStyle(BigButtonStyle())
                        .accessibilityIdentifier("option")
                }
            }
        } else {
            Label("Tippe die Straße in der Karte an.", systemImage: "hand.tap")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func result(_ mine: PlayerModel.Given?, _ room: Challenge.Room) -> String {
        let text = mine == nil ? "Keine Antwort – 0 Punkte" : mine!.correct ? "Richtig! +\(mine!.points) Punkte" : "Falsch – 0 Punkte"
        return model.me.map { "\(text) · Platz \($0.rank) von \(room.players.count)" } ?? text
    }
}
