import SwiftUI
import UIKit

struct MainMapScreen: View {
    @ObservedObject var viewModel: MapViewModel
    @FocusState private var searchFocused: Bool
    @State private var joystickOffset: CGSize = .zero
    @State private var joystickDragAccum: CGSize = .zero
    @State private var isJoystickCollapsed: Bool = false

    private let quickCategories = ["地铁站", "商场", "火车站", "公园", "写字楼", "医院"]

    private var activePoint: GeoPoint {
        viewModel.sessionState.runningSnapshot?.currentPoint ?? viewModel.selectedPoint
    }

    private var mapRoutePoints: [GeoPoint] {
        if viewModel.isMultiPointDrawMode {
            return viewModel.drawnRoutePoints
        }
        return viewModel.routePlayback?.route.waypoints ?? viewModel.plannedRoute?.waypoints ?? []
    }

    private var mapRouteStopPoints: [GeoPoint] {
        if viewModel.isMultiPointDrawMode {
            return viewModel.drawnRoutePoints
        }
        guard viewModel.routeStops.count > 2 else { return [] }
        return viewModel.routeStops.dropFirst().dropLast().compactMap(\.point)
    }

    private var isDarkBackdrop: Bool {
        viewModel.config.mapStylePreset.isDarkBackdrop
    }

