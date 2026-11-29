import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsSheetView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme

    @State private var amapInput: String = ""
    @State private var tdtInput: String = ""
    @State private var tunnelHostInput: String = "10.7.0.1"
    @State private var showPairingImporter: Bool = false
    @State private var discoveredPairingFiles: [URL] = []

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.6"
    }

    private var activeSearchBadge: String {
        if !viewModel.config.amapWebKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "高德精搜已就绪"
        }
        if !viewModel.config.tiandituToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "天地图已就绪"
        }
        return "免密基础搜索"
    }

    var body: some View {
        let primaryInk = LeviorPalette.primaryInk(isDark: isDark)
        let secondaryInk = LeviorPalette.secondaryInk(isDark: isDark)
        let accent = LeviorPalette.accent(isDark: isDark)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDark)
        let hairline = LeviorPalette.hairline(isDark: isDark)

        VStack(spacing: 0) {
            // Android-style minimalist top bar: ← 设置与偏好
            HStack(spacing: 6) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LeviorTapButtonStyle())

                Text("设置与偏好")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(primaryInk)

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // 1. 定位注入引擎（双模式架构）
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("定位注入引擎")
                        LeviorHairlineCard(isDark: isDark, cornerRadius: 18) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    choicePill(
                                        title: "模式 A · 巨魔/越狱",
                                        selected: viewModel.config.backendMode == .directCLSimulation
                                    ) {
                                        viewModel.updateConfig { $0.backendMode = .directCLSimulation }
                                    }
                                    choicePill(
                                        title: "模式 B · 免越狱隧道",
                                        selected: viewModel.config.backendMode == .ideviceTunnel
                                    ) {
                                        viewModel.updateConfig { $0.backendMode = .ideviceTunnel }
                                    }
                                }

                                Text(viewModel.config.backendMode.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)

                                Rectangle().fill(hairline).frame(height: 1)

                                if viewModel.config.backendMode == .directCLSimulation {
                                    // Mode A status row (Android PermissionCheckRow style)
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("系统私有定位权限")
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(primaryInk)
                                            Text(viewModel.backendStatusSummary)
                                                .font(.system(size: 12))
                                                .foregroundStyle(secondaryInk)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 6)
                                        if viewModel.isDirectEntitlementReady {
                                            HStack(spacing: 4) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 16))
                                                    .foregroundStyle(accent)
                                                Text("已就绪")
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(accent)
                                            }
                                        } else {
                                            Text("需巨魔/越狱")
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(LeviorPalette.amber)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Capsule().fill(LeviorPalette.amber.opacity(0.14)))
                                        }
                                    }
                                } else {
                                    // Mode B: 3-Step Non-Jailbreak Setup & Live Tunnel Diagnostics (jkcoxson/idevice)
                                    VStack(alignment: .leading, spacing: 12) {
                                        // Step 1: Pairing File
                                        HStack(alignment: .center, spacing: 10) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("1. 配对文件 (.mobiledevicepairing)")
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(primaryInk)
                                                if let info = viewModel.pairingFileInfo {
                                                    if info.isValid {
                                                        Text("\(viewModel.config.pairingFileName.isEmpty ? "已导入配对文件" : viewModel.config.pairingFileName)\(info.shortUdid.isEmpty ? "" : " · \(info.shortUdid)")")
                                                            .font(.system(size: 11.5, design: .monospaced))
                                                            .foregroundStyle(accent)
                                                            .lineLimit(1)
                                                    } else {
                                                        Text("缺少字段：\(info.missingKeys.joined(separator: ", "))")
                                                            .font(.system(size: 11.5))
                                                            .foregroundStyle(LeviorPalette.stopContainer(isDark: isDark))
                                                    }
                                                } else {
                                                    Text("电脑端用 idevice_pair / SideStore / JitterbugPair 生成后导入")
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(secondaryInk)
                                                }
                                            }
                                            Spacer(minLength: 4)
                                            if viewModel.pairingFileInfo != nil {
                                                Button {
                                                    viewModel.removePairingFile()
                                                } label: {
                                                    Image(systemName: "trash")
                                                        .font(.system(size: 12.5))
                                                        .foregroundStyle(secondaryInk)
                                                        .frame(width: 28, height: 28)
                                                }
                                                .buttonStyle(LeviorTapButtonStyle())
                                            }
                                            Button {
                                                showPairingImporter = true
                                            } label: {
                                                Text(viewModel.pairingFileInfo == nil ? "导入文件" : "更换")
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundStyle(accent)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(
                                                        Capsule()
                                                            .fill(accentSoft)
                                                            .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1))
                                                    )
                                            }
                                            .buttonStyle(LeviorTapButtonStyle())
                                        }

                                        if !discoveredPairingFiles.isEmpty && viewModel.pairingFileInfo?.isValid != true {
                                            ForEach(discoveredPairingFiles, id: \.path) { fileURL in
                                                HStack(spacing: 8) {
                                                    Image(systemName: "doc.badge.gearshape")
                                                        .font(.system(size: 13))
                                                        .foregroundStyle(accent)
                                                    Text("发现本地文件：\(fileURL.lastPathComponent)")
                                                        .font(.system(size: 11.5, weight: .medium))
                                                        .foregroundStyle(primaryInk)
                                                        .lineLimit(1)
                                                    Spacer(minLength: 4)
                                                    Button("一键导入") {
                                                        viewModel.importPairingFile(from: fileURL)
                                                    }
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(LeviorPalette.ctaContent(isDark: isDark))
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 4)
                                                    .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDark)))
                                                    .buttonStyle(LeviorTapButtonStyle())
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 7)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(accentSoft)
                                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.28), lineWidth: 1))
                                                )
                                            }
                                        }

                                        Rectangle().fill(hairline).frame(height: 1)

                                        // Step 2: Loopback VPN & Developer Mode
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text("2. 开启本机回环 VPN 与开发者模式")
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(primaryInk)
                                            Text("开启 LocalDevVPN（或 StosVPN），并在系统「设置 → 隐私与安全性」打开开发者模式。")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(secondaryInk)
                                                .fixedSize(horizontal: false, vertical: true)

                                            HStack(spacing: 8) {
                                                Text("隧道 IP")
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .foregroundStyle(secondaryInk)
                                                TextField("10.7.0.1", text: $tunnelHostInput)
                                                    .font(.system(size: 13, design: .monospaced))
                                                    .keyboardType(.numbersAndPunctuation)
                                                    .textInputAutocapitalization(.never)
                                                    .autocorrectionDisabled()
                                                    .onChange(of: tunnelHostInput) { val in
                                                        let clean = val.trimmingCharacters(in: .whitespacesAndNewlines)
                                                        if !clean.isEmpty {
                                                            viewModel.updateConfig { $0.tunnelHost = clean }
                                                        }
                                                    }
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 7)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                            .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                                                    )
                                            }

                                            HStack(spacing: 8) {
                                                Button {
                                                    if let appURL = URL(string: "localdevvpn://"),
                                                       UIApplication.shared.canOpenURL(appURL) {
                                                        openURL(appURL)
                                                    } else if let storeURL = URL(string: "https://apps.apple.com/app/localdevvpn/id6755608044") {
                                                        openURL(storeURL)
                                                    }
                                                } label: {
                                                    Label("LocalDevVPN", systemImage: "network.badge.shield.half.filled")
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(accent)
                                                        .frame(maxWidth: .infinity)
                                                        .padding(.vertical, 8)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                                .fill(accentSoft)
                                                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.32), lineWidth: 1))
                                                        )
                                                }
                                                .buttonStyle(LeviorTapButtonStyle())

                                                Button {
                                                    if let url = URL(string: "https://github.com/jkcoxson/idevice_pair/releases") {
                                                        openURL(url)
                                                    }
                                                } label: {
                                                    Label("电脑配对工具", systemImage: "laptopcomputer.and.iphone")
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(primaryInk)
                                                        .frame(maxWidth: .infinity)
                                                        .padding(.vertical, 8)
                                                        .background(
                                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                                .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hairline, lineWidth: 1))
                                                        )
                                                }
                                                .buttonStyle(LeviorTapButtonStyle())
                                            }
                                        }

                                        Rectangle().fill(hairline).frame(height: 1)

                                        // Step 3: Live Tunnel Handshake Test
                                        VStack(alignment: .leading, spacing: 8) {
                                            Button {
                                                viewModel.testTunnelConnection()
                                            } label: {
                                                HStack(spacing: 6) {
                                                    if viewModel.isTestingTunnel {
                                                        ProgressView()
                                                            .scaleEffect(0.75)
                                                            .tint(LeviorPalette.ctaContent(isDark: isDark))
                                                    } else {
                                                        Image(systemName: "bolt.horizontal.circle.fill")
                                                            .font(.system(size: 14))
                                                    }
                                                    Text(viewModel.isTestingTunnel ? "正在握手测试..." : "3. 测试本地隧道握手")
                                                        .font(.system(size: 13.5, weight: .semibold))
                                                }
                                                .foregroundStyle(LeviorPalette.ctaContent(isDark: isDark))
                                                .frame(maxWidth: .infinity)
                                                .frame(height: 40)
                                                .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDark)))
                                            }
                                            .disabled(viewModel.isTestingTunnel)
                                            .buttonStyle(LeviorTapButtonStyle())

                                            if let diag = viewModel.tunnelDiagnostic {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    HStack(alignment: .top, spacing: 6) {
                                                        Image(systemName: diag.connected ? "checkmark.circle.fill" : (diag.lockdownVerified ? "info.circle.fill" : "exclamationmark.triangle.fill"))
                                                            .foregroundStyle(diag.connected ? accent : (diag.lockdownVerified ? accent : LeviorPalette.amber))
                                                            .padding(.top, 1)
                                                        Text(diag.message)
                                                            .font(.system(size: 12, weight: .semibold))
                                                            .foregroundStyle(primaryInk)
                                                            .fixedSize(horizontal: false, vertical: true)
                                                    }
                                                    if !diag.deviceSummary.isEmpty {
                                                        Text(diag.deviceSummary)
                                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                            .foregroundStyle(accent)
                                                            .padding(.horizontal, 8)
                                                            .padding(.vertical, 3)
                                                            .background(Capsule().fill(accentSoft))
                                                    }
                                                    if !diag.hint.isEmpty {
                                                        Text(diag.hint)
                                                            .font(.system(size: 11.5))
                                                            .foregroundStyle(secondaryInk)
                                                            .fixedSize(horizontal: false, vertical: true)
                                                    }
                                                    if diag.needsDDIMount {
                                                        Button {
                                                            viewModel.mountPersonalizedDDI()
                                                        } label: {
                                                            HStack(spacing: 6) {
                                                                if viewModel.isMountingDDI {
                                                                    ProgressView()
                                                                        .scaleEffect(0.75)
                                                                        .tint(accent)
                                                                } else {
                                                                    Image(systemName: "externaldrive.badge.plus")
                                                                        .font(.system(size: 13))
                                                                }
                                                                Text(viewModel.isMountingDDI ? (viewModel.ddiMountProgress.isEmpty ? "正在挂载开发者镜像..." : viewModel.ddiMountProgress) : "一键挂载开发者镜像 (DDI)")
                                                                    .font(.system(size: 12.5, weight: .semibold))
                                                            }
                                                            .foregroundStyle(accent)
                                                            .frame(maxWidth: .infinity)
                                                            .padding(.vertical, 8)
                                                            .background(
                                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                                    .fill(accentSoft)
                                                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(0.35), lineWidth: 1))
                                                            )
                                                        }
                                                        .disabled(viewModel.isMountingDDI)
                                                        .buttonStyle(LeviorTapButtonStyle())
                                                        .padding(.top, 2)
                                                    }
                                                }
                                                .padding(10)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(diag.connected ? accentSoft : LeviorPalette.pageBackground(isDark: isDark))
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                                .strokeBorder(diag.connected ? accent.opacity(0.32) : hairline, lineWidth: 1)
                                                        )
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(14)
                        }
                    }

                    // 2. 地图与搜索服务 (Matches Android showcase_09 1:1)
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("地图与搜索服务")
                        LeviorHairlineCard(isDark: isDark, cornerRadius: 18) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("默认底图图层")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                    Spacer()
                                    Text(activeSearchBadge)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3.5)
                                        .background(Capsule().fill(accentSoft))
                                }

                                // 2-row map preset pills (3 + 2)
                                HStack(spacing: 8) {
                                    ForEach([MapStylePreset.standard, .satellite, .minimalLight]) { preset in
                                        choicePill(title: preset.label, selected: viewModel.config.mapStylePreset == preset) {
                                            viewModel.updateConfig { $0.mapStylePreset = preset }
                                        }
                                    }
                                }
                                HStack(spacing: 8) {
                                    ForEach([MapStylePreset.minimalDark, .tianditu]) { preset in
                                        choicePill(title: preset.label, selected: viewModel.config.mapStylePreset == preset) {
                                            viewModel.updateConfig { $0.mapStylePreset = preset }
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }

                                Rectangle().fill(hairline).frame(height: 1)

                                Text("国内高精度搜索增强（推荐）")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(primaryInk)
                                Text("免密默认使用系统高德数据源；填入免费高德 Web 服务 Key 或天地图 Token 可解锁全量中文精细 POI。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 8) {
                                    Button {
                                        if let url = URL(string: "https://console.amap.com/dev/key/app") {
                                            openURL(url)
                                        }
                                    } label: {
                                        Label("申请高德 Key", systemImage: "arrow.up.right.square")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(accent)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                            .background(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .fill(accentSoft)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                            .strokeBorder(accent.opacity(0.35), lineWidth: 1)
                                                    )
                                            )
                                    }
                                    .buttonStyle(LeviorTapButtonStyle())

                                    Button {
                                        if let url = URL(string: "https://console.tianditu.gov.cn/api/key") {
                                            openURL(url)
                                        }
                                    } label: {
                                        Label("申请天地图", systemImage: "arrow.up.right.square")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(primaryInk)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                            .background(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                            .strokeBorder(hairline, lineWidth: 1)
                                                    )
                                            )
                                    }
                                    .buttonStyle(LeviorTapButtonStyle())
                                }

                                VStack(spacing: 8) {
                                    outlinedInput("高德 Web 服务 Key（可选）", text: $amapInput)
                                    outlinedInput("天地图 Token（可选）", text: $tdtInput)
                                }

                                if let msg = viewModel.keyValidationMessage {
                                    Text(msg)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(accent)
                                }

                                Button {
                                    viewModel.validateAndSaveKeys(amapKey: amapInput, tiandituToken: tdtInput)
                                } label: {
                                    Text(viewModel.isValidatingKey ? "校验中..." : "校验并保存 Key")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(LeviorPalette.ctaContent(isDark: isDark))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDark)))
                                }
                                .disabled(viewModel.isValidatingKey)
                                .buttonStyle(LeviorTapButtonStyle())

                                Rectangle().fill(hairline).frame(height: 1)

                                Text("坐标显示格式")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(primaryInk)

                                HStack(spacing: 8) {
                                    ForEach(CoordinateSystem.allCases) { cs in
                                        choicePill(title: cs.code, selected: viewModel.config.displaySystem == cs) {
                                            viewModel.updateConfig { $0.displaySystem = cs }
                                        }
                                    }
                                }

                                Rectangle().fill(hairline).frame(height: 1)

                                settingsToggleRow(
                                    title: "高透毛玻璃界面材质",
                                    subtitle: "关闭后自动切换为纯色哑光陶瓷面板",
                                    isOn: Binding(
                                        get: { viewModel.config.glassEffectEnabled },
                                        set: { v in viewModel.updateConfig { $0.glassEffectEnabled = v } }
                                    )
                                )

                                Rectangle().fill(hairline).frame(height: 1)

                                settingsToggleRow(
                                    title: "剪贴板地图分享短链识别",
                                    subtitle: "回到前台自动解析高德 / 百度 / 苹果地图链接",
                                    isOn: Binding(
                                        get: { viewModel.config.clipboardAutoDetectEnabled },
                                        set: { v in viewModel.updateConfig { $0.clipboardAutoDetectEnabled = v } }
                                    )
                                )
                            }
                            .padding(14)
                        }
                    }

                    // 3. 高程、速度与后台保活
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("高程、速度与后台保活")
                        LeviorHairlineCard(isDark: isDark, cornerRadius: 18) {
                            VStack(alignment: .leading, spacing: 12) {
                                settingsToggleRow(
                                    title: "后台静音音频保活",
                                    subtitle: "锁屏或切换应用后保持路线巡航与定位心跳",
                                    isOn: Binding(
                                        get: { viewModel.config.silentKeepAliveEnabled },
                                        set: { v in viewModel.updateConfig { $0.silentKeepAliveEnabled = v } }
                                    )
                                )

                                Rectangle().fill(hairline).frame(height: 1)

                                settingsToggleRow(
                                    title: "自动匹配当地真实海拔 (DEM)",
                                    subtitle: "当前落点海拔：\(Int(viewModel.config.altitudeMeters.rounded())) m",
                                    isOn: Binding(
                                        get: { viewModel.config.autoAltitudeEnabled },
                                        set: { v in viewModel.updateConfig { $0.autoAltitudeEnabled = v } }
                                    )
                                )

                                if !viewModel.config.autoAltitudeEnabled {
                                    Slider(
                                        value: Binding(
                                            get: { viewModel.config.altitudeMeters },
                                            set: { v in viewModel.updateConfig { $0.altitudeMeters = v } }
                                        ),
                                        in: -50...4500,
                                        step: 1
                                    )
                                    .tint(accent)
                                }

                                Rectangle().fill(hairline).frame(height: 1)

                                settingsToggleRow(
                                    title: "真实 GPS 微小漂移模拟",
                                    subtitle: "在锚点附近施加自然微幅抖动以降低异常特征",
                                    isOn: Binding(
                                        get: { viewModel.config.driftEnabled },
                                        set: { v in viewModel.updateConfig { $0.driftEnabled = v } }
                                    )
                                )

                                Rectangle().fill(hairline).frame(height: 1)

                                speedSlider("步行速度", value: viewModel.config.walkSpeedMps, range: 0.8...3.0) { v in
                                    viewModel.updateConfig { $0.walkSpeedMps = v }
                                }
                                speedSlider("骑行速度", value: viewModel.config.cycleSpeedMps, range: 3.0...12.0) { v in
                                    viewModel.updateConfig { $0.cycleSpeedMps = v }
                                }
                                speedSlider("驾车速度", value: viewModel.config.driveSpeedMps, range: 8.0...35.0) { v in
                                    viewModel.updateConfig { $0.driveSpeedMps = v }
                                }
                            }
                            .padding(14)
                        }
                    }

                    // 4. 关于与检查更新
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("关于与更新")
                        LeviorHairlineCard(isDark: isDark, cornerRadius: 18) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 10) {
                                    LeviorBrandEmblem(size: 34, isDark: isDark)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("悬锚 · Levior iOS")
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .foregroundStyle(primaryInk)
                                        Text("AGPL-3.0 开源 · olivame/Levior-iOS")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(secondaryInk)
                                    }
                                    Spacer()
                                    Text("v\(appVersion)")
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(secondaryInk)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule()
                                                .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                                        )
                                }

                                Rectangle().fill(hairline).frame(height: 1)

                                HStack(spacing: 8) {
                                    Button {
                                        viewModel.checkUpdates()
                                    } label: {
                                        HStack(spacing: 6) {
                                            if viewModel.isCheckingUpdate {
                                                ProgressView().scaleEffect(0.75)
                                            }
                                            Text(viewModel.isCheckingUpdate ? "正在检查..." : "检查更新")
                                                .font(.system(size: 13, weight: .semibold))
                                        }
                                        .foregroundStyle(LeviorPalette.ctaContent(isDark: isDark))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 38)
                                        .background(Capsule().fill(LeviorPalette.ctaContainer(isDark: isDark)))
                                    }
                                    .disabled(viewModel.isCheckingUpdate)
                                    .buttonStyle(LeviorTapButtonStyle())

                                    Button {
                                        if let url = URL(string: "https://github.com/olivame/Levior-iOS") {
                                            openURL(url)
                                        }
                                    } label: {
                                        Text("GitHub 仓库")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(primaryInk)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 38)
                                            .background(
                                                Capsule()
                                                    .fill(LeviorPalette.pageBackground(isDark: isDark))
                                                    .overlay(Capsule().strokeBorder(hairline, lineWidth: 1))
                                            )
                                    }
                                    .buttonStyle(LeviorTapButtonStyle())
                                }

                                if let status = viewModel.updateStatusMessage {
                                    Text(status)
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryInk)
                                }

                                if let rel = viewModel.latestRelease, rel.isNewer {
                                    if let ipaUrl = rel.ipaDownloadUrl,
                                       let encoded = ipaUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                                       let trollURL = URL(string: "apple-magnifier://install?url=\(encoded)") {
                                        Button {
                                            openURL(trollURL)
                                        } label: {
                                            Text("通过 TrollStore / 巨魔一键安装 v\(rel.versionName)")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .frame(maxWidth: .infinity)
                                                .frame(height: 38)
                                                .background(Capsule().fill(accent))
                                        }
                                        .buttonStyle(LeviorTapButtonStyle())
                                    }
                                    if let webURL = URL(string: rel.htmlUrl) {
                                        Button("查看更新日志与下载 IPA") {
                                            openURL(webURL)
                                        }
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(accent)
                                    }
                                }
                            }
                            .padding(14)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .background(LeviorPalette.pageBackground(isDark: isDark).ignoresSafeArea())
        .onAppear {
            amapInput = viewModel.config.amapWebKey
            tdtInput = viewModel.config.tiandituToken
            tunnelHostInput = viewModel.config.tunnelHost
            discoveredPairingFiles = LeviorStore.shared.discoverLocalPairingFiles()
        }
        .sheet(isPresented: $showPairingImporter) {
            LeviorDocumentPicker(contentTypes: [.item]) { url in
                showPairingImporter = false
                viewModel.importPairingFile(from: url)
            }
            .ignoresSafeArea()
        }
    }

    // MARK: - Android-Style Building Blocks

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDark))
            .padding(.leading, 4)
    }

    private func choicePill(title: String, selected: Bool, onTap: @escaping () -> Void) -> some View {
        let accent = LeviorPalette.accent(isDark: isDark)
        let accentSoft = LeviorPalette.accentSoft(isDark: isDark)
        let primaryInk = LeviorPalette.primaryInk(isDark: isDark)
        let hairline = LeviorPalette.hairline(isDark: isDark)

        return Button(action: onTap) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? accent : primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(selected ? accentSoft : LeviorPalette.pageBackground(isDark: isDark))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(selected ? accent : hairline, lineWidth: selected ? 1.2 : 1.0)
                )
        }
        .buttonStyle(LeviorTapButtonStyle())
    }

    private func outlinedInput(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(.system(size: 13, design: .monospaced))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LeviorPalette.pageBackground(isDark: isDark))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LeviorPalette.hairline(isDark: isDark), lineWidth: 1)
            )
    }

    private func settingsToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(LeviorPalette.primaryInk(isDark: isDark))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDark))
            }
            Spacer(minLength: 6)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(LeviorPalette.accent(isDark: isDark))
        }
    }

    private func speedSlider(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(LeviorPalette.primaryInk(isDark: isDark))
                Spacer()
                Text(String(format: "%.1f m/s (%.0f km/h)", value, value * 3.6))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(LeviorPalette.secondaryInk(isDark: isDark))
            }
            Slider(
                value: Binding(get: { value }, set: onChange),
                in: range,
                step: 0.2
            )
            .tint(LeviorPalette.accent(isDark: isDark))
        }
    }
}
