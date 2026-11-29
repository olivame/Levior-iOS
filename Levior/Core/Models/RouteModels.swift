import Foundation

enum RouteLoopMode: String, Codable, CaseIterable, Identifiable {
    case once = "ONCE"
    case loop = "LOOP"
    case pingPong = "PING_PONG"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .once: return "到达停止"
        case .loop: return "循环"
        case .pingPong: return "折返"
        }
    }
}

enum RouteProfile: String, Codable, CaseIterable, Identifiable {
    case walk = "WALK"
    case cycle = "CYCLE"
    case drive = "DRIVE"
    case direct = "DIRECT"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .walk: return "步行"
        case .cycle: return "骑行"
        case .drive: return "驾车"
        case .direct: return "自由折线"
        }
    }

    var osrmProfile: String {
        switch self {
        case .walk: return "foot"
        case .cycle: return "bike"
        case .drive: return "driving"
        case .direct: return "direct"
        }
    }

    var defaultMotionMode: MotionMode {
        switch self {
        case .walk, .direct: return .walk
        case .cycle: return .cycle
        case .drive: return .drive
        }
    }
}

struct SimulatedRoute: Codable, Equatable, Hashable {
    var name: String
    var waypoints: [GeoPoint]
    var totalDistanceMeters: Double
    var source: String = "路线规划"
    var waypointElevations: [Double] = []

    var isPlayable: Bool {
        waypoints.count >= 2 && totalDistanceMeters > 0.5
    }
}

struct RouteStop: Identifiable, Equatable {
    let id: UUID
    var point: GeoPoint?
    var name: String

    init(id: UUID = UUID(), point: GeoPoint? = nil, name: String = "") {
        self.id = id
        self.point = point?.toWgs84()
        self.name = name
    }
}

struct SavedRoute: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var route: SimulatedRoute
    var groupName: String = ""
    var pinned: Bool = false
    var createdAt: Date = Date()
}

struct RoutePlaybackState: Equatable {
    var route: SimulatedRoute
    var distanceTraveledMeters: Double = 0
    var speedMultiplier: Double = 1.0
    var loopMode: RouteLoopMode = .once
    var isReversing: Bool = false
    var isFinished: Bool = false

    var progress: Double {
        guard route.totalDistanceMeters > 0 else { return 0 }
        return min(1.0, max(0.0, distanceTraveledMeters / route.totalDistanceMeters))
    }
}

struct RouteSample: Equatable {
    let point: GeoPoint
    let bearingDegrees: Double
    let elevationMeters: Double?
}

enum RouteInterpolator {
    static func computeTotalDistance(_ points: [GeoPoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        var sum = 0.0
        for idx in 0..<(points.count - 1) {
            sum += CoordinateConverter.distanceMeters(points[idx], points[idx + 1])
        }
        return sum
    }

    static func bearingDegrees(from: GeoPoint, to: GeoPoint) -> Double {
        let a = from.toWgs84()
        let b = to.toWgs84()
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = (atan2(y, x) * 180.0 / .pi + 360.0).truncatingRemainder(dividingBy: 360.0)
        return deg.isFinite ? deg : 0.0
    }

    static func sample(route: SimulatedRoute, distanceMeters: Double, reversing: Bool = false) -> RouteSample {
        let pts = route.waypoints
        let eles = route.waypointElevations
        let hasEles = eles.count == pts.count && !pts.isEmpty
        guard let first = pts.first else {
            return RouteSample(point: .defaultBeijing, bearingDegrees: 0, elevationMeters: nil)
        }
        if pts.count == 1 || route.totalDistanceMeters <= 0 {
            return RouteSample(point: first.toWgs84(), bearingDegrees: 0, elevationMeters: hasEles ? eles.first : nil)
        }

        let clamped = min(route.totalDistanceMeters, max(0.0, distanceMeters))
        var acc = 0.0
        for idx in 0..<(pts.count - 1) {
            let a = pts[idx].toWgs84()
            let b = pts[idx + 1].toWgs84()
            let seg = CoordinateConverter.distanceMeters(a, b)
            if seg <= 0.001 { continue }
            if acc + seg >= clamped || idx == pts.count - 2 {
                let t = min(1.0, max(0.0, (clamped - acc) / seg))
                let lat = a.latitude + (b.latitude - a.latitude) * t
                let lon = a.longitude + (b.longitude - a.longitude) * t
                let brg = reversing ? bearingDegrees(from: b, to: a) : bearingDegrees(from: a, to: b)
                let ele: Double? = hasEles ? (eles[idx] + (eles[idx + 1] - eles[idx]) * t) : nil
                return RouteSample(
                    point: GeoPoint(latitude: lat, longitude: lon, system: .wgs84),
                    bearingDegrees: brg,
                    elevationMeters: ele
                )
            }
            acc += seg
        }
        let last = pts[pts.count - 1].toWgs84()
        let prev = pts[pts.count - 2].toWgs84()
        let brg = reversing ? bearingDegrees(from: last, to: prev) : bearingDegrees(from: prev, to: last)
        return RouteSample(point: last, bearingDegrees: brg, elevationMeters: hasEles ? eles.last : nil)
    }
}

enum GpxCodec {
    static func parse(_ xmlString: String, fallbackName: String = "GPX 轨迹") -> SimulatedRoute? {
        guard let data = xmlString.data(using: .utf8) else { return nil }
        let delegate = GpxXmlParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), delegate.points.count >= 2 else {
            return nil
        }
        let name = delegate.trackName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fallbackName
            : delegate.trackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let total = RouteInterpolator.computeTotalDistance(delegate.points)
        guard total > 0.5 else { return nil }
        return SimulatedRoute(
            name: name,
            waypoints: delegate.points,
            totalDistanceMeters: total,
            source: "GPX 轨迹",
            waypointElevations: delegate.allHaveElevation ? delegate.elevations : []
        )
    }

