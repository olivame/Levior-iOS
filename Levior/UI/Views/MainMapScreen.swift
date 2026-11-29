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
            let railButtonSize: CGFloat = isCompactSE ? 38 : 42
            let outerPad: CGFloat = isCompactSE ? 12 : 14
            let drawerWidth = min(312, geo.size.width * 0.78)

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
                    CrosshairReticleView(isDark: isDarkBackdrop)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                // Bottom Stack: Tool Rail + Route Playback / Crosshair / Multi-Draw + Anchor Card
                VStack(spacing: isCompactSE ? 9 : 11) {
                    if !viewModel.isSearchPanelOpen {
                        HStack(alignment: .bottom, spacing: 8) {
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

                    // Bottom Preview Card OR Active Anchor Card (hidden while search panel is open so keyboard never crowds results!)
                    if !viewModel.isSearchPanelOpen {
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: isCompactSE ? 22 : 24
                        ) {
                            if let preview = viewModel.previewPlace {
                                SearchPreviewCardContent(
                                    place: preview,
                                    displaySystem: viewModel.config.displaySystem,
                                    isDarkBackdrop: isDarkBackdrop,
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
                                    isConnecting: viewModel.isConnectingTunnel,
                                    isDarkBackdrop: isDarkBackdrop,
                                    compact: isCompactSE,
                                    onBookmark: { viewModel.toggleFavoriteCurrentAnchor() },
                                    onStartOrStop: { viewModel.startOrStopSimulation() },
                                    onTogglePause: { viewModel.togglePause() }
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, outerPad)
                .padding(.bottom, isCompactSE ? 10 : 12)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .overlay(alignment: .top) {
                // Top Bar: Standalone 44pt Circular Sidebar Button (iOS reliability) + Android Search Pill
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        let btnDim: CGFloat = isCompactSE ? 44 : 46
                        let circleBorder = LinearGradient(
                            colors: viewModel.config.glassEffectEnabled
                                ? (isDarkBackdrop
                                    ? [Color.white.opacity(0.40), Color.white.opacity(0.14)]
                                    : [Color.white.opacity(0.86), LeviorPalette.deepInk.opacity(0.12)])
                                : [LeviorPalette.hairline(isDark: isDarkBackdrop), LeviorPalette.hairline(isDark: isDarkBackdrop)],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            searchFocused = false
                            viewModel.isSearchPanelOpen = false
                            viewModel.showLayerPicker = false
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                viewModel.isDrawerOpen = true
                            }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Circle()
                                    .fill(
                                        viewModel.config.glassEffectEnabled
                                        ? AnyShapeStyle(.ultraThinMaterial)
                                        : AnyShapeStyle(isDarkBackdrop ? LeviorPalette.darkSurface.opacity(0.97) : LeviorPalette.pureWhite.opacity(0.97))
                                    )
                                    .overlay(
                                        Circle().fill(
                                            LinearGradient(
                                                colors: [Color.white.opacity(viewModel.config.glassEffectEnabled ? (isDarkBackdrop ? 0.06 : 0.24) : 0), .clear],
                                                startPoint: .top,
                                                endPoint: .center
                                            )
                                        )
                                    )
                                    .frame(width: btnDim, height: btnDim)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(circleBorder, lineWidth: 1.0)
                                    )
                                    .shadow(color: Color.black.opacity(isDarkBackdrop ? 0.24 : 0.08), radius: 8, x: 0, y: 3)
                                    .overlay {
                                        Image(systemName: "line.3.horizontal")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(LeviorPalette.primaryInk(isDark: isDarkBackdrop))
                                    }

                                if !viewModel.isActiveBackendReady {
                                    Circle()
                                        .fill(LeviorPalette.amber)
                                        .frame(width: 8, height: 8)
                                        .offset(x: -3, y: 3)
                                }
                            }
                            .contentShape(Circle())
                        }
                        .buttonStyle(.borderless)

                        // Search Input Capsule (matches Android FloatingSearchContent: spinner on left, always-tappable clear on right)
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: btnDim / 2
                        ) {
                            HStack(spacing: 6) {
                                if viewModel.isSearching {
                                    ProgressView()
                                        .scaleEffect(0.78)
                                        .tint(LeviorPalette.accent(isDark: isDarkBackdrop))
                                        .frame(width: 22, height: 22)
                                        .padding(.leading, 8)
                                } else {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true))
                                        .frame(width: 22, height: 22)
                                        .padding(.leading, 8)
                                }

                                TextField("搜索地点、地标或粘贴坐标", text: Binding(
                                    get: { viewModel.searchQuery },
                                    set: { viewModel.onSearchQueryChanged($0) }
                                ))
                                .focused($searchFocused)
                                .font(.system(size: isCompactSE ? 14 : 15))
                                .foregroundStyle(LeviorPalette.primaryInk(isDark: isDarkBackdrop))
                                .submitLabel(.search)
                                .onSubmit {
                                    searchFocused = false
                                    viewModel.submitSearch()
                                }
                                .onChange(of: searchFocused) { focused in
                                    if focused {
                                        viewModel.isSearchPanelOpen = true
                                        viewModel.previewPlace = nil
                                        viewModel.showLayerPicker = false
                                    }
                                }

                                if !viewModel.searchQuery.isEmpty || viewModel.isSearchPanelOpen {
                                    Button {
                                        if !viewModel.searchQuery.isEmpty {
                                            viewModel.clearSearchInput()
                                        } else {
                                            searchFocused = false
                                            viewModel.closeSearchPanel()
                                        }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true))
                                            .frame(width: 32, height: 32)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(LeviorTapButtonStyle())
                                }
                            }
                            .frame(height: btnDim)
                            .padding(.trailing, 4)
                        }
                    }

                    if let clipPlace = viewModel.clipboardDetectedPlace, !viewModel.isSearchPanelOpen {
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: 18
                        ) {
                            HStack(spacing: 8) {
                                Image(systemName: "link")
                                    .foregroundStyle(LeviorPalette.accent(isDark: isDarkBackdrop))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("剪贴板位置 · \(clipPlace.name)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(LeviorPalette.primaryInk(isDark: isDarkBackdrop))
                                        .lineLimit(1)
                                    Text("\(clipPlace.source) · \(clipPlace.point.toSystem(viewModel.config.displaySystem).formatTabular(4))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button("预览") {
                                    viewModel.previewClipboardPlace()
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(LeviorPalette.ctaContent(isDark: isDarkBackdrop))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDarkBackdrop)))
                                .buttonStyle(LeviorTapButtonStyle())

                                Button {
                                    viewModel.clipboardDetectedPlace = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(LeviorTapButtonStyle())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }

                    if viewModel.isSearchPanelOpen {
                        LeviorGlassCard(
                            glassEnabled: viewModel.config.glassEffectEnabled,
                            isDarkBackdrop: isDarkBackdrop,
                            cornerRadius: 20
                        ) {
                            SearchDropdownPanel(
                                query: viewModel.searchQuery,
                                results: viewModel.searchResults,
                                recentSearches: viewModel.recentSearches,
                                categories: quickCategories,
                                isSearching: viewModel.isSearching,
                                isEmptyResult: viewModel.searchEmptyHint,
                                displaySystem: viewModel.config.displaySystem,
                                hasEnhancedKey: viewModel.config.hasEnhancedSearchKey,
                                isDarkBackdrop: isDarkBackdrop,
                                maxHeight: isCompactSE ? 276 : 356,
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
                // Edge-Flush Android-Style Glass Drawer + Lighter Scrim
                ZStack(alignment: .leading) {
                    Color.black
                        .opacity(viewModel.isDrawerOpen ? 0.16 : 0.0)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                viewModel.isDrawerOpen = false
                            }
                        }

                    LibraryDrawerView(
                        viewModel: viewModel,
                        topSafeInset: geo.safeAreaInsets.top,
                        bottomSafeInset: geo.safeAreaInsets.bottom
                    )
                    .frame(width: drawerWidth)
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: [.top, .bottom, .leading])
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
            .overlay(alignment: .bottom) {
                if let toast = viewModel.toastMessage {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(LeviorPalette.graphite.opacity(0.88)))
                        .padding(.bottom, viewModel.isDrawerOpen ? 68 : (isCompactSE ? 132 : 148))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .environment(\.colorScheme, isDarkBackdrop && viewModel.config.glassEffectEnabled ? .dark : .light)
        }
        .sheet(isPresented: $viewModel.showRouteSheet) {
            RoutePlannerSheet(viewModel: viewModel)
                .presentationDetents([.fraction(0.80), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheetView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $viewModel.showCoordinateAlert) {
            CoordinateInputSheet(
                initialPoint: viewModel.selectedPoint,
                initialSystem: viewModel.config.displaySystem
            ) { lat, lon, sys in
                viewModel.submitManualCoordinates(latText: lat, lonText: lon, system: sys)
            }
            .presentationDetents([.height(330)])
            .presentationDragIndicator(.visible)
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
    let isDark: Bool

    var body: some View {
        let accent = LeviorPalette.accent(isDark: isDark)
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.88), lineWidth: 3.2)
                .frame(width: 30, height: 30)
            Circle()
                .stroke(accent, lineWidth: 1.8)
                .frame(width: 30, height: 30)
            Rectangle()
                .fill(accent)
                .frame(width: 10, height: 1.8)
                .offset(x: -17)
            Rectangle()
                .fill(accent)
                .frame(width: 10, height: 1.8)
                .offset(x: 17)
            Rectangle()
                .fill(accent)
                .frame(width: 1.8, height: 10)
                .offset(y: -17)
            Rectangle()
                .fill(accent)
                .frame(width: 1.8, height: 10)
                .offset(y: 17)
            Circle()
                .fill(accent)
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
        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 24) {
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
        Rectangle()
            .fill(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true))
            .frame(width: 22, height: 0.75)
    }

    private func railBtn(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? LeviorPalette.accent(isDark: isDarkBackdrop) : LeviorPalette.primaryInk(isDark: isDarkBackdrop))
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
        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 18) {
            HStack(spacing: 4) {
                ForEach(presets) { p in
                    let active = p == selected
                    Button {
                        onSelect(p)
                    } label: {
                        Text(p.shortLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                active
                                ? LeviorPalette.ctaContent(isDark: isDarkBackdrop)
                                : LeviorPalette.primaryInk(isDark: isDarkBackdrop)
                            )
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    active
                                    ? LeviorPalette.ctaContainer(isDark: isDarkBackdrop)
                                    : Color.clear
                                )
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
    let isConnecting: Bool
    let isDarkBackdrop: Bool
    let compact: Bool
    let onBookmark: () -> Void
    let onStartOrStop: () -> Void
    let onTogglePause: () -> Void

    var body: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)

        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack(alignment: .center, spacing: 6) {
                LeviorStatusDot(
                    active: running != nil,
                    paused: running?.isPaused == true,
                    isDark: isDarkBackdrop,
                    size: 9
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: compact ? 16 : 17, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .leviorGlassTextShadow(isDark: isDarkBackdrop)
                        .lineLimit(1)

                    if !address.isEmpty && address != name {
                        Text(address)
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryInk)
                            .leviorGlassTextShadow(isDark: isDarkBackdrop)
                            .lineLimit(1)
                    }

                    Text("\(point.formatTabular(5)) · 海拔 \(Int(altitudeMeters.rounded()))m")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                        .leviorGlassTextShadow(isDark: isDarkBackdrop)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(action: onBookmark) {
                    Image(systemName: isFavorited ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(isFavorited ? accent : secondaryInk)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LeviorTapButtonStyle())
            }

            HStack(spacing: 8) {
                Button(action: onStartOrStop) {
                    HStack(spacing: 6) {
                        if isConnecting {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(LeviorPalette.ctaContent(isDark: isDarkBackdrop))
                        } else {
                            Image(systemName: running != nil ? "stop.fill" : "play.fill")
                                .font(.system(size: 13, weight: .bold))
                        }
                        Text(isConnecting ? "正在连接本地隧道..." : (running != nil ? "停止模拟" : "开始模拟"))
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .foregroundStyle(running != nil ? Color.white : LeviorPalette.ctaContent(isDark: isDarkBackdrop))
                    .frame(maxWidth: .infinity)
                    .frame(height: compact ? 42 : 46)
                    .background(
                        Capsule().fill(
                            running != nil
                            ? LeviorPalette.stopContainer(isDark: isDarkBackdrop)
                            : LeviorPalette.ctaContainer(isDark: isDarkBackdrop)
                        )
                    )
                }
                .disabled(isConnecting)
                .buttonStyle(LeviorTapButtonStyle())

                if let running {
                    Button(action: onTogglePause) {
                        Image(systemName: running.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(primaryInk)
                            .frame(width: compact ? 42 : 46, height: compact ? 42 : 46)
                            .background(
                                Circle()
                                    .fill(Color.white.opacity(isDarkBackdrop ? 0.12 : 0.45))
                                    .overlay(
                                        Circle().strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
            }
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 12 : 14)
    }
}

private struct SearchPreviewCardContent: View {
    let place: GeocodedPlace
    let displaySystem: CoordinateSystem
    let isDarkBackdrop: Bool
    let compact: Bool
    let onBack: () -> Void
    let onDismiss: () -> Void
    let onRoute: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDarkBackdrop)

        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(place.name)
                            .font(.system(size: compact ? 15.5 : 16.5, weight: .semibold))
                            .foregroundStyle(primaryInk)
                            .leviorGlassTextShadow(isDark: isDarkBackdrop)
                            .lineLimit(1)
                        if !place.category.isEmpty {
                            Text(place.category)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accentSoft))
                        }
                    }
                    if !place.address.isEmpty && place.address != place.name {
                        Text(place.address)
                            .font(.system(size: 12))
                            .foregroundStyle(secondaryInk)
                            .leviorGlassTextShadow(isDark: isDarkBackdrop)
                            .lineLimit(1)
                    }
                    Text("预览中 · \(place.point.toSystem(displaySystem).formatTabular(5))")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                        .leviorGlassTextShadow(isDark: isDarkBackdrop)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(secondaryInk)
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
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 12)
                    .frame(height: compact ? 38 : 42)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(isDarkBackdrop ? 0.10 : 0.45))
                            .overlay(Capsule().strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1))
                    )
                }
                .buttonStyle(LeviorTapButtonStyle())

                Button(action: onRoute) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond")
                            .font(.system(size: 12, weight: .semibold))
                        Text("路线")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .frame(height: compact ? 38 : 42)
                    .background(
                        Capsule()
                            .fill(accentSoft)
                            .overlay(Capsule().strokeBorder(accent.opacity(0.28), lineWidth: 1))
                    )
                }
                .buttonStyle(LeviorTapButtonStyle())

                Button(action: onConfirm) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                        Text("设为落点")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(LeviorPalette.ctaContent(isDark: isDarkBackdrop))
                    .frame(maxWidth: .infinity)
                    .frame(height: compact ? 38 : 42)
                    .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDarkBackdrop)))
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 12 : 14)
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
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)

        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 18) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                    Text(centerPoint.formatTabular(4))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                }
                Spacer(minLength: 4)
                Button("取消", action: onCancel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(isDarkBackdrop ? 0.10 : 0.45))
                            .overlay(Capsule().strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1))
                    )
                    .buttonStyle(LeviorTapButtonStyle())

                Button(action: onConfirm) {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                        Text(confirmLabel)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(LeviorPalette.ctaContent(isDark: isDarkBackdrop))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDarkBackdrop)))
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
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
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDarkBackdrop)

        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 18) {
            VStack(spacing: 8) {
                HStack {
                    Text("连续打点 · 已选 \(pointCount) 点")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                    Spacer()
                    Text(centerPoint.formatTabular(4))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                }
                HStack(spacing: 6) {
                    Button("取消", action: onCancel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(isDarkBackdrop ? 0.10 : 0.45))
                                .overlay(Capsule().strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1))
                        )
                        .buttonStyle(LeviorTapButtonStyle())

                    Button("撤销", action: onUndo)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .opacity(pointCount > 0 ? 1.0 : 0.4)
                        .disabled(pointCount == 0)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(isDarkBackdrop ? 0.10 : 0.45))
                                .overlay(Capsule().strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1))
                        )
                        .buttonStyle(LeviorTapButtonStyle())

                    Button(action: onAddPoint) {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text("加点")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(accentSoft)
                                .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1))
                        )
                    }
                    .buttonStyle(LeviorTapButtonStyle())

                    Button(action: onFinish) {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("完成")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(pointCount >= 2 ? LeviorPalette.ctaContent(isDark: isDarkBackdrop) : Color.white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(pointCount >= 2 ? LeviorPalette.ctaContainer(isDark: isDarkBackdrop) : Color.gray.opacity(0.45))
                        )
                    }
                    .disabled(pointCount < 2)
                    .buttonStyle(LeviorTapButtonStyle())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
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
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)

        LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 18) {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("\(playback.route.name) (\(String(format: "%.1f", km)) km)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(multStr, action: onCycleSpeed)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(LeviorPalette.accentSoft(isDark: isDarkBackdrop)))
                        .buttonStyle(LeviorTapButtonStyle())

                    Button(playback.loopMode.label, action: onCycleLoop)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(isDarkBackdrop ? 0.10 : 0.45))
                                .overlay(Capsule().strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1))
                        )
                        .buttonStyle(LeviorTapButtonStyle())

                    Button(action: onStop) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(secondaryInk)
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
                    .tint(accent)

                    Text(playback.isFinished ? "已到达" : "\(Int((playback.progress * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                        .frame(width: 42, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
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
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)

        if isCollapsed {
            LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 21) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        isCollapsed = false
                    }
                } label: {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 42, height: 42)
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        } else {
            LeviorGlassCard(glassEnabled: glassEnabled, isDarkBackdrop: isDarkBackdrop, cornerRadius: 22) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Button(mode.label, action: onCycleMode)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(LeviorPalette.accentSoft(isDark: isDarkBackdrop)))
                            .buttonStyle(LeviorTapButtonStyle())

                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                isCollapsed = true
                            }
                        } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(secondaryInk)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(secondaryInk)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                    }

                    ZStack {
                        Circle()
                            .strokeBorder(LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true), lineWidth: 1.2)
                            .background(Circle().fill(Color.white.opacity(isDarkBackdrop ? 0.06 : 0.28)))
                            .frame(width: 78, height: 78)

                        Circle()
                            .fill(LeviorPalette.ctaContainer(isDark: isDarkBackdrop))
                            .frame(width: 26, height: 26)
                            .overlay(Circle().strokeBorder(accent, lineWidth: 2))
                            .shadow(color: Color.black.opacity(0.22), radius: 4)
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
    let isSearching: Bool
    let isEmptyResult: Bool
    let displaySystem: CoordinateSystem
    let hasEnhancedKey: Bool
    let isDarkBackdrop: Bool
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
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let hairline = LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true)

        VStack(alignment: .leading, spacing: 0) {
            if needsScroll {
                ScrollView {
                    panelBody
                }
                .frame(maxHeight: maxHeight)
            } else {
                panelBody
            }

            if !hasEnhancedKey {
                Rectangle().fill(hairline).frame(height: 0.75)
                Button(action: onOpenSettings) {
                    HStack {
                        Text("配置免费高德 / 天地图 Key 增强国内搜索")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                        Spacer()
                        Text("去配置")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        }
        .foregroundStyle(primaryInk)
    }

    private var panelBody: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDarkBackdrop)
        let hairline = LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true)

        return VStack(alignment: .leading, spacing: 0) {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { cat in
                            Button(cat) {
                                onPickCategoryOrRecent(cat)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(primaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(isDarkBackdrop ? 0.08 : 0.36))
                                    .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                            )
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }

                if !recentSearches.isEmpty {
                    Rectangle().fill(hairline).frame(height: 0.75)
                    HStack {
                        Text("最近搜索")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                        Spacer()
                        Button("清空", action: onClearRecent)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryInk)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                    ForEach(recentSearches, id: \.self) { item in
                        Button {
                            onPickCategoryOrRecent(item)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 13))
                                    .foregroundStyle(secondaryInk)
                                Text(item)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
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
                        HStack(spacing: 10) {
                            // Android 30pt soft-Cobalt circular pin badge
                            ZStack {
                                Circle()
                                    .fill(accentSoft)
                                    .frame(width: 30, height: 30)
                                Image(systemName: "mappin")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(accent)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)
                                    if !item.category.isEmpty {
                                        Text(item.category)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(accent)
                                            .lineLimit(1)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(accentSoft))
                                    }
                                }
                                Text(item.address.isEmpty ? item.point.toSystem(displaySystem).formatTabular(5) : item.address)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            if let dist = item.distanceMeters {
                                Text(MapViewModel.formatDistance(dist))
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                    Rectangle().fill(hairline).frame(height: 0.75)
                }
            } else if isSearching {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(accent)
                    Text("正在搜索匹配地点...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(secondaryInk)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            } else if isEmptyResult {
                Text("未找到匹配地点，试试更完整的地名或直接粘贴坐标")
                    .font(.system(size: 12.5))
                    .foregroundStyle(secondaryInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 15)
            }
        }
    }
}

