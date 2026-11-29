import Foundation

/// Persistent JSON store supporting both standard iOS sandbox containers and unsandboxed TrollStore / Jailbreak containers.
final class LeviorStore {
    static let shared = LeviorStore()

    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    lazy var storageDirectory: URL = {
        if let doc = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let dir = doc.appendingPathComponent("LeviorData", isDirectory: true)
            if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
                return dir
            }
        }
        let fallback = URL(fileURLWithPath: "/var/mobile/Library/Preferences/app.levior.ios", isDirectory: true)
        try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }()

    private func url(for fileName: String) -> URL {
        storageDirectory.appendingPathComponent(fileName)
    }

    func loadConfig() -> MockConfig {
        var defaultCfg = MockConfig()
        defaultCfg.backendMode = CLSimulationBridge.shared.hasSimulationEntitlement
            ? .directCLSimulation
            : .ideviceTunnel
        return load("config.json", defaultValue: defaultCfg)
    }

    func saveConfig(_ config: MockConfig) {
        save(config, to: "config.json")
    }

    func loadSavedPlaces() -> [SavedPlace] {
        load("saved_places.json", defaultValue: [])
    }

    func saveSavedPlaces(_ places: [SavedPlace]) {
        save(places, to: "saved_places.json")
    }

    func loadSavedRoutes() -> [SavedRoute] {
        load("saved_routes.json", defaultValue: [])
    }

    func saveSavedRoutes(_ routes: [SavedRoute]) {
        save(routes, to: "saved_routes.json")
    }

    func loadHistory() -> [HistoryEntry] {
        load("history.json", defaultValue: [])
    }

    func saveHistory(_ history: [HistoryEntry]) {
        save(history, to: "history.json")
    }

    func loadRecentSearches() -> [String] {
        load("recent_searches.json", defaultValue: [])
    }

    func saveRecentSearches(_ queries: [String]) {
        save(queries, to: "recent_searches.json")
    }

    /// Saves imported lockdown / LocalDevVPN pairing file data for Step 2 Mode B (`idevice`).
    func savePairingFileData(_ data: Data, originalName: String) throws -> URL {
        let dest = url(for: "mobiledevice_pairing.plist")
        try data.write(to: dest, options: .atomic)
        return dest
    }

    var pairingFileURL: URL? {
        let candidate = url(for: "mobiledevice_pairing.plist")
        return fm.fileExists(atPath: candidate.path) ? candidate : nil
    }

    func encodePlacesBackup(_ places: [SavedPlace]) -> String {
        guard let data = try? encoder.encode(places),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    func decodePlacesBackup(_ rawJson: String) -> [SavedPlace]? {
        guard let data = rawJson.data(using: .utf8) else { return nil }
        return try? decoder.decode([SavedPlace].self, from: data)
    }

    private func load<T: Decodable>(_ fileName: String, defaultValue: T) -> T {
        let fileURL = url(for: fileName)
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode(T.self, from: data) else {
            return defaultValue
        }
        return decoded
    }

    private func save<T: Encodable>(_ value: T, to fileName: String) {
        let fileURL = url(for: fileName)
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
