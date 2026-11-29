import SwiftUI
import UIKit
import MapKit
import CoreImage

struct MapCameraRequest: Equatable {
    var center: GeoPoint
    var zoomLevel: Double = 14.5
    var animated: Bool = true
    var requestId: Int = 0
}

// MARK: - Custom Mainland China Direct MKTileOverlay

enum ChinaTileKind: Equatable {
    case amapStandard
    case amapMinimalLight
    case amapSatelliteBase
    case amapSatelliteLabels
    case tencentDark
    case tiandituVec(token: String)
    case tiandituCva(token: String)
}

final class ChinaTileOverlay: MKTileOverlay {
    private static let tileCache = URLCache(
        memoryCapacity: 24 * 1024 * 1024,
        diskCapacity: 96 * 1024 * 1024,
        diskPath: "levior_china_tiles"
    )

    private static let tileSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = tileCache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.timeoutIntervalForRequest = 8
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_3_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        ]
        return URLSession(configuration: cfg)
    }()

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    let kind: ChinaTileKind

    init(kind: ChinaTileKind, replacesBase: Bool) {
        self.kind = kind
        super.init(urlTemplate: nil)
        self.canReplaceMapContent = replacesBase
        self.tileSize = CGSize(width: 256, height: 256)
        self.minimumZ = 3
        self.maximumZ = 18
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let x = path.x
        let y = path.y
        let z = path.z
        let hostIdx14 = ((x + y) % 4 + 4) % 4 + 1
        let hostIdx03 = ((x + y) % 4 + 4) % 4
        let hostIdx07 = ((x + y) % 8 + 8) % 8

        let urlStr: String
        switch kind {
        case .amapStandard, .amapMinimalLight:
            urlStr = "https://webrd0\(hostIdx14).is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=2&style=8&x=\(x)&y=\(y)&z=\(z)"
        case .amapSatelliteBase:
            urlStr = "https://webst0\(hostIdx14).is.autonavi.com/appmaptile?style=6&x=\(x)&y=\(y)&z=\(z)"
        case .amapSatelliteLabels:
            urlStr = "https://webst0\(hostIdx14).is.autonavi.com/appmaptile?style=8&x=\(x)&y=\(y)&z=\(z)"
        case .tencentDark:
            let tmsY = ((1 << z) - 1) - y
            urlStr = "https://rt\(hostIdx03).map.gtimg.com/tile?z=\(z)&x=\(x)&y=\(tmsY)&styleid=4&version=117"
        case let .tiandituVec(token):
            urlStr = "https://t\(hostIdx07).tianditu.gov.cn/vec_w/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=vec&STYLE=default&TILEMATRIXSET=w&FORMAT=tiles&TILEMATRIX=\(z)&TILEROW=\(y)&TILECOL=\(x)&tk=\(token)"
        case let .tiandituCva(token):
            urlStr = "https://t\(hostIdx07).tianditu.gov.cn/cva_w/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=cva&STYLE=default&TILEMATRIXSET=w&FORMAT=tiles&TILEMATRIX=\(z)&TILEROW=\(y)&TILECOL=\(x)&tk=\(token)"
        }
        return URL(string: urlStr) ?? URL(string: "https://webrd01.is.autonavi.com")!
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let tileURL = url(forTilePath: path)
        var req = URLRequest(url: tileURL)
        req.cachePolicy = .returnCacheDataElseLoad
        Self.tileSession.dataTask(with: req) { [kind] data, _, err in
            guard let rawData = data, err == nil else {
                result(nil, err)
                return
            }
            if kind == .amapMinimalLight, let toned = Self.desaturateLightTile(rawData) {
                result(toned, nil)
            } else {
                result(rawData, nil)
            }
        }.resume()
    }

    private static func desaturateLightTile(_ rawData: Data) -> Data? {
        guard let ciImg = CIImage(data: rawData),
              let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(ciImg, forKey: kCIInputImageKey)
        filter.setValue(0.20, forKey: kCIInputSaturationKey)
        filter.setValue(0.04, forKey: kCIInputBrightnessKey)
        filter.setValue(0.94, forKey: kCIInputContrastKey)
        guard let out = filter.outputImage,
              let cgImg = ciContext.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cgImg).pngData()
    }
}

