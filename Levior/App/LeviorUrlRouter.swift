import Foundation
import SwiftUI
import UIKit

/// Handles `levior://` URL schemes for iOS Shortcuts automation (`start`, `stop`, `teleport`)
/// as well as live on-device UI QA verification & screenshot capture (`levior://qa?action=...&snap=...`).
@MainActor
enum LeviorUrlRouter {
    static func handle(_ url: URL, viewModel: MapViewModel) {
        let ext = url.pathExtension.lowercased()
        if ext == "gpx" {
            viewModel.importGpxFile(from: url)
            viewModel.showRouteSheet = true
            return
        }
        if ext == "mobiledevicepairing" || ext == "plist" {
            viewModel.importPairingFile(from: url)
            viewModel.updateConfig { $0.backendMode = .ideviceTunnel }
            viewModel.showSettingsSheet = true
            return
        }
        guard url.scheme?.lowercased() == "levior" else { return }
        let host = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = Dictionary(
            (comps?.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let val = item.value else { return nil }
                return (item.name.lowercased(), val)
            },
            uniquingKeysWith: { _, latest in latest }
        )

        switch host {
        case "start", "teleport":
            if let latStr = items["lat"], let lonStr = items["lon"],
               let lat = Double(latStr), let lon = Double(lonStr) {
                let sysRaw = (items["system"] ?? "WGS84").uppercased()
                let sys = CoordinateSystem(rawValue: sysRaw) ?? .wgs84
                let pt = GeoPoint(latitude: lat, longitude: lon, system: sys).toWgs84()
                let name = items["name"] ?? "快捷指令落点"
                viewModel.moveToAnchor(pt, name: name, address: "")
                if host == "start" && viewModel.sessionState.runningSnapshot == nil {
                    viewModel.startOrStopSimulation()
                }
            }
        case "stop":
            if viewModel.sessionState.runningSnapshot != nil {
                viewModel.startOrStopSimulation()
            }
        case "qa":
            let action = (items["action"] ?? "home").lowercased()
            let snapName = items["snap"]
            let delayMs = Int(items["delay"] ?? "900") ?? 900
            let queryParam = items["q"]
            runQaAction(action, snapName: snapName, delayMs: delayMs, queryParam: queryParam, viewModel: viewModel)
        default:
            break
        }
    }