    var body: some View {
        GeometryReader { geo in
            let isCompactSE = geo.size.height < 720
            let railButtonSize: CGFloat = isCompactSE ? 36 : 40
            let outerPad: CGFloat = isCompactSE ? 10 : 14
            let drawerWidth = min(310, geo.size.width * 0.78)

            ZStack {
                ChinaTileMapView(
                    stylePreset: viewModel.config.mapStylePreset,
                    tiandituToken: viewModel.config.tiandituToken,
                    cameraRequest: viewModel.cameraRequest,
                    selectedPoint: viewModel.selectedPoint,
                    previewPoint: viewModel.previewPlace?.point,
                    activeMockPoint: viewModel.sessionState.runningSnapshot?.currentPoint,
                    routePoints: mapRoutePoints,
                    routeStopPoints: mapRouteStopPoints,
                    isMockRunning: viewModel.sessionState.runningSnapshot != nil,
                    onMapTap: {
                        searchFocused = false
                        viewModel.onMapBlankTap()
                    },
                    onMapLongPress: { pt in
                        searchFocused = false
                        viewModel.onMapLongPress(pt)
                    },
                    onCameraIdle: { center in
                        viewModel.onCameraIdle(center)
                    }
                )
                .ignoresSafeArea()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if viewModel.isCrosshairPickMode || viewModel.isMultiPointDrawMode {
                    CrosshairReticleView()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                // Bottom Stack: Tool Rail + Route Playback / Crosshair / Multi-Draw + Anchor Card
                VStack(spacing: isCompactSE ? 8 : 10) {
                    if !viewModel.isSearchPanelOpen {
                        HStack(alignment: .bottom, spacing: 8) {
                            // Optional Draggable / Collapsible Mini Joystick on Left (yields space if LayerPicker is open on compact SE3)
                            if viewModel.joystickVisible && !(isCompactSE && viewModel.showLayerPicker) {
                                FloatingMiniJoystickView(
                                    mode: viewModel.joystickMotionMode,
                                    isCollapsed: $isJoystickCollapsed,
                                    glassEnabled: viewModel.config.glassEffectEnabled,
                                    isDarkBackdrop: isDarkBackdrop,
                                    onCycleMode: {
                                        let all = MotionMode.allCases
                                        let idx = all.firstIndex(of: viewModel.joystickMotionMode) ?? 0
                                        viewModel.selectJoystickMode(all[(idx + 1) % all.count])
                                    },
                                    onVectorChange: { vec in
                                        viewModel.updateJoystickVector(vec)
                                    },
                                    onClose: {
                                        viewModel.updateJoystickVector(.zero)
                                        viewModel.toggleJoystick()
                                    }
                                )
                                .offset(
                                    x: joystickOffset.width + joystickDragAccum.width,
                                    y: joystickOffset.height + joystickDragAccum.height
                                )
                                .gesture(
                                    DragGesture()
                                        .onChanged { val in
                                            joystickDragAccum = val.translation
                                        }
                                        .onEnded { val in
                                            joystickOffset.width += val.translation.width
                                            joystickOffset.height += val.translation.height
                                            joystickDragAccum = .zero
                                        }
                                )
                            }

                            Spacer(minLength: 0)

                            if viewModel.showLayerPicker {
                                LayerQuickPickerBar(
                                    selected: viewModel.config.mapStylePreset,
                                    glassEnabled: viewModel.config.glassEffectEnabled,
                                    isDarkBackdrop: isDarkBackdrop
                                ) { preset in
                                    viewModel.updateConfig { $0.mapStylePreset = preset }
                                    viewModel.showLayerPicker = false
                                }
                            }

                            FloatingToolsRail(
                                buttonSize: railButtonSize,
                                glassEnabled: viewModel.config.glassEffectEnabled,
                                isDarkBackdrop: isDarkBackdrop,
                                layerOpen: viewModel.showLayerPicker,
                                crosshairActive: viewModel.isCrosshairPickMode || viewModel.isMultiPointDrawMode,
                                routeActive: viewModel.routePlayback != nil || viewModel.plannedRoute != nil,
                                joystickActive: viewModel.joystickVisible,
                                onToggleLayers: { viewModel.showLayerPicker.toggle() },
                                onToggleCrosshair: { viewModel.toggleCrosshairMode() },
                                onOpenRoute: { viewModel.openRouteSheet() },
                                onRecenter: { viewModel.recenterMap() },
                                onOpenCoordInput: { viewModel.showCoordinateAlert = true },
                                onToggleJoystick: { viewModel.toggleJoystick() }
                            )
                        }
                    }

                    if let pb = viewModel.routePlayback,
                       !viewModel.isCrosshairPickMode,
                       !viewModel.isMultiPointDrawMode {
                        RoutePlaybackStripView(
                            playback: pb,
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            onSeek: { viewModel.seekRouteProgress($0) },
                            onCycleSpeed: { viewModel.cycleRouteSpeed() },
                            onCycleLoop: { viewModel.cycleRouteLoopMode() },
                            onStop: { viewModel.clearRoute() }
                        )
                    }

                    if viewModel.isMultiPointDrawMode {
                        MultiStopDrawBannerView(
                            pointCount: viewModel.drawnRoutePoints.count,
                            centerPoint: viewModel.viewportCenter.toSystem(viewModel.config.displaySystem),
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            onCancel: { viewModel.cancelCrosshairOrMultiDraw() },
                            onUndo: { viewModel.undoDrawnRoutePoint() },
                            onAddPoint: { viewModel.addDrawnRoutePoint() },
                            onFinish: { viewModel.finishMultiPointDraw() }
                        )
                    }

                    if viewModel.isCrosshairPickMode {
                        let roleText: String? = viewModel.routeMapPickStopIndex.map { idx in
                            Self.stopRoleLabel(index: idx, total: max(2, viewModel.routeStops.count))
                        }
                        CrosshairConfirmBannerView(
                            title: roleText.map { "选定路线\($0)" } ?? "中心准星",
                            confirmLabel: roleText.map { "确认\($0)" } ?? "确认落点",
                            centerPoint: viewModel.viewportCenter.toSystem(viewModel.config.displaySystem),
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            onCancel: { viewModel.cancelCrosshairOrMultiDraw() },
                            onConfirm: { viewModel.confirmCrosshairPick() }
                        )
                    }

                    // Bottom Preview Card OR Active Anchor Card
                    LeviorGlassCard(
                        glassEnabled: viewModel.config.glassEffectEnabled,
                        isDarkBackdrop: isDarkBackdrop,
                        cornerRadius: isCompactSE ? 18 : 22
                    ) {
                        if let preview = viewModel.previewPlace {
                            SearchPreviewCardContent(
                                place: preview,
                                displaySystem: viewModel.config.displaySystem,
                                compact: isCompactSE,
                                onBack: { viewModel.returnToSearchList() },
                                onDismiss: { viewModel.previewPlace = nil },
                                onRoute: { viewModel.routeToPreviewPlace() },
                                onConfirm: { viewModel.confirmPreviewPlace() }
                            )
                        } else {
                            ActiveAnchorCardContent(
                                name: viewModel.selectedName,
                                address: viewModel.selectedAddress,
                                point: activePoint.toSystem(viewModel.config.displaySystem),
                                altitudeMeters: viewModel.currentDisplayAltitude,
                                isFavorited: viewModel.isCurrentAnchorFavorited,
                                running: viewModel.sessionState.runningSnapshot,
                                compact: isCompactSE,
                                onBookmark: { viewModel.toggleFavoriteCurrentAnchor() },
                                onStartOrStop: { viewModel.startOrStopSimulation() },
                                onTogglePause: { viewModel.togglePause() }
                            )
                        }
                    }
                }
                .padding(.horizontal, outerPad)
                .padding(.bottom, isCompactSE ? 8 : 10)
            }
            .overlay(alignment: .top) {
                // 4. Top Bar: Standalone 44pt Sidebar Button + Search Capsule + Dropdown
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        // Standalone 44x44 frosted glass button (zero UITextField hit-test contention)
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            searchFocused = false
                            viewModel.isSearchPanelOpen = false
                            viewModel.showLayerPicker = false
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                viewModel.isDrawerOpen = true
                            }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Circle()
                                    .fill(
                                        viewModel.config.glassEffectEnabled
                                        ? AnyShapeStyle(.ultraThinMaterial)
                                        : AnyShapeStyle(isDarkBackdrop ? Color(white: 0.12) : Color(white: 0.98))
                                    )
                                    .frame(width: isCompactSE ? 42 : 44, height: isCompactSE ? 42 : 44)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                isDarkBackdrop ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                                                lineWidth: 0.8
                                            )
                                    )
                                    .shadow(color: Color.black.opacity(isDarkBackdrop ? 0.28 : 0.10), radius: 8, x: 0, y: 3)
                                    .overlay {
                                        Image(systemName: "line.3.horizontal")
                                            .font(.system(size: 17, weight: .bold))
                                            .foregroundStyle(Color.primary)
                                    }

                                if viewModel.config.backendMode == .directCLSimulation && !viewModel.isDirectEntitlementReady {
                                    Circle()
                                        .fill(LeviorPalette.amber)
                                        .frame(width: 8, height: 8)
                                        .offset(x: -3, y: 3)
                                }
                            }
                            .contentShape(Circle())
                        }
                        .buttonStyle(.borderless)

                        // Search Input Capsule
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: 22
                        ) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 6)

                                TextField("搜索地点、经纬度或分享链接", text: Binding(
                                    get: { viewModel.searchQuery },
                                    set: { viewModel.onSearchQueryChanged($0) }
                                ))
                                .focused($searchFocused)
                                .font(.system(size: isCompactSE ? 14 : 15))
                                .submitLabel(.search)
                                .onSubmit {
                                    searchFocused = false
                                    viewModel.submitSearch()
                                }
                                .onChange(of: searchFocused) { focused in
                                    if focused {
                                        viewModel.isSearchPanelOpen = true
                                        viewModel.showLayerPicker = false
                                    }
                                }

                                if viewModel.isSearching {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                        .padding(.trailing, 4)
                                } else if !viewModel.searchQuery.isEmpty || viewModel.isSearchPanelOpen {
                                    Button {
                                        viewModel.searchQuery = ""
                                        viewModel.searchResults = []
                                        searchFocused = false
                                        viewModel.isSearchPanelOpen = false
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 32, height: 32)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(LeviorTapButtonStyle())
                                }
                            }
                            .frame(height: isCompactSE ? 42 : 44)
                            .padding(.horizontal, 6)
                        }
                    }

                    if let clipPlace = viewModel.clipboardDetectedPlace, !viewModel.isSearchPanelOpen {
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: 16
                        ) {
                            HStack(spacing: 8) {
                                Image(systemName: "link")
                                    .foregroundStyle(LeviorPalette.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("剪贴板位置 · \(clipPlace.name)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                    Text("\(clipPlace.source) · \(clipPlace.point.toSystem(viewModel.config.displaySystem).formatTabular(4))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button("预览") {
                                    viewModel.previewClipboardPlace()
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(LeviorPalette.accent))

                                Button {
                                    viewModel.clipboardDetectedPlace = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }

                    if viewModel.isSearchPanelOpen {
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: 18
                        ) {
                            SearchDropdownPanel(
                                query: viewModel.searchQuery,
                                results: viewModel.searchResults,
                                recentSearches: viewModel.recentSearches,
                                categories: quickCategories,
                                displaySystem: viewModel.config.displaySystem,
                                hasEnhancedKey: viewModel.config.hasEnhancedSearchKey,
                                maxHeight: isCompactSE ? 260 : 340,
                                onPickCategoryOrRecent: { q in
                                    searchFocused = false
                                    viewModel.submitSearch(q)
                                },
                                onClearRecent: {
                                    viewModel.recentSearches = []
                                    LeviorStore.shared.saveRecentSearches([])
                                },
                                onPickResult: { place in
                                    searchFocused = false
                                    viewModel.previewSearchPlace(place)
                                },
                                onOpenSettings: {
                                    searchFocused = false
                                    viewModel.isSearchPanelOpen = false
                                    viewModel.showSettingsSheet = true
                                }
                            )
                        }
                    }
                }
                .padding(.horizontal, outerPad)
                .padding(.top, isCompactSE ? 8 : 10)
            }
            .overlay {
                // 5. Always-Mounted Smooth Offset Glass Drawer + Scrim
                ZStack(alignment: .leading) {
                    Color.black
                        .opacity(viewModel.isDrawerOpen ? 0.28 : 0.0)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                viewModel.isDrawerOpen = false
                            }
                        }

                    LibraryDrawerView(viewModel: viewModel)
                        .frame(width: drawerWidth)
                        .frame(maxHeight: .infinity)
                        .offset(x: viewModel.isDrawerOpen ? 0 : -(drawerWidth + 64))
                        .opacity(viewModel.isDrawerOpen ? 1.0 : 0.0)
                        .gesture(
                            DragGesture(minimumDistance: 20)
                                .onEnded { val in
                                    if val.translation.width < -35 {
                                        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                            viewModel.isDrawerOpen = false
                                        }
                                    }
                                }
                        )
                }
                .allowsHitTesting(viewModel.isDrawerOpen)
                .animation(.spring(response: 0.26, dampingFraction: 0.88), value: viewModel.isDrawerOpen)
            }
            .overlay(alignment: .top) {
                if let toast = viewModel.toastMessage {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .padding(.top, isCompactSE ? 58 : 64)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .environment(\.colorScheme, isDarkBackdrop && viewModel.config.glassEffectEnabled ? .dark : .light)
        }
        .sheet(isPresented: $viewModel.showRouteSheet) {
            RoutePlannerSheet(viewModel: viewModel)
                .presentationDetents([.fraction(0.78), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheetView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $viewModel.showCoordinateAlert) {
            CoordinateInputSheet(
                initialPoint: viewModel.selectedPoint,
                initialSystem: viewModel.config.displaySystem
            ) { lat, lon, sys in
                viewModel.submitManualCoordinates(latText: lat, lonText: lon, system: sys)
            }
            .presentationDetents([.height(310)])
        }
    }

    static func stopRoleLabel(index: Int, total: Int) -> String {
        if index <= 0 { return "起点" }
        if index >= total - 1 { return "终点" }
        return "途经点 \(index)"
    }
}

// MARK: - Subcomponents

private struct CrosshairReticleView: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: 3.2)
                .frame(width: 30, height: 30)
            Circle()
                .stroke(LeviorPalette.accent, lineWidth: 1.8)
                .frame(width: 30, height: 30)
            Rectangle()
                .fill(LeviorPalette.accent)
                .frame(width: 10, height: 1.8)
                .offset(x: -17)
            Rectangle()
                .fill(LeviorPalette.accent)
                .frame(width: 10, height: 1.8)
                .offset(x: 17)
            Rectangle()
                .fill(LeviorPalette.accent)
                .frame(width: 1.8, height: 10)
                .offset(y: -17)
            Rectangle()
                .fill(LeviorPalette.accent)
                .frame(width: 1.8, height: 10)
                .offset(y: 17)
            Circle()
                .fill(LeviorPalette.accent)
                .frame(width: 5, height: 5)
        }
    }
}

