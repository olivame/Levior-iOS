import Foundation
import Darwin
#if canImport(IDevice)
import IDevice
#endif

struct TunnelDiagnosticResult: Equatable {
    let connected: Bool
    let lockdownVerified: Bool
    let deviceSummary: String
    let needsDDIMount: Bool
    let protocolLabel: String
    let latencyMs: Int
    let message: String
    let hint: String

    init(
        connected: Bool,
        lockdownVerified: Bool = false,
        deviceSummary: String = "",
        needsDDIMount: Bool = false,
        protocolLabel: String = "",
        latencyMs: Int = 0,
        message: String,
        hint: String
    ) {
        self.connected = connected
        self.lockdownVerified = lockdownVerified
        self.deviceSummary = deviceSummary
        self.needsDDIMount = needsDDIMount
        self.protocolLabel = protocolLabel
        self.latencyMs = latencyMs
        self.message = message
        self.hint = hint
    }
}

private struct DeviceProbeInfo {
    let deviceName: String
    let productVersion: String
    let ecid: UInt64
    let developerModeEnabled: Bool?
    let mountedImageCount: Int?

    var summaryLine: String {
        var parts: [String] = []
        if !deviceName.isEmpty { parts.append(deviceName) }
        if !productVersion.isEmpty { parts.append("iOS \(productVersion)") }
        if let dev = developerModeEnabled {
            parts.append(dev ? "开发者模式已开" : "开发者模式未开")
        }
        if let imgs = mountedImageCount {
            parts.append("已挂载镜像 \(imgs)")
        }
        return parts.joined(separator: " · ")
    }
}

/// Thread-safe Mode B location simulation engine powered by `jkcoxson/idevice` (`IDevice.xcframework`).
/// Connects over LocalDevVPN / StosVPN (`10.7.0.1:62078`) using an imported `.mobiledevicepairing` file,
/// probes `lockdownd` + `mobile_image_mounter` (with on-device Personalized DDI auto-mount),
/// opens `CoreDeviceProxy -> RSD -> RemoteServer -> DVT LocationSimulation` (iOS 17.4 ~ 26.x)
/// or falls back to `Lockdown LocationSimulation` (iOS <= 16), plus keeps lockdownd Heartbeat alive.
final class IdeviceTunnelBridge {
    static let shared = IdeviceTunnelBridge()

    private let queue = DispatchQueue(label: "app.levior.idevice.tunnel", qos: .userInitiated)
    private let heartbeatQueue = DispatchQueue(label: "app.levior.idevice.heartbeat", qos: .utility)

    private var activeHost: String = "10.7.0.1"
    private var activePairingPath: String = ""
    private var heartbeatRunning: Bool = false
    private(set) var activeProtocolLabel: String = ""

    #if canImport(IDevice)
    private var providerHandle: OpaquePointer?
    private var adapterHandle: OpaquePointer?
    private var handshakeHandle: OpaquePointer?
    private var remoteServerHandle: OpaquePointer?
    private var dvtLocationHandle: OpaquePointer?
    private var legacyLocationHandle: OpaquePointer?
    #endif

    private init() {}

    var isLibraryLinked: Bool {
        #if canImport(IDevice)
        return true
        #else
        return false
        #endif
    }

    var isSessionOpen: Bool {
        queue.sync {
            #if canImport(IDevice)
            return dvtLocationHandle != nil || legacyLocationHandle != nil
            #else
            return false
            #endif
        }
    }

    // MARK: - Async Entry Points

