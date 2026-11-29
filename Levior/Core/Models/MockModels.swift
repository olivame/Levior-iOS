import Foundation

enum MotionMode: String, Codable, CaseIterable, Identifiable {
    case walk = "WALK"
    case run = "RUN"
    case cycle = "CYCLE"
    case drive = "DRIVE"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .walk: return "步行"
        case .run: return "跑步"
        case .cycle: return "骑行"
        case .drive: return "驾车"
        }
    }

    var defaultSpeedMps: Double {
        switch self {
        case .walk: return 1.4
        case .run: return 3.5
        case .cycle: return 6.0
        case .drive: return 15.0
        }
    }
}

enum MapStylePreset: String, Codable, CaseIterable, Identifiable {
    case standard = "STANDARD"
    case satellite = "SATELLITE"
    case minimalLight = "MINIMAL_LIGHT"
    case minimalDark = "MINIMAL_DARK"
    case tianditu = "TIANDITU"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "标准中文"
        case .satellite: return "高清卫星"
        case .minimalLight: return "极简浅色"
        case .minimalDark: return "暗夜深炭"
        case .tianditu: return "天地图"
        }
    }

    var shortLabel: String {
        switch self {
        case .standard: return "标准"
        case .satellite: return "卫星"
        case .minimalLight: return "浅色"
        case .minimalDark: return "暗夜"
        case .tianditu: return "天地图"
        }
    }

    var tileSystem: CoordinateSystem {
        switch self {
        case .standard, .satellite, .minimalLight, .minimalDark:
            return .gcj02
        case .tianditu:
            return .wgs84
        }
    }

    var isDarkBackdrop: Bool {
        self == .satellite || self == .minimalDark
    }
}

enum InjectionBackendMode: String, Codable, CaseIterable, Identifiable {
    case directCLSimulation = "DIRECT_CLSIM"
    case ideviceTunnel = "IDEVICE_TUNNEL"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .directCLSimulation:
            return "模式 A · 巨魔 / 越狱直通"
        case .ideviceTunnel:
            return "模式 B · 免越狱本地隧道"
        }
    }

    var subtitle: String {
        switch self {
        case .directCLSimulation:
            return "调用系统私有 CLSimulationManager，无需 VPN 与配对文件（支持 ≤17.0 巨魔及 ≤17.3.1 越狱设备）"
        case .ideviceTunnel:
            return "配合 LocalDevVPN + 配对文件通过 lockdown 隧道注入定位（面向 iOS 17.4 ~ 26.x 免越狱设备）"
        }
    }
}

