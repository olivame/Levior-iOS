import Foundation
import CoreLocation

enum CoordinateSystem: String, Codable, CaseIterable, Identifiable {
    case wgs84 = "WGS84"
    case gcj02 = "GCJ02"
    case bd09 = "BD09"

    var id: String { rawValue }

    var code: String {
        switch self {
        case .wgs84: return "WGS-84"
        case .gcj02: return "GCJ-02"
        case .bd09: return "BD-09"
        }
    }

    var label: String {
        switch self {
        case .wgs84: return "WGS-84（标准 GPS）"
        case .gcj02: return "GCJ-02（高德 / 腾讯）"
        case .bd09: return "BD-09（百度）"
        }
    }
}

struct GeoPoint: Codable, Equatable, Hashable {
    let latitude: Double
    let longitude: Double
    var system: CoordinateSystem = .wgs84

    static let defaultBeijing = GeoPoint(latitude: 39.908722, longitude: 116.397499, system: .wgs84)

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite &&
        (-90.0...90.0).contains(latitude) &&
        (-180.0...180.0).contains(longitude)
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func toWgs84() -> GeoPoint {
        CoordinateConverter.convert(self, to: .wgs84)
    }

    func toSystem(_ target: CoordinateSystem) -> GeoPoint {
        CoordinateConverter.convert(self, to: target)
    }

    func formatTabular(_ decimals: Int = 5) -> String {
        String(format: "%.*f, %.*f", decimals, latitude, decimals, longitude)
    }
}

enum CoordinateConverter {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323
    private static let xPi = Double.pi * 3000.0 / 180.0
    private static let earthRadiusMeters = 6_371_008.8

    static func isOutOfChina(lat: Double, lon: Double) -> Bool {
        if lon < 72.004 || lon > 137.8347 { return true }
        if lat < 0.8293 || lat > 55.8271 { return true }
        return false
    }

    static func convert(_ point: GeoPoint, to target: CoordinateSystem) -> GeoPoint {
        if point.system == target { return point }
        let wgs: (Double, Double)
        switch point.system {
        case .wgs84:
            wgs = (point.latitude, point.longitude)
        case .gcj02:
            wgs = gcj02ToWgs84(lat: point.latitude, lon: point.longitude)
        case .bd09:
            let gcj = bd09ToGcj02(lat: point.latitude, lon: point.longitude)
            wgs = gcj02ToWgs84(lat: gcj.0, lon: gcj.1)
        }

        switch target {
        case .wgs84:
            return GeoPoint(latitude: wgs.0, longitude: wgs.1, system: .wgs84)
        case .gcj02:
            let gcj = wgs84ToGcj02(lat: wgs.0, lon: wgs.1)
            return GeoPoint(latitude: gcj.0, longitude: gcj.1, system: .gcj02)
        case .bd09:
            let gcj = wgs84ToGcj02(lat: wgs.0, lon: wgs.1)
            let bd = gcj02ToBd09(lat: gcj.0, lon: gcj.1)
            return GeoPoint(latitude: bd.0, longitude: bd.1, system: .bd09)
        }
    }

    static func wgs84ToGcj02(lat: Double, lon: Double) -> (Double, Double) {
        if isOutOfChina(lat: lat, lon: lon) { return (lat, lon) }
        let d = delta(lat: lat, lon: lon)
        return (lat + d.0, lon + d.1)
    }

    /// 3-pass fixed-point iteration achieving sub-centimeter (< 0.01m) inverse accuracy.
    static func gcj02ToWgs84(lat: Double, lon: Double) -> (Double, Double) {
        if isOutOfChina(lat: lat, lon: lon) { return (lat, lon) }
        var wgsLat = lat
        var wgsLon = lon
        for _ in 0..<3 {
            let estGcj = wgs84ToGcj02(lat: wgsLat, lon: wgsLon)
            wgsLat += (lat - estGcj.0)
            wgsLon += (lon - estGcj.1)
        }
        return (wgsLat, wgsLon)
    }