private struct CoordinateInputSheet: View {
    let initialPoint: GeoPoint
    let initialSystem: CoordinateSystem
    let onConfirm: (String, String, CoordinateSystem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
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
        let isDark = colorScheme == .dark
        let primaryInk = LeviorPalette.primaryInk(isDark: isDark)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDark)
        let accent = LeviorPalette.accent(isDark: isDark)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("输入坐标落点")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(primaryInk)
                Spacer()
                Button("取消") { dismiss() }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(secondaryInk)
            }

            HStack(spacing: 6) {
                ForEach(CoordinateSystem.allCases) { cs in
                    let active = cs == system
                    Button {
                        system = cs
                    } label: {
                        Text(cs.code)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(active ? accent : primaryInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(active ? LeviorPalette.accentSoft(isDark: isDark) : LeviorPalette.cardSurface(isDark: isDark))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(active ? accent : LeviorPalette.hairline(isDark: isDark), lineWidth: 1)
                            )
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
            }

            LeviorHairlineCard(isDark: isDark, cornerRadius: 14) {
                VStack(spacing: 0) {
                    HStack {
                        Text("纬度")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 44, alignment: .leading)
                        TextField("-90 ~ 90", text: $latText)
                            .font(.system(size: 14, design: .monospaced))
                            .keyboardType(.numbersAndPunctuation)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)

                    Rectangle().fill(LeviorPalette.hairline(isDark: isDark)).frame(height: 1)

                    HStack {
                        Text("经度")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 44, alignment: .leading)
                        TextField("-180 ~ 180", text: $lonText)
                            .font(.system(size: 14, design: .monospaced))
                            .keyboardType(.numbersAndPunctuation)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                }
            }

            Button {
                onConfirm(latText, lonText, system)
                dismiss()
            } label: {
                Text("确认落点")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LeviorPalette.ctaContent(isDark: isDark))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDark)))
            }
            .buttonStyle(LeviorTapButtonStyle())

            Spacer(minLength: 0)
        }
        .padding(18)
        .background(LeviorPalette.pageBackground(isDark: isDark).ignoresSafeArea())
    }
}
