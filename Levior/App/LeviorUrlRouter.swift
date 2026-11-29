import Foundation
import SwiftUI
import UIKit

/// Handles `levior://` URL schemes for iOS Shortcuts automation (`start`, `stop`, `teleport`)
/// as well as live on-device UI QA verification & screenshot capture (`levior://qa?action=...&snap=...`).
@MainActor
enum LeviorUrlRouter {
    static func handle(_ url: URL, viewModel: MapViewModel) {
        if url.pathExtension.lowercased() == "gpx" {
            viewModel.importGpxFile(from: url)
            viewModel.showRouteSheet = true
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
            runQaAction(action, snapName: snapName, delayMs: delayMs, viewModel: viewModel)
        default:
            break
        }
    }

    private static func runQaAction(
        _ action: String,
        snapName: String?,
        delayMs: Int,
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
            viewModel.submitSearch("天安门")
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
}