struct MockConfig: Codable, Equatable {
    var backendMode: InjectionBackendMode = .directCLSimulation
    var altitudeMeters: Double = 45.0
    var autoAltitudeEnabled: Bool = true
    var accuracyMeters: Double = 5.0
    var updateIntervalMs: Int = 500
    var driftEnabled: Bool = true
    var driftRadiusMeters: Double = 2.2
    var silentKeepAliveEnabled: Bool = true
    var glassEffectEnabled: Bool = true
    var clipboardAutoDetectEnabled: Bool = true
    var displaySystem: CoordinateSystem = .wgs84
    var mapStylePreset: MapStylePreset = .standard
    var amapWebKey: String = ""
    var tiandituToken: String = ""
    var walkSpeedMps: Double = MotionMode.walk.defaultSpeedMps
    var runSpeedMps: Double = MotionMode.run.defaultSpeedMps
    var cycleSpeedMps: Double = MotionMode.cycle.defaultSpeedMps
    var driveSpeedMps: Double = MotionMode.drive.defaultSpeedMps
    var lastAnchorLat: Double = GeoPoint.defaultBeijing.latitude
    var lastAnchorLon: Double = GeoPoint.defaultBeijing.longitude
    var lastAnchorName: String = "北京市中心"
    var pairingFileName: String = ""
    var tunnelHost: String = "10.7.0.1"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MockConfig()
        backendMode = try c.decodeIfPresent(InjectionBackendMode.self, forKey: .backendMode) ?? d.backendMode
        altitudeMeters = try c.decodeIfPresent(Double.self, forKey: .altitudeMeters) ?? d.altitudeMeters
        autoAltitudeEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoAltitudeEnabled) ?? d.autoAltitudeEnabled
        accuracyMeters = try c.decodeIfPresent(Double.self, forKey: .accuracyMeters) ?? d.accuracyMeters
        updateIntervalMs = try c.decodeIfPresent(Int.self, forKey: .updateIntervalMs) ?? d.updateIntervalMs
        driftEnabled = try c.decodeIfPresent(Bool.self, forKey: .driftEnabled) ?? d.driftEnabled
        driftRadiusMeters = try c.decodeIfPresent(Double.self, forKey: .driftRadiusMeters) ?? d.driftRadiusMeters
        silentKeepAliveEnabled = try c.decodeIfPresent(Bool.self, forKey: .silentKeepAliveEnabled) ?? d.silentKeepAliveEnabled
        glassEffectEnabled = try c.decodeIfPresent(Bool.self, forKey: .glassEffectEnabled) ?? d.glassEffectEnabled
        clipboardAutoDetectEnabled = try c.decodeIfPresent(Bool.self, forKey: .clipboardAutoDetectEnabled) ?? d.clipboardAutoDetectEnabled
        displaySystem = try c.decodeIfPresent(CoordinateSystem.self, forKey: .displaySystem) ?? d.displaySystem
        mapStylePreset = try c.decodeIfPresent(MapStylePreset.self, forKey: .mapStylePreset) ?? d.mapStylePreset
        amapWebKey = try c.decodeIfPresent(String.self, forKey: .amapWebKey) ?? d.amapWebKey
        tiandituToken = try c.decodeIfPresent(String.self, forKey: .tiandituToken) ?? d.tiandituToken
        walkSpeedMps = try c.decodeIfPresent(Double.self, forKey: .walkSpeedMps) ?? d.walkSpeedMps
        runSpeedMps = try c.decodeIfPresent(Double.self, forKey: .runSpeedMps) ?? d.runSpeedMps
        cycleSpeedMps = try c.decodeIfPresent(Double.self, forKey: .cycleSpeedMps) ?? d.cycleSpeedMps
        driveSpeedMps = try c.decodeIfPresent(Double.self, forKey: .driveSpeedMps) ?? d.driveSpeedMps
        lastAnchorLat = try c.decodeIfPresent(Double.self, forKey: .lastAnchorLat) ?? d.lastAnchorLat
        lastAnchorLon = try c.decodeIfPresent(Double.self, forKey: .lastAnchorLon) ?? d.lastAnchorLon
        lastAnchorName = try c.decodeIfPresent(String.self, forKey: .lastAnchorName) ?? d.lastAnchorName
        pairingFileName = try c.decodeIfPresent(String.self, forKey: .pairingFileName) ?? d.pairingFileName
        tunnelHost = try c.decodeIfPresent(String.self, forKey: .tunnelHost) ?? d.tunnelHost
    }

    func speed(for mode: MotionMode) -> Double {
        switch mode {
        case .walk: return walkSpeedMps
        case .run: return runSpeedMps
        case .cycle: return cycleSpeedMps
        case .drive: return driveSpeedMps
        }
    }

    var hasEnhancedSearchKey: Bool {
        !amapWebKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct SimulatedLocationSample: Equatable {
    let point: GeoPoint
    let altitudeMeters: Double
    let horizontalAccuracy: Double
    let courseDegrees: Double
    let speedMps: Double
    let timestamp: Date
}

enum MockSessionState: Equatable {
    case idle
    case running(RunningSnapshot)
    case error(String)

    struct RunningSnapshot: Equatable {
        var anchorPoint: GeoPoint
        var currentPoint: GeoPoint
        var anchorName: String
        var bearingDegrees: Double
        var speedMps: Double
        var altitudeMeters: Double
        var motionMode: MotionMode
        var isPaused: Bool
        var startedAt: Date
        var backendMode: InjectionBackendMode
    }

    var runningSnapshot: RunningSnapshot? {
        if case let .running(snap) = self { return snap }
        return nil
    }
}

struct JoystickVector: Equatable {
    var angleDegrees: Double = 0
    var magnitude: Double = 0

    var isActive: Bool { magnitude > 0.05 }
    static let zero = JoystickVector()
}

struct GeocodedPlace: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let address: String
    let category: String
    let point: GeoPoint
    let distanceMeters: Double?
    let source: String

    init(
        id: String = UUID().uuidString,
        name: String,
        address: String = "",
        category: String = "",
        point: GeoPoint,
        distanceMeters: Double? = nil,
        source: String = ""
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.category = category
        self.point = point.toWgs84()
        self.distanceMeters = distanceMeters
        self.source = source
    }
}

struct SavedPlace: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var address: String
    var point: GeoPoint
    var groupName: String = ""
    var pinned: Bool = false
    var createdAt: Date = Date()
}

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var address: String
    var point: GeoPoint
    var visitedAt: Date = Date()
}

struct AppReleaseInfo: Equatable {
    let versionName: String
    let tagName: String
    let releaseNotes: String
    let htmlUrl: String
    let ipaDownloadUrl: String?
    let ipaAssetName: String?
    let isNewer: Bool
}