private struct FloatingToolsRail: View {
    let buttonSize: CGFloat
    let glassEnabled: Bool
    let isDarkBackdrop: Bool
    let layerOpen: Bool
    let crosshairActive: Bool
    let routeActive: Bool
    let joystickActive: Bool
    let onToggleLayers: () -> Void
    let onToggleCrosshair: () -> Void
    let onOpenRoute: () -> Void
    let onRecenter: () -> Void
    let onOpenCoordInput: () -> Void
    let onToggleJoystick: () -> Void

    var body: some View {
        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 20) {
            VStack(spacing: 0) {
                railBtn("square.3.layers.3d", active: layerOpen, action: onToggleLayers)
                divider
                railBtn("scope", active: crosshairActive, action: onToggleCrosshair)
                divider
                railBtn("point.topleft.down.curvedto.point.bottomright.up", active: routeActive, action: onOpenRoute)
                divider
                railBtn("location.fill", active: false, action: onRecenter)
                divider
                railBtn("mappin.and.ellipse", active: false, action: onOpenCoordInput)
                divider
                railBtn("gamecontroller.fill", active: joystickActive, action: onToggleJoystick)
            }
            .padding(4)
        }
    }

    private var divider: some View {
        Divider().frame(width: 20)
    }

    private func railBtn(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? LeviorPalette.accent : Color.primary)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(LeviorTapButtonStyle())
    }
}