    func start(host: String, pairingPath: String, initialLat: Double, initialLon: Double) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    try ensureConnectedLocked(host: host, pairingPath: pairingPath)
                    try setLocationLocked(lat: initialLat, lon: initialLon)
                    cont.resume()
                } catch {
                    teardownLocked(clearRemoteLocation: false)
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Non-blocking coordinate push for tick loop (serializes safely on `queue`, retries once on broken pipe).
    func push(host: String, pairingPath: String, lat: Double, lon: Double) {
        queue.async { [self] in
            do {
                try ensureConnectedLocked(host: host, pairingPath: pairingPath)
                try setLocationLocked(lat: lat, lon: lon)
            } catch {
                teardownLocked(clearRemoteLocation: false)
                do {
                    try ensureConnectedLocked(host: host, pairingPath: pairingPath)
                    try setLocationLocked(lat: lat, lon: lon)
                } catch {
                    teardownLocked(clearRemoteLocation: false)
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            teardownLocked(clearRemoteLocation: true)
        }
    }

    /// Step-by-step end-to-end diagnostic:
    /// 1. TCP reachability (`LocalDevVPN` 10.7.0.1:62078)
    /// 2. Lockdown TLS StartSession + Device Info (`ProductVersion`, `DeveloperMode`, mounted DDI count)
    /// 3. `CoreDeviceProxy -> RSD -> RemoteServer -> DVT LocationSimulation` (iOS 17.4 ~ 26.x) or Legacy Lockdown (<= 16)
    func testConnection(host: String, pairingPath: String) async -> TunnelDiagnosticResult {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                let startTime = Date()
                let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "10.7.0.1" : host.trimmingCharacters(in: .whitespacesAndNewlines)

                #if canImport(IDevice)
                guard FileManager.default.fileExists(atPath: pairingPath) else {
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: false,
                        message: "尚未导入配对文件（.mobiledevicepairing / .plist）",
                        hint: "请先在步骤 1 点击「导入文件」，导入电脑端 idevice_pair / SideStore 导出的配对文件。"
                    ))
                    return
                }

                // Step 1: Fast TCP reachability check
                do {
                    try Self.probeLockdownPort(host: cleanHost, port: 62078, timeoutSeconds: 1.8)
                } catch {
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    let desc = error.localizedDescription
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: false,
                        latencyMs: ms,
                        message: desc,
                        hint: Self.diagnosticHint(for: desc, host: cleanHost)
                    ))
                    return
                }

                // Step 2: Lockdown TLS handshake + device/DDI inspection
                var probeInfo: DeviceProbeInfo?
                do {
                    probeInfo = try probeDeviceInfoOnce(host: cleanHost, pairingPath: pairingPath)
                } catch {
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    let desc = error.localizedDescription
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: false,
                        latencyMs: ms,
                        message: desc,
                        hint: Self.diagnosticHint(for: desc, host: cleanHost)
                    ))
                    return
                }

                let summary = probeInfo?.summaryLine ?? ""
                let ver = probeInfo?.productVersion ?? ""

                // Check Developer Mode explicitly before attempting DVT
                if probeInfo?.developerModeEnabled == false {
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: false,
                        lockdownVerified: true,
                        deviceSummary: summary,
                        latencyMs: ms,
                        message: "LocalDevVPN 握手成功，但系统尚未开启「开发者模式」",
                        hint: "请前往系统「设置 → 隐私与安全性 → 开发者模式」打开开关并重启 iPhone，重启后再测即可。"
                    ))
                    return
                }

                // Step 3: Full LocationSimulation channel handshake
                do {
                    try ensureConnectedLocked(host: cleanHost, pairingPath: pairingPath)
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    let proto = activeProtocolLabel.isEmpty ? "CoreDeviceProxy + DVT" : activeProtocolLabel
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: true,
                        lockdownVerified: true,
                        deviceSummary: summary,
                        needsDDIMount: false,
                        protocolLabel: proto,
                        latencyMs: ms,
                        message: "免越狱本地隧道已打通（\(proto) · \(ms) ms）",
                        hint: "现在可以直接返回主地图点击「开始模拟」注入定位。"
                    ))
                } catch {
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    teardownLocked(clearRemoteLocation: false)
                    let desc = error.localizedDescription

                    // Special accurate explanation for iOS 17.0 ~ 17.3.1 (Apple hadn't added CoreDeviceProxy yet!)
                    if Self.isIOS170To173(ver) && (desc.contains("InvalidService") || desc.contains("CoreDeviceProxy") || desc.contains("开发者")) {
                        cont.resume(returning: TunnelDiagnosticResult(
                            connected: false,
                            lockdownVerified: true,
                            deviceSummary: summary,
                            needsDDIMount: false,
                            latencyMs: ms,
                            message: "LocalDevVPN + 配对 TLS 已连通（iOS \(ver)），但系统版本不支持免越狱 CoreDeviceProxy",
                            hint: "苹果从 iOS 17.4 起才内置免越狱 CoreDeviceProxy 通道（iOS 17.0–17.3.1 既移除了旧版定位服务又尚未加入 CoreDeviceProxy）。本机建议安装巨魔版并切回「模式 A · 巨魔/越狱」；iOS 17.4–26.x 免越狱设备将直接打通 DVT 定位注入。"
                        ))
                        return
                    }

                    // On iOS 17.4+, if DDI isn't mounted yet, offer 1-tap on-device Personalized DDI mount!
                    let ddiUnmounted = (probeInfo?.mountedImageCount ?? 0) == 0 && Self.isIOS174OrLater(ver)
                    let isServiceMissing = desc.contains("InvalidService") || desc.contains("DVT") || desc.contains("开发者") || desc.contains("NotFound")
                    let shouldOfferDDI = ddiUnmounted || (Self.isIOS174OrLater(ver) && isServiceMissing)

                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: false,
                        lockdownVerified: true,
                        deviceSummary: summary,
                        needsDDIMount: shouldOfferDDI,
                        latencyMs: ms,
                        message: shouldOfferDDI ? "已连通 LocalDevVPN，但尚未挂载开发者镜像 (DDI)" : desc,
                        hint: shouldOfferDDI
                            ? "iPhone 重启后会卸载开发者镜像。点击下方「一键挂载开发者镜像 (DDI)」即可直接在手机上完成签名并挂载。"
                            : Self.diagnosticHint(for: desc, host: cleanHost)
                    ))
                }
                #else
                cont.resume(returning: TunnelDiagnosticResult(
                    connected: false,
                    message: "当前构建未链接 IDevice.xcframework",
                    hint: "请安装 GitHub Releases 编译的官方 IPA。"
                ))
                #endif
            }
        }
    }

    // MARK: - On-Device Personalized DDI Download & Mount (iOS 17.0 ~ 26.x)

    func mountPersonalizedDDI(
        host: String,
        pairingPath: String,
        onProgress: @escaping @Sendable (String) -> Void
    ) async -> TunnelDiagnosticResult {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "10.7.0.1" : host.trimmingCharacters(in: .whitespacesAndNewlines)

        #if canImport(IDevice)
        guard FileManager.default.fileExists(atPath: pairingPath) else {
            return TunnelDiagnosticResult(
                connected: false,
                message: "尚未导入配对文件",
                hint: "请先在步骤 1 导入配对文件。"
            )
        }

        // 1. Download or load cached universal iOS 17+ Personalized DDI assets (~17.9 MB)
        onProgress("检查本地开发者镜像缓存...")
        let bundle: DDIAssetBundle
        do {
            bundle = try await ensureCachedPersonalizedDDI(onProgress: onProgress)
        } catch {
            return TunnelDiagnosticResult(
                connected: false,
                lockdownVerified: true,
                needsDDIMount: true,
                message: "下载开发者镜像失败：\(error.localizedDescription)",
                hint: "请检查网络连接后重试（镜像约 18 MB，下载后将永久缓存于本机）。"
            )
        }

        // 2. Mount Personalized DDI via image_mounter_mount_personalized (auto Apple TSS signing!)
        onProgress("正在向 Apple 申请个性化签名并挂载镜像...")
        let mountError: Error? = await withCheckedContinuation { cont in
            queue.async { [self] in
                do {
                    try mountPersonalizedDDILocked(host: cleanHost, pairingPath: pairingPath, bundle: bundle)
                    cont.resume(returning: nil)
                } catch {
                    cont.resume(returning: error)
                }
            }
        }

        if let mountError {
            let desc = mountError.localizedDescription
            // If already mounted, treat as success and re-test!
            if !desc.lowercased().contains("already") {
                return TunnelDiagnosticResult(
                    connected: false,
                    lockdownVerified: true,
                    needsDDIMount: true,
                    message: "挂载开发者镜像失败：\(desc)",
                    hint: "请确认已连接互联网（需访问 Apple TSS 签名）、LocalDevVPN 已开启且已打开开发者模式。"
                )
            }
        }

        // 3. Re-run full tunnel diagnostic so UI refreshes cleanly
        onProgress("挂载完成，正在重新验证隧道...")
        return await testConnection(host: cleanHost, pairingPath: pairingPath)
        #else
        return TunnelDiagnosticResult(
            connected: false,
            message: "当前构建未链接 IDevice.xcframework",
            hint: "请安装 GitHub Releases 编译的官方 IPA。"
        )
        #endif
    }

    private struct DDIAssetBundle {
        let imageData: Data
        let trustCacheData: Data
        let manifestData: Data
    }

    private func ensureCachedPersonalizedDDI(onProgress: @escaping @Sendable (String) -> Void) async throws -> DDIAssetBundle {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let cacheDir = appSupport.appendingPathComponent("LeviorDDI/Xcode_iOS_DDI_Personalized", isDirectory: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let manifestURL = cacheDir.appendingPathComponent("BuildManifest.plist")
        let trustCacheURL = cacheDir.appendingPathComponent("Image.dmg.trustcache")
        let imageURL = cacheDir.appendingPathComponent("Image.dmg")

        let files: [(name: String, dest: URL, minBytes: Int)] = [
            ("BuildManifest.plist", manifestURL, 100_000),
            ("Image.dmg.trustcache", trustCacheURL, 500),
            ("Image.dmg", imageURL, 5_000_000)
        ]

        let mirrorBases = [
            "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/",
            "https://cdn.jsdelivr.net/gh/doronz88/DeveloperDiskImage@main/PersonalizedImages/Xcode_iOS_DDI_Personalized/",
            "https://gh-proxy.com/https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/"
        ]

        for item in files {
            if let existing = try? Data(contentsOf: item.dest), existing.count >= item.minBytes {
                continue
            }
            onProgress("正在下载 \(item.name)...")
            var downloaded: Data?
            var lastErr: Error?
            for base in mirrorBases {
                guard let url = URL(string: base + item.name) else { continue }
                var req = URLRequest(url: url, timeoutInterval: 60)
                req.setValue("Levior-iOS/0.2", forHTTPHeaderField: "User-Agent")
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count >= item.minBytes {
                        downloaded = data
                        break
                    }
                } catch {
                    lastErr = error
                }
            }
            guard let finalData = downloaded else {
                throw lastErr ?? LocationInjectorError.tunnelNotReady("无法下载 \(item.name)")
            }
            try finalData.write(to: item.dest, options: .atomic)
        }

        return DDIAssetBundle(
            imageData: try Data(contentsOf: imageURL),
            trustCacheData: try Data(contentsOf: trustCacheURL),
            manifestData: try Data(contentsOf: manifestURL)
        )
    }

    #if canImport(IDevice)
    private func createTemporaryProvider(host: String, pairingPath: String, label: String) throws -> OpaquePointer {
        var pairingPtr: OpaquePointer?
        if let err = consumeError(
            pairingPath.withCString { idevice_pairing_file_read($0, &pairingPtr) },
            stage: "读取配对文件"
        ) {
            throw err
        }
        guard let validPairing = pairingPtr else {
            throw LocationInjectorError.tunnelNotReady("配对文件解析失败")
        }

        var sockAddr = try Self.makeSockAddrIn(host: host, port: 62078)
        var providerPtr: OpaquePointer?
        let providerErr = withUnsafePointer(to: &sockAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                label.withCString { idevice_tcp_provider_new(saPtr, validPairing, $0, &providerPtr) }
            }
        }
        if let err = consumeError(providerErr, stage: "初始化隧道提供器") {
            idevice_pairing_file_free(validPairing)
            throw err
        }
        guard let validProvider = providerPtr else {
            throw LocationInjectorError.tunnelNotReady("无法创建 idevice TCP Provider")
        }
        return validProvider
    }

    private func probeDeviceInfoOnce(host: String, pairingPath: String) throws -> DeviceProbeInfo {
        let provider = try createTemporaryProvider(host: host, pairingPath: pairingPath, label: "LeviorProbe")
        defer { idevice_provider_free(provider) }

        var ldPtr: OpaquePointer?
        if let err = consumeError(lockdownd_connect(provider, &ldPtr), stage: "连接系统 lockdownd") {
            throw err
        }
        guard let ld = ldPtr else {
            throw LocationInjectorError.tunnelNotReady("无法连接 lockdownd")
        }
        defer { lockdownd_client_free(ld) }

        var pfPtr: OpaquePointer?
        if let err = consumeError(idevice_provider_get_pairing_file(provider, &pfPtr), stage: "提取配对证书") {
            throw err
        }
        guard let pf = pfPtr else {
            throw LocationInjectorError.tunnelNotReady("无法获取配对文件句柄")
        }
        defer { idevice_pairing_file_free(pf) }

        if let err = consumeError(lockdownd_start_session(ld, pf), stage: "Lockdown TLS 握手") {
            throw err
        }

        let deviceName = readLockdownString(client: ld, key: "DeviceName") ?? "iPhone"
        let productVersion = readLockdownString(client: ld, key: "ProductVersion") ?? ""
        let ecid = readLockdownUInt(client: ld, key: "UniqueChipID") ?? 0

        var devMode: Bool? = nil
        var imageCount: Int? = nil

        var mounterPtr: OpaquePointer?
        if let mErr = image_mounter_connect(provider, &mounterPtr) {
            idevice_error_free(mErr)
        } else if let mounter = mounterPtr {
            defer { image_mounter_free(mounter) }

            var status: Int32 = -1
            if let qErr = image_mounter_query_developer_mode_status(mounter, &status) {
                idevice_error_free(qErr)
            } else {
                devMode = (status == 1)
            }

            var devicesPtr: UnsafeMutablePointer<plist_t?>?
            var devicesLen: Int = 0
            if let cErr = image_mounter_copy_devices(mounter, &devicesPtr, &devicesLen) {
                idevice_error_free(cErr)
            } else {
                imageCount = devicesLen
                if let devicesPtr {
                    idevice_plist_array_free(devicesPtr, UInt(devicesLen))
                }
            }
        }

        return DeviceProbeInfo(
            deviceName: deviceName,
            productVersion: productVersion,
            ecid: ecid,
            developerModeEnabled: devMode,
            mountedImageCount: imageCount
        )
    }

    private func mountPersonalizedDDILocked(host: String, pairingPath: String, bundle: DDIAssetBundle) throws {
        try Self.probeLockdownPort(host: host, port: 62078, timeoutSeconds: 1.8)
        let probe = try probeDeviceInfoOnce(host: host, pairingPath: pairingPath)
        guard probe.ecid != 0 else {
            throw LocationInjectorError.tunnelNotReady("未能读取设备 UniqueChipID (ECID)")
        }

        let provider = try createTemporaryProvider(host: host, pairingPath: pairingPath, label: "LeviorMounter")
        defer { idevice_provider_free(provider) }

        var mounterPtr: OpaquePointer?
        if let err = consumeError(image_mounter_connect(provider, &mounterPtr), stage: "连接镜像挂载服务") {
            throw err
        }
        guard let mounter = mounterPtr else {
            throw LocationInjectorError.tunnelNotReady("无法创建 ImageMounter 句柄")
        }
        defer { image_mounter_free(mounter) }

        let mountErr: UnsafeMutablePointer<IdeviceFfiError>? = bundle.imageData.withUnsafeBytes { imgBuf in
            bundle.trustCacheData.withUnsafeBytes { tcBuf in
                bundle.manifestData.withUnsafeBytes { mfBuf in
                    let imgPtr = imgBuf.bindMemory(to: UInt8.self).baseAddress
                    let tcPtr = tcBuf.bindMemory(to: UInt8.self).baseAddress
                    let mfPtr = mfBuf.bindMemory(to: UInt8.self).baseAddress
                    return image_mounter_mount_personalized(
                        mounter,
                        provider,
                        imgPtr,
                        bundle.imageData.count,
                        tcPtr,
                        bundle.trustCacheData.count,
                        mfPtr,
                        bundle.manifestData.count,
                        nil,
                        probe.ecid
                    )
                }
            }
        }
        if let err = consumeError(mountErr, stage: "挂载个性化开发者镜像") {
            throw err
        }
    }

    private func readLockdownString(client: OpaquePointer, key: String) -> String? {
        var outPlist: plist_t?
        let err = key.withCString { cKey in
            lockdownd_get_value(client, cKey, nil, &outPlist)
        }
        if let err {
            idevice_error_free(err)
            return nil
        }
        guard let node = outPlist else { return nil }
        defer { plist_free(node) }

        var len: UInt64 = 0
        guard let ptr = plist_get_string_ptr(node, &len) else { return nil }
        return String(cString: ptr)
    }

    private func readLockdownUInt(client: OpaquePointer, key: String) -> UInt64? {
        var outPlist: plist_t?
        let err = key.withCString { cKey in
            lockdownd_get_value(client, cKey, nil, &outPlist)
        }
        if let err {
            idevice_error_free(err)
            return nil
        }
        guard let node = outPlist else { return nil }
        defer { plist_free(node) }

        var val: UInt64 = 0
        plist_get_uint_val(node, &val)
        return val
    }
    #endif

    // MARK: - Core FFI Lifecycle (Serial Queue Only)

    private var isConnectedLocked: Bool {
        #if canImport(IDevice)
        return dvtLocationHandle != nil || legacyLocationHandle != nil
        #else
        return false
        #endif
    }

    private func ensureConnectedLocked(host: String, pairingPath: String) throws {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "10.7.0.1" : host.trimmingCharacters(in: .whitespacesAndNewlines)

        #if canImport(IDevice)
        if isConnectedLocked && activeHost == cleanHost && activePairingPath == pairingPath {
            return
        }
        teardownLocked(clearRemoteLocation: false)

        guard FileManager.default.fileExists(atPath: pairingPath) else {
            throw LocationInjectorError.tunnelNotReady("尚未导入配对文件（.mobiledevicepairing / .plist）")
        }

        // 1. Fast non-blocking TCP reachability pre-check (fails in <= 1.8s if LocalDevVPN / StosVPN is off)
        try Self.probeLockdownPort(host: cleanHost, port: 62078, timeoutSeconds: 1.8)

        // 2. Build provider
        let validProvider = try createTemporaryProvider(host: cleanHost, pairingPath: pairingPath, label: "Levior")
        self.providerHandle = validProvider
        self.activeHost = cleanHost
        self.activePairingPath = pairingPath

        // 3. Modern iOS 17.4 ~ 26.x path: CoreDeviceProxy -> Software TCP Adapter -> RSD -> DVT RemoteServer -> LocationSimulation
        var proxyPtr: OpaquePointer?
        let proxyErr = core_device_proxy_connect(validProvider, &proxyPtr)
        if proxyErr == nil, let validProxy = proxyPtr {
            var rsdPort: UInt16 = 0
            if let err = consumeError(core_device_proxy_get_server_rsd_port(validProxy, &rsdPort), stage: "读取 RSD 端口") {
                core_device_proxy_free(validProxy)
                throw err
            }

            var adapterPtr: OpaquePointer?
            if let err = consumeError(core_device_proxy_create_tcp_adapter(validProxy, &adapterPtr), stage: "创建软件隧道适配器") {
                core_device_proxy_free(validProxy)
                throw err
            }
            guard let validAdapter = adapterPtr else {
                throw LocationInjectorError.tunnelNotReady("软件隧道适配器创建失败")
            }
            // validProxy was consumed by core_device_proxy_create_tcp_adapter
            self.adapterHandle = validAdapter

            var rsdStreamPtr: OpaquePointer?
            if let err = consumeError(adapter_connect(validAdapter, rsdPort, &rsdStreamPtr), stage: "连接 RSD 端口 \(rsdPort)") {
                throw err
            }
            guard let validRsdStream = rsdStreamPtr else {
                throw LocationInjectorError.tunnelNotReady("无法连接 RSD 通道")
            }

            var handshakePtr: OpaquePointer?
            if let err = consumeError(rsd_handshake_new(validRsdStream, &handshakePtr), stage: "RSD 握手") {
                throw err
            }
            guard let validHandshake = handshakePtr else {
                throw LocationInjectorError.tunnelNotReady("RSD 握手返回空句柄")
            }
            self.handshakeHandle = validHandshake

            var remotePtr: OpaquePointer?
            if let err = consumeError(remote_server_connect_rsd(validAdapter, validHandshake, &remotePtr), stage: "连接 DVT RemoteServer") {
                throw err
            }
            guard let validRemote = remotePtr else {
                throw LocationInjectorError.tunnelNotReady("无法连接 DVT 服务（请确认已开启开发者模式且已挂载 DeveloperDiskImage）")
            }
            self.remoteServerHandle = validRemote

            var locSimPtr: OpaquePointer?
            if let err = consumeError(location_simulation_new(validRemote, &locSimPtr), stage: "打开 DVT 定位模拟通道") {
                throw err
            }
            guard let validLocSim = locSimPtr else {
                throw LocationInjectorError.tunnelNotReady("DVT LocationSimulation 通道创建失败")
            }
            self.dvtLocationHandle = validLocSim
            self.activeProtocolLabel = "CoreDeviceProxy + DVT"
            startHeartbeatLoop(host: cleanHost, pairingPath: pairingPath)
            return
        }

        // Capture CoreDeviceProxy error for fallback diagnostics
        let proxyErrorObj = consumeError(proxyErr, stage: "CoreDeviceProxy 握手")

        // 4. Fallback for legacy iOS <= 16: lockdown_location_simulation_connect
        var legacyPtr: OpaquePointer?
        let legacyErr = lockdown_location_simulation_connect(validProvider, &legacyPtr)
        if legacyErr == nil, let validLegacy = legacyPtr {
            self.legacyLocationHandle = validLegacy
            self.activeProtocolLabel = "Lockdown SimulateLocation"
            startHeartbeatLoop(host: cleanHost, pairingPath: pairingPath)
            return
        }

        let legacyErrorObj = consumeError(legacyErr, stage: "Lockdown 定位服务")
        throw proxyErrorObj ?? legacyErrorObj ?? LocationInjectorError.tunnelNotReady("无法建立免越狱定位隧道")
        #else
        throw LocationInjectorError.tunnelNotReady("当前构建未链接 IDevice.xcframework，请使用 GitHub Actions 编译的官方 IPA")
        #endif
    }

    private func setLocationLocked(lat: Double, lon: Double) throws {
        #if canImport(IDevice)
        if let dvt = dvtLocationHandle {
            if let err = consumeError(location_simulation_set(dvt, lat, lon), stage: "注入 DVT 定位") {
                throw err
            }
            return
        }
        if let legacy = legacyLocationHandle {
            let latStr = String(format: "%.7f", lat)
            let lonStr = String(format: "%.7f", lon)
            let rawErr = latStr.withCString { cLat in
                lonStr.withCString { cLon in
                    lockdown_location_simulation_set(legacy, cLat, cLon)
                }
            }
            if let err = consumeError(rawErr, stage: "注入 Lockdown 定位") {
                throw err
            }
            return
        }
        throw LocationInjectorError.tunnelNotReady("免越狱隧道尚未建立")
        #else
        throw LocationInjectorError.tunnelNotReady("未链接 IDevice.xcframework")
        #endif
    }

    /// Strict reverse-borrow teardown: LocationSimulation -> RemoteServer -> RsdHandshake -> Adapter -> Provider.
    private func teardownLocked(clearRemoteLocation: Bool) {
        heartbeatRunning = false
        activeProtocolLabel = ""

        #if canImport(IDevice)
        if let dvt = dvtLocationHandle {
            if clearRemoteLocation {
                if let err = location_simulation_clear(dvt) {
                    idevice_error_free(err)
                }
            }
            location_simulation_free(dvt)
            dvtLocationHandle = nil
        }

        if let remote = remoteServerHandle {
            remote_server_free(remote)
            remoteServerHandle = nil
        }

        if let handshake = handshakeHandle {
            rsd_handshake_free(handshake)
            handshakeHandle = nil
        }

        if let adapter = adapterHandle {
            adapter_free(adapter)
            adapterHandle = nil
        }

        if let legacy = legacyLocationHandle {
            if clearRemoteLocation {
                if let err = lockdown_location_simulation_clear(legacy) {
                    idevice_error_free(err)
                }
            }
            lockdown_location_simulation_free(legacy)
            legacyLocationHandle = nil
        }

        if let provider = providerHandle {
            idevice_provider_free(provider)
            providerHandle = nil
        }
        #endif
    }

    // MARK: - Background Lockdownd Heartbeat Keep-Alive

    private func startHeartbeatLoop(host: String, pairingPath: String) {
        #if canImport(IDevice)
        heartbeatRunning = true
        heartbeatQueue.async { [weak self] in
            guard let validHbProvider = try? self?.createTemporaryProvider(host: host, pairingPath: pairingPath, label: "LeviorHB") else {
                return
            }
            defer { idevice_provider_free(validHbProvider) }

            var hbClient: OpaquePointer?
            if let err = heartbeat_connect(validHbProvider, &hbClient) {
                idevice_error_free(err)
                return
            }
            guard let validHb = hbClient else { return }
            defer { heartbeat_client_free(validHb) }

            var interval: UInt64 = 15
            while self?.heartbeatRunning == true {
                var nextInterval: UInt64 = 15
                if let err = heartbeat_get_marco(validHb, interval, &nextInterval) {
                    idevice_error_free(err)
                    break
                }
                if self?.heartbeatRunning != true { break }
                if let err = heartbeat_send_polo(validHb) {
                    idevice_error_free(err)
                    break
                }
                interval = max(5, min(30, nextInterval))
            }
        }
        #endif
    }

    // MARK: - Version Parsing, POSIX TCP Probe & Error Translation

    private static func parseVersion(_ version: String) -> (Int, Int) {
        let comps = version.split(separator: ".").compactMap { Int($0) }
        guard !comps.isEmpty else { return (0, 0) }
        return (comps[0], comps.count > 1 ? comps[1] : 0)
    }

    private static func isIOS170To173(_ version: String) -> Bool {
        let (maj, min) = parseVersion(version)
        return maj == 17 && min < 4
    }

    private static func isIOS174OrLater(_ version: String) -> Bool {
        let (maj, min) = parseVersion(version)
        return maj > 17 || (maj == 17 && min >= 4)
    }

    private static func makeSockAddrIn(host: String, port: UInt16) throws -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        let ok = host.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
        guard ok == 1 else {
            throw LocationInjectorError.tunnelNotReady("隧道 IP 格式无效：\(host)（LocalDevVPN / StosVPN 默认为 10.7.0.1）")
        }
        return addr
    }

    private static func probeLockdownPort(host: String, port: UInt16, timeoutSeconds: Double) throws {
        var addr = try makeSockAddrIn(host: host, port: port)
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw LocationInjectorError.tunnelNotReady("无法创建本地 TCP Socket")
        }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if res == 0 { return }
        if errno != EINPROGRESS {
            throw LocationInjectorError.tunnelNotReady("未检测到本机 VPN 隧道（\(host):\(port) 不可达），请先开启 LocalDevVPN 或 StosVPN")
        }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pollRes = Darwin.poll(&pfd, 1, Int32(timeoutSeconds * 1000))
        if pollRes <= 0 {
            throw LocationInjectorError.tunnelNotReady("连接 \(host):\(port) 超时，请确认已开启 LocalDevVPN / StosVPN 并允许本地网络权限")
        }

        var soError: Int32 = 0
        var soLen = socklen_t(MemoryLayout<Int32>.size)
        Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soLen)
        if soError != 0 {
            throw LocationInjectorError.tunnelNotReady("无法连接 \(host):\(port)（错误 \(soError)），请确认 LocalDevVPN / StosVPN 已处于已连接状态")
        }
    }

    #if canImport(IDevice)
    private func consumeError(_ errPtr: UnsafeMutablePointer<IdeviceFfiError>?, stage: String) -> Error? {
        guard let errPtr else { return nil }
        defer { idevice_error_free(errPtr) }
        let code = errPtr.pointee.code
        let sub = errPtr.pointee.sub_code
        let rawMsg = errPtr.pointee.message.map { String(cString: $0) } ?? "unknown error"
        return Self.translateError(stage: stage, code: code, subCode: sub, rawMessage: rawMsg)
    }
    #endif

    private static func translateError(stage: String, code: Int32, subCode: Int32, rawMessage: String) -> Error {
        let lower = rawMessage.lowercased()
        if lower.contains("early eof") || lower.contains("unexpectedeof") || lower.contains("broken pipe") || lower.contains("connection reset") {
            return LocationInjectorError.tunnelNotReady("\(stage)被系统断开：本机未开启「通过 Wi-Fi 同步」网络锁服务（\(rawMessage)）")
        }
        if lower.contains("invalidhostid") || lower.contains("pairing") || lower.contains("tls") || lower.contains("ssl") {
            return LocationInjectorError.tunnelNotReady("\(stage)失败：配对文件不匹配或已失效，请重新连接电脑生成配对文件（\(rawMessage)）")
        }
        if lower.contains("service") || lower.contains("developer") || lower.contains("mount") || lower.contains("dvt") || lower.contains("not found") {
            return LocationInjectorError.tunnelNotReady("\(stage)失败：未检测到开发者调试服务，请确认已开启「开发者模式」并挂载 DeveloperDiskImage（\(rawMessage)）")
        }
        if lower.contains("connection refused") || lower.contains("timed out") || lower.contains("unreachable") {
            return LocationInjectorError.tunnelNotReady("\(stage)失败：本机隧道不可达，请确认 LocalDevVPN / StosVPN 已开启（\(rawMessage)）")
        }
        return LocationInjectorError.tunnelNotReady("\(stage)失败 [\(code)/\(subCode)]：\(rawMessage)")
    }

    private static func diagnosticHint(for errorMessage: String, host: String) -> String {
        if errorMessage.contains("Wi-Fi 同步") || errorMessage.lowercased().contains("early eof") || errorMessage.lowercased().contains("broken pipe") {
            return "请用数据线连一次电脑，在 iTunes / 访达中勾选「通过 Wi-Fi 与此 iPhone 同步」（开启 EnableWifiConnections），或使用电脑端 idevice_pair 启用 Wi-Fi 同步后即可拔线使用。"
        }
        if errorMessage.contains("尚未导入配对文件") {
            return "请先点击上方「导入文件」，导入电脑端 idevice_pair / SideStore 生成的 .mobiledevicepairing 文件。"
        }
        if errorMessage.contains("VPN") || errorMessage.contains("超时") || errorMessage.contains("不可达") {
            return "请先在 App Store 安装并开启 LocalDevVPN（或 StosVPN），确保 VPN 图标出现在状态栏且目标地址为 \(host)。"
        }
        if errorMessage.contains("配对文件不匹配") {
            return "请在电脑端重新信任本机并导出新的配对文件（每台设备专属，重置或换机后需重新导出）。"
        }
        if errorMessage.contains("开发者") || errorMessage.contains("DeveloperDiskImage") {
            return "请在系统「设置 → 隐私与安全性 → 开发者模式」打开开关重启；若仍提示未挂载 DDI，请点击下方「一键挂载开发者镜像 (DDI)」。"
        }
        return "请确认：① 已开启一次电脑 Wi-Fi 同步；② 配对文件属于本机；③ LocalDevVPN / StosVPN 已连接；④ 系统已开启开发者模式。"
    }
}
