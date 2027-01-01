import CryptoKit
import Foundation

/// Everything stays on the device: areas and learning progress as JSON files, no accounts.
@MainActor
final class Store: ObservableObject {
    @Published private(set) var areas: [Area] = []
    @Published private(set) var progress: [String: LearnState] = [:]
    @Published var typing: Bool {
        didSet { UserDefaults.standard.set(typing, forKey: "typing") }
    }

    private let directory: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("areas", isDirectory: true)
        self.directory = base
        typing = UserDefaults.standard.bool(forKey: "typing")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        load()
    }

    private func file(_ def: String, _ kind: String) -> URL {
        let hash = SHA256.hash(data: Data(def.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hash).\(kind).json")
    }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        var loaded: [Area] = []
        for url in files where url.lastPathComponent.hasSuffix(".area.json") {
            if let data = try? Data(contentsOf: url), let area = try? decoder.decode(Area.self, from: data) {
                loaded.append(area)
            }
        }
        areas = loaded.sorted { $0.fetchedAt < $1.fetchedAt }
        for area in areas {
            if let data = try? Data(contentsOf: file(area.def, "progress")),
               let state = try? decoder.decode(LearnState.self, from: data) {
                progress[area.def] = state
            }
        }
    }

    func area(_ def: String) -> Area? { areas.first { $0.def == def } }
    func progress(for def: String) -> LearnState { progress[def] ?? [:] }

    func save(_ area: Area) {
        if let index = areas.firstIndex(where: { $0.def == area.def }) {
            areas[index] = area
        } else {
            areas.append(area)
        }
        if let data = try? JSONEncoder().encode(area) {
            try? data.write(to: file(area.def, "area"), options: .atomic)
        }
    }

    func setProgress(_ state: LearnState, for def: String) {
        progress[def] = state
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: file(def, "progress"), options: .atomic)
        }
    }

    func delete(_ def: String) {
        areas.removeAll { $0.def == def }
        progress[def] = nil
        try? FileManager.default.removeItem(at: file(def, "area"))
        try? FileManager.default.removeItem(at: file(def, "progress"))
    }

    /// Downloads an area and stores it, keeping level and scope of an existing copy.
    func download(def: String, name: String, level: Int? = nil) async throws {
        let result = try await OSM.fetchArea(def: def)
        let old = area(def)
        save(Area(def: def, name: name, streets: result.streets, numbers: result.numbers, fetchedAt: Date(),
                  level: level ?? old?.level ?? 2, scope: old?.scope ?? .all))
    }
}
