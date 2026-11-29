import SwiftUI
import UniformTypeIdentifiers

struct LibraryDrawerView: View {
    @ObservedObject var viewModel: MapViewModel
    @State private var showJsonImporter = false
    @State private var editingPlace: SavedPlace?
    @State private var editingRoute: SavedRoute?
    @State private var editName: String = ""
    @State private var editGroup: String = ""

    private var isDarkBackdrop: Bool {
        viewModel.config.mapStylePreset.isDarkBackdrop
    }

    var body: some View {
        LeviorGlassCard(
            glassEnabled: viewModel.config.glassEffectEnabled,
            isDarkBackdrop: isDarkBackdrop,
            cornerRadius: 24
        ) {
            VStack(spacing: 0) {
                // Header
                HStack(spacing: 10) {
                    LeviorBrandEmblem(size: 30, isDark: isDarkBackdrop)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("悬锚")
                            .font(.system(size: 15, weight: .bold))
                        HStack(spacing: 5) {
                            LeviorStatusDot(
                                active: viewModel.sessionState.runningSnapshot != nil,
                                paused: viewModel.sessionState.runningSnapshot?.isPaused == true
                            )
                            Text(
                                viewModel.sessionState.runningSnapshot == nil ? "待命中" :
                                (viewModel.sessionState.runningSnapshot?.isPaused == true ? "已暂停" : "运行中")
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(viewModel.sessionState.runningSnapshot != nil ? LeviorPalette.accent : .secondary)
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
                            .foregroundStyle(.secondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(LeviorTapButtonStyle())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider()

                // 3-Tab Picker (收藏 / 路线 / 最近)
                Picker("", selection: $viewModel.selectedLibraryTab) {
                    ForEach(LibraryTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // Tab Content
                ScrollView {
                    LazyVStack(spacing: 6) {
                        switch viewModel.selectedLibraryTab {
                        case .favorites:
                            favoritesSection
                        case .routes:
                            routesSection
                        case .history:
                            historySection
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }

                Divider()

                // Bottom Settings Entry
                Button {
                    viewModel.isDrawerOpen = false
                    viewModel.showSettingsSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(LeviorPalette.accent)
                        Text("设置与注入引擎")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LeviorTapButtonStyle())
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 6)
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
                    viewModel.savedPlaces.append(contentsOf: imported)
                    LeviorStore.shared.saveSavedPlaces(viewModel.savedPlaces)
                    viewModel.showToast("已导入 \(imported.count) 条收藏")
                }
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        HStack {
            Button {
                showJsonImporter = true
            } label: {
                Label("导入备份", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .medium))
            }
            Spacer()
            let jsonBackup = LeviorStore.shared.encodePlacesBackup(viewModel.savedPlaces)
            ShareLink(item: jsonBackup) {
                Label("导出 JSON", systemImage: "square.and.arrow.up")
                    .font(.system(size: 11.5, weight: .medium))
            }
        }
        .foregroundStyle(LeviorPalette.accent)
        .padding(.vertical, 4)

        if viewModel.savedPlaces.isEmpty {
            Text("暂无收藏点位，点击主界面书签图标即可添加")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.vertical, 24)
        } else {
            ForEach(viewModel.savedPlaces) { place in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if place.pinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(LeviorPalette.accent)
                            }
                            Text(place.name)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                        }
                        Text(place.point.toSystem(viewModel.config.displaySystem).formatTabular(4))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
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
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 26, height: 26)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.10)))
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.moveToAnchor(place.point, name: place.name, address: place.address)
                    viewModel.isDrawerOpen = false
                }
            }
        }
    }

    @ViewBuilder
    private var routesSection: some View {
        if viewModel.savedRoutes.isEmpty {
            Text("暂无收藏路线，规划路线或导入 GPX 后点「收藏路线」即可保存")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.vertical, 24)
        } else {
            ForEach(viewModel.savedRoutes) { saved in
                let km = saved.route.totalDistanceMeters / 1000.0
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if saved.pinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(LeviorPalette.accent)
                            }
                            Text(saved.name)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                        }
                        Text("\(String(format: "%.2f", km)) km · \(saved.route.waypoints.count) 点")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        viewModel.isDrawerOpen = false
                        viewModel.startSavedRouteDirectly(saved)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(LeviorPalette.accent))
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
                        Button("删除", role: .destructive) {
                            viewModel.deleteSavedRoute(saved)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 24, height: 26)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.10)))
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.isDrawerOpen = false
                    viewModel.pickSavedRoute(saved)
                }
            }
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if !viewModel.historyEntries.isEmpty {
            HStack {
                Spacer()
                Button("清空最近记录") {
                    viewModel.clearHistory()
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }

        if viewModel.historyEntries.isEmpty {
            Text("暂无模拟历史")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.vertical, 24)
        } else {
            ForEach(viewModel.historyEntries) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .lineLimit(1)
                        Text(entry.point.toSystem(viewModel.config.displaySystem).formatTabular(4))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.10)))
                .contentShape(Rectangle())
                .onTapGesture {
                    viewModel.moveToAnchor(entry.point, name: entry.name, address: entry.address)
                    viewModel.isDrawerOpen = false
                }
            }
        }
    }
}