    static func encode(_ route: SimulatedRoute) -> String {
        let escapedName = escapeXml(route.name.isEmpty ? "Levior Route" : route.name)
        let hasEles = route.waypointElevations.count == route.waypoints.count
        var sb = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Levior iOS" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(escapedName)</name>
            <trkseg>

        """
        for (idx, raw) in route.waypoints.enumerated() {
            let wgs = raw.toWgs84()
            let lat = String(format: "%.6f", wgs.latitude)
            let lon = String(format: "%.6f", wgs.longitude)
            if hasEles, route.waypointElevations[idx].isFinite {
                let ele = String(format: "%.1f", route.waypointElevations[idx])
                sb += "      <trkpt lat=\"\(lat)\" lon=\"\(lon)\"><ele>\(ele)</ele></trkpt>\n"
            } else {
                sb += "      <trkpt lat=\"\(lat)\" lon=\"\(lon)\"/>\n"
            }
        }
        sb += """
            </trkseg>
          </trk>
        </gpx>
        """
        return sb
    }

    private static func escapeXml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private final class GpxXmlParserDelegate: NSObject, XMLParserDelegate {
    var trackName: String = ""
    var points: [GeoPoint] = []
    var elevations: [Double] = []
    var allHaveElevation: Bool = true

    private var currentElement: String = ""
    private var textBuffer: String = ""
    private var insidePointTag: String?
    private var pendingLat: Double?
    private var pendingLon: Double?
    private var pendingEle: Double?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        currentElement = tag
        textBuffer = ""
        if tag == "trkpt" || tag == "rtept" || tag == "wpt" {
            if let latStr = attributeDict["lat"], let lonStr = attributeDict["lon"],
               let lat = Double(latStr), let lon = Double(lonStr) {
                insidePointTag = tag
                pendingLat = lat
                pendingLon = lon
                pendingEle = nil
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = elementName.lowercased()
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag == "name" && insidePointTag == nil && trackName.isEmpty && !trimmed.isEmpty {
            trackName = trimmed
        } else if tag == "ele" && insidePointTag != nil {
            pendingEle = Double(trimmed)
        } else if tag == insidePointTag {
            if let lat = pendingLat, let lon = pendingLon {
                let pt = GeoPoint(latitude: lat, longitude: lon, system: .wgs84)
                if pt.isValid {
                    points.append(pt)
                    if let ele = pendingEle, ele.isFinite {
                        elevations.append(ele)
                    } else {
                        allHaveElevation = false
                    }
                }
            }
            insidePointTag = nil
            pendingLat = nil
            pendingLon = nil
            pendingEle = nil
        }
        textBuffer = ""
    }
}