// MARK: - Map Annotations

final class LeviorPinAnnotation: NSObject, MKAnnotation {
    enum Role: String {
        case selectedAnchor
        case previewPlace
        case activeMock
        case routeStart
        case routeWaypoint
        case routeEnd
    }

    let role: Role
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var labelText: String?

    init(role: Role, coordinate: CLLocationCoordinate2D, labelText: String? = nil) {
        self.role = role
        self.coordinate = coordinate
        self.labelText = labelText
    }
}

// MARK: - UIViewRepresentable Map Canvas

struct ChinaTileMapView: UIViewRepresentable {
    let stylePreset: MapStylePreset
    let tiandituToken: String
    let cameraRequest: MapCameraRequest
    let selectedPoint: GeoPoint
    let previewPoint: GeoPoint?
    let activeMockPoint: GeoPoint?
    let routePoints: [GeoPoint]
    let routeStopPoints: [GeoPoint]
    let isMockRunning: Bool
    let onMapTap: () -> Void
    let onMapLongPress: (GeoPoint) -> Void
    let onCameraIdle: (GeoPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.showsUserLocation = false
        mapView.pointOfInterestFilter = .excludingAll
        mapView.isPitchEnabled = false
        mapView.isRotateEnabled = true

        // Tap gesture (blank map tap dismisses keyboard/panels without moving pin)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        mapView.addGestureRecognizer(tap)

        // Intentional Long-Press gesture for pin drop with medium haptic feedback
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.42
        mapView.addGestureRecognizer(longPress)

        context.coordinator.applyTilePreset(on: mapView, preset: stylePreset, tiandituToken: tiandituToken, force: true)
        context.coordinator.applyCamera(on: mapView, request: cameraRequest, tileSystem: effectiveTileSystem)
        context.coordinator.syncAnnotationsAndRoute(on: mapView, from: self)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyTilePreset(on: mapView, preset: stylePreset, tiandituToken: tiandituToken, force: false)
        context.coordinator.applyCamera(on: mapView, request: cameraRequest, tileSystem: effectiveTileSystem)
        context.coordinator.syncAnnotationsAndRoute(on: mapView, from: self)
    }

    var effectiveTileSystem: CoordinateSystem {
        if stylePreset == .tianditu && tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .gcj02
        }
        return stylePreset.tileSystem
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ChinaTileMapView
        private var appliedPresetKey: String = ""
        private var previousTileSystem: CoordinateSystem?
        private var lastCameraRequestId: Int = -1
        private var lastRouteSignature: Int = 0

        init(parent: ChinaTileMapView) {
            self.parent = parent
        }

        func applyTilePreset(on mapView: MKMapView, preset: MapStylePreset, tiandituToken: String, force: Bool) {
            let cleanTdt = tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(preset.rawValue):\(cleanTdt)"
            guard force || key != appliedPresetKey else { return }

            let newSystem = parent.effectiveTileSystem
            if let oldSystem = previousTileSystem, oldSystem != newSystem {
                let cur = mapView.centerCoordinate
                let wgs = GeoPoint(latitude: cur.latitude, longitude: cur.longitude, system: oldSystem).toWgs84()
                let shifted = wgs.toSystem(newSystem)
                mapView.setCenter(shifted.clCoordinate, animated: false)
            }
            appliedPresetKey = key
            previousTileSystem = newSystem

            let oldTileOverlays = mapView.overlays.filter { $0 is ChinaTileOverlay }
            mapView.removeOverlays(oldTileOverlays)

            var newOverlays: [ChinaTileOverlay] = []
            switch preset {
            case .standard:
                newOverlays = [ChinaTileOverlay(kind: .amapStandard, replacesBase: true)]
            case .minimalLight:
                newOverlays = [ChinaTileOverlay(kind: .amapMinimalLight, replacesBase: true)]
            case .satellite:
                newOverlays = [
                    ChinaTileOverlay(kind: .amapSatelliteBase, replacesBase: true),
                    ChinaTileOverlay(kind: .amapSatelliteLabels, replacesBase: false)
                ]
            case .minimalDark:
                newOverlays = [ChinaTileOverlay(kind: .tencentDark, replacesBase: true)]
            case .tianditu:
                if cleanTdt.isEmpty {
                    newOverlays = [ChinaTileOverlay(kind: .amapStandard, replacesBase: true)]
                } else {
                    newOverlays = [
                        ChinaTileOverlay(kind: .tiandituVec(token: cleanTdt), replacesBase: true),
                        ChinaTileOverlay(kind: .tiandituCva(token: cleanTdt), replacesBase: false)
                    ]
                }
            }

            for ov in newOverlays {
                mapView.addOverlay(ov, level: .aboveRoads)
            }
            mapView.overrideUserInterfaceStyle = preset.isDarkBackdrop ? .dark : .light
        }

