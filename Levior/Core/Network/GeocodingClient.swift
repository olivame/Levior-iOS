import Foundation
import MapKit
import CoreLocation

/// China-Direct-First multi-engine geocoding & reverse-geocoding pipeline (1:1 port of Android `CompositeGeocodingService`):
/// 0. 0ms local coordinate & shared-map-link parser.
/// 1. AMap Web API (`inputtips` for live suggest, `place/text` for full search) / Tianditu API when user configures a free Key.
/// 2. Key-Free Mainland China Direct parallel stack (zero VPN required):
///    - Apple MKLocalSearch (AutoNavi-backed in Mainland China, bounded + broad fallback)
///    - Photon (photon.komoot.io) for China-direct free search & BigDataCloud for zh-CN reverse geocode
///    - Fast-capped (3.0s) parallel Nominatim + ArcGIS World GeocodeServer (`langCode=ZH`) boost
///    - 0ms ChinaOfflineGazetteer fallback
final class GeocodingClient {
    static let shared = GeocodingClient()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Levior-iOS/1.0 (https://github.com/olivame/Levior-iOS)",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"
        ]
        return URLSession(configuration: cfg)
    }()

    private let photonSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 2.0
        cfg.timeoutIntervalForResource = 2.2
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Levior-iOS/1.0 (https://github.com/olivame/Levior-iOS)",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"
        ]
        return URLSession(configuration: cfg)
    }()

    private let fastOverseasSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 1.6
        cfg.timeoutIntervalForResource = 1.8
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Levior-iOS/1.0 (https://github.com/olivame/Levior-iOS)",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"
        ]
        return URLSession(configuration: cfg)
    }()

    // MARK: - Live Autocomplete Suggest (typing) & Full Search (submit)

    func suggest(
        query: String,
        biasCenter: GeoPoint,
        amapKey: String,
        tiandituToken: String,
        onPartial: (@Sendable ([GeocodedPlace]) -> Void)? = nil
    ) async -> [GeocodedPlace] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        if let direct = parseLocalCoordinate(q, biasCenter: biasCenter) {
            return [direct]
        }

        if looksLikeShareText(q), let shared = await resolveShareText(q, biasCenter: biasCenter) {
            return [shared]
        }

        let cleanAmap = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAmap.isEmpty {
            let tips = await searchAmapInputTips(query: q, biasCenter: biasCenter, apiKey: cleanAmap)
            if !tips.isEmpty { return tips }
            let poi = await searchAmapText(query: q, biasCenter: biasCenter, apiKey: cleanAmap)
            if !poi.isEmpty { return poi }
        }

        let cleanTdt = tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTdt.isEmpty {
            let tdt = await searchTianditu(query: q, biasCenter: biasCenter, token: cleanTdt)
            if !tdt.isEmpty { return tdt }
        }

        return await searchChinaFirstFree(query: q, biasCenter: biasCenter, onPartial: onPartial)
    }

    func search(
        query: String,
        biasCenter: GeoPoint,
        amapKey: String,
        tiandituToken: String,
        onPartial: (@Sendable ([GeocodedPlace]) -> Void)? = nil
    ) async -> [GeocodedPlace] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        if let direct = parseLocalCoordinate(q, biasCenter: biasCenter) {
            return [direct]
        }

        if looksLikeShareText(q), let shared = await resolveShareText(q, biasCenter: biasCenter) {
            return [shared]
        }

        let cleanAmap = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAmap.isEmpty {
            let amapList = await searchAmapText(query: q, biasCenter: biasCenter, apiKey: cleanAmap)
            if !amapList.isEmpty { return amapList }
            let tips = await searchAmapInputTips(query: q, biasCenter: biasCenter, apiKey: cleanAmap)
            if !tips.isEmpty { return tips }
        }

        let cleanTdt = tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTdt.isEmpty {
            let tdtList = await searchTianditu(query: q, biasCenter: biasCenter, token: cleanTdt)
            if !tdtList.isEmpty { return tdtList }
        }

        return await searchChinaFirstFree(query: q, biasCenter: biasCenter, onPartial: onPartial)
    }

    private func parseLocalCoordinate(_ input: String, biasCenter: GeoPoint) -> GeocodedPlace? {
        guard let parsed = CoordinateParser.parse(input, system: .wgs84) else { return nil }
        return GeocodedPlace(
            id: "coord_\(parsed.latitude)_\(parsed.longitude)",
            name: "坐标直达",
            address: parsed.formatTabular(5),
            category: "经纬度",
            point: parsed,
            distanceMeters: CoordinateConverter.distanceMeters(biasCenter, parsed),
            source: "本地解析"
        )
    }

    // MARK: - Key-Free Mainland China Progressive Two-Phase Multi-Engine Pipeline

    private func searchChinaFirstFree(
        query: String,
        biasCenter: GeoPoint,
        onPartial: (@Sendable ([GeocodedPlace]) -> Void)? = nil
    ) async -> [GeocodedPlace] {
        let offline = ChinaOfflineGazetteer.match(query: query, biasCenter: biasCenter)

        // Phase 1 (~250-450ms): Fast AutoNavi-backed MKLocalSearch + 0ms offline gazetteer -> immediate UI paint!
        let mkResults = await searchMapKit(query: query, biasCenter: biasCenter)
        let phase1 = Array(deduplicateAndRank(mkResults + offline, query: query, biasCenter: biasCenter).prefix(12))
        if !phase1.isEmpty {
            onPartial?(phase1)
        }
        if phase1.count >= 8 || Task.isCancelled {
            return phase1
        }

        // Phase 2 (~350-900ms, capped <= 2.0s): Rich AutoNavi MKLocalSearchCompleter + China-Direct Photon (+ ArcGIS if still sparse)
        async let completerTask = searchMapKitCompleterResolved(query: query, biasCenter: biasCenter, maxResolve: 6)
        async let photonTask = searchPhoton(query: query, biasCenter: biasCenter)
        let needArcGis = phase1.count < 3
        async let arcgisTask = needArcGis ? searchArcGis(query: query, biasCenter: biasCenter) : []

        let (compResults, photonResults, arcgisResults) = await (completerTask, photonTask, arcgisTask)
        var merged: [GeocodedPlace] = []
        merged.append(contentsOf: mkResults)
        merged.append(contentsOf: compResults)
        merged.append(contentsOf: photonResults)
        merged.append(contentsOf: arcgisResults)
        merged.append(contentsOf: offline)

        return Array(deduplicateAndRank(merged, query: query, biasCenter: biasCenter).prefix(12))
    }

    // MARK: - AMap Web Service (InputTips + Place Text)

    private func searchAmapInputTips(query: String, biasCenter: GeoPoint, apiKey: String) async -> [GeocodedPlace] {
        let gcjCenter = biasCenter.toSystem(.gcj02)
        var comps = URLComponents(string: "https://restapi.amap.com/v3/assistant/inputtips")
        comps?.queryItems = [
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "keywords", value: query),
            URLQueryItem(name: "datatype", value: "poi"),
            URLQueryItem(name: "location", value: String(format: "%.6f,%.6f", gcjCenter.longitude, gcjCenter.latitude))
        ]
        guard let url = comps?.url,
              let (data, _) = try? await session.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["status"] as? String) == "1",
              let tips = root["tips"] as? [[String: Any]] else {
            return []
        }

        return tips.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty,
                  let locStr = item["location"] as? String,
                  let wgs = Self.parseAmapLocation(locStr) else { return nil }
            let district = (item["district"] as? String) ?? ""
            let addr = (item["address"] as? String) ?? ""
            let fullAddr = [district, addr].filter { !$0.isEmpty }.joined(separator: " · ")
            return GeocodedPlace(
                id: (item["id"] as? String) ?? UUID().uuidString,
                name: name,
                address: fullAddr,
                category: Self.inferCategoryFromName(name, fallback: "地点"),
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "高德"
            )
        }
    }

    private func searchAmapText(query: String, biasCenter: GeoPoint, apiKey: String) async -> [GeocodedPlace] {
        let gcjCenter = biasCenter.toSystem(.gcj02)
        var comps = URLComponents(string: "https://restapi.amap.com/v3/place/text")
        comps?.queryItems = [
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "keywords", value: query),
            URLQueryItem(name: "location", value: String(format: "%.6f,%.6f", gcjCenter.longitude, gcjCenter.latitude)),
            URLQueryItem(name: "offset", value: "15"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "extensions", value: "base")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await session.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["status"] as? String) == "1",
              let pois = root["pois"] as? [[String: Any]] else {
            return []
        }

        return pois.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty,
                  let locStr = item["location"] as? String,
                  let wgs = Self.parseAmapLocation(locStr) else { return nil }
            let city = (item["cityname"] as? String) ?? ""
            let ad = (item["adname"] as? String) ?? ""
            let addr = (item["address"] as? String) ?? ""
            let district = Array(NSOrderedSet(array: [city, ad].filter { !$0.isEmpty }))
                .compactMap { $0 as? String }
                .joined()
            let fullAddr = [district, addr].filter { !$0.isEmpty }.joined(separator: " · ")
            let typeRaw = (item["type"] as? String) ?? ""
            let cat = typeRaw.split(separator: ";").last.map(String.init) ?? Self.inferCategoryFromName(name, fallback: "")
            return GeocodedPlace(
                id: (item["id"] as? String) ?? UUID().uuidString,
                name: name,
                address: fullAddr,
                category: cat,
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "高德"
            )
        }
    }

    // MARK: - Tianditu Official REST API (Viewport-biased + Nationwide Fallback)

    private func searchTianditu(query: String, biasCenter: GeoPoint, token: String) async -> [GeocodedPlace] {
        let c = biasCenter.toWgs84()
        let localBound = String(format: "%.4f,%.4f,%.4f,%.4f", c.longitude - 1.5, c.latitude - 1.5, c.longitude + 1.5, c.latitude + 1.5)
        let local = await queryTianditu(query: query, mapBound: localBound, biasCenter: biasCenter, token: token)
        if !local.isEmpty { return local }
        return await queryTianditu(query: query, mapBound: "73.0,18.0,135.0,54.0", biasCenter: biasCenter, token: token)
    }

    private func queryTianditu(query: String, mapBound: String, biasCenter: GeoPoint, token: String) async -> [GeocodedPlace] {
        let postObj: [String: Any] = [
            "keyWord": query,
            "level": "12",
            "mapBound": mapBound,
            "queryType": "1",
            "start": "0",
            "count": "12"
        ]
        guard let postData = try? JSONSerialization.data(withJSONObject: postObj),
              let postStr = String(data: postData, encoding: .utf8) else { return [] }
        var comps = URLComponents(string: "https://api.tianditu.gov.cn/v2/search")
        comps?.queryItems = [
            URLQueryItem(name: "postStr", value: postStr),
            URLQueryItem(name: "type", value: "query"),
            URLQueryItem(name: "tk", value: token)
        ]
        guard let url = comps?.url,
              let (data, _) = try? await session.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pois = root["pois"] as? [[String: Any]] else {
            return []
        }

        return pois.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty,
                  let lonlat = item["lonlat"] as? String else { return nil }
            let parts = lonlat.replacingOccurrences(of: " ", with: ",").split(separator: ",")
            guard parts.count >= 2,
                  let lon = Double(parts[0]),
                  let lat = Double(parts[1]) else { return nil }
            let wgs = GeoPoint(latitude: lat, longitude: lon, system: .wgs84)
            guard wgs.isValid else { return nil }
            let district = (item["county"] as? String) ?? ""
            let addr = (item["address"] as? String) ?? ""
            let fullAddr = [district, addr].filter { !$0.isEmpty }.joined(separator: " · ")
            return GeocodedPlace(
                name: name,
                address: fullAddr,
                category: (item["typeName"] as? String) ?? Self.inferCategoryFromName(name, fallback: "天地图"),
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "天地图"
            )
        }
    }

    // MARK: - Apple MKLocalSearch (AutoNavi CN Data, Local + Cross-City Broad Fallback)

    private func searchMapKit(query: String, biasCenter: GeoPoint) async -> [GeocodedPlace] {
        // Single fast AutoNavi-backed MKLocalSearch with 120km soft bias (returns both local POIs & cross-city landmarks in 1 roundtrip)
        let items = await runMapKitSearch(query: query, biasCenter: biasCenter, boundedMeters: 120_000)
        if !items.isEmpty {
            return items
        }
        return await runMapKitSearch(query: query, biasCenter: biasCenter, boundedMeters: nil)
    }

    private func mapItemToPlace(_ item: MKMapItem, biasCenter: GeoPoint) -> GeocodedPlace? {
        let coord = item.placemark.coordinate
        guard CLLocationCoordinate2DIsValid(coord) else { return nil }
        let sys: CoordinateSystem = CoordinateConverter.isOutOfChina(lat: coord.latitude, lon: coord.longitude)
            ? .wgs84
            : .gcj02
        let wgs = GeoPoint(latitude: coord.latitude, longitude: coord.longitude, system: sys).toWgs84()
        guard wgs.isValid else { return nil }
        let title = item.name ?? item.placemark.name ?? "未知地点"
        let rawParts = [
            item.placemark.locality,
            item.placemark.subLocality,
            item.placemark.thoroughfare,
            item.placemark.subThoroughfare
        ].compactMap { $0 }.filter { !$0.isEmpty && $0 != title }
        var uniqueParts: [String] = []
        for p in rawParts where !uniqueParts.contains(p) { uniqueParts.append(p) }
        let cleanAddr = uniqueParts.joined(separator: " · ")
        let mappedCat = Self.mapApplePoiCategory(item.pointOfInterestCategory)
        return GeocodedPlace(
            name: title,
            address: cleanAddr,
            category: Self.inferCategoryFromName(title, fallback: mappedCat),
            point: wgs,
            distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
            source: "系统地图"
        )
    }

    private func runMapKitSearch(query: String, biasCenter: GeoPoint, boundedMeters: Double?) async -> [GeocodedPlace] {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        if let meters = boundedMeters {
            let biasForMapKit = CoordinateConverter.isOutOfChina(lat: biasCenter.latitude, lon: biasCenter.longitude)
                ? biasCenter
                : biasCenter.toSystem(.gcj02)
            req.region = MKCoordinateRegion(
                center: biasForMapKit.clCoordinate,
                latitudinalMeters: meters,
                longitudinalMeters: meters
            )
        }
        let search = MKLocalSearch(request: req)
        guard let resp = try? await search.start() else { return [] }
        return resp.mapItems.compactMap { mapItemToPlace($0, biasCenter: biasCenter) }
    }

    /// Uses Apple's AutoNavi-backed `MKLocalSearchCompleter` to fetch rich Chinese POI autocomplete suggestions,
    /// then resolves top suggestions in parallel into coordinate-bearing `GeocodedPlace` entries.
    private func searchMapKitCompleterResolved(
        query: String,
        biasCenter: GeoPoint,
        maxResolve: Int
    ) async -> [GeocodedPlace] {
        let biasForMapKit = CoordinateConverter.isOutOfChina(lat: biasCenter.latitude, lon: biasCenter.longitude)
            ? biasCenter
            : biasCenter.toSystem(.gcj02)
        let region = MKCoordinateRegion(
            center: biasForMapKit.clCoordinate,
            latitudinalMeters: 120_000,
            longitudinalMeters: 120_000
        )

        let completions = await MKCompleterFetcher.fetch(query: query, region: region, timeoutMs: 1_200)
        guard !completions.isEmpty else { return [] }

        // Keep concrete POI/address completions (skip generic "附近搜索" category prompts)
        let concrete = completions.filter { !$0.title.isEmpty && $0.subtitle != "附近搜索" }
        let slice = Array(concrete.prefix(maxResolve))
        guard !slice.isEmpty else { return [] }

        return await withTaskGroup(of: [GeocodedPlace].self) { group in
            for comp in slice {
                group.addTask { [self] in
                    let req = MKLocalSearch.Request(completion: comp)
                    let search = MKLocalSearch(request: req)
                    guard let resp = try? await search.start() else { return [] }
                    return resp.mapItems.prefix(2).compactMap { self.mapItemToPlace($0, biasCenter: biasCenter) }
                }
            }
            var collected: [GeocodedPlace] = []
            for await batch in group {
                collected.append(contentsOf: batch)
            }
            return collected
        }
    }

    // MARK: - China-Direct Free Fallbacks (Photon + Fast-Capped ArcGIS & Nominatim)

    private func searchPhoton(query: String, biasCenter: GeoPoint) async -> [GeocodedPlace] {
        let c = biasCenter.toWgs84()
        var comps = URLComponents(string: "https://photon.komoot.io/api/")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "lat", value: String(format: "%.5f", c.latitude)),
            URLQueryItem(name: "lon", value: String(format: "%.5f", c.longitude)),
            URLQueryItem(name: "location_bias_scale", value: "0.25")
        ]
        guard let url = comps?.url,
              let (data, resp) = try? await photonSession.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else {
            return []
        }

        return features.compactMap { elem in
            guard let geom = elem["geometry"] as? [String: Any],
                  let coords = geom["coordinates"] as? [NSNumber], coords.count >= 2,
                  let props = elem["properties"] as? [String: Any] else { return nil }
            let lon = coords[0].doubleValue
            let lat = coords[1].doubleValue
            let wgs = GeoPoint(latitude: lat, longitude: lon, system: .wgs84)
            guard wgs.isValid else { return nil }

            let name = ((props["name"] as? String) ?? (props["street"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }

            let rawParts = [
                props["state"] as? String,
                props["county"] as? String,
                props["city"] as? String,
                props["district"] as? String,
                props["street"] as? String
            ].compactMap { $0 }.filter { !$0.isEmpty && $0 != name }
            var unique: [String] = []
            for p in rawParts where !unique.contains(p) { unique.append(p) }

            let osmCat = Self.mapOsmCategory(
                key: (props["osm_key"] as? String) ?? "",
                value: (props["osm_value"] as? String) ?? ""
            )
            return GeocodedPlace(
                name: name,
                address: unique.joined(separator: " · "),
                category: Self.inferCategoryFromName(name, fallback: osmCat),
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "基础搜索"
            )
        }
    }

    private func searchArcGis(query: String, biasCenter: GeoPoint) async -> [GeocodedPlace] {
        let c = biasCenter.toWgs84()
        var comps = URLComponents(string: "https://geocode.arcgis.com/arcgis/rest/services/World/GeocodeServer/findAddressCandidates")
        comps?.queryItems = [
            URLQueryItem(name: "SingleLine", value: query),
            URLQueryItem(name: "outFields", value: "PlaceName,Place_addr,Type,City,Subregion"),
            URLQueryItem(name: "maxLocations", value: "6"),
            URLQueryItem(name: "langCode", value: "ZH"),
            URLQueryItem(name: "f", value: "pjson"),
            URLQueryItem(name: "location", value: String(format: "%.5f,%.5f", c.longitude, c.latitude))
        ]
        guard let url = comps?.url,
              let (data, resp) = try? await fastOverseasSession.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]] else {
            return []
        }

        return candidates.compactMap { obj in
            guard let loc = obj["location"] as? [String: Any],
                  let lat = (loc["y"] as? NSNumber)?.doubleValue,
                  let lon = (loc["x"] as? NSNumber)?.doubleValue else { return nil }
            let wgs = GeoPoint(latitude: lat, longitude: lon, system: .wgs84)
            guard wgs.isValid else { return nil }
            let attrs = obj["attributes"] as? [String: Any]
            let addr = (obj["address"] as? String) ?? ""
            let placeName = ((attrs?["PlaceName"] as? String) ?? "").isEmpty ? addr : ((attrs?["PlaceName"] as? String) ?? "")
            guard !placeName.isEmpty else { return nil }
            let placeAddr = (attrs?["Place_addr"] as? String) ?? ""
            let city = (attrs?["City"] as? String) ?? ""
            let sub = (attrs?["Subregion"] as? String) ?? ""
            let cleanAddr = !placeAddr.isEmpty ? placeAddr : [city, sub, addr].filter { !$0.isEmpty && $0 != placeName }.joined(separator: " · ")
            let arcCat = Self.mapArcGisCategory((attrs?["Type"] as? String) ?? "")
            return GeocodedPlace(
                name: placeName,
                address: cleanAddr,
                category: Self.inferCategoryFromName(placeName, fallback: arcCat),
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "基础搜索"
            )
        }
    }

    private func searchNominatim(query: String, biasCenter: GeoPoint) async -> [GeocodedPlace] {
        let c = biasCenter.toWgs84()
        let span = 0.35
        let box = String(format: "%.4f,%.4f,%.4f,%.4f", c.longitude - span, c.latitude + span, c.longitude + span, c.latitude - span)
        var comps = URLComponents(string: "https://nominatim.openstreetmap.org/search")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "limit", value: "8"),
            URLQueryItem(name: "addressdetails", value: "1"),
            URLQueryItem(name: "accept-language", value: "zh-CN"),
            URLQueryItem(name: "viewbox", value: box)
        ]
        guard let url = comps?.url,
              let (data, resp) = try? await fastOverseasSession.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return items.compactMap { obj in
            guard let latStr = obj["lat"] as? String, let lat = Double(latStr),
                  let lonStr = obj["lon"] as? String, let lon = Double(lonStr) else { return nil }
            let wgs = GeoPoint(latitude: lat, longitude: lon, system: .wgs84)
            guard wgs.isValid else { return nil }
            let display = (obj["display_name"] as? String) ?? ""
            let rawName = (obj["name"] as? String) ?? ""
            let name = rawName.isEmpty ? (display.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "") : rawName
            guard !name.isEmpty else { return nil }
            let addrObj = obj["address"] as? [String: Any]
            let city = (addrObj?["city"] as? String) ?? (addrObj?["state"] as? String) ?? ""
            let district = (addrObj?["city_district"] as? String) ?? (addrObj?["county"] as? String) ?? (addrObj?["suburb"] as? String) ?? ""
            let road = (addrObj?["road"] as? String) ?? ""
            let parts = [city, district, road].filter { !$0.isEmpty && $0 != name }
            let cleanAddr = parts.isEmpty ? display : parts.joined(separator: " · ")
            let osmCat = Self.mapOsmCategory(
                key: (obj["category"] as? String) ?? "",
                value: (obj["type"] as? String) ?? ""
            )
            return GeocodedPlace(
                name: name,
                address: cleanAddr,
                category: Self.inferCategoryFromName(name, fallback: osmCat),
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "OSM"
            )
        }
    }

    // MARK: - Deduplication, Ranking & Category Normalization

    private func deduplicateAndRank(_ items: [GeocodedPlace], query: String, biasCenter: GeoPoint) -> [GeocodedPlace] {
        let qLower = query.lowercased()
        func matchScore(_ name: String) -> Int {
            let n = name.lowercased()
            if n == qLower { return 3 }
            if n.hasPrefix(qLower) { return 2 }
            if n.contains(qLower) { return 1 }
            return 0
        }

        let sorted = items.sorted { a, b in
            let sa = matchScore(a.name)
            let sb = matchScore(b.name)
            if sa != sb { return sa > sb }
            return (a.distanceMeters ?? .greatestFiniteMagnitude) < (b.distanceMeters ?? .greatestFiniteMagnitude)
        }

        var result: [GeocodedPlace] = []
        for candidate in sorted {
            let isDup = result.contains { existing in
                existing.name.caseInsensitiveCompare(candidate.name) == .orderedSame &&
                CoordinateConverter.distanceMeters(existing.point, candidate.point) < 120.0
            }
            if !isDup {
                result.append(candidate)
            }
        }
        return result
    }

    private static func parseAmapLocation(_ locStr: String) -> GeoPoint? {
        let parts = locStr.split(separator: ",")
        guard parts.count == 2,
              let lon = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let lat = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        let gcj = GeoPoint(latitude: lat, longitude: lon, system: .gcj02)
        return gcj.isValid ? gcj.toWgs84() : nil
    }

    private static func inferCategoryFromName(_ name: String, fallback: String) -> String {
        if name.contains("地铁") { return "地铁站" }
        if name.contains("火车站") || name.contains("高铁") { return "火车站" }
        if name.contains("机场") { return "机场" }
        if name.contains("公园") { return "公园" }
        if name.contains("医院") { return "医院" }
        if name.contains("广场") || name.contains("商场") || name.contains("购物") { return "商场" }
        if name.contains("大学") || name.contains("学院") { return "院校" }
        return fallback
    }

    private static func mapApplePoiCategory(_ cat: MKPointOfInterestCategory?) -> String {
        guard let cat else { return "" }
        switch cat {
        case .publicTransport: return "地铁/车站"
        case .airport: return "机场"
        case .park, .nationalPark: return "公园"
        case .hospital, .pharmacy: return "医院"
        case .store: return "商场"
        case .university, .school: return "院校"
        case .hotel: return "酒店"
        case .restaurant, .cafe, .bakery, .foodMarket: return "餐饮"
        case .museum, .theater, .amusementPark, .zoo, .aquarium: return "景点"
        case .bank, .atm: return "银行"
        case .gasStation, .evCharger, .parking: return "交通"
        default:
            let raw = cat.rawValue.lowercased()
            if raw.contains("landmark") { return "地标" }
            return ""
        }
    }

    private static func mapOsmCategory(key: String, value: String) -> String {
        switch value {
        case "station", "subway_entrance", "halt", "tram_stop": return "地铁/车站"
        case "mall", "supermarket", "department_store": return "商场"
        case "park", "garden", "nature_reserve": return "公园"
        case "hospital", "clinic": return "医疗"
        case "university", "school", "college": return "院校"
        case "hotel", "hostel": return "酒店"
        case "restaurant", "cafe", "fast_food": return "餐饮"
        default:
            if key == "highway" { return "道路" }
            if key == "place" { return "地名" }
            return ""
        }
    }

    private static func mapArcGisCategory(_ type: String) -> String {
        let t = type.lowercased()
        if t.contains("metro") || t.contains("subway") { return "地铁站" }
        if t.contains("train") || t.contains("rail") { return "火车站" }
        if t.contains("mall") || t.contains("shop") { return "商场" }
        if t.contains("hospital") || t.contains("medical") { return "医院" }
        if t.contains("university") || t.contains("college") || t.contains("school") { return "院校" }
        if t.contains("park") { return "公园" }
        if t.contains("hotel") { return "酒店" }
        return ""
    }

    // MARK: - Reverse Geocode & Key Validation

    func reverseGeocode(point: GeoPoint, amapKey: String) async -> (name: String, address: String)? {
        let wgs = point.toWgs84()
        let cleanAmap = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAmap.isEmpty {
            let gcj = wgs.toSystem(.gcj02)
            var comps = URLComponents(string: "https://restapi.amap.com/v3/geocode/regeo")
            comps?.queryItems = [
                URLQueryItem(name: "key", value: cleanAmap),
                URLQueryItem(name: "location", value: String(format: "%.6f,%.6f", gcj.longitude, gcj.latitude)),
                URLQueryItem(name: "extensions", value: "all"),
                URLQueryItem(name: "radius", value: "300")
            ]
            if let url = comps?.url,
               let (data, _) = try? await session.data(from: url),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (root["status"] as? String) == "1",
               let regeo = root["regeocode"] as? [String: Any] {
                let formatted = (regeo["formatted_address"] as? String) ?? ""
                let pois = regeo["pois"] as? [[String: Any]]
                let topPoi = (pois?.first?["name"] as? String) ?? ""
                let comp = regeo["addressComponent"] as? [String: Any]
                let township = (comp?["township"] as? String) ?? ""
                let title = !topPoi.isEmpty ? topPoi : (!township.isEmpty ? township : formatted)
                if !title.isEmpty {
                    return (title, formatted.isEmpty ? title : formatted)
                }
            }
        }

        // Apple CLGeocoder (AutoNavi-backed in Mainland China)
        let geocoder = CLGeocoder()
        let queryCoord: GeoPoint = CoordinateConverter.isOutOfChina(lat: wgs.latitude, lon: wgs.longitude)
            ? wgs
            : wgs.toSystem(.gcj02)
        let loc = CLLocation(latitude: queryCoord.latitude, longitude: queryCoord.longitude)
        if let pm = try? await geocoder.reverseGeocodeLocation(loc).first {
            let name = pm.name ?? pm.thoroughfare ?? pm.subLocality ?? pm.locality ?? "地图落点"
            let addr = [pm.administrativeArea, pm.locality, pm.subLocality, pm.thoroughfare]
                .compactMap { $0 }
                .joined(separator: " · ")
            return (name, addr)
        }

        // BigDataCloud zh-CN direct fallback
        var bdc = URLComponents(string: "https://api.bigdatacloud.net/data/reverse-geocode-client")
        bdc?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.6f", wgs.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.6f", wgs.longitude)),
            URLQueryItem(name: "localityLanguage", value: "zh")
        ]
        if let url = bdc?.url,
           let (data, _) = try? await session.data(from: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let prov = (root["principalSubdivision"] as? String) ?? ""
            let city = (root["city"] as? String) ?? ""
            let locality = (root["locality"] as? String) ?? ""
            let title = [locality, city, prov].first(where: { !$0.isEmpty }) ?? ""
            if !title.isEmpty {
                let parts = [prov, city, locality].filter { !$0.isEmpty }
                var uniq: [String] = []
                for p in parts where !uniq.contains(p) { uniq.append(p) }
                return (title, uniq.joined(separator: " · "))
            }
        }
        return nil
    }

    func validateAmapWebKey(_ apiKey: String) async -> (valid: Bool, message: String) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "请先粘贴高德 Web 服务 Key")
        }
        var comps = URLComponents(string: "https://restapi.amap.com/v3/assistant/inputtips")
        comps?.queryItems = [
            URLQueryItem(name: "key", value: trimmed),
            URLQueryItem(name: "keywords", value: "天安门")
        ]
        guard let url = comps?.url else { return (false, "无效请求地址") }
        do {
            let (data, _) = try await session.data(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, "响应格式异常")
            }
            let status = (json["status"] as? String) ?? "0"
            if status == "1" {
                return (true, "校验通过，已启用高德高精度搜索")
            }
            let info = (json["info"] as? String) ?? "未知错误"
            let infocode = (json["infocode"] as? String) ?? ""
            if info.contains("USERKEY_PLAT_NOMATCH") || infocode == "10009" {
                return (false, "Key 平台类型不匹配：请在控制台新建「Web服务」类型 Key（非 iOS SDK Key）")
            }
            if info.contains("INVALID_USER_KEY") || infocode == "10001" {
                return (false, "Key 无效，请检查是否复制完整")
            }
            return (false, "校验未通过：\(info)")
        } catch {
            return (false, "网络请求失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Clipboard Map Share Short-Link Resolver

    func looksLikeShareText(_ text: String) -> Bool {
        let lower = text.lowercased()
        let domains = [
            "amap.com", "autonavi.com", "surl.amap.com",
            "map.baidu.com", "j.map.baidu.com",
            "map.qq.com", "apis.map.qq.com",
            "maps.apple.com", "google.com/maps", "maps.app.goo.gl", "goo.gl/maps",
            "geo:"
        ]
        return domains.contains { lower.contains($0) }
    }

    func resolveShareText(_ rawText: String, biasCenter: GeoPoint) async -> GeocodedPlace? {
        if let direct = extractPlaceFromUrlOrText(rawText, biasCenter: biasCenter) {
            return direct
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let nsRange = NSRange(rawText.startIndex..<rawText.endIndex, in: rawText)
        guard let match = detector.firstMatch(in: rawText, options: [], range: nsRange),
              let url = match.url else {
            return nil
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 7
        guard let (data, resp) = try? await session.data(for: req) else { return nil }
        if let finalURL = resp.url?.absoluteString,
           let fromFinal = extractPlaceFromUrlOrText(finalURL, biasCenter: biasCenter) {
            return fromFinal
        }
        if let html = String(data: data.prefix(32_768), encoding: .utf8),
           let fromHtml = extractPlaceFromUrlOrText(html, biasCenter: biasCenter) {
            return fromHtml
        }
        return nil
    }

    private func extractPlaceFromUrlOrText(_ text: String, biasCenter: GeoPoint) -> GeocodedPlace? {
        let lower = text.lowercased()
        let sys: CoordinateSystem = lower.contains("baidu.com") ? .bd09 : (
            (lower.contains("amap.com") || lower.contains("autonavi.com") || lower.contains("qq.com")) ? .gcj02 : .wgs84
        )
        let sourceLabel: String = lower.contains("amap") ? "高德分享" :
            lower.contains("baidu") ? "百度分享" :
            lower.contains("qq.com") ? "腾讯分享" :
            lower.contains("apple.com") ? "Apple 地图分享" : "地图分享"

        let patterns = [
            #"[?&](?:q|ll|location|center|coord|latlng|point)=([+-]?\d+\.\d+)[,%2C]+([+-]?\d+\.\d+)"#,
            #"@([+-]?\d+\.\d+),([+-]?\d+\.\d+)"#,
            #"position=([+-]?\d+\.\d+),([+-]?\d+\.\d+)"#
        ]
        let decoded = text.removingPercentEncoding ?? text
        for pat in patterns {
            guard let regex = try? NSRegularExpression(pattern: pat, options: .caseInsensitive) else { continue }
            let range = NSRange(decoded.startIndex..<decoded.endIndex, in: decoded)
            if let m = regex.firstMatch(in: decoded, range: range),
               let r1 = Range(m.range(at: 1), in: decoded),
               let r2 = Range(m.range(at: 2), in: decoded),
               let a = Double(decoded[r1]),
               let b = Double(decoded[r2]) {
                let (lat, lon) = abs(a) > 90 ? (b, a) : (a, b)
                var effectiveSys = sys
                if lower.contains("apple.com") && !CoordinateConverter.isOutOfChina(lat: lat, lon: lon) {
                    effectiveSys = .gcj02
                }
                let pt = GeoPoint(latitude: lat, longitude: lon, system: effectiveSys).toWgs84()
                if pt.isValid {
                    let nameMatch = extractQueryParam(from: decoded, keys: ["name", "title", "poiname", "query"])
                    return GeocodedPlace(
                        name: nameMatch ?? "分享位置",
                        address: pt.formatTabular(5),
                        category: "剪贴板",
                        point: pt,
                        distanceMeters: CoordinateConverter.distanceMeters(biasCenter, pt),
                        source: sourceLabel
                    )
                }
            }
        }
        return nil
    }

    private func extractQueryParam(from urlStr: String, keys: [String]) -> String? {
        guard let comps = URLComponents(string: urlStr), let items = comps.queryItems else { return nil }
        for k in keys {
            if let val = items.first(where: { $0.name.caseInsensitiveCompare(k) == .orderedSame })?.value,
               !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return val
            }
        }
        return nil
    }

    // MARK: - Mainland China Direct DEM Elevation Lookup

    func fetchElevation(for point: GeoPoint) async -> Double? {
        await fetchElevations(for: [point])?.first
    }

    func fetchElevations(for points: [GeoPoint]) async -> [Double]? {
        guard !points.isEmpty else { return [] }
        let wgsList = points.map { $0.toWgs84() }
        let lats = wgsList.map { String(format: "%.5f", $0.latitude) }.joined(separator: ",")
        let lons = wgsList.map { String(format: "%.5f", $0.longitude) }.joined(separator: ",")

        if let url = URL(string: "https://api.open-meteo.com/v1/elevation?latitude=\(lats)&longitude=\(lons)"),
           let (data, _) = try? await session.data(from: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let arr = root["elevation"] as? [NSNumber],
           arr.count == points.count {
            return arr.map { $0.doubleValue }
        }

        let pipeLocs = wgsList.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: "|")
        if let encoded = pipeLocs.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let fallbackURL = URL(string: "https://api.open-elevation.com/api/v1/lookup?locations=\(encoded)"),
           let (data, _) = try? await session.data(from: fallbackURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let results = root["results"] as? [[String: Any]],
           results.count == points.count {
            let eles = results.compactMap { ($0["elevation"] as? NSNumber)?.doubleValue }
            if eles.count == points.count { return eles }
        }
        return nil
    }

    // MARK: - GitHub Releases Update Checker

    func checkLatestRelease(currentVersion: String) async -> Result<AppReleaseInfo, Error> {
        guard let url = URL(string: "https://api.github.com/repos/olivame/Levior-iOS/releases/latest") else {
            return .failure(NSError(domain: "app.levior.ios", code: -1))
        }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
                return .success(
                    AppReleaseInfo(
                        versionName: currentVersion,
                        tagName: "v\(currentVersion)",
                        releaseNotes: "当前已是首个测试构建版本。",
                        htmlUrl: "https://github.com/olivame/Levior-iOS",
                        ipaDownloadUrl: nil,
                        ipaAssetName: nil,
                        isNewer: false
                    )
                )
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "app.levior.ios", code: -2)
            }
            let tag = (json["tag_name"] as? String) ?? ""
            let remoteVer = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let body = (json["body"] as? String) ?? ""
            let htmlUrl = (json["html_url"] as? String) ?? "https://github.com/olivame/Levior-iOS/releases"
            let assets = (json["assets"] as? [[String: Any]]) ?? []
            let preferTroll = CLSimulationBridge.shared.hasSimulationEntitlement
            let preferredKeyword = preferTroll ? "trollstore" : "sideload"
            let ipaAsset = assets.first {
                let nm = (($0["name"] as? String) ?? "").lowercased()
                return nm.hasSuffix(".ipa") && nm.contains(preferredKeyword)
            } ?? assets.first { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".ipa") }
            return .success(
                AppReleaseInfo(
                    versionName: remoteVer.isEmpty ? currentVersion : remoteVer,
                    tagName: tag,
                    releaseNotes: body,
                    htmlUrl: htmlUrl,
                    ipaDownloadUrl: ipaAsset?["browser_download_url"] as? String,
                    ipaAssetName: ipaAsset?["name"] as? String,
                    isNewer: Self.compareSemver(remoteVer, currentVersion) > 0
                )
            )
        } catch {
            return .failure(error)
        }
    }

    static func compareSemver(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: "-").first?.split(separator: ".").map { Int($0) ?? 0 } ?? []
        let pb = b.split(separator: "-").first?.split(separator: ".").map { Int($0) ?? 0 } ?? []
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb ? 1 : -1 }
        }
        return 0
    }
}

