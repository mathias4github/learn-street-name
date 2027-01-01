import Foundation

/// Minimal client for the Firebase Realtime Database REST API: plain requests for writes and a
/// server-sent event stream for live updates, so no SDK is needed. Values are JSON trees.
enum Live {
    /// Address of the database, the same as `LIVE_DB` in the web app's js/config.js. Empty: challenge mode hidden.
    static let database = ""

    static var base: String {
        var address = UserDefaults.standard.string(forKey: "liveURL") ?? database
        while address.hasSuffix("/") { address.removeLast() }
        return address
    }

    static var enabled: Bool { !base.isEmpty }

    private static func url(_ path: String) -> URL? { URL(string: "\(base)/\(path).json") }
    private static func clean(_ value: Any?) -> Any? { value is NSNull ? nil : value }

    @discardableResult
    static func send(_ method: String, _ path: String, _ value: Any? = nil) async throws -> Any? {
        guard let url = url(path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        if let value {
            request.httpBody = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return clean(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    /// Applies one streamed change ("put" replaces, "patch" merges) to a local copy of the data.
    static func apply(_ root: Any?, type: String, path: String, data: Any?) -> Any? {
        let keys = path.split(separator: "/").map(String.init)
        return set(root, keys[...], clean(data), merge: type == "patch")
    }

    private static func set(_ node: Any?, _ keys: ArraySlice<String>, _ value: Any?, merge: Bool) -> Any? {
        var out = node as? [String: Any] ?? [:]
        guard let key = keys.first else {
            guard merge else { return value }
            for (name, child) in value as? [String: Any] ?? [:] {
                if child is NSNull { out.removeValue(forKey: name) } else { out[name] = child }
            }
            return out
        }
        if let child = set(out[key], keys.dropFirst(), value, merge: merge) {
            out[key] = child
        } else {
            out.removeValue(forKey: key)
        }
        return out
    }

    /// The value at `path`, now and after every change. Reconnects by itself until cancelled.
    static func listen(_ path: String) -> AsyncStream<Any?> {
        AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    if let url = url(path) {
                        var request = URLRequest(url: url)
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        request.timeoutInterval = 3600
                        do {
                            let (bytes, _) = try await URLSession.shared.bytes(for: request)
                            var value: Any?
                            var event = ""
                            for try await line in bytes.lines {
                                if line.hasPrefix("event:") {
                                    event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                                } else if line.hasPrefix("data:"), event == "put" || event == "patch" {
                                    let text = String(line.dropFirst(5))
                                    guard let change = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                                          let changed = change["path"] as? String else { continue }
                                    value = apply(value, type: event, path: changed, data: change["data"])
                                    continuation.yield(value)
                                }
                            }
                        } catch {}
                    }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
