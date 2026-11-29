import Foundation

struct PairingFileInfo: Equatable {
    let isValid: Bool
    let udid: String
    let hostId: String
    let missingKeys: [String]
    let fileSizeBytes: Int

    var shortUdid: String {
        guard udid.count > 12 else { return udid }
        return "\(udid.prefix(8))...\(udid.suffix(4))"
    }
}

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
        let hasDirectEntitlement = CLSimulationBridge.shared.hasSimulationEntitlement
        var defaultCfg = MockConfig()
        defaultCfg.backendMode = hasDirectEntitlement ? .directCLSimulation : .ideviceTunnel
        var loaded = load("config.json", defaultValue: defaultCfg)
        // Non-jailbroken / clean Sideload IPA guard: auto-switch to Mode B if Mode A entitlement is absent
        if !hasDirectEntitlement && loaded.backendMode == .directCLSimulation {
            loaded.backendMode = .ideviceTunnel
        }
        return loaded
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

    /// Saves imported lockdown / LocalDevVPN pairing file data for Mode B (`idevice`).
    func savePairingFileData(_ data: Data, originalName: String) throws -> URL {
        let dest = url(for: "mobiledevice_pairing.plist")
        try data.write(to: dest, options: .atomic)
        return dest
    }

    func deletePairingFile() {
        let candidate = url(for: "mobiledevice_pairing.plist")
        try? fm.removeItem(at: candidate)
    }

    var pairingFileURL: URL? {
        let candidate = url(for: "mobiledevice_pairing.plist")
        return fm.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// Scans the app's visible Documents folder ("我的 iPhone → 悬锚") for dropped `.mobiledevicepairing` / `.plist` files.
    func discoverLocalPairingFiles() -> [URL] {
        guard let doc = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
              let entries = try? fm.contentsOfDirectory(at: doc, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        return entries.filter { u in
            let ext = u.pathExtension.lowercased()
            return ext == "mobiledevicepairing" || ext == "plist"
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func inspectPairingFile() -> PairingFileInfo? {
        guard let fileURL = pairingFileURL,
              let data = try? Data(contentsOf: fileURL) else { return nil }
        guard let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            return PairingFileInfo(
                isValid: false,
                udid: "",
                hostId: "",
                missingKeys: ["非有效 Plist / .mobiledevicepairing 格式"],
                fileSizeBytes: data.count
            )
        }
        let required = ["DeviceCertificate", "HostCertificate", "HostPrivateKey", "RootCertificate", "HostID"]
        let missing = required.filter { dict[$0] == nil }
        let udid = (dict["UDID"] as? String) ?? (dict["UniqueDeviceID"] as? String) ?? ""
        let hostId = (dict["HostID"] as? String) ?? ""
        return PairingFileInfo(
            isValid: missing.isEmpty,
            udid: udid,
            hostId: hostId,
            missingKeys: missing,
            fileSizeBytes: data.count
        )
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