        func applyCamera(on mapView: MKMapView, request: MapCameraRequest, tileSystem: CoordinateSystem) {
            guard request.requestId != lastCameraRequestId else { return }
            lastCameraRequestId = request.requestId

            let target = request.center.toWgs84().toSystem(tileSystem)
            let spanDelta = max(0.002, min(40.0, 360.0 / pow(2.0, request.zoomLevel)))
            let region = MKCoordinateRegion(
                center: target.clCoordinate,
                span: MKCoordinateSpan(latitudeDelta: spanDelta, longitudeDelta: spanDelta)
            )
            mapView.setRegion(region, animated: request.animated)
        }

        func syncAnnotationsAndRoute(on mapView: MKMapView, from view: ChinaTileMapView) {
            let sys = view.effectiveTileSystem

            // 1. Route Polyline
            var hasher = Hasher()
            hasher.combine(sys)
            hasher.combine(view.routePoints.count)
            if let f = view.routePoints.first, let l = view.routePoints.last {
                hasher.combine(f.latitude)
                hasher.combine(f.longitude)
                hasher.combine(l.latitude)
                hasher.combine(l.longitude)
            }
            let routeSig = hasher.finalize()
            if routeSig != lastRouteSignature {
                lastRouteSignature = routeSig
                let existingPolylines = mapView.overlays.filter { $0 is MKPolyline }
                mapView.removeOverlays(existingPolylines)
                if view.routePoints.count >= 2 {
                    var coords = view.routePoints.map { $0.toWgs84().toSystem(sys).clCoordinate }
                    let poly = MKPolyline(coordinates: &coords, count: coords.count)
                    mapView.addOverlay(poly, level: .aboveLabels)
                }
            }

            // 2. Pin Annotations
            mapView.removeAnnotations(mapView.annotations)
            var pins: [LeviorPinAnnotation] = []

            if view.routePoints.count >= 2,
               let rFirst = view.routePoints.first,
               let rLast = view.routePoints.last {
                pins.append(LeviorPinAnnotation(role: .routeStart, coordinate: rFirst.toWgs84().toSystem(sys).clCoordinate))
                pins.append(LeviorPinAnnotation(role: .routeEnd, coordinate: rLast.toWgs84().toSystem(sys).clCoordinate))
            }
            for wp in view.routeStopPoints {
                pins.append(LeviorPinAnnotation(role: .routeWaypoint, coordinate: wp.toWgs84().toSystem(sys).clCoordinate))
            }

            if let preview = view.previewPoint {
                pins.append(LeviorPinAnnotation(role: .previewPlace, coordinate: preview.toWgs84().toSystem(sys).clCoordinate))
            }

            if view.isMockRunning, let mockPt = view.activeMockPoint {
                pins.append(LeviorPinAnnotation(role: .activeMock, coordinate: mockPt.toWgs84().toSystem(sys).clCoordinate))
            } else {
                pins.append(LeviorPinAnnotation(role: .selectedAnchor, coordinate: view.selectedPoint.toWgs84().toSystem(sys).clCoordinate))
            }

            mapView.addAnnotations(pins)
        }