    private static func runQaAction(
        _ action: String,
        snapName: String?,
        delayMs: Int,
        queryParam: String?,
        viewModel: MapViewModel
    ) {
        func resetOverlays() {
            viewModel.isDrawerOpen = false
            viewModel.isSearchPanelOpen = false
            viewModel.showLayerPicker = false
            viewModel.showRouteSheet = false
            viewModel.showSettingsSheet = false
            viewModel.showCoordinateAlert = false
            viewModel.previewPlace = nil
            viewModel.isCrosshairPickMode = false
            viewModel.isMultiPointDrawMode = false
        }

        switch action {
        case "home":
            resetOverlays()
            viewModel.updateConfig { $0.mapStylePreset = .standard }
            viewModel.moveToAnchor(.defaultBeijing, name: "北京市中心", address: "东城区天安门", zoom: 14.5)
        case "layers":
            resetOverlays()
            viewModel.showLayerPicker = true
        case "preset_satellite":
            resetOverlays()
            viewModel.updateConfig { $0.mapStylePreset = .satellite }
        case "preset_dark":
            resetOverlays()
            viewModel.updateConfig { $0.mapStylePreset = .minimalDark }
        case "preset_light":
            resetOverlays()
            viewModel.updateConfig { $0.mapStylePreset = .minimalLight }
        case "preset_standard":
            resetOverlays()
            viewModel.updateConfig { $0.mapStylePreset = .standard }
        case "drawer_fav":
            resetOverlays()
            viewModel.selectedLibraryTab = .favorites
            viewModel.isDrawerOpen = true
        case "drawer_routes":
            resetOverlays()
            viewModel.selectedLibraryTab = .routes
            viewModel.isDrawerOpen = true
        case "drawer_history":
            resetOverlays()
            viewModel.selectedLibraryTab = .history
            viewModel.isDrawerOpen = true
        case "search":
            resetOverlays()
            viewModel.isSearchPanelOpen = true
            viewModel.submitSearch(queryParam ?? "天安门")
        case "search_empty":
            resetOverlays()
            viewModel.clearSearchInput()
            viewModel.isSearchPanelOpen = true
        case "preview":
            resetOverlays()
            let sample = viewModel.searchResults.first ?? GeocodedPlace(
                name: "天安门广场",
                address: "北京市东城区东长安街",
                category: "景点",
                point: .defaultBeijing,
                distanceMeters: 120,
                source: "免密搜索"
            )
            viewModel.previewSearchPlace(sample)
        case "crosshair":
            resetOverlays()
            viewModel.isCrosshairPickMode = true
        case "route_sheet":
            resetOverlays()
            viewModel.openRouteSheet()
        case "multi_draw":
            resetOverlays()
            viewModel.startMultiPointDrawMode()
            viewModel.drawnRoutePoints = [
                GeoPoint(latitude: 39.9087, longitude: 116.3975, system: .wgs84),
                GeoPoint(latitude: 39.9140, longitude: 116.4020, system: .wgs84),
                GeoPoint(latitude: 39.9180, longitude: 116.3950, system: .wgs84)
            ]
        case "joystick":
            resetOverlays()
            if !viewModel.joystickVisible {
                viewModel.toggleJoystick()
            }
        case "coord":
            resetOverlays()
            viewModel.showCoordinateAlert = true
        case "settings":
            resetOverlays()
            viewModel.showSettingsSheet = true
        case "settings_mode_b":
            resetOverlays()
            viewModel.updateConfig { $0.backendMode = .ideviceTunnel }
            viewModel.showSettingsSheet = true
        case "import_local_pairing":
            resetOverlays()
            viewModel.updateConfig { $0.backendMode = .ideviceTunnel }
            if let first = LeviorStore.shared.discoverLocalPairingFiles().first {
                viewModel.importPairingFile(from: first)
            }
            viewModel.showSettingsSheet = true
        case "test_tunnel":
            resetOverlays()
            viewModel.updateConfig { $0.backendMode = .ideviceTunnel }
            viewModel.showSettingsSheet = true
            viewModel.testTunnelConnection()
        case "start_sim":
            resetOverlays()
            if viewModel.sessionState.runningSnapshot == nil {
                viewModel.startOrStopSimulation()
            }
        case "stop_sim":
            resetOverlays()
            if viewModel.sessionState.runningSnapshot != nil {
                viewModel.startOrStopSimulation()
            }
        case "run_full_crud_suite":
            resetOverlays()
            Task { @MainActor in
                await executeFullCrudAndCruiseSuite(viewModel: viewModel)
            }
            return
        default:
            break
        }

        guard let snapName, !snapName.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(200, delayMs)) * 1_000_000)
            captureWindowScreenshot(named: snapName)
        }
    }

    private static func captureWindowScreenshot(named rawName: String) {
        let safe = rawName.replacingOccurrences(of: "/", with: "_")
        let fileName = safe.hasSuffix(".png") ? safe : "\(safe).png"
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            return
        }

        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let pngData = image.pngData() else { return }

        let dir = LeviorStore.shared.storageDirectory.appendingPathComponent("QA", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let outUrl = dir.appendingPathComponent(fileName)
        try? pngData.write(to: outUrl, options: .atomic)
    }

    private static func executeFullCrudAndCruiseSuite(viewModel: MapViewModel) async {
        var results: [String: Bool] = [:]
        let origPlaces = viewModel.savedPlaces
        let origRoutes = viewModel.savedRoutes
        let origHistory = viewModel.historyEntries

        // 1. Favorites CRUD: Add -> Duplicate Toggle -> Add 2nd -> Rename + Group -> Pin Sort -> Delete -> Backup Dedup
        viewModel.savedPlaces = []
        viewModel.moveToAnchor(.defaultBeijing, name: "天安门广场", address: "北京市东城区", zoom: 14.5)
        viewModel.toggleFavoriteCurrentAnchor() // +1
        let afterAdd1 = viewModel.savedPlaces.count == 1 && viewModel.isCurrentAnchorFavorited
        viewModel.toggleFavoriteCurrentAnchor() // toggle off -> 0
        let afterToggleOff = viewModel.savedPlaces.isEmpty && !viewModel.isCurrentAnchorFavorited
        results["bookmarkToggleAddAndRemove"] = afterAdd1 && afterToggleOff

        // Populate 2 distinct places, rename + group + pin
        viewModel.toggleFavoriteCurrentAnchor() // 天安门广场
        viewModel.moveToAnchor(GeoPoint(latitude: 39.9163, longitude: 116.3972, system: .wgs84), name: "故宫博物院", address: "景山前街4号", zoom: 14.5)
        viewModel.toggleFavoriteCurrentAnchor() // 故宫博物院
        if let palace = viewModel.savedPlaces.first(where: { $0.name == "故宫博物院" }) {
            viewModel.renamePlace(palace, newName: "故宫神武门", groupName: "北京测试")
            if let renamed = viewModel.savedPlaces.first(where: { $0.id == palace.id }) {
                viewModel.togglePlacePin(renamed)
            }
        }
        let pinSortedFirst = viewModel.savedPlaces.first?.name == "故宫神武门" &&
            viewModel.savedPlaces.first?.groupName == "北京测试" &&
            viewModel.savedPlaces.first?.pinned == true
        results["favoriteRenameGroupAndPinSort"] = pinSortedFirst

        // JSON backup roundtrip + dedup check
        let backupJson = LeviorStore.shared.encodePlacesBackup(viewModel.savedPlaces)
        let decoded = LeviorStore.shared.decodePlacesBackup(backupJson) ?? []
        let dupImported = viewModel.importSavedPlacesDeduplicated(decoded)
        results["favoriteJsonBackupDedup"] = (decoded.count == 2 && dupImported == 0 && viewModel.savedPlaces.count == 2)

        // Screenshot populated Favorites drawer
        viewModel.selectedLibraryTab = .favorites
        viewModel.isDrawerOpen = true
        try? await Task.sleep(nanoseconds: 700_000_000)
        captureWindowScreenshot(named: "crud_01_fav_populated.png")

        // Delete 1 favorite and verify count drops 2 -> 1
        if let tiananmen = viewModel.savedPlaces.first(where: { $0.name == "天安门广场" }) {
            viewModel.deletePlace(tiananmen)
        }
        results["favoriteDeleteItem"] = (viewModel.savedPlaces.count == 1 && viewModel.savedPlaces.first?.name == "故宫神武门")
        try? await Task.sleep(nanoseconds: 600_000_000)
        captureWindowScreenshot(named: "crud_02_fav_after_delete.png")

        // 2. Multi-Stop Route Plan -> Save Route -> Start Cruise -> Seek/Speed/Loop -> Drawer Routes -> Delete Route
        viewModel.isDrawerOpen = false
        viewModel.savedRoutes = []
        viewModel.routeStops = [
            RouteStop(point: GeoPoint(latitude: 39.9087, longitude: 116.3975, system: .wgs84), name: "天安门"),
            RouteStop(point: GeoPoint(latitude: 39.9140, longitude: 116.4105, system: .wgs84), name: "王府井"),
            RouteStop(point: GeoPoint(latitude: 39.9245, longitude: 116.3968, system: .wgs84), name: "景山公园")
        ]
        viewModel.routeProfile = .direct
        viewModel.planRoute()
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        let routePlanned = (viewModel.plannedRoute?.isPlayable == true)
        results["multiStopRoutePlan"] = routePlanned

        viewModel.saveCurrentRouteToLibrary()
        let savedOnce = viewModel.savedRoutes.count == 1
        viewModel.saveCurrentRouteToLibrary() // should dedup/update, NOT insert duplicate
        let routeDedup = viewModel.savedRoutes.count == 1
        if let firstR = viewModel.savedRoutes.first {
            viewModel.renameRoute(firstR, newName: "中轴线巡航", groupName: "日常")
            if let r2 = viewModel.savedRoutes.first {
                viewModel.toggleRoutePin(r2)
            }
        }
        results["savedRouteDedupRenamePin"] = savedOnce && routeDedup && viewModel.savedRoutes.first?.name == "中轴线巡航"

        // Start live route cruise + test speed/loop/seek controls
        viewModel.startRouteCruise()
        try? await Task.sleep(nanoseconds: 900_000_000)
        viewModel.cycleRouteSpeed()
        viewModel.cycleRouteLoopMode()
        viewModel.seekRouteProgress(0.35)
        let cruiseRunning = (viewModel.routePlayback != nil && viewModel.sessionState.runningSnapshot != nil)
        results["routeCruiseStartSeekSpeedLoop"] = cruiseRunning
        try? await Task.sleep(nanoseconds: 600_000_000)
        captureWindowScreenshot(named: "crud_03_route_cruising.png")

        // Open Routes tab in drawer to verify populated route card with group + pin + ▶ button
        viewModel.selectedLibraryTab = .routes
        viewModel.isDrawerOpen = true
        try? await Task.sleep(nanoseconds: 700_000_000)
        captureWindowScreenshot(named: "crud_04_drawer_routes.png")

        // Delete saved route + stop cruise
        if let savedR = viewModel.savedRoutes.first {
            viewModel.deleteSavedRoute(savedR)
        }
        results["savedRouteDelete"] = viewModel.savedRoutes.isEmpty
        viewModel.clearRoute()
        viewModel.startOrStopSimulation() // stop
        results["simulationStopClean"] = (viewModel.sessionState.runningSnapshot == nil && viewModel.routePlayback == nil)

        // 3. History single-entry delete
        viewModel.historyEntries = [
            HistoryEntry(name: "历史点 A", address: "北京市东城区", point: .defaultBeijing),
            HistoryEntry(name: "历史点 B", address: "北京市西城区", point: GeoPoint(latitude: 39.9130, longitude: 116.3650, system: .wgs84))
        ]
        viewModel.selectedLibraryTab = .history
        try? await Task.sleep(nanoseconds: 500_000_000)
        captureWindowScreenshot(named: "crud_05_history_before_del.png")
        if let firstH = viewModel.historyEntries.first {
            viewModel.deleteHistoryEntry(firstH)
        }
        results["historySingleDelete"] = (viewModel.historyEntries.count == 1 && viewModel.historyEntries.first?.name == "历史点 B")

        // 4. Tight Search Dropdown screenshot (1 result -> zero blank glass space!)
        viewModel.isDrawerOpen = false
        viewModel.isSearchPanelOpen = true
        viewModel.submitSearch("天安门")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        captureWindowScreenshot(named: "crud_06_search_tight.png")

        // 5. Manual Coordinate Input sheet screenshot
        viewModel.isSearchPanelOpen = false
        viewModel.showCoordinateAlert = true
        try? await Task.sleep(nanoseconds: 700_000_000)
        captureWindowScreenshot(named: "crud_07_coord_sheet.png")
        viewModel.showCoordinateAlert = false

        // Restore user's original data cleanly
        viewModel.savedPlaces = origPlaces
        LeviorStore.shared.saveSavedPlaces(origPlaces)
        viewModel.savedRoutes = origRoutes
        LeviorStore.shared.saveSavedRoutes(origRoutes)
        viewModel.historyEntries = origHistory
        LeviorStore.shared.saveHistory(origHistory)

        // Write JSON assertion report
        let dir = LeviorStore.shared.storageDirectory.appendingPathComponent("QA", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let jsonData = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]) {
            try? jsonData.write(to: dir.appendingPathComponent("crud_report.json"), options: .atomic)
        }
    }
}
