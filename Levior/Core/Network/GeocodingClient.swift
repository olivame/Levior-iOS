import Foundation
import MapKit
import CoreLocation

final class GeocodingClient {
    static let shared = GeocodingClient()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_3_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        ]
        return URLSession(configuration: cfg)
    }()

    // MARK: - Search & Suggest

    func search(
        query: String,
        biasCenter: GeoPoint,
        amapKey: String,
        tiandituToken: String
    ) async -> [GeocodedPlace] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        var results: [GeocodedPlace] = []

        // 1. Direct coordinate input
        if let parsed = CoordinateParser.parse(q, system: .wgs84) {
            results.append(
                GeocodedPlace(
                    id: "coord_\(parsed.latitude)_\(parsed.longitude)",
                    name: "坐标 \(parsed.formatTabular(5))",
                    address: "WGS-84 经纬度直达",
                    category: "坐标",
                    point: parsed,
                    distanceMeters: CoordinateConverter.distanceMeters(biasCenter, parsed),
                    source: "坐标解析"
                )
            )
        }

        // 2. Shared map short-link input pasted directly into search bar
        if looksLikeShareText(q), let shared = await resolveShareText(q, biasCenter: biasCenter) {
            results.append(shared)
        }

        // 3. AMap Web Service Key (high-precision China POI)
        let cleanAmap = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAmap.isEmpty {
            let amapList = await searchAmap(query: q, biasCenter: biasCenter, apiKey: cleanAmap)
            if !amapList.isEmpty {
                return results + amapList
            }
        }

        // 4. Tianditu Token
        let cleanTdt = tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTdt.isEmpty {
            let tdtList = await searchTianditu(query: q, biasCenter: biasCenter, token: cleanTdt)
            if !tdtList.isEmpty {
                return results + tdtList
            }
        }

        // 5. Key-free native MKLocalSearch (AutoNavi-backed in Mainland China, auto GCJ-02 -> WGS-84)
        let mkList = await searchMapKit(query: q, biasCenter: biasCenter)
        return results + mkList
    }

    private func searchAmap(query: String, biasCenter: GeoPoint, apiKey: String) async -> [GeocodedPlace] {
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
              let pois = root["pois"] as? [[String: Any]] else {
            return []
        }

        return pois.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty,
                  let locStr = item["location"] as? String else { return nil }
            let parts = locStr.split(separator: ",")
            guard parts.count == 2,
                  let lon = Double(parts[0]),
                  let lat = Double(parts[1]) else { return nil }
            let wgs = GeoPoint(latitude: lat, longitude: lon, system: .gcj02).toWgs84()
            let addr = (item["address"] as? String) ?? ((item["pname"] as? String) ?? "")
            let typeRaw = (item["type"] as? String) ?? ""
            let cat = typeRaw.split(separator: ";").last.map(String.init) ?? ""
            return GeocodedPlace(
                id: (item["id"] as? String) ?? UUID().uuidString,
                name: name,
                address: addr,
                category: cat,
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "高德搜索"
            )
        }
    }

    private func searchTianditu(query: String, biasCenter: GeoPoint, token: String) async -> [GeocodedPlace] {
        let postObj: [String: Any] = [
            "keyWord": query,
            "level": "12",
            "mapBound": "73.0,18.0,135.0,54.0",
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
            guard let name = item["name"] as? String,
                  let lonlat = item["lonlat"] as? String else { return nil }
            let parts = lonlat.replacingOccurrences(of: " ", with: ",").split(separator: ",")
            guard parts.count >= 2,
                  let lon = Double(parts[0]),
                  let lat = Double(parts[1]) else { return nil }
            let wgs = GeoPoint(latitude: lat, longitude: lon, system: .wgs84)
            return GeocodedPlace(
                name: name,
                address: (item["address"] as? String) ?? "",
                category: "天地图",
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "天地图"
            )
        }
    }

    private func searchMapKit(query: String, biasCenter: GeoPoint) async -> [GeocodedPlace] {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        let biasForMapKit = CoordinateConverter.isOutOfChina(lat: biasCenter.latitude, lon: biasCenter.longitude)
            ? biasCenter
            : biasCenter.toSystem(.gcj02)
        req.region = MKCoordinateRegion(
            center: biasForMapKit.clCoordinate,
            latitudinalMeters: 50_000,
            longitudinalMeters: 50_000
        )
        let search = MKLocalSearch(request: req)
        guard let resp = try? await search.start() else { return [] }
        return resp.mapItems.compactMap { item in
            let coord = item.placemark.coordinate
            guard CLLocationCoordinate2DIsValid(coord) else { return nil }
            let sys: CoordinateSystem = CoordinateConverter.isOutOfChina(lat: coord.latitude, lon: coord.longitude)
                ? .wgs84
                : .gcj02
            let wgs = GeoPoint(latitude: coord.latitude, longitude: coord.longitude, system: sys).toWgs84()
            let title = item.name ?? item.placemark.name ?? "未知地点"
            let addrParts = [
                item.placemark.locality,
                item.placemark.subLocality,
                item.placemark.thoroughfare,
                item.placemark.subThoroughfare
            ].compactMap { $0 }.joined()
            return GeocodedPlace(
                name: title,
                address: addrParts,
                category: item.pointOfInterestCategory?.rawValue
                    .replacingOccurrences(of: "MKPOICategory", with: "") ?? "",
                point: wgs,
                distanceMeters: CoordinateConverter.distanceMeters(biasCenter, wgs),
                source: "免密搜索"
            )
        }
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
                URLQueryItem(name: "extensions", value: "base")
            ]
            if let url = comps?.url,
               let (data, _) = try? await session.data(from: url),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let regeo = root["regeocode"] as? [String: Any],
               let formatted = regeo["formatted_address"] as? String, !formatted.isEmpty {
                return (formatted, formatted)
            }
        }

        let geocoder = CLGeocoder()
        let queryCoord: GeoPoint = CoordinateConverter.isOutOfChina(lat: wgs.latitude, lon: wgs.longitude)
            ? wgs
            : wgs.toSystem(.gcj02)
        let loc = CLLocation(latitude: queryCoord.latitude, longitude: queryCoord.longitude)
        guard let pm = try? await geocoder.reverseGeocodeLocation(loc).first else { return nil }
        let name = pm.name ?? pm.thoroughfare ?? pm.subLocality ?? pm.locality ?? "地图落点"
        let addr = [pm.administrativeArea, pm.locality, pm.subLocality, pm.thoroughfare]
            .compactMap { $0 }
            .joined()
        return (name, addr)
    }

    func validateAmapWebKey(_ apiKey: String) async -> (valid: Bool, message: String) {
        var comps = URLComponents(string: "https://restapi.amap.com/v3/geocode/regeo")
        comps?.queryItems = [
            URLQueryItem(name: "key", value: apiKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "location", value: "116.397499,39.908722")
        ]
        guard let url = comps?.url else { return (false, "无效请求地址") }
        do {
            let (data, _) = try await session.data(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, "响应格式异常")
            }
            let status = (json["status"] as? String) ?? "0"
            if status == "1" {
                return (true, "高德 Web 服务 Key 校验通过")
            }
            let info = (json["info"] as? String) ?? "未知错误"
            if info.contains("USERKEY_PLAT_NOMATCH") {
                return (false, "Key 平台类型不匹配：请在控制台创建「Web服务」Key（非 iOS SDK Key）")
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
