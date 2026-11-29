import SwiftUI
import UniformTypeIdentifiers

struct SettingsSheetView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var amapInput: String = ""
    @State private var tdtInput: String = ""
    @State private var showPairingImporter: Bool = false

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    var body: some View {
        NavigationStack {
            Form {
                // 1. Dual-Mode Location Injector Section
                Section {
                    Picker("注入后端", selection: Binding(
                        get: { viewModel.config.backendMode },
                        set: { mode in viewModel.updateConfig { $0.backendMode = mode } }
                    )) {
                        ForEach(InjectionBackendMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Text(viewModel.config.backendMode.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Image(systemName: viewModel.isDirectEntitlementReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(viewModel.isDirectEntitlementReady ? LeviorPalette.emerald : LeviorPalette.amber)
                        Text(viewModel.backendStatusSummary)
                            .font(.system(size: 12.5, weight: .medium))
                    }

                    if viewModel.config.backendMode == .ideviceTunnel {
                        Button {
                            showPairingImporter = true
                        } label: {
                            HStack {
                                Label("导入配对文件 (.mobiledevicepairing / .plist)", systemImage: "doc.badge.plus")
                                Spacer()
                                if !viewModel.config.pairingFileName.isEmpty {
                                    Text(viewModel.config.pairingFileName)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                } header: {
                    Text("定位注入引擎（双模式架构）")
                }

                // 2. Map & Search Section
                Section {
                    Picker("坐标显示格式", selection: Binding(
                        get: { viewModel.config.displaySystem },
                        set: { sys in viewModel.updateConfig { $0.displaySystem = sys } }
                    )) {
                        ForEach(CoordinateSystem.allCases) { cs in
                            Text(cs.label).tag(cs)
                        }
                    }

                    Toggle("高透毛玻璃界面材质", isOn: Binding(
                        get: { viewModel.config.glassEffectEnabled },
                        set: { v in viewModel.updateConfig { $0.glassEffectEnabled = v } }
                    ))

                    Toggle("剪贴板地图分享短链自动识别", isOn: Binding(
                        get: { viewModel.config.clipboardAutoDetectEnabled },
                        set: { v in viewModel.updateConfig { $0.clipboardAutoDetectEnabled = v } }
                    ))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("增强中文 POI 检索（可选）")
                            .font(.system(size: 13, weight: .semibold))
                        TextField("高德 Web 服务 Key（免密默认使用系统高德数据源）", text: $amapInput)
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("天地图浏览器端 / 服务端 Token（可选）", text: $tdtInput)
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if let msg = viewModel.keyValidationMessage {
                            Text(msg)
                                .font(.system(size: 12))
                                .foregroundStyle(LeviorPalette.accent)
                        }

                        HStack {
                            Button(viewModel.isValidatingKey ? "校验中..." : "校验并保存 Key") {
                                viewModel.validateAndSaveKeys(amapKey: amapInput, tiandituToken: tdtInput)
                            }
                            .disabled(viewModel.isValidatingKey)

                            Spacer()

                            Button("高德控制台") {
                                if let url = URL(string: "https://console.amap.com/dev/key/app") {
                                    openURL(url)
                                }
                            }
                            .font(.system(size: 12.5))
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("底图、坐标与搜索")
                }

                // 3. Elevation, Drift, Speed & Silent Keep-Alive
                Section {
                    Toggle("后台静音音频保活（巡航不断联）", isOn: Binding(
                        get: { viewModel.config.silentKeepAliveEnabled },
                        set: { v in viewModel.updateConfig { $0.silentKeepAliveEnabled = v } }
                    ))

                    Toggle("自动匹配当地真实海拔（DEM）", isOn: Binding(
                        get: { viewModel.config.autoAltitudeEnabled },
                        set: { v in viewModel.updateConfig { $0.autoAltitudeEnabled = v } }
                    ))

                    if !viewModel.config.autoAltitudeEnabled {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("手动海拔：\(Int(viewModel.config.altitudeMeters.rounded())) m")
                                .font(.system(size: 13))
                            Slider(
                                value: Binding(
                                    get: { viewModel.config.altitudeMeters },
                                    set: { v in viewModel.updateConfig { $0.altitudeMeters = v } }
                                ),
                                in: -50...4500,
                                step: 1
                            )
                        }
                    } else {
                        HStack {
                            Text("当前落点海拔")
                            Spacer()
                            Text("\(Int(viewModel.config.altitudeMeters.rounded())) m")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("真实 GPS 微小漂移模拟", isOn: Binding(
                        get: { viewModel.config.driftEnabled },
                        set: { v in viewModel.updateConfig { $0.driftEnabled = v } }
                    ))

                    speedSlider("步行速度", value: viewModel.config.walkSpeedMps, range: 0.8...3.0) { v in
                        viewModel.updateConfig { $0.walkSpeedMps = v }
                    }
                    speedSlider("骑行速度", value: viewModel.config.cycleSpeedMps, range: 3.0...12.0) { v in
                        viewModel.updateConfig { $0.cycleSpeedMps = v }
                    }
                    speedSlider("驾车速度", value: viewModel.config.driveSpeedMps, range: 8.0...35.0) { v in
                        viewModel.updateConfig { $0.driveSpeedMps = v }
                    }
                } header: {
                    Text("高程、速度与后台保活")
                }

                // 4. About & GitHub Releases Update Check (with 1-tap TrollStore URL Scheme!)
                Section {
                    HStack {
                        Text("当前版本")
                        Spacer()
                        Text("v\(appVersion)")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        viewModel.checkUpdates()
                    } label: {
                        HStack {
                            Text(viewModel.isCheckingUpdate ? "正在检查更新..." : "检查 GitHub Releases 更新")
                            Spacer()
                            if viewModel.isCheckingUpdate {
                                ProgressView().scaleEffect(0.8)
                            }
                        }
                    }
                    .disabled(viewModel.isCheckingUpdate)

                    if let status = viewModel.updateStatusMessage {
                        Text(status)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    if let rel = viewModel.latestRelease, rel.isNewer {
                        if let ipaUrl = rel.ipaDownloadUrl,
                           let encoded = ipaUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                           let trollURL = URL(string: "apple-magnifier://install?url=\(encoded)") {
                            Button("通过 TrollStore / 巨魔一键安装 v\(rel.versionName)") {
                                openURL(trollURL)
                            }
                            .font(.system(size: 13.5, weight: .semibold))
                        }
                        if let webURL = URL(string: rel.htmlUrl) {
                            Button("查看更新日志与下载 IPA") {
                                openURL(webURL)
                            }
                        }
                    }

                    Button("访问开源仓库 (olivame/Levior-iOS)") {
                        if let url = URL(string: "https://github.com/olivame/Levior-iOS") {
                            openURL(url)
                        }
                    }
                } header: {
                    Text("关于与更新")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                amapInput = viewModel.config.amapWebKey
                tdtInput = viewModel.config.tiandituToken
            }
            .fileImporter(
                isPresented: $showPairingImporter,
                allowedContentTypes: [.propertyList, .xml, .data]
            ) { result in
                if case let .success(url) = result {
                    viewModel.importPairingFile(from: url)
                }
            }
        }
    }

    private func speedSlider(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                Text(String(format: "%.1f m/s (%.0f km/h)", value, value * 3.6))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(get: { value }, set: onChange),
                in: range,
                step: 0.2
            )
        }
    }
}