private struct LayerQuickPickerBar: View {
    let selected: MapStylePreset
    let glassEnabled: Bool
    let isDarkBackdrop: Bool
    let onSelect: (MapStylePreset) -> Void

    private let presets: [MapStylePreset] = [.standard, .satellite, .minimalLight, .minimalDark]

    var body: some View {
        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 16) {
            HStack(spacing: 4) {
                ForEach(presets) { p in
                    let active = p == selected
                    Button {
                        onSelect(p)
                    } label: {
                        Text(p.shortLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(active ? .white : .primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(active ? LeviorPalette.accent : Color.secondary.opacity(0.14))
                            )
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
            }
            .padding(5)
        }
    }
}

private struct ActiveAnchorCardContent: View {
    let name: String
    let address: String
    let point: GeoPoint
    let altitudeMeters: Double
    let isFavorited: Bool
    let running: MockSessionState.RunningSnapshot?
    let compact: Bool
    let onBookmark: () -> Void
    let onStartOrStop: () -> Void
    let onTogglePause: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(alignment: .center, spacing: 8) {
                LeviorStatusDot(active: running != nil, paused: running?.isPaused == true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: compact ? 15 : 16, weight: .semibold))
                        .lineLimit(1)
                    if !address.isEmpty && address != name {
                        Text(address)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text("\(point.formatTabular(5)) · 海拔 \(Int(altitudeMeters.rounded()))m")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: onBookmark) {
                    Image(systemName: isFavorited ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(isFavorited ? LeviorPalette.accent : Color.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LeviorTapButtonStyle())
            }

            HStack(spacing: 8) {
                Button(action: onStartOrStop) {
                    HStack(spacing: 6) {
                        Image(systemName: running != nil ? "stop.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(running != nil ? "停止模拟" : "开始模拟")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: compact ? 38 : 42)
                    .background(
                        Capsule().fill(running != nil ? LeviorPalette.destructive : LeviorPalette.accent)
                    )
                }
                .buttonStyle(LeviorTapButtonStyle())

                if let running {
                    Button(action: onTogglePause) {
                        Image(systemName: running.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: compact ? 38 : 42, height: compact ? 38 : 42)
                            .background(Circle().fill(Color.secondary.opacity(0.18)))
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
            }
        }
        .padding(.horizontal, compact ? 12 : 15)
        .padding(.vertical, compact ? 10 : 12)
    }
}

private struct SearchPreviewCardContent: View {
    let place: GeocodedPlace
    let displaySystem: CoordinateSystem
    let compact: Bool
    let onBack: () -> Void
    let onDismiss: () -> Void
    let onRoute: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(LeviorPalette.accent)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(place.name)
                            .font(.system(size: compact ? 15 : 16, weight: .semibold))
                            .lineLimit(1)
                        if !place.category.isEmpty {
                            Text(place.category)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(LeviorPalette.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(LeviorPalette.accentSoft))
                        }
                    }
                    if !place.address.isEmpty && place.address != place.name {
                        Text(place.address)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text("预览中 · \(place.point.toSystem(displaySystem).formatTabular(5))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(LeviorTapButtonStyle())
            }

            HStack(spacing: 8) {
                Button(action: onBack) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: compact ? 36 : 40)
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))
                }
                .buttonStyle(LeviorTapButtonStyle())

                Button(action: onRoute) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond")
                            .font(.system(size: 12, weight: .semibold))
                        Text("路线")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(LeviorPalette.accent)
                    .padding(.horizontal, 12)
                    .frame(height: compact ? 36 : 40)
                    .background(Capsule().fill(LeviorPalette.accentSoft))
                }
                .buttonStyle(LeviorTapButtonStyle())

                Button(action: onConfirm) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                        Text("设为落点")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: compact ? 36 : 40)
                    .background(Capsule().fill(LeviorPalette.accent))
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        }
        .padding(.horizontal, compact ? 12 : 15)
        .padding(.vertical, compact ? 10 : 12)
    }
}