    static func gcj02ToBd09(lat: Double, lon: Double) -> (Double, Double) {
        let z = sqrt(lon * lon + lat * lat) + 0.00002 * sin(lat * xPi)
        let theta = atan2(lat, lon) + 0.000003 * cos(lon * xPi)
        return (z * sin(theta) + 0.006, z * cos(theta) + 0.0065)
    }

    static func bd09ToGcj02(lat: Double, lon: Double) -> (Double, Double) {
        let x = lon - 0.0065
        let y = lat - 0.006
        let z = sqrt(x * x + y * y) - 0.00002 * sin(y * xPi)
        let theta = atan2(y, x) - 0.000003 * cos(x * xPi)
        return (z * sin(theta), z * cos(theta))
    }

    static func distanceMeters(_ aPoint: GeoPoint, _ bPoint: GeoPoint) -> Double {
        let p1 = aPoint.toWgs84()
        let p2 = bPoint.toWgs84()
        let dLat = (p2.latitude - p1.latitude) * .pi / 180.0
        let dLon = (p2.longitude - p1.longitude) * .pi / 180.0
        let lat1 = p1.latitude * .pi / 180.0
        let lat2 = p2.latitude * .pi / 180.0
        let sinLat = sin(dLat / 2.0)
        let sinLon = sin(dLon / 2.0)
        let h = sinLat * sinLat + cos(lat1) * cos(lat2) * sinLon * sinLon
        return 2.0 * earthRadiusMeters * asin(min(1.0, sqrt(max(0.0, h))))
    }

    static func offsetByMeters(from origin: GeoPoint, distanceMeters: Double, bearingDegrees: Double) -> GeoPoint {
        let wgs = origin.toWgs84()
        guard distanceMeters > 0.001 else { return wgs }
        let angularDist = distanceMeters / earthRadiusMeters
        let brng = bearingDegrees * .pi / 180.0
        let lat1 = wgs.latitude * .pi / 180.0
        let lon1 = wgs.longitude * .pi / 180.0

        let lat2 = asin(sin(lat1) * cos(angularDist) + cos(lat1) * sin(angularDist) * cos(brng))
        let lon2 = lon1 + atan2(
            sin(brng) * sin(angularDist) * cos(lat1),
            cos(angularDist) - sin(lat1) * sin(lat2)
        )
        return GeoPoint(
            latitude: lat2 * 180.0 / .pi,
            longitude: ((lon2 * 180.0 / .pi) + 540.0).truncatingRemainder(dividingBy: 360.0) - 180.0,
            system: .wgs84
        )
    }

    private static func delta(lat: Double, lon: Double) -> (Double, Double) {
        var dLat = transformLat(x: lon - 105.0, y: lat - 35.0)
        var dLon = transformLon(x: lon - 105.0, y: lat - 35.0)
        let radLat = lat / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return (dLat, dLon)
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}

enum CoordinateParser {
    static func parse(_ raw: String, system: CoordinateSystem = .wgs84) -> GeoPoint? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("geo:") {
            cleaned = String(cleaned.dropFirst(4)).components(separatedBy: "?").first ?? cleaned
        }
        let pattern = #"([+-]?\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        let matches = regex.matches(in: cleaned, range: nsRange)
        guard matches.count >= 2,
              let r0 = Range(matches[0].range, in: cleaned),
              let r1 = Range(matches[1].range, in: cleaned),
              let v0 = Double(cleaned[r0]),
              let v1 = Double(cleaned[r1]) else {
            return nil
        }

        // Smart order detection: if first value is in (90..180] and second in [-90..90], treat as (lon, lat)
        let (lat, lon): (Double, Double)
        if abs(v0) > 90.0 && abs(v0) <= 180.0 && abs(v1) <= 90.0 {
            lat = v1
            lon = v0
        } else {
            lat = v0
            lon = v1
        }
        let point = GeoPoint(latitude: lat, longitude: lon, system: system)
        return point.isValid ? point : nil
    }
}
