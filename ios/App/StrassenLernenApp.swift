import SwiftUI

@main
struct StrassenLernenApp: App {
    @StateObject private var store: Store
    @State private var path: [Route] = []

    init() {
        if ProcessInfo.processInfo.arguments.contains("-uitest") {
            // UI tests start from a fresh store with a made-up area.
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let store = Store(directory: dir)
            store.save(DemoData.area())
            _store = StateObject(wrappedValue: store)
        } else {
            _store = StateObject(wrappedValue: Store())
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(path: $path)
                .environmentObject(store)
                .tint(.brand)
        }
    }
}

@MainActor
struct RootView: View {
    @EnvironmentObject private var store: Store
    @Binding var path: [Route]

    var body: some View {
        let home = HomeView(path: $path)
        NavigationStack(path: $path) {
            home.navigationDestination(for: Route.self) { route in
                switch route {
                case .area(let def):
                    AreaView(def: def)
                case .quiz(let def, let mode):
                    if let area = store.area(def) { QuizView(area: area, mode: mode, store: store) }
                case .explore(let def):
                    if let area = store.area(def) { ExploreView(area: area) }
                case .cards(let def):
                    if let area = store.area(def) { CardsView(area: area) }
                case .setup:
                    SetupView(path: $path)
                case .host(let def):
                    if let area = store.area(def) { HostView(area: area) }
                case .join:
                    JoinView()
                }
            }
        }
        // Links of the form strassenlernen://open?area=… or the web app's own links.
        .onOpenURL { url in
            if let link = AreaLink(url.absoluteString) { home.open(link) }
        }
    }
}