/// MainActor-isolated one-shot bridge for `MKLocalSearchCompleter` with strict timeout protection.
@MainActor
private final class MKCompleterFetcher: NSObject, MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var continuation: CheckedContinuation<[MKLocalSearchCompletion], Never>?
    private var selfRetain: MKCompleterFetcher?
    private var finished = false

    static func fetch(
        query: String,
        region: MKCoordinateRegion,
        timeoutMs: UInt64
    ) async -> [MKLocalSearchCompletion] {
        await withCheckedContinuation { cont in
            let fetcher = MKCompleterFetcher()
            fetcher.continuation = cont
            fetcher.selfRetain = fetcher
            fetcher.completer.delegate = fetcher
            fetcher.completer.resultTypes = [.pointOfInterest, .address]
            fetcher.completer.region = region
            fetcher.completer.queryFragment = query

            Task { @MainActor in
                try? await Task.sleep(nanoseconds: timeoutMs * 1_000_000)
                fetcher.complete(with: fetcher.completer.results)
            }
        }
    }

    private func complete(with results: [MKLocalSearchCompletion]) {
        guard !finished else { return }
        finished = true
        completer.cancel()
        completer.delegate = nil
        let cont = continuation
        continuation = nil
        selfRetain = nil
        cont?.resume(returning: results)
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor in
            self.complete(with: completer.results)
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.complete(with: [])
        }
    }
}