private struct CrosshairConfirmBannerView: View {
    let title: String
    let confirmLabel: String
    let centerPoint: GeoPoint
    let glassEnabled: Bool
    let isDarkBackdrop: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 16) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                    Text(centerPoint.formatTabular(4))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("取消", action: onCancel)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))
                    .buttonStyle(LeviorTapButtonStyle())

                Button(action: onConfirm) {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                        Text(confirmLabel)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(LeviorPalette.accent))
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}

private struct MultiStopDrawBannerView: View {
    let pointCount: Int
    let centerPoint: GeoPoint
    let glassEnabled: Bool
    let isDarkBackdrop: Bool
    let onCancel: () -> Void
    let onUndo: () -> Void
    let onAddPoint: () -> Void
    let onFinish: () -> Void

    var body: some View {
        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 16) {
            VStack(spacing: 7) {
                HStack {
                    Text("连续打点 · 已选 \(pointCount) 点")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(centerPoint.formatTabular(4))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Button("取消", action: onCancel)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.secondary.opacity(0.16)))
                        .buttonStyle(LeviorTapButtonStyle())

                    Button("撤销", action: onUndo)
                        .font(.system(size: 12, weight: .medium))
                        .opacity(pointCount > 0 ? 1.0 : 0.4)
                        .disabled(pointCount == 0)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.secondary.opacity(0.16)))
                        .buttonStyle(LeviorTapButtonStyle())

                    let addTint = isDarkBackdrop ? Color(red: 0.42, green: 0.74, blue: 1.0) : LeviorPalette.accent
                    Button(action: onAddPoint) {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text("加点")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(addTint)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(addTint.opacity(isDarkBackdrop ? 0.24 : 0.14)))
                    }
                    .buttonStyle(LeviorTapButtonStyle())

                    Button(action: onFinish) {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("完成")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(pointCount >= 2 ? LeviorPalette.accent : Color.gray.opacity(0.4)))
                    }
                    .disabled(pointCount < 2)
                    .buttonStyle(LeviorTapButtonStyle())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}

