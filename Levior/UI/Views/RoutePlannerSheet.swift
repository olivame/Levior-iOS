import SwiftUI
import UniformTypeIdentifiers

struct RoutePlannerSheet: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showGpxImporter = false

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var activeRoute: SimulatedRoute? {
        viewModel.plannedRoute ?? viewModel.routePlayback?.route
    }

    private var canReverse: Bool {
        viewModel.routeStops.filter { $0.point != nil }.count >= 2
    }

    var body: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDark)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDark)
        let accent = LeviorPalette.accent(isDark: isDark)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDark)
        let hairline = LeviorPalette.hairline(isDark: isDark)

        VStack(spacing: 0) {
            // Clean Android-style Sheet Header
            HStack(spacing: 8) {
                Button("关闭") { dismiss() }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(secondaryInk)

                Spacer()

                Text("路线模拟与 GPX")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(primaryInk)

                Spacer()

                if activeRoute != nil {
                    HStack(spacing: 10) {
                        Button("收藏") {
                            viewModel.saveCurrentRouteToLibrary()
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)

                        Button("清除") {
                            viewModel.clearRoute()
                        }
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(secondaryInk)
                    }
                } else {
                    Color.clear.frame(width: 36, height: 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Multi-Stop Hairline Card + Reverse
                    LeviorHairlineCard(isDark: isDark, cornerRadius: 16) {
                        HStack(alignment: .center, spacing: 6) {
                            VStack(spacing: 2) {
                                ForEach(Array(viewModel.routeStops.enumerated()), id: \.element.id) { idx, stop in
                                    let focused = viewModel.activeRouteStopIndex == idx
                                    let role = MainMapScreen.stopRoleLabel(index: idx, total: viewModel.routeStops.count)
                                    let dotColor: Color = idx == 0
                                        ? LeviorPalette.emerald
                                        : (idx == viewModel.routeStops.count - 1 ? LeviorPalette.stopContainer(isDark: isDark) : accent)

                                    if idx > 0 {
                                        Rectangle().fill(hairline).frame(height: 1).padding(.horizontal, 8)
                                    }

                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(dotColor)
                                            .frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(stop.point != nil ? (stop.name.isEmpty ? role : stop.name) : "点击搜索或选定\(role)")
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(stop.point != nil ? primaryInk : secondaryInk)
                                                .lineLimit(1)
                                            if let pt = stop.point {
                                                Text("\(role) · \(pt.toSystem(viewModel.config.displaySystem).formatTabular(4))")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(secondaryInk)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 4)
                                        Text(focused ? "搜索中" : (stop.point != nil ? "修改" : "搜索"))
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(accent)

                                        if viewModel.routeStops.count > 2 {
                                            Button {
                                                viewModel.removeRouteStop(at: idx)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(secondaryInk)
                                            }
                                            .buttonStyle(LeviorTapButtonStyle())
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(focused ? accentSoft : Color.clear)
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
                                    .foregroundStyle(canReverse ? primaryInk : secondaryInk.opacity(0.35))
                                    .frame(width: 34, height: 34)
                                    .background(
                                        Circle()
                                            .fill(LeviorPalette.pageBackground(isDark: isDark))
                                            .overlay(Circle().strokeBorder(hairline, lineWidth: 1))
                                    )
                            }
                            .disabled(!canReverse)
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                        .padding(10)
                    }

                    // 2. Quick Add Stop & Continuous Map Draw
                    HStack(spacing: 8) {
                        Button {
                            viewModel.addIntermediateStop()
                        } label: {
                            Label("添加途经点", systemImage: "plus")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(LeviorPalette.cardSurface(isDark: isDark))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(hairline, lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        Button {
                            viewModel.startMultiPointDrawMode()
                        } label: {
                            Label("地图连续打点", systemImage: "scope")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(accentSoft)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(accent.opacity(0.32), lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(LeviorTapButtonStyle())
                    }

                    // 3. Inline Search for Active Stop
                    if let activeIdx = viewModel.activeRouteStopIndex,
                       viewModel.routeStops.indices.contains(activeIdx) {
                        let role = MainMapScreen.stopRoleLabel(index: activeIdx, total: viewModel.routeStops.count)
                        LeviorHairlineCard(isDark: isDark, cornerRadius: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                        .foregroundStyle(secondaryInk)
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
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(LeviorPalette.pageBackground(isDark: isDark))
                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                                )

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        Button("地图准星选\(role)") {
                                            viewModel.startRouteMapPick(for: activeIdx)
                                        }
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(accentSoft))
                                        .buttonStyle(LeviorTapButtonStyle())

                                        Button("当前落点") {
                                            viewModel.applyRouteStop(at: activeIdx, point: viewModel.selectedPoint, name: viewModel.selectedName)
                                        }
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule()
                                                .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                                        )
                                        .buttonStyle(LeviorTapButtonStyle())

                                        ForEach(viewModel.savedPlaces.prefix(6)) { fav in
                                            Button(fav.name) {
                                                viewModel.applyRouteStop(at: activeIdx, point: fav.point, name: fav.name)
                                            }
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(primaryInk)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                Capsule()
                                                    .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                    .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                                            )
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
                                                    .foregroundStyle(primaryInk)
                                                    .lineLimit(1)
                                                if !place.address.isEmpty {
                                                    Text(place.address)
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(secondaryInk)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            Text("设为\(role)")
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(accent)
                                        }
                                        .padding(8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(LeviorPalette.pageBackground(isDark: isDark))
                                        )
                                    }
                                    .buttonStyle(LeviorTapButtonStyle())
                                }
                            }
                            .padding(10)
                        }
                    }

                    // 4. Profile & Loop Mode Pills (Hairline Bordered)
                    HStack(spacing: 8) {
                        ForEach(RouteProfile.allCases) { p in
                            let active = p == viewModel.routeProfile
                            Button {
                                viewModel.selectRouteProfile(p)
                            } label: {
                                Text(p.label)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(active ? accent : primaryInk)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(active ? accentSoft : LeviorPalette.cardSurface(isDark: isDark))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 1.2 : 1.0)
                                    )
                            }
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(RouteLoopMode.allCases) { m in
                            let active = m == viewModel.routeLoopMode
                            Button {
                                viewModel.selectRouteLoopMode(m)
                            } label: {
                                Text(m.label)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(active ? accent : primaryInk)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(active ? accentSoft : LeviorPalette.cardSurface(isDark: isDark))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 1.2 : 1.0)
                                    )
                            }
                            .buttonStyle(LeviorTapButtonStyle())
                        }
                    }

                    // 5. Status & Primary Graphite/Ceramic CTA Pill
                    if viewModel.isPlanningRoute {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.8)
                            Text("正在规划道路并采样地形高程...")
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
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
                            .foregroundStyle(accent)
                    }

                    let canStart = activeRoute != nil && !viewModel.isPlanningRoute
                    Button {
                        viewModel.startRouteCruise()
                    } label: {
                        Text(viewModel.isPlanningRoute ? "规划中..." : "开始沿线模拟")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(canStart ? LeviorPalette.ctaContent(isDark: isDark) : Color.white.opacity(0.75))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                Capsule().fill(canStart ? LeviorPalette.ctaContainer(isDark: isDark) : Color.gray.opacity(0.42))
                            )
                    }
                    .disabled(!canStart)
                    .buttonStyle(LeviorTapButtonStyle())

                    Rectangle().fill(hairline).frame(height: 1)

                    // 6. GPX Import / Export
                    HStack(spacing: 8) {
                        Button {
                            showGpxImporter = true
                        } label: {
                            Label("导入 GPX 轨迹", systemImage: "square.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(primaryInk)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(LeviorPalette.cardSurface(isDark: isDark))
                                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                                )
                        }
                        .buttonStyle(LeviorTapButtonStyle())

                        if let gpxURL = viewModel.exportGpxTempFile() {
                            ShareLink(item: gpxURL) {
                                Label("导出当前 GPX", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(LeviorPalette.cardSurface(isDark: isDark))
                                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                                    )
                            }
                        } else {
                            Label("导出当前 GPX", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13))
                                .foregroundStyle(secondaryInk.opacity(0.45))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(LeviorPalette.cardSurface(isDark: isDark).opacity(0.6))
                                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                                )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 22)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(LeviorPalette.pageBackground(isDark: isDark).ignoresSafeArea())
        .sheet(isPresented: $showGpxImporter) {
            LeviorDocumentPicker(contentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .item]) { url in
                showGpxImporter = false
                viewModel.importGpxFile(from: url)
            }
            .ignoresSafeArea()
        }
    }
}
