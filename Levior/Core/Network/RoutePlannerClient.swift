import Foundation
import MapKit

final class RoutePlannerClient {
    static let shared = RoutePlannerClient()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    func planMultiStopRoute(
        stops: [GeoPoint],
        profile: RouteProfile,
        amapKey: String,
        routeName: String
    ) async -> SimulatedRoute? {
        let cleanStops = stops.map { $0.toWgs84() }
        guard cleanStops.count >= 2 else { return nil }

        // 1. Direct freehand polyline mode
        if profile == .direct {
            let densified = densifyDirectPolyline(cleanStops)
            let dist = RouteInterpolator.computeTotalDistance(densified)
            guard dist > 0.5 else { return nil }
            let base = SimulatedRoute(
                name: routeName,
                waypoints: densified,
                totalDistanceMeters: dist,
                source: "自由折线"
            )
            return await enrichElevations(base)
        }

        // 2. AMap Direction API per leg when AMap Web Key is configured
        let cleanKey = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty,
           let amapRoute = await planViaAmap(stops: cleanStops, profile: profile, apiKey: cleanKey, routeName: routeName) {
            return await enrichElevations(amapRoute)
        }

        // 3. Key-free Apple MKDirections (AutoNavi road network in Mainland China!)
        if let mkRoute = await planViaMapKit(stops: cleanStops, profile: profile, routeName: routeName) {
            return await enrichElevations(mkRoute)
        }

        // 4. OSRM global fallback
        if let osrmRoute = await planViaOsrm(stops: cleanStops, profile: profile, routeName: routeName) {
            return await enrichElevations(osrmRoute)
        }

        // 5. Offline straight-line fallback
        let fallbackPts = densifyDirectPolyline(cleanStops)
        let fallbackDist = RouteInterpolator.computeTotalDistance(fallbackPts)
        guard fallbackDist > 0.5 else { return nil }
        let fallback = SimulatedRoute(
            name: routeName,
            waypoints: fallbackPts,
            totalDistanceMeters: fallbackDist,
            source: "直线插值"
        )
        return await enrichElevations(fallback)
    }

    private func planViaAmap(
        stops: [GeoPoint],
        profile: RouteProfile,
        apiKey: String,
        routeName: String
    ) async -> SimulatedRoute? {
        var merged: [GeoPoint] = []
        for idx in 0..<(stops.count - 1) {
            guard let leg = await fetchAmapLeg(start: stops[idx], end: stops[idx + 1], profile: profile, apiKey: apiKey) else {
                return nil
            }
            if merged.isEmpty {
                merged.append(contentsOf: leg)
            } else {
                merged.append(contentsOf: leg.dropFirst())
            }
        }
        let dist = RouteInterpolator.computeTotalDistance(merged)
        guard merged.count >= 2, dist > 0.5 else { return nil }
        return SimulatedRoute(
            name: routeName,
            waypoints: merged,
            totalDistanceMeters: dist,
            source: "高德路线"
        )
    }

    private func fetchAmapLeg(start: GeoPoint, end: GeoPoint, profile: RouteProfile, apiKey: String) async -> [GeoPoint]? {
        let s = start.toSystem(.gcj02)
        let e = end.toSystem(.gcj02)
        let originStr = String(format: "%.6f,%.6f", s.longitude, s.latitude)
        let destStr = String(format: "%.6f,%.6f", e.longitude, e.latitude)

        let endpoint: String
        switch profile {
        case .walk, .direct: endpoint = "https://restapi.amap.com/v3/direction/walking"
        case .cycle: endpoint = "https://restapi.amap.com/v4/direction/bicycling"
        case .drive: endpoint = "https://restapi.amap.com/v3/direction/driving"
        }

        var comps = URLComponents(string: endpoint)
        comps?.queryItems = [
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "origin", value: originStr),
            URLQueryItem(name: "destination", value: destStr)
        ]
        guard let url = comps?.url,
              let (data, _) = try? await session.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let steps: [[String: Any]]?
        if profile == .cycle {
            let dataObj = root["data"] as? [String: Any]
            let paths = dataObj?["paths"] as? [[String: Any]]
            steps = paths?.first?["steps"] as? [[String: Any]]
        } else {
            let routeObj = root["route"] as? [String: Any]
            let paths = routeObj?["paths"] as? [[String: Any]]
            steps = paths?.first?["steps"] as? [[String: Any]]
        }
        guard let validSteps = steps, !validSteps.isEmpty else { return nil }

