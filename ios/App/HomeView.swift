import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject private var store: Store
    @Binding var path: [Route]
    @State private var showLinkField = false
    @State private var linkText = ""
    @State private var importError: String?

    var body: some View {
        List {
            if store.areas.isEmpty {
                Text("Lege ein Gebiet an, z. B. deinen Ortsteil, oder öffne einen Link, den du bekommen hast.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.areas) { area in
                let names = area.activeStreets.map(\.name)
                let stats = SRS.stats(names: names, state: store.progress(for: area.def))
                NavigationLink(value: Route.area(area.def)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(area.name).font(.headline)
                        Text("\(stats.total) Straßen · \(stats.learned) gelernt")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ProgressBar(stats: stats)
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("area")
            }
            Section {
                NavigationLink("Neues Gebiet anlegen", value: Route.setup)
                Button("Link einfügen") {
                    linkText = UIPasteboard.general.string.flatMap { AreaLink($0) == nil ? nil : $0 } ?? ""
                    showLinkField = true
                }
            } footer: {
                if let importError { Text(importError).foregroundStyle(Color.wrong) }
            }
        }
        .navigationTitle("Straßennamen lernen")
        .alert("Link zu einem Gebiet", isPresented: $showLinkField) {
            TextField("https://…#area=…", text: $linkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Öffnen") {
                if let link = AreaLink(linkText) { open(link) } else { importError = "Das ist kein gültiger Gebiets-Link." }
            }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    /// Opens a shared area, downloading it first if it is not on this device yet.
    func open(_ link: AreaLink) {
        importError = nil
        if store.area(link.def) != nil {
            path = [.area(link.def)]
            return
        }
        importError = "Gebiet wird geladen …"
        Task {
            do {
                try await store.download(def: link.def, name: link.name ?? "Gebiet", level: link.level)
                importError = nil
                path = [.area(link.def)]
            } catch {
                importError = describe(error)
            }
        }
    }
}