private struct RoutePlaybackStripView: View {
    let playback: RoutePlaybackState
    let glassEnabled: Bool
    let isDarkBackdrop: Bool
    let onSeek: (Double) -> Void
    let onCycleSpeed: () -> Void
    let onCycleLoop: () -> Void
    let onStop: () -> Void

    var body: some View {
        let km = playback.route.totalDistanceMeters / 1000.0
        let multStr = playback.speedMultiplier.truncatingRemainder(dividingBy: 1.0) == 0
            ? "\(Int(playback.speedMultiplier))x"
            : String(format: "%.1fx", playback.speedMultiplier)

        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 16) {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LeviorPalette.accent)
                    Text("\(playback.route.name) (\(String(format: "%.1f", km)) km)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(multStr, action: onCycleSpeed)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LeviorPalette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(LeviorPalette.accentSoft))
                        .buttonStyle(LeviorTapButtonStyle())

                    Button(playback.loopMode.label, action: onCycleLoop)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.secondary.opacity(0.16)))
                        .buttonStyle(LeviorTapButtonStyle())

                    Button(action: onStop) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }

                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { playback.progress },
                            set: { onSeek($0) }
                        ),
                        in: 0...1
                    )
                    .tint(LeviorPalette.accent)

                    Text(playback.isFinished ? "已到达" : "\(Int((playback.progress * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
        }
    }
}