        var pts: [GeoPoint] = []
        for step in validSteps {
            guard let poly = step["polyline"] as? String else { continue }
            for pair in poly.split(separator: ";") {
                let xy = pair.split(separator: ",")
                if xy.count == 2, let lon = Double(xy[0]), let lat = Double(xy[1]) {
                    let wgs = GeoPoint(latitude: lat, longitude: lon, system: .gcj02).toWgs84()
                    if pts.last != wgs { pts.append(wgs) }
                }
            }
        }
        return pts.count >= 2 ? pts : nil
    }

    private func planViaMapKit(
        stops: [GeoPoint],
        profile: RouteProfile,
        routeName: String
    ) async -> SimulatedRoute? {
        var merged: [GeoPoint] = []
        for idx in 0..<(stops.count - 1) {
            let a = stops[idx]
            let b = stops[idx + 1]
            let aMap = CoordinateConverter.isOutOfChina(lat: a.latitude, lon: a.longitude) ? a : a.toSystem(.gcj02)
            let bMap = CoordinateConverter.isOutOfChina(lat: b.latitude, lon: b.longitude) ? b : b.toSystem(.gcj02)

            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: aMap.clCoordinate))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: bMap.clCoordinate))
            switch profile {
            case .walk, .direct, .cycle:
                req.transportType = .walking
            case .drive:
                req.transportType = .automobile
            }

            let dir = MKDirections(request: req)
            guard let resp = try? await dir.calculate(),
                  let route = resp.routes.first else {
                return nil
            }
            let count = route.polyline.pointCount
            guard count >= 2 else { return nil }
            var coords = Array(repeating: kCLLocationCoordinate2DInvalid, count: count)
            route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
            let legPts: [GeoPoint] = coords.compactMap { c in
                guard CLLocationCoordinate2DIsValid(c) else { return nil }
                let sys: CoordinateSystem = CoordinateConverter.isOutOfChina(lat: c.latitude, lon: c.longitude) ? .wgs84 : .gcj02
                return GeoPoint(latitude: c.latitude, longitude: c.longitude, system: sys).toWgs84()
            }
            guard legPts.count >= 2 else { return nil }
            if merged.isEmpty {
                merged.append(contentsOf: legPts)
            } else {
                merged.append(contentsOf: legPts.dropFirst())
            }
        }
        let dist = RouteInterpolator.computeTotalDistance(merged)
        guard merged.count >= 2, dist > 0.5 else { return nil }
        return SimulatedRoute(
            name: routeName,
            waypoints: merged,
            totalDistanceMeters: dist,
            source: "Apple 道路"
        )
    }

    private func planViaOsrm(
        stops: [GeoPoint],
        profile: RouteProfile,
        routeName: String
    ) async -> SimulatedRoute? {
        let coordsPart = stops.map { String(format: "%.6f,%.6f", $0.longitude, $0.latitude) }.joined(separator: ";")
        guard let url = URL(string: "https://router.project-osrm.org/route/v1/\(profile.osrmProfile)/\(coordsPart)?overview=full&geometries=geojson") else {
            return nil
        }
        guard let (data, _) = try? await session.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let routes = root["routes"] as? [[String: Any]],
              let geom = routes.first?["geometry"] as? [String: Any],
              let coords = geom["coordinates"] as? [[NSNumber]] else {
            return nil
        }
        let pts: [GeoPoint] = coords.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return GeoPoint(latitude: pair[1].doubleValue, longitude: pair[0].doubleValue, system: .wgs84)
        }
        let dist = RouteInterpolator.computeTotalDistance(pts)
        guard pts.count >= 2, dist > 0.5 else { return nil }
        return SimulatedRoute(name: routeName, waypoints: pts, totalDistanceMeters: dist, source: "OSRM 道路")
    }

    private func densifyDirectPolyline(_ stops: [GeoPoint]) -> [GeoPoint] {
        var out: [GeoPoint] = []
        for idx in 0..<(stops.count - 1) {
            let a = stops[idx].toWgs84()
            let b = stops[idx + 1].toWgs84()
            let segDist = CoordinateConverter.distanceMeters(a, b)
            let steps = min(60, max(1, Int(segDist / 30.0)))
            for s in 0..<steps {
                let t = Double(s) / Double(steps)
                out.append(
                    GeoPoint(
                        latitude: a.latitude + (b.latitude - a.latitude) * t,
                        longitude: a.longitude + (b.longitude - a.longitude) * t,
                        system: .wgs84
                    )
                )
            }
        }
        if let last = stops.last?.toWgs84() {
            out.append(last)
        }
        return out
    }

    private func enrichElevations(_ route: SimulatedRoute) async -> SimulatedRoute {
        let pts = route.waypoints
        guard pts.count >= 2 else { return route }
        let maxSamples = 40
        if pts.count <= maxSamples {
            if let eles = await GeocodingClient.shared.fetchElevations(for: pts), eles.count == pts.count {
                var r = route
                r.waypointElevations = eles
                return r
            }
            return route
        }

        var sampleIndices: [Int] = []
        for i in 0..<maxSamples {
            let idx = Int(round(Double(i) * Double(pts.count - 1) / Double(maxSamples - 1)))
            if sampleIndices.last != idx { sampleIndices.append(idx) }
        }
        let samplePts = sampleIndices.map { pts[$0] }
        guard let sampleEles = await GeocodingClient.shared.fetchElevations(for: samplePts),
              sampleEles.count == sampleIndices.count else {
            return route
        }

        var full = Array(repeating: sampleEles[0], count: pts.count)
        for seg in 0..<(sampleIndices.count - 1) {
            let startIdx = sampleIndices[seg]
            let endIdx = sampleIndices[seg + 1]
            let startEle = sampleEles[seg]
            let endEle = sampleEles[seg + 1]
            let span = max(1, endIdx - startIdx)
            for k in startIdx...endIdx {
                let t = Double(k - startIdx) / Double(span)
                full[k] = startEle + (endEle - startEle) * t
            }
        }
        var updated = route
        updated.waypointElevations = full
        return updated
    }
}
