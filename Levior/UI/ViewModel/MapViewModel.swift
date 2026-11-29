import Foundation
import SwiftUI
import Combine
import CoreLocation
import UIKit

enum LibraryTab: String, CaseIterable, Identifiable {
    case favorites = "收藏"
    case routes = "路线"
    case history = "最近"

    var id: String { rawValue }
}

@MainActor
final class MapViewModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    // Map & Anchor
    @Published var selectedPoint: GeoPoint
    @Published var selectedName: String
    @Published var selectedAddress: String = ""
    @Published var viewportCenter: GeoPoint
    @Published var cameraRequest: MapCameraRequest

    // Search & Preview
    @Published var searchQuery: String = ""
    @Published var searchResults: [GeocodedPlace] = []
    @Published var isSearching: Bool = false
    @Published var searchEmptyHint: Bool = false
    @Published var isSearchPanelOpen: Bool = false
    @Published var previewPlace: GeocodedPlace?
    @Published var clipboardDetectedPlace: GeocodedPlace?
    @Published var recentSearches: [String] = []

    // HUD Overlays & Sheets
    @Published var isDrawerOpen: Bool = false
    @Published var selectedLibraryTab: LibraryTab = .favorites
    @Published var showLayerPicker: Bool = false
    @Published var isCrosshairPickMode: Bool = false
    @Published var showCoordinateAlert: Bool = false
    @Published var showRouteSheet: Bool = false
    @Published var showSettingsSheet: Bool = false

    // Multi-Stop Route & Continuous Drawing
    @Published var routeStops: [RouteStop] = []
    @Published var activeRouteStopIndex: Int?
    @Published var routeSearchQuery: String = ""
    @Published var routeSearchResults: [GeocodedPlace] = []
    @Published var isRouteSearching: Bool = false
    @Published var routeMapPickStopIndex: Int?
    @Published var isMultiPointDrawMode: Bool = false
    @Published var drawnRoutePoints: [GeoPoint] = []
    @Published var routeProfile: RouteProfile = .walk
    @Published var routeLoopMode: RouteLoopMode = .once
    @Published var plannedRoute: SimulatedRoute?
    @Published var isPlanningRoute: Bool = false

    // Engine & Persistent Library
    @Published var config: MockConfig
    @Published var sessionState: MockSessionState = .idle
    @Published var routePlayback: RoutePlaybackState?
    @Published var joystickVisible: Bool = false
    @Published var joystickMotionMode: MotionMode = .walk
    @Published var savedPlaces: [SavedPlace] = []
    @Published var savedRoutes: [SavedRoute] = []
    @Published var historyEntries: [HistoryEntry] = []

    // Settings / Tunnel Diagnostics / Update Status
    @Published var isConnectingTunnel: Bool = false
    @Published var isTestingTunnel: Bool = false
    @Published var isMountingDDI: Bool = false
    @Published var ddiMountProgress: String = ""
    @Published var tunnelDiagnostic: TunnelDiagnosticResult?
    @Published var pairingFileInfo: PairingFileInfo?
    @Published var isValidatingKey: Bool = false
    @Published var keyValidationMessage: String?
    @Published var isCheckingUpdate: Bool = false
    @Published var latestRelease: AppReleaseInfo?
    @Published var updateStatusMessage: String?
    @Published var toastMessage: String?

    private let store = LeviorStore.shared
    private let engine = LocationSimulationEngine.shared
    private let clManager = CLLocationManager()
    private var cancellables = Set<AnyCancellable>()
    private var searchTask: Task<Void, Never>?
    private var routeSearchTask: Task<Void, Never>?
    private var reverseTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var cameraRequestCounter: Int = 1
    private var lastObservedClipboardChangeCount: Int = -1
    private var showedTapTip: Bool = false

    override init() {
        let loadedCfg = LeviorStore.shared.loadConfig()
        let initialPt = GeoPoint(latitude: loadedCfg.lastAnchorLat, longitude: loadedCfg.lastAnchorLon, system: .wgs84)
        let validInitial = initialPt.isValid ? initialPt : .defaultBeijing

        self.config = loadedCfg
        self.selectedPoint = validInitial
        self.selectedName = loadedCfg.lastAnchorName.isEmpty ? "北京市中心" : loadedCfg.lastAnchorName
        self.viewportCenter = validInitial
        self.cameraRequest = MapCameraRequest(center: validInitial, zoomLevel: 14.5, animated: false, requestId: 1)
        self.savedPlaces = LeviorStore.shared.loadSavedPlaces()
        self.savedRoutes = LeviorStore.shared.loadSavedRoutes()
        self.historyEntries = LeviorStore.shared.loadHistory()
        self.recentSearches = LeviorStore.shared.loadRecentSearches()
        self.pairingFileInfo = LeviorStore.shared.inspectPairingFile()

        super.init()

        clManager.delegate = self
        engine.updateConfig(loadedCfg)

        engine.$sessionState
            .assign(to: &$sessionState)

        engine.$routePlayback
            .assign(to: &$routePlayback)

        engine.$isConnectingTunnel
            .assign(to: &$isConnectingTunnel)

        engine.$joystickVisible
            .assign(to: &$joystickVisible)

        engine.$joystickMotionMode
            .assign(to: &$joystickMotionMode)
    }

    var currentDisplayAltitude: Double {
        if let snap = sessionState.runningSnapshot {
            return snap.altitudeMeters
        }
        return config.altitudeMeters
    }

    var backendStatusSummary: String {
        engine.currentBackendStatusSummary
    }

    var isDirectEntitlementReady: Bool {
        engine.isDirectModeEntitlementReady
    }

    var isActiveBackendReady: Bool {
        engine.isActiveBackendReady
    }

    // MARK: - Map Gestures & Camera

    func onCameraIdle(_ center: GeoPoint) {
        viewportCenter = center.toWgs84()
    }

    func onMapBlankTap() {
        let hadOpen = isSearchPanelOpen || showLayerPicker
        isSearchPanelOpen = false
        showLayerPicker = false
        if !hadOpen && !isCrosshairPickMode && !isMultiPointDrawMode && !showedTapTip {
            showedTapTip = true
            showToast("长按地图直接落锚，或点右侧准星精准选点")
        }
    }

    func onMapLongPress(_ point: GeoPoint) {
        let wgs = point.toWgs84()
        selectedPoint = wgs
        selectedName = "地图落点"
        selectedAddress = ""
        previewPlace = nil
        isSearchPanelOpen = false
        showLayerPicker = false
        isCrosshairPickMode = false
        if sessionState.runningSnapshot != nil {
            engine.teleport(to: wgs, name: "地图落点")
        }
        persistLastAnchor(wgs, name: "地图落点")
        resolveAddressAndElevation(for: wgs)
    }

    func recenterMap() {
        if let snap = sessionState.runningSnapshot {
            flyCamera(to: snap.currentPoint, zoom: 15.2)
            return
        }
        let status = clManager.authorizationStatus
        if status == .notDetermined {
            clManager.requestWhenInUseAuthorization()
        }
        if let loc = clManager.location {
            let wgs = GeoPoint(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude, system: .wgs84)
            if wgs.isValid {
                moveToAnchor(wgs, name: "当前位置", address: "")
                resolveAddressAndElevation(for: wgs)
                return
            }
        }
        flyCamera(to: selectedPoint, zoom: 15.0)
    }

    func flyCamera(to point: GeoPoint, zoom: Double = 15.0, animated: Bool = true) {
        cameraRequestCounter += 1
        cameraRequest = MapCameraRequest(
            center: point.toWgs84(),
            zoomLevel: zoom,
            animated: animated,
            requestId: cameraRequestCounter
        )
    }

    func moveToAnchor(_ point: GeoPoint, name: String, address: String, zoom: Double = 15.2) {
        let wgs = point.toWgs84()
        selectedPoint = wgs
        selectedName = name
        selectedAddress = address
        flyCamera(to: wgs, zoom: zoom)
        if sessionState.runningSnapshot != nil {
            engine.teleport(to: wgs, name: name)
        }
        persistLastAnchor(wgs, name: name)
        if config.autoAltitudeEnabled {
            Task {
                if let ele = await GeocodingClient.shared.fetchElevation(for: wgs) {
                    updateConfig { $0.altitudeMeters = ele }
                }
            }
        }
    }

    // MARK: - Search, Preview & Clipboard Short-Link

    func onSearchQueryChanged(_ query: String) {
        searchQuery = query
        isSearchPanelOpen = true
        previewPlace = nil
        searchEmptyHint = false
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await performSearch(trimmed, isFullSearch: false)
        }
    }

    func submitSearch(_ overrideQuery: String? = nil) {
        let q = (overrideQuery ?? searchQuery).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchQuery = q
        isSearchPanelOpen = true
        previewPlace = nil
        searchEmptyHint = false
        recordRecentSearch(q)
        searchTask?.cancel()
        searchTask = Task {
            await performSearch(q, isFullSearch: true)
        }
    }

    func clearSearchInput() {
        searchTask?.cancel()
        searchQuery = ""
        searchResults = []
        isSearching = false
        searchEmptyHint = false
    }

    func closeSearchPanel() {
        searchTask?.cancel()
        isSearchPanelOpen = false
        isSearching = false
        searchEmptyHint = false
        previewPlace = nil
    }

    private func performSearch(_ query: String, isFullSearch: Bool) async {
        isSearching = true
        searchEmptyHint = false
        let partialHandler: @Sendable ([GeocodedPlace]) -> Void = { [weak self] partial in
            Task { @MainActor in
                guard let self, self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
                if !partial.isEmpty {
                    self.searchResults = partial
                }
            }
        }

        let list: [GeocodedPlace]
        if isFullSearch {
            list = await GeocodingClient.shared.search(
                query: query,
                biasCenter: viewportCenter,
                amapKey: config.amapWebKey,
                tiandituToken: config.tiandituToken,
                onPartial: partialHandler
            )
        } else {
            list = await GeocodingClient.shared.suggest(
                query: query,
                biasCenter: viewportCenter,
                amapKey: config.amapWebKey,
                tiandituToken: config.tiandituToken,
                onPartial: partialHandler
            )
        }
        guard !Task.isCancelled else { return }
        isSearching = false
        searchResults = list
        searchEmptyHint = list.isEmpty
    }

    func previewSearchPlace(_ place: GeocodedPlace) {
        previewPlace = place
        isSearchPanelOpen = false
        showLayerPicker = false
        isCrosshairPickMode = false
        flyCamera(to: place.point, zoom: 15.8)
    }

    func returnToSearchList() {
        previewPlace = nil
        isSearchPanelOpen = true
    }

    func confirmPreviewPlace() {
        guard let place = previewPlace else { return }
        recordRecentSearch(place.name)
        previewPlace = nil
        searchQuery = ""
        searchResults = []
        isSearchPanelOpen = false
        moveToAnchor(place.point, name: place.name, address: place.address)
    }

    func routeToPreviewPlace() {
        guard let place = previewPlace else { return }
        previewPlace = nil
        isSearchPanelOpen = false
        routeStops = [
            RouteStop(point: selectedPoint, name: selectedName),
            RouteStop(point: place.point, name: place.name)
        ]
        activeRouteStopIndex = nil
        plannedRoute = nil
        showRouteSheet = true
        planRoute()
    }

    func checkClipboardOnForeground() {
        guard config.clipboardAutoDetectEnabled else { return }
        let pb = UIPasteboard.general
        guard pb.changeCount != lastObservedClipboardChangeCount else { return }
        lastObservedClipboardChangeCount = pb.changeCount
        guard pb.hasStrings || pb.hasURLs, let raw = pb.string, !raw.isEmpty else { return }
        guard GeocodingClient.shared.looksLikeShareText(raw) else { return }

        Task {
            if let resolved = await GeocodingClient.shared.resolveShareText(raw, biasCenter: viewportCenter) {
                self.clipboardDetectedPlace = resolved
            }
        }
    }

    func previewClipboardPlace() {
        guard let place = clipboardDetectedPlace else { return }
        clipboardDetectedPlace = nil
        previewSearchPlace(place)
    }

    // MARK: - Crosshair & Coordinate Input

    func toggleCrosshairMode() {
        isCrosshairPickMode.toggle()
        isMultiPointDrawMode = false
        isSearchPanelOpen = false
        showLayerPicker = false
    }

    func confirmCrosshairPick() {
        let target = viewportCenter.toWgs84()
        if let stopIdx = routeMapPickStopIndex {
            isCrosshairPickMode = false
            routeMapPickStopIndex = nil
            showRouteSheet = true
            applyRouteStop(at: stopIdx, point: target, name: "地图选点 (\(target.formatTabular(4)))")
            Task {
                if let rev = await GeocodingClient.shared.reverseGeocode(point: target, amapKey: config.amapWebKey),
                   stopIdx < routeStops.count, routeStops[stopIdx].point == target {
                    routeStops[stopIdx].name = rev.name
                }
            }
            return
        }
        isCrosshairPickMode = false
        moveToAnchor(target, name: "精准落点", address: "")
        resolveAddressAndElevation(for: target)
    }

    func cancelCrosshairOrMultiDraw() {
        let reopenRoute = routeMapPickStopIndex != nil || isMultiPointDrawMode
        isCrosshairPickMode = false
        routeMapPickStopIndex = nil
        isMultiPointDrawMode = false
        drawnRoutePoints = []
        if reopenRoute {
            showRouteSheet = true
        }
    }

    func submitManualCoordinates(latText: String, lonText: String, system: CoordinateSystem) {
        guard let parsed = CoordinateParser.parse("\(latText), \(lonText)", system: system) else {
            showToast("坐标格式无效，请检查经纬度范围")
            return
        }
        let wgs = parsed.toWgs84()
        moveToAnchor(wgs, name: "坐标落点", address: parsed.formatTabular(6))
        resolveAddressAndElevation(for: wgs)
    }

    // MARK: - Simulation Start / Stop / Joystick

    func startOrStopSimulation() {
        if sessionState.runningSnapshot != nil {
            engine.stopSimulation()
            return
        }
        guard !isConnectingTunnel else { return }

        if config.backendMode == .ideviceTunnel {
            if pairingFileInfo?.isValid != true {
                showToast("免越狱模式需先导入配对文件并开启 LocalDevVPN")
                showSettingsSheet = true
                return
            }
            let anchor = selectedPoint
            let name = selectedName
            let addr = selectedAddress
            Task {
                let res = await engine.startPointSimulationAsync(anchor: anchor, name: name)
                switch res {
                case .success:
                    recordHistory(name: name, address: addr, point: anchor)
                    showToast("已通过免越狱隧道锁定定位：\(name)")
                case let .failure(err):
                    showToast(err.localizedDescription)
                }
            }
            return
        }

        let res = engine.startPointSimulation(anchor: selectedPoint, name: selectedName)
        switch res {
        case .success:
            recordHistory(name: selectedName, address: selectedAddress, point: selectedPoint)
            showToast("已锁定模拟定位：\(selectedName)")
        case let .failure(err):
            showToast(err.localizedDescription)
        }
    }

    func togglePause() {
        engine.togglePause()
    }

    func toggleJoystick() {
        engine.joystickVisible.toggle()
    }

    func updateJoystickVector(_ vec: JoystickVector) {
        engine.setJoystickVector(vec)
    }

    func selectJoystickMode(_ mode: MotionMode) {
        engine.joystickMotionMode = mode
    }

    // MARK: - Multi-Stop Route Planning & Continuous Map Drawing

    func openRouteSheet() {
        if routeStops.count < 2 {
            routeStops = [
                RouteStop(point: selectedPoint, name: selectedName),
                RouteStop(point: nil, name: "")
            ]
        }
        if plannedRoute == nil {
            activeRouteStopIndex = routeStops.firstIndex(where: { $0.point == nil })
        }
        isSearchPanelOpen = false
        showLayerPicker = false
        showRouteSheet = true
    }

    func addIntermediateStop() {
        guard routeStops.count < 15 else {
            showToast("最多支持 15 个途经节点")
            return
        }
        let idx = max(1, routeStops.count - 1)
        routeStops.insert(RouteStop(point: nil, name: ""), at: idx)
        activeRouteStopIndex = idx
        plannedRoute = nil
    }

    func removeRouteStop(at index: Int) {
        guard routeStops.count > 2, routeStops.indices.contains(index) else { return }
        routeStops.remove(at: index)
        activeRouteStopIndex = nil
        plannedRoute = nil
        if routeStops.allSatisfy({ $0.point != nil }) {
            planRoute()
        }
    }

    func reverseRouteStops() {
        guard routeStops.filter({ $0.point != nil }).count >= 2 else { return }
        routeStops.reverse()
        activeRouteStopIndex = nil
        plannedRoute = nil
        if routeStops.allSatisfy({ $0.point != nil }) {
            planRoute()
        }
    }

    func startRouteMapPick(for index: Int) {
        showRouteSheet = false
        activeRouteStopIndex = nil
        routeMapPickStopIndex = index
        isCrosshairPickMode = true
    }

    func startMultiPointDrawMode() {
        showRouteSheet = false
        activeRouteStopIndex = nil
        isCrosshairPickMode = false
        isMultiPointDrawMode = true
        drawnRoutePoints = []
    }

    func addDrawnRoutePoint() {
        guard drawnRoutePoints.count < 20 else {
            showToast("单次连续打点最多 20 个节点")
            return
        }
        drawnRoutePoints.append(viewportCenter.toWgs84())
    }

    func undoDrawnRoutePoint() {
        guard !drawnRoutePoints.isEmpty else { return }
        drawnRoutePoints.removeLast()
    }

    func finishMultiPointDraw() {
        guard drawnRoutePoints.count >= 2 else {
            showToast("请至少添加 2 个点")
            return
        }
        let pts = drawnRoutePoints
        routeStops = pts.enumerated().map { idx, pt in
            let label = idx == 0 ? "打点起点" : (idx == pts.count - 1 ? "打点终点" : "途经点 \(idx)")
            return RouteStop(point: pt, name: label)
        }
        drawnRoutePoints = []
        isMultiPointDrawMode = false
        plannedRoute = nil
        showRouteSheet = true
        planRoute()
    }

    func onRouteSearchQueryChanged(_ q: String) {
        routeSearchQuery = q
        routeSearchTask?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            routeSearchResults = []
            isRouteSearching = false
            return
        }
        routeSearchTask = Task {
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled else { return }
            isRouteSearching = true
            let res = await GeocodingClient.shared.suggest(
                query: trimmed,
                biasCenter: viewportCenter,
                amapKey: config.amapWebKey,
                tiandituToken: config.tiandituToken
            )
            guard !Task.isCancelled else { return }
            isRouteSearching = false
            routeSearchResults = res
        }
    }

    func applyRouteStop(at index: Int, point: GeoPoint, name: String) {
        guard routeStops.indices.contains(index) else { return }
        routeStops[index].point = point.toWgs84()
        routeStops[index].name = name
        routeSearchQuery = ""
        routeSearchResults = []
        activeRouteStopIndex = routeStops.firstIndex(where: { $0.point == nil })
        plannedRoute = nil
        if routeStops.count >= 2 && routeStops.allSatisfy({ $0.point != nil }) {
            planRoute()
        }
    }

    func selectRouteProfile(_ profile: RouteProfile) {
        routeProfile = profile
        plannedRoute = nil
        if routeStops.count >= 2 && routeStops.allSatisfy({ $0.point != nil }) {
            planRoute()
        }
    }

    func selectRouteLoopMode(_ mode: RouteLoopMode) {
        routeLoopMode = mode
        engine.setRouteLoopMode(mode)
    }

    func planRoute() {
        let valid = routeStops.compactMap { stop -> (GeoPoint, String)? in
            guard let p = stop.point else { return nil }
            return (p, stop.name)
        }
        guard valid.count >= 2 else {
            showToast("请先选定起点和终点")
            return
        }
        isPlanningRoute = true
        let firstNm = valid.first?.1.components(separatedBy: " (").first ?? "起点"
        let lastNm = valid.last?.1.components(separatedBy: " (").first ?? "终点"
        let rName = valid.count == 2 ? "\(firstNm) → \(lastNm)" : "\(firstNm) → 经\(valid.count - 2)点 → \(lastNm)"

        Task {
            let planned = await RoutePlannerClient.shared.planMultiStopRoute(
                stops: valid.map(\.0),
                profile: routeProfile,
                amapKey: config.amapWebKey,
                routeName: rName
            )
            isPlanningRoute = false
            if let planned, planned.isPlayable {
                self.plannedRoute = planned
                if config.autoAltitudeEnabled, let firstEle = planned.waypointElevations.first {
                    updateConfig { $0.altitudeMeters = firstEle }
                }
                showToast("\(planned.source) · \(Self.formatDistance(planned.totalDistanceMeters))")
            } else {
                showToast("路线规划失败，请确认起终点不同")
            }
        }
    }

    func startRouteCruise() {
        guard let route = plannedRoute ?? routePlayback?.route, route.isPlayable else {
            showToast("请先规划路线或导入 GPX 轨迹")
            return
        }
        if config.backendMode == .ideviceTunnel {
            if pairingFileInfo?.isValid != true {
                showRouteSheet = false
                showSettingsSheet = true
                showToast("免越狱模式需先导入配对文件并开启 LocalDevVPN")
                return
            }
            let profileMode = routeProfile.defaultMotionMode
            let loop = routeLoopMode
            Task {
                let res = await engine.startRouteSimulationAsync(
                    route: route,
                    mode: profileMode,
                    loopMode: loop,
                    speedMultiplier: 1.0
                )
                switch res {
                case .success:
                    showRouteSheet = false
                    if let first = route.waypoints.first {
                        selectedPoint = first
                        selectedName = route.name
                        flyCamera(to: first, zoom: 15.0)
                    }
                    showToast("开始免越狱路线巡航：\(route.name)")
                case let .failure(err):
                    showToast(err.localizedDescription)
                }
            }
            return
        }

        let res = engine.startRouteSimulation(
            route: route,
            mode: routeProfile.defaultMotionMode,
            loopMode: routeLoopMode,
            speedMultiplier: 1.0
        )
        switch res {
        case .success:
            showRouteSheet = false
            if let first = route.waypoints.first {
                selectedPoint = first
                selectedName = route.name
                flyCamera(to: first, zoom: 15.0)
            }
            showToast("开始路线巡航：\(route.name)")
        case let .failure(err):
            showToast(err.localizedDescription)
        }
    }

    func cycleRouteSpeed() {
        let cur = routePlayback?.speedMultiplier ?? 1.0
        let steps: [Double] = [0.5, 1.0, 2.0, 5.0]
        let idx = steps.firstIndex(where: { abs($0 - cur) < 0.1 }) ?? 1
        engine.setRouteSpeedMultiplier(steps[(idx + 1) % steps.count])
    }

    func cycleRouteLoopMode() {
        let cur = routePlayback?.loopMode ?? routeLoopMode
        let all = RouteLoopMode.allCases
        let idx = all.firstIndex(of: cur) ?? 0
        selectRouteLoopMode(all[(idx + 1) % all.count])
    }

    func seekRouteProgress(_ p: Double) {
        engine.seekRouteProgress(p)
    }

    func clearRoute() {
        engine.stopRoutePlaybackOnly()
        plannedRoute = nil
    }

    // MARK: - GPX Import / Export & Saved Routes / Places

    func importGpxFile(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            showToast("无法读取 GPX 文件")
            return
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        guard let parsed = GpxCodec.parse(raw, fallbackName: fallback.isEmpty ? "GPX 轨迹" : fallback) else {
            showToast("GPX 格式无效或航点不足 2 个")
            return
        }
        plannedRoute = parsed
        if let f = parsed.waypoints.first, let l = parsed.waypoints.last {
            routeStops = [
                RouteStop(point: f, name: "\(parsed.name) 起点"),
                RouteStop(point: l, name: "\(parsed.name) 终点")
            ]
            selectedPoint = f
            selectedName = parsed.name
            flyCamera(to: f, zoom: 14.5)
        }
        showToast("已导入 GPX「\(parsed.name)」（\(parsed.waypoints.count) 点）")
    }

    func exportGpxTempFile(for routeOverride: SimulatedRoute? = nil) -> URL? {
        guard let route = routeOverride ?? routePlayback?.route ?? plannedRoute else { return nil }
        let safe = route.name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "levior_route" : safe).gpx")
        let xml = GpxCodec.encode(route)
        try? xml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    var isCurrentAnchorFavorited: Bool {
        savedPlaces.contains { CoordinateConverter.distanceMeters($0.point, selectedPoint) < 15.0 }
    }

    func toggleFavoriteCurrentAnchor() {
        if let existing = savedPlaces.first(where: { CoordinateConverter.distanceMeters($0.point, selectedPoint) < 15.0 }) {
            deletePlace(existing)
            showToast("已取消收藏「\(existing.name)」")
        } else {
            let item = SavedPlace(name: selectedName, address: selectedAddress, point: selectedPoint.toWgs84())
            savedPlaces.insert(item, at: 0)
            sortAndPersistPlaces()
            showToast("已收藏「\(selectedName)」")
        }
    }

    func saveCurrentAnchorToFavorites() {
        toggleFavoriteCurrentAnchor()
    }

    func togglePlacePin(_ place: SavedPlace) {
        guard let idx = savedPlaces.firstIndex(where: { $0.id == place.id }) else { return }
        savedPlaces[idx].pinned.toggle()
        sortAndPersistPlaces()
    }

    func renamePlace(_ place: SavedPlace, newName: String, groupName: String) {
        guard let idx = savedPlaces.firstIndex(where: { $0.id == place.id }) else { return }
        savedPlaces[idx].name = newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? place.name : newName.trimmingCharacters(in: .whitespacesAndNewlines)
        savedPlaces[idx].groupName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        sortAndPersistPlaces()
        showToast("已更新「\(savedPlaces[idx].name)」")
    }

    func deletePlace(_ place: SavedPlace) {
        savedPlaces.removeAll { $0.id == place.id }
        store.saveSavedPlaces(savedPlaces)
        showToast("已删除收藏「\(place.name)」")
    }

    @discardableResult
    func importSavedPlacesDeduplicated(_ incoming: [SavedPlace]) -> Int {
        var added = 0
        for item in incoming {
            let isDup = savedPlaces.contains {
                CoordinateConverter.distanceMeters($0.point, item.point) < 10.0 && $0.name == item.name
            }
            if !isDup {
                savedPlaces.append(item)
                added += 1
            }
        }
        if added > 0 {
            sortAndPersistPlaces()
            showToast("已导入 \(added) 条收藏（重复项已跳过）")
        } else {
            showToast("无新增收藏（重复项已自动跳过）")
        }
        return added
    }

    func exportFavoritesTempFile() -> URL? {
        let json = store.encodePlacesBackup(savedPlaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("levior_favorites.json")
        try? json.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func saveCurrentRouteToLibrary() {
        guard let route = plannedRoute ?? routePlayback?.route else { return }
        if let existingIdx = savedRoutes.firstIndex(where: {
            $0.name == route.name && abs($0.route.totalDistanceMeters - route.totalDistanceMeters) < 5.0
        }) {
            savedRoutes[existingIdx].route = route
            savedRoutes[existingIdx].createdAt = Date()
            sortAndPersistRoutes()
            showToast("已更新收藏路线「\(route.name)」")
            return
        }
        let saved = SavedRoute(name: route.name, route: route)
        savedRoutes.insert(saved, at: 0)
        sortAndPersistRoutes()
        showToast("已收藏路线「\(route.name)」")
    }

    func pickSavedRoute(_ saved: SavedRoute) {
        let r = saved.route
        guard r.isPlayable, let f = r.waypoints.first, let l = r.waypoints.last else { return }
        plannedRoute = r
        routeStops = [
            RouteStop(point: f, name: "\(saved.name) 起点"),
            RouteStop(point: l, name: "\(saved.name) 终点")
        ]
        selectedPoint = f
        selectedName = saved.name
        flyCamera(to: f, zoom: 14.5)
        showRouteSheet = true
    }

    func startSavedRouteDirectly(_ saved: SavedRoute) {
        plannedRoute = saved.route
        startRouteCruise()
    }

    func toggleRoutePin(_ saved: SavedRoute) {
        guard let idx = savedRoutes.firstIndex(where: { $0.id == saved.id }) else { return }
        savedRoutes[idx].pinned.toggle()
        sortAndPersistRoutes()
    }

    func renameRoute(_ saved: SavedRoute, newName: String, groupName: String) {
        guard let idx = savedRoutes.firstIndex(where: { $0.id == saved.id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        savedRoutes[idx].name = trimmed.isEmpty ? saved.name : trimmed
        savedRoutes[idx].route.name = savedRoutes[idx].name
        savedRoutes[idx].groupName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        sortAndPersistRoutes()
        showToast("已更新路线「\(savedRoutes[idx].name)」")
    }

    func deleteSavedRoute(_ saved: SavedRoute) {
        savedRoutes.removeAll { $0.id == saved.id }
        store.saveSavedRoutes(savedRoutes)
        showToast("已删除路线「\(saved.name)」")
    }

    func deleteHistoryEntry(_ entry: HistoryEntry) {
        historyEntries.removeAll { $0.id == entry.id }
        store.saveHistory(historyEntries)
    }

    func clearHistory() {
        historyEntries = []
        store.saveHistory([])
        showToast("已清空最近记录")
    }

    // MARK: - Settings, Pairing File & Update Check

    func updateConfig(_ mutate: (inout MockConfig) -> Void) {
        var next = config
        mutate(&next)
        config = next
        store.saveConfig(next)
        engine.updateConfig(next)
    }

    func validateAndSaveKeys(amapKey: String, tiandituToken: String) {
        let cleanAmap = amapKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTdt = tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanAmap.isEmpty {
            updateConfig {
                $0.amapWebKey = ""
                $0.tiandituToken = cleanTdt
            }
            keyValidationMessage = cleanTdt.isEmpty ? "已切回免密基础搜索" : "已保存天地图 Token"
            return
        }

        isValidatingKey = true
        keyValidationMessage = "正在校验高德 Web 服务 Key..."
        Task {
            let res = await GeocodingClient.shared.validateAmapWebKey(cleanAmap)
            isValidatingKey = false
            keyValidationMessage = res.message
            if res.valid {
                updateConfig {
                    $0.amapWebKey = cleanAmap
                    $0.tiandituToken = cleanTdt
                }
            }
        }
    }

    func importPairingFile(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            showToast("无法读取配对文件")
            return
        }
        do {
            _ = try store.savePairingFileData(data, originalName: url.lastPathComponent)
            pairingFileInfo = store.inspectPairingFile()
            tunnelDiagnostic = nil
            updateConfig { $0.pairingFileName = url.lastPathComponent }
            if pairingFileInfo?.isValid == true {
                showToast("配对文件校验通过：\(url.lastPathComponent)")
            } else {
                showToast("配对文件已导入但缺少必需证书字段，请检查文件")
            }
        } catch {
            showToast("保存配对文件失败：\(error.localizedDescription)")
        }
    }

    func removePairingFile() {
        store.deletePairingFile()
        pairingFileInfo = nil
        tunnelDiagnostic = nil
        updateConfig { $0.pairingFileName = "" }
        showToast("已清除配对文件")
    }

    func testTunnelConnection() {
        guard !isTestingTunnel, !isMountingDDI else { return }
        isTestingTunnel = true
        tunnelDiagnostic = nil
        Task {
            let res = await engine.testTunnelConnection()
            isTestingTunnel = false
            tunnelDiagnostic = res
            if res.connected {
                showToast("本地隧道已打通（\(res.latencyMs) ms）")
            } else if res.lockdownVerified {
                showToast("已连通 LocalDevVPN，请查看下方状态详情")
            } else {
                showToast("隧道测试未通过，请查看下方排错指引")
            }
        }
    }

    func mountPersonalizedDDI() {
        guard !isMountingDDI, !isTestingTunnel else { return }
        isMountingDDI = true
        ddiMountProgress = "正在准备开发者镜像..."
        Task {
            let res = await engine.mountPersonalizedDDI { [weak self] progress in
                Task { @MainActor in
                    self?.ddiMountProgress = progress
                }
            }
            isMountingDDI = false
            ddiMountProgress = ""
            tunnelDiagnostic = res
            showToast(res.connected ? "开发者镜像挂载成功，隧道已打通" : "请查看下方挂载结果")
        }
    }

    func checkUpdates() {
        isCheckingUpdate = true
        updateStatusMessage = "正在检查 GitHub Releases..."
        let curVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
        Task {
            let res = await GeocodingClient.shared.checkLatestRelease(currentVersion: curVer)
            isCheckingUpdate = false
            switch res {
            case let .success(info):
                latestRelease = info
                updateStatusMessage = info.isNewer
                    ? "发现新版本 v\(info.versionName)"
                    : "当前已是最新版本（v\(curVer)）"
            case .failure:
                updateStatusMessage = "检查失败，请稍后重试或前往 GitHub 查看"
            }
        }
    }

    // MARK: - Helpers

    private func resolveAddressAndElevation(for wgs: GeoPoint) {
        reverseTask?.cancel()
        reverseTask = Task {
            if config.autoAltitudeEnabled {
                if let ele = await GeocodingClient.shared.fetchElevation(for: wgs), !Task.isCancelled {
                    updateConfig { $0.altitudeMeters = ele }
                }
            }
            if let rev = await GeocodingClient.shared.reverseGeocode(point: wgs, amapKey: config.amapWebKey),
               !Task.isCancelled, selectedPoint == wgs {
                selectedName = rev.name
                selectedAddress = rev.address
            }
        }
    }

    private func persistLastAnchor(_ pt: GeoPoint, name: String) {
        updateConfig {
            $0.lastAnchorLat = pt.latitude
            $0.lastAnchorLon = pt.longitude
            $0.lastAnchorName = name
        }
    }

    private func recordRecentSearch(_ q: String) {
        var list = recentSearches.filter { $0 != q }
        list.insert(q, at: 0)
        if list.count > 10 { list = Array(list.prefix(10)) }
        recentSearches = list
        store.saveRecentSearches(list)
    }

    private func recordHistory(name: String, address: String, point: GeoPoint) {
        var list = historyEntries.filter { CoordinateConverter.distanceMeters($0.point, point) > 5.0 }
        list.insert(HistoryEntry(name: name, address: address, point: point), at: 0)
        if list.count > 50 { list = Array(list.prefix(50)) }
        historyEntries = list
        store.saveHistory(list)
    }

    private func sortAndPersistPlaces() {
        savedPlaces.sort {
            if $0.pinned != $1.pinned { return $0.pinned && !$1.pinned }
            return $0.createdAt > $1.createdAt
        }
        store.saveSavedPlaces(savedPlaces)
    }

    private func sortAndPersistRoutes() {
        savedRoutes.sort {
            if $0.pinned != $1.pinned { return $0.pinned && !$1.pinned }
            return $0.createdAt > $1.createdAt
        }
        store.saveSavedRoutes(savedRoutes)
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    static func formatDistance(_ meters: Double) -> String {
        if meters < 1000.0 {
            return "\(Int(meters.rounded())) m"
        }
        return String(format: "%.2f km", meters / 1000.0)
    }
}