private struct FloatingMiniJoystickView: View {
    let mode: MotionMode
    @Binding var isCollapsed: Bool
    let glassEnabled: Bool
    let isDarkBackdrop: Bool
    let onCycleMode: () -> Void
    let onVectorChange: (JoystickVector) -> Void
    let onClose: () -> Void

    @State private var knobOffset: CGSize = .zero
    private let maxRadius: CGFloat = 28

    var body: some View {
        if isCollapsed {
            LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 21) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        isCollapsed = false
                    }
                } label: {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(LeviorPalette.accent)
                        .frame(width: 42, height: 42)
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        } else {
            LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 20) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Button(mode.label, action: onCycleMode)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(LeviorPalette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(LeviorPalette.accentSoft))
                            .buttonStyle(LeviorTapButtonStyle())

                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                isCollapsed = true
                            }
                        } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                    }

                    ZStack {
                        Circle()
                            .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1.2)
                            .background(Circle().fill(Color.secondary.opacity(0.08)))
                            .frame(width: 78, height: 78)

                        Circle()
                            .fill(LeviorPalette.accent)
                            .frame(width: 26, height: 26)
                            .shadow(color: LeviorPalette.accent.opacity(0.35), radius: 4)
                            .offset(knobOffset)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let dx = value.translation.width
                                        let dy = value.translation.height
                                        let dist = hypot(dx, dy)
                                        let clamped = min(maxRadius, dist)
                                        if dist > 0.5 {
                                            knobOffset = CGSize(width: dx / dist * clamped, height: dy / dist * clamped)
                                            // Map screen (dx right = East 90°, dy up = North 0°)
                                            let bearing = (atan2(dx, -dy) * 180.0 / .pi + 360.0).truncatingRemainder(dividingBy: 360.0)
                                            let mag = Double(clamped / maxRadius)
                                            onVectorChange(JoystickVector(angleDegrees: bearing, magnitude: mag))
                                        }
                                    }
                                    .onEnded { _ in
                                        withAnimation(.spring(response: 0.2, dampingFraction: 0.75)) {
                                            knobOffset = .zero
                                        }
                                        onVectorChange(.zero)
                                    }
                            )
                    }
                }
                .padding(8)
            }
        }
    }
}

