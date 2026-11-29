import SwiftUI
import UniformTypeIdentifiers

struct LibraryDrawerView: View {
    @ObservedObject var viewModel: MapViewModel
    var topSafeInset: CGFloat = 20
    var bottomSafeInset: CGFloat = 0

    @State private var showJsonImporter = false
    @State private var selectedPlaceGroup: String?
    @State private var selectedRouteGroup: String?
    @State private var editingPlace: SavedPlace?
    @State private var editingRoute: SavedRoute?
    @State private var editName: String = ""
    @State private var editGroup: String = ""

    private var isDarkBackdrop: Bool {
        viewModel.config.mapStylePreset.isDarkBackdrop
    }

    private var placeGroups: [String] {
        Array(Set(viewModel.savedPlaces.map { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    }

    private var filteredPlaces: [SavedPlace] {
        guard let g = selectedPlaceGroup, placeGroups.contains(g) else { return viewModel.savedPlaces }
        return viewModel.savedPlaces.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) == g }
    }

    private var routeGroups: [String] {
        Array(Set(viewModel.savedRoutes.map { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    }

    private var filteredRoutes: [SavedRoute] {
        guard let g = selectedRouteGroup, routeGroups.contains(g) else { return viewModel.savedRoutes }
        return viewModel.savedRoutes.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) == g }
    }

    var body: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let hairline = LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true)

        LeviorGlassCard(
            glassEnabled: viewModel.config.glassEffectEnabled,
            isDarkBackdrop: isDarkBackdrop,
            cornerRadius: 26,
            corners: [.topRight, .bottomRight],
            showShadow: false
        ) {
            VStack(spacing: 0) {
                // Header (flush top safe area + brand emblem + status)
                HStack(spacing: 10) {
                    LeviorBrandEmblem(size: 32, isDark: isDarkBackdrop)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("悬锚")
                            .font(.system(size: 16.5, weight: .bold))
                            .foregroundStyle(primaryInk)
                            .leviorGlassTextShadow(isDark: isDarkBackdrop)
                        HStack(spacing: 4) {
                            LeviorStatusDot(
                                active: viewModel.sessionState.runningSnapshot != nil,
                                paused: viewModel.sessionState.runningSnapshot?.isPaused == true,
                                isDark: isDarkBackdrop,
                                size: 7
                            )
                            Text(
                                viewModel.sessionState.runningSnapshot == nil ? "待命中" :
                                (viewModel.sessionState.runningSnapshot?.isPaused == true ? "已暂停" : "运行中")
                            )
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(viewModel.sessionState.runningSnapshot != nil ? accent : secondaryInk)
                        }
                    }
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                            viewModel.isDrawerOpen = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.top, max(16, topSafeInset + 10))
                .padding(.bottom, 12)

                // Custom Android-style Capsule Segmented Switcher (收藏 / 路线 / 最近)
                HStack(spacing: 3) {
                    ForEach(LibraryTab.allCases) { tab in
                        let active = viewModel.selectedLibraryTab == tab
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                viewModel.selectedLibraryTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? primaryInk : secondaryInk)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(active ? (isDarkBackdrop ? Color.white.opacity(0.16) : Color.white.opacity(0.92)) : Color.clear)
                                        .shadow(color: active ? Color.black.opacity(isDarkBackdrop ? 0.18 : 0.06) : .clear, radius: 3, y: 1)
                                )
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                    }
                }
                .padding(3)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(isDarkBackdrop ? 0.06 : 0.26))
                        .overlay(Capsule().strokeBorder(hairline, lineWidth: 1.0))
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

                // Tab Content
                ScrollView {
                    LazyVStack(spacing: 8) {
                        switch viewModel.selectedLibraryTab {
                        case .favorites:
                            favoritesSection
                        case .routes:
                            routesSection
                        case .history:
                            historySection
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }

                Rectangle().fill(hairline).frame(height: 0.75)

                // Bottom Settings Entry (Android minimalist monochrome gear + 设置 >)
                Button {
                    viewModel.isDrawerOpen = false
                    viewModel.showSettingsSheet = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(primaryInk)
                        Text("设置")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(primaryInk)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 13)
                    .padding(.bottom, max(14, bottomSafeInset + 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        }
        .alert("编辑收藏点", isPresented: Binding(
            get: { editingPlace != nil },
            set: { if !$0 { editingPlace = nil } }
        )) {
            TextField("名称", text: $editName)
            TextField("分组（可选）", text: $editGroup)
            Button("保存") {
                if let p = editingPlace {
                    viewModel.renamePlace(p, newName: editName, groupName: editGroup)
                }
                editingPlace = nil
            }
            Button("取消", role: .cancel) { editingPlace = nil }
        }
        .alert("编辑路线", isPresented: Binding(
            get: { editingRoute != nil },
            set: { if !$0 { editingRoute = nil } }
        )) {
            TextField("路线名称", text: $editName)
            TextField("分组（可选）", text: $editGroup)
            Button("保存") {
                if let r = editingRoute {
                    viewModel.renameRoute(r, newName: editName, groupName: editGroup)
                }
                editingRoute = nil
            }
            Button("取消", role: .cancel) { editingRoute = nil }
        }
        .fileImporter(
            isPresented: $showJsonImporter,
            allowedContentTypes: [.json, .plainText]
        ) { result in
            if case let .success(url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let raw = try? String(contentsOf: url, encoding: .utf8),
                   let imported = LeviorStore.shared.decodePlacesBackup(raw) {
                    viewModel.importSavedPlacesDeduplicated(imported)
                } else {
                    viewModel.showToast("收藏 JSON 格式无效")
                }
            }
        }
    }

    // MARK: - Translucent Hairline Row Container (Matches Android Sidebar Cards)

    private func drawerCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let hairline = LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true)
        return content()
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(isDarkBackdrop ? 0.06 : 0.34))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 1.0)
                    .allowsHitTesting(false)
            )
    }

    // MARK: - Group Filter Strip

    @ViewBuilder
    private func groupFilterBar(groups: [String], selected: Binding<String?>) -> some View {
        if !groups.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    groupChip(title: "全部", active: selected.wrappedValue == nil) {
                        selected.wrappedValue = nil
                    }
                    ForEach(groups, id: \.self) { g in
                        groupChip(title: g, active: selected.wrappedValue == g) {
                            selected.wrappedValue = (selected.wrappedValue == g) ? nil : g
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func groupChip(title: String, active: Bool, onTap: @escaping () -> Void) -> some View {
        let hairline = LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true)
        return Button(title, action: onTap)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(active ? LeviorPalette.ctaContent(isDark: isDarkBackdrop) : LeviorPalette.primaryInk(isDark: isDarkBackdrop))
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                Capsule().fill(
                    active
                    ? LeviorPalette.ctaContainer(isDark: isDarkBackdrop)
                    : Color.white.opacity(isDarkBackdrop ? 0.06 : 0.34)
                )
            )
            .overlay(
                Capsule().strokeBorder(active ? Color.clear : hairline, lineWidth: 1.0)
            )
            .buttonStyle(LeviorTapButtonStyle())
    }

    // MARK: - Favorites Tab

    @ViewBuilder
    private var favoritesSection: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDarkBackdrop)
        let hairline = LeviorPalette.hairline(isDark: isDarkBackdrop, glassHud: true)

        HStack(spacing: 8) {
            Button {
                showJsonImporter = true
            } label: {
                Label("导入备份", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(isDarkBackdrop ? 0.06 : 0.36))
                            .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                    )
            }
            .buttonStyle(LeviorTapButtonStyle())

            Spacer()

            if let fileURL = viewModel.exportFavoritesTempFile() {
                ShareLink(item: fileURL) {
                    Label("导出 JSON", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(isDarkBackdrop ? 0.06 : 0.36))
                                .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                        )
                }
            }
        }
        .padding(.vertical, 2)

        groupFilterBar(groups: placeGroups, selected: $selectedPlaceGroup)

        if filteredPlaces.isEmpty {
            Text("暂无收藏点位，点击主界面书签图标即可添加")
                .font(.system(size: 12))
                .foregroundStyle(secondaryInk)
                .padding(.vertical, 28)
        } else {
            ForEach(filteredPlaces) { place in
                drawerCard {
                    HStack(spacing: 6) {
                        Button {
                            viewModel.moveToAnchor(place.point, name: place.name, address: place.address)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                                viewModel.isDrawerOpen = false
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    if place.pinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(accent)
                                    }
                                    Text(place.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)
                                    if !place.groupName.isEmpty {
                                        Text(place.groupName)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(accentSoft))
                                    }
                                }
                                Text(place.point.toSystem(viewModel.config.displaySystem).formatTabular(4))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(secondaryInk)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Menu {
                            Button(place.pinned ? "取消置顶" : "置顶") {
                                viewModel.togglePlacePin(place)
                            }
                            Button("重命名 / 分组") {
                                editName = place.name
                                editGroup = place.groupName
                                editingPlace = place
                            }
                            Button("删除", role: .destructive) {
                                viewModel.deletePlace(place)
                                if let sel = selectedPlaceGroup, !placeGroups.contains(sel) {
                                    selectedPlaceGroup = nil
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .rotationEffect(.degrees(90))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(secondaryInk)
                                .frame(width: 32, height: 34)
                                .contentShape(Rectangle())
                        }
                        .tint(secondaryInk)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - Saved Routes Tab

    @ViewBuilder
    private var routesSection: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)
        let accent = LeviorPalette.accent(isDark: isDarkBackdrop)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDarkBackdrop)

        groupFilterBar(groups: routeGroups, selected: $selectedRouteGroup)

        if filteredRoutes.isEmpty {
            Text("暂无收藏路线，规划路线或导入 GPX 后点「收藏路线」即可保存")
                .font(.system(size: 12))
                .foregroundStyle(secondaryInk)
                .padding(.vertical, 28)
        } else {
            ForEach(filteredRoutes) { saved in
                let km = saved.route.totalDistanceMeters / 1000.0
                drawerCard {
                    HStack(spacing: 6) {
                        Button {
                            viewModel.isDrawerOpen = false
                            viewModel.pickSavedRoute(saved)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    if saved.pinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(accent)
                                    }
                                    Text(saved.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)
                                    if !saved.groupName.isEmpty {
                                        Text(saved.groupName)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(accentSoft))
                                    }
                                }
                                Text("\(String(format: "%.2f", km)) km · \(saved.route.waypoints.count) 点")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(secondaryInk)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Button {
                            viewModel.isDrawerOpen = false
                            viewModel.startSavedRouteDirectly(saved)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(LeviorPalette.ctaContent(isDark: isDarkBackdrop))
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(LeviorPalette.ctaContainer(isDark: isDarkBackdrop)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Menu {
                            Button(saved.pinned ? "取消置顶" : "置顶") {
                                viewModel.toggleRoutePin(saved)
                            }
                            Button("重命名 / 分组") {
                                editName = saved.name
                                editGroup = saved.groupName
                                editingRoute = saved
                            }
                            if let gpxURL = viewModel.exportGpxTempFile(for: saved.route) {
                                ShareLink(item: gpxURL) {
                                    Label("导出 GPX", systemImage: "square.and.arrow.up")
                                }
                            }
                            Button("删除", role: .destructive) {
                                viewModel.deleteSavedRoute(saved)
                                if let sel = selectedRouteGroup, !routeGroups.contains(sel) {
                                    selectedRouteGroup = nil
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .rotationEffect(.degrees(90))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(secondaryInk)
                                .frame(width: 28, height: 34)
                                .contentShape(Rectangle())
                        }
                        .tint(secondaryInk)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - History Tab

    @ViewBuilder
    private var historySection: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDarkBackdrop)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDarkBackdrop, glassHud: true)

        if !viewModel.historyEntries.isEmpty {
            HStack {
                Spacer()
                Button("清空最近记录") {
                    viewModel.clearHistory()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondaryInk)
            }
        }

        if viewModel.historyEntries.isEmpty {
            Text("暂无模拟历史")
                .font(.system(size: 12))
                .foregroundStyle(secondaryInk)
                .padding(.vertical, 28)
        } else {
            ForEach(viewModel.historyEntries) { entry in
                drawerCard {
                    HStack(spacing: 6) {
                        Button {
                            viewModel.moveToAnchor(entry.point, name: entry.name, address: entry.address)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                                viewModel.isDrawerOpen = false
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                Text(entry.point.toSystem(viewModel.config.displaySystem).formatTabular(4))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(secondaryInk)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Button {
                            viewModel.deleteHistoryEntry(entry)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                    .padding(.vertical, 8)
                }
            }
        }
    }
}
