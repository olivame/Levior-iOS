import SwiftUI
import UniformTypeIdentifiers

struct RoutePlannerSheet: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showGpxImporter = false

    private var activeRoute: SimulatedRoute? {
        viewModel.plannedRoute ?? viewModel.routePlayback?.route
    }

    private var canReverse: Bool {
        viewModel.routeStops.filter { $0.point != nil }.count >= 2
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Multi-Stop List Card + Reverse
                    HStack(alignment: .center, spacing: 6) {
                        VStack(spacing: 4) {
                            ForEach(Array(viewModel.routeStops.enumerated()), id: \.element.id) { idx, stop in
                                let focused = viewModel.activeRouteStopIndex == idx
                                let role = MainMapScreen.stopRoleLabel(index: idx, total: viewModel.routeStops.count)
                                let dotColor: Color = idx == 0
                                    ? LeviorPalette.emerald
                                    : (idx == viewModel.routeStops.count - 1 ? LeviorPalette.destructive : LeviorPalette.accent)

                                if idx > 0 {
                                    Divider().padding(.horizontal, 6)
                                }

                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(dotColor)
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(stop.point != nil ? (stop.name.isEmpty ? role : stop.name) : "点击搜索或选定\(role)")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(stop.point != nil ? .primary : .secondary)
                                            .lineLimit(1)
                                        if let pt = stop.point {
                                            Text("\(role) · \(pt.toSystem(viewModel.config.displaySystem).formatTabular(4))")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    Text(focused ? "搜索中" : (stop.point != nil ? "修改" : "搜索"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(LeviorPalette.accent)

                                    if viewModel.routeStops.count > 2 {
                                        Button {
                                            viewModel.removeRouteStop(at: idx)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(LeviorTapButtonStyle())
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(focused ? LeviorPalette.accentSoft : Color.clear)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    viewModel.activeRouteStopIndex = focused ? nil : idx
                                    viewModel.routeSearchQuery = ""
                                    viewModel.routeSearchResults = []
                                }
                            }
                        }

                        Button {
                            viewModel.reverseRouteStops()
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(canReverse ? LeviorPalette.accent : Color.secondary.opacity(0.4))
                                .frame(width: 34, height: 34)
                        }
                        .disabled(!canReverse)
                        .buttonStyle(LeviorTapButtonStyle())
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.secondary.opacity(0.10))
                    )

                    // 2. Quick Add Stop & Continuous Map Draw
                    HStack(spacing: 8) {
                        Button {
                            viewModel.addIntermediateStop()
                        } label: {
                            Label("添加途经点", systemImage: "plus")
                                .font(.system(size: 12.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.12)))
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Button {
                            viewModel.startMultiPointDrawMode()
                        } label: {
                            Label("地图连续打点", systemImage: "scope")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(LeviorPalette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 10).fill(LeviorPalette.accentSoft))
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                    }

                    // 3. Inline Search for Active Stop
                    if let activeIdx = viewModel.activeRouteStopIndex,
                       viewModel.routeStops.indices.contains(activeIdx) {
                        let role = MainMapScreen.stopRoleLabel(index: activeIdx, total: viewModel.routeStops.count)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(.secondary)
                                TextField("搜索\(role)地名、地址或坐标", text: Binding(
                                    get: { viewModel.routeSearchQuery },
                                    set: { viewModel.onRouteSearchQueryChanged($0) }
                                ))
                                .font(.system(size: 14))
                                if viewModel.isRouteSearching {
                                    ProgressView().scaleEffect(0.75)
                                }
                            }
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color(.systemBackground)))

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    Button("地图准星选\(role)") {
                                        viewModel.startRouteMapPick(for: activeIdx)
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(LeviorPalette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(LeviorPalette.accentSoft))
                                    .buttonStyle(LeviorTapButtonStyle())

                                    Button("当前落点") {
                                        viewModel.applyRouteStop(at: activeIdx, point: viewModel.selectedPoint, name: viewModel.selectedName)
                                    }
                                    .font(.system(size: 12))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Color(.systemBackground)))
                                    .buttonStyle(LeviorTapButtonStyle())

                                    ForEach(viewModel.savedPlaces.prefix(6)) { fav in
                                        Button(fav.name) {
                                            viewModel.applyRouteStop(at: activeIdx, point: fav.point, name: fav.name)
                                        }
                                        .font(.system(size: 12))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color(.systemBackground)))
                                        .buttonStyle(LeviorTapButtonStyle())
                                    }
                                }
                            }

                            ForEach(viewModel.routeSearchResults.prefix(5)) { place in
                                Button {
                                    viewModel.applyRouteStop(at: activeIdx, point: place.point, name: place.name)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(place.name)
                                                .font(.system(size: 13.5, weight: .medium))
                                                .lineLimit(1)
                                            if !place.address.isEmpty {
                                                Text(place.address)
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Text("设为\(role)")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(LeviorPalette.accent)
                                    }
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(.systemBackground)))
                                }
                                .buttonStyle(LeviorTapButtonStyle())
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.secondary.opacity(0.10))
                        )
                    }

                    // 4. Profile & Loop Mode Selectors
                    HStack(spacing: 6) {
                        ForEach(RouteProfile.allCases) { p in
                            let active = p == viewModel.routeProfile
                            Button {
                                viewModel.selectRouteProfile(p)
                            } label: {
                                Text(p.label)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(active ? LeviorPalette.accent : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(active ? LeviorPalette.accentSoft : Color.secondary.opacity(0.10))
                                    )
                            }
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(RouteLoopMode.allCases) { m in
                            let active = m == viewModel.routeLoopMode
                            Button {
                                viewModel.selectRouteLoopMode(m)
                            } label: {
                                Text(m.label)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(active ? LeviorPalette.accent : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(active ? LeviorPalette.accentSoft : Color.secondary.opacity(0.10))
                                    )
                            }
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                    }

                    // 5. Status & Primary Start CTA
                    if viewModel.isPlanningRoute {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.8)
                            Text("正在规划道路并采样地形高程...")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    } else if let route = activeRoute {
                        let km = route.totalDistanceMeters / 1000.0
                        let eleInfo: String = {
                            guard let minE = route.waypointElevations.min(),
                                  let maxE = route.waypointElevations.max() else { return "" }
                            let a = Int(minE.rounded())
                            let b = Int(maxE.rounded())
                            return a == b ? " · 海拔 \(a)m" : " · 海拔 \(a)–\(b)m"
                        }()
                        Text("已就绪：\(route.source) · \(route.waypoints.count) 航点 · \(String(format: "%.2f", km)) km\(eleInfo)")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(LeviorPalette.accent)
                    }

                    Button {
                        viewModel.startRouteCruise()
                    } label: {
                        Text(viewModel.isPlanningRoute ? "规划中..." : "开始沿线模拟")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                Capsule().fill((activeRoute != nil && !viewModel.isPlanningRoute) ? LeviorPalette.accent : Color.gray.opacity(0.4))
                            )
                    }
                    .disabled(activeRoute == nil || viewModel.isPlanningRoute)
                    .buttonStyle(LeviorTapButtonStyle())

                    Divider()

                    // 6. GPX Import / Export
                    HStack {
                        Button {
                            showGpxImporter = true
                        } label: {
                            Label("导入 GPX 轨迹", systemImage: "square.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(LeviorPalette.accent)
                                .frame(maxWidth: .infinity)
                        }

                        if let gpxURL = viewModel.exportGpxTempFile() {
                            ShareLink(item: gpxURL) {
                                Label("导出当前 GPX", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(LeviorPalette.accent)
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            Label("导出当前 GPX", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary.opacity(0.5))
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("路线模拟与 GPX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                if activeRoute != nil {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("收藏路线") {
                            viewModel.saveCurrentRouteToLibrary()
                        }
                        Button("清除") {
                            viewModel.clearRoute()
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .fileImporter(
                isPresented: $showGpxImporter,
                allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .data]
            ) { result in
                if case let .success(url) = result {
                    viewModel.importGpxFile(from: url)
                }
            }
        }
    }
}