        // MARK: - Gestures & MKMapViewDelegate

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended {
                parent.onMapTap()
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let mapView = recognizer.view as? MKMapView else { return }
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()

            let pt = recognizer.location(in: mapView)
            let rawCoord = mapView.convert(pt, toCoordinateFrom: mapView)
            guard CLLocationCoordinate2DIsValid(rawCoord) else { return }
            let wgs = GeoPoint(latitude: rawCoord.latitude, longitude: rawCoord.longitude, system: parent.effectiveTileSystem).toWgs84()
            parent.onMapLongPress(wgs)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let center = mapView.centerCoordinate
            guard CLLocationCoordinate2DIsValid(center) else { return }
            let wgs = GeoPoint(latitude: center.latitude, longitude: center.longitude, system: parent.effectiveTileSystem).toWgs84()
            parent.onCameraIdle(wgs)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? ChinaTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let poly = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: poly)
                r.strokeColor = UIColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 0.92) // Apple Cobalt #007AFF
                r.lineWidth = 4.5
                r.lineCap = .round
                r.lineJoin = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? LeviorPinAnnotation else { return nil }
            let reuseId = "levior_pin_\(pin.role.rawValue)"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseId)
                ?? MKAnnotationView(annotation: pin, reuseIdentifier: reuseId)
            view.annotation = pin
            view.canShowCallout = false
            view.image = Self.dotImage(for: pin.role)
            view.centerOffset = .zero
            return view
        }

        private static var cachedImages: [LeviorPinAnnotation.Role: UIImage] = [:]

        private static func dotImage(for role: LeviorPinAnnotation.Role) -> UIImage {
            if let hit = cachedImages[role] { return hit }

            let size: CGFloat
            let fill: UIColor
            let haloColor: UIColor
            let haloAlpha: CGFloat
            switch role {
            case .activeMock:
                // Android active live mock dot: Apple Cobalt #007AFF + white ring + cobalt halo
                size = 32
                fill = UIColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1.0)
                haloColor = fill
                haloAlpha = 0.24
            case .selectedAnchor:
                // Android idle selected anchor: Matte Graphite #14171D + crisp white ring + RingGray halo
                size = 26
                fill = UIColor(red: 0.078, green: 0.090, blue: 0.114, alpha: 1.0)
                haloColor = UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)
                haloAlpha = 0.28
            case .previewPlace:
                // Search preview pin: Apple Cobalt #007AFF
                size = 26
                fill = UIColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1.0)
                haloColor = fill
                haloAlpha = 0.22
            case .routeStart:
                size = 16
                fill = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
                haloColor = fill
                haloAlpha = 0.0
            case .routeWaypoint:
                size = 14
                fill = UIColor.white
                haloColor = fill
                haloAlpha = 0.0
            case .routeEnd:
                size = 16
                fill = UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)
                haloColor = fill
                haloAlpha = 0.0
            }

            let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
            let img = renderer.image { ctx in
                let cg = ctx.cgContext
                if haloAlpha > 0 {
                    cg.setFillColor(haloColor.withAlphaComponent(haloAlpha).cgColor)
                    cg.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
                }
                let innerInset: CGFloat = haloAlpha > 0 ? 5.5 : 1.5
                let dotRect = CGRect(
                    x: innerInset,
                    y: innerInset,
                    width: size - innerInset * 2,
                    height: size - innerInset * 2
                )
                if role == .routeWaypoint {
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fillEllipse(in: dotRect)
                    cg.setStrokeColor(UIColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1.0).cgColor)
                    cg.setLineWidth(2.4)
                    cg.strokeEllipse(in: dotRect.insetBy(dx: 1.2, dy: 1.2))
                } else {
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fillEllipse(in: dotRect)
                    cg.setFillColor(fill.cgColor)
                    cg.fillEllipse(in: dotRect.insetBy(dx: 2.3, dy: 2.3))
                }
            }
            cachedImages[role] = img
            return img
        }
    }
}