private struct SearchDropdownPanel: View {
    let query: String
    let results: [GeocodedPlace]
    let recentSearches: [String]
    let categories: [String]
    let displaySystem: CoordinateSystem
    let hasEnhancedKey: Bool
    let maxHeight: CGFloat
    let onPickCategoryOrRecent: (String) -> Void
    let onClearRecent: () -> Void
    let onPickResult: (GeocodedPlace) -> Void
    let onOpenSettings: () -> Void

    private var needsScroll: Bool {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return recentSearches.count > 4
        }
        return results.count > 4
    }

    var body: some View {
        if needsScroll {
            ScrollView {
                panelContent
            }
            .frame(maxHeight: maxHeight)
        } else {
            panelContent
        }
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 0) {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(categories, id: \.self) { cat in
                                Button(cat) {
                                    onPickCategoryOrRecent(cat)
                                }
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                .buttonStyle(LeviorTapButtonStyle())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }

                    if !recentSearches.isEmpty {
                        Divider()
                        HStack {
                            Text("最近搜索")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("清空", action: onClearRecent)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 4)

                        ForEach(recentSearches, id: \.self) { item in
                            Button {
                                onPickCategoryOrRecent(item)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                    Text(item)
                                        .font(.system(size: 13))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                    }
                } else if !results.isEmpty {
                    ForEach(results) { item in
                        Button {
                            onPickResult(item)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "mappin.circle.fill")
                                    .foregroundStyle(LeviorPalette.accent)
                                    .font(.system(size: 16))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(item.name)
                                            .font(.system(size: 14, weight: .medium))
                                            .lineLimit(1)
                                        if !item.category.isEmpty {
                                            Text(item.category)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(LeviorPalette.accent)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(RoundedRectangle(cornerRadius: 4).fill(LeviorPalette.accentSoft))
                                        }
                                    }
                                    Text(item.address.isEmpty ? item.point.toSystem(displaySystem).formatTabular(5) : item.address)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if let dist = item.distanceMeters {
                                    Text(MapViewModel.formatDistance(dist))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                        Divider().padding(.leading, 36)
                    }
                } else {
                    Text("输入地名搜索，或直接粘贴经纬度 / 分享链接")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(14)
                }

                if !hasEnhancedKey {
                    Divider()
                    Button(action: onOpenSettings) {
                        HStack {
                            Text("配置免费高德 / 天地图 Key 增强精细 POI 检索")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text("去配置")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(LeviorPalette.accent)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
        }
    }
}

private struct CoordinateInputSheet: View {
    let initialPoint: GeoPoint
    let initialSystem: CoordinateSystem
    let onConfirm: (String, String, CoordinateSystem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var system: CoordinateSystem
    @State private var latText: String
    @State private var lonText: String

    init(initialPoint: GeoPoint, initialSystem: CoordinateSystem, onConfirm: @escaping (String, String, CoordinateSystem) -> Void) {
        self.initialPoint = initialPoint
        self.initialSystem = initialSystem
        self.onConfirm = onConfirm
        let conv = initialPoint.toSystem(initialSystem)
        _system = State(initialValue: initialSystem)
        _latText = State(initialValue: String(format: "%.6f", conv.latitude))
        _lonText = State(initialValue: String(format: "%.6f", conv.longitude))
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("坐标系", selection: $system) {
                    ForEach(CoordinateSystem.allCases) { cs in
                        Text(cs.code).tag(cs)
                    }
                }
                .pickerStyle(.segmented)

                TextField("纬度 Latitude (-90 ~ 90)", text: $latText)
                    .keyboardType(.numbersAndPunctuation)
                TextField("经度 Longitude (-180 ~ 180)", text: $lonText)
                    .keyboardType(.numbersAndPunctuation)
            }
            .navigationTitle("输入坐标落点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("落点") {
                        onConfirm(latText, lonText, system)
                        dismiss()
                    }
                }
            }
        }
    }
}
