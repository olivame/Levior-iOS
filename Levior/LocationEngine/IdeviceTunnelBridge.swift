import Foundation
import Darwin
#if canImport(IDevice)
import IDevice
#endif

struct TunnelDiagnosticResult: Equatable {
    let connected: Bool
    let protocolLabel: String
    let latencyMs: Int
    let message: String
    let hint: String
}

/// Thread-safe Mode B location simulation engine powered by `jkcoxson/idevice` (`IDevice.xcframework`).
/// Connects over LocalDevVPN / StosVPN (`10.7.0.1:62078`) using an imported `.mobiledevicepairing` file,
/// opens `CoreDeviceProxy -> RSD -> RemoteServer -> DVT LocationSimulation` (iOS 17.0 ~ 26.x)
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
                // One automatic reconnect attempt if iOS paused the loopback tunnel while backgrounded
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

    /// One-tap end-to-end diagnostic verifying TCP reachability -> Pairing TLS -> CoreDeviceProxy/RSD -> DVT LocationSimulation.
    func testConnection(host: String, pairingPath: String) async -> TunnelDiagnosticResult {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                let startTime = Date()
                let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "10.7.0.1" : host.trimmingCharacters(in: .whitespacesAndNewlines)
                let wasAlreadyConnected = isConnectedLocked

                do {
                    try ensureConnectedLocked(host: cleanHost, pairingPath: pairingPath)
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    let proto = activeProtocolLabel.isEmpty ? "CoreDeviceProxy + DVT" : activeProtocolLabel
                    // If we opened purely for diagnostics, leave tunnel warm for immediate start!
                    _ = wasAlreadyConnected
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: true,
                        protocolLabel: proto,
                        latencyMs: ms,
                        message: "免越狱本地隧道已打通（\(proto) · \(ms) ms）",
                        hint: "现在可以直接返回主地图点击「开始模拟」注入定位。"
                    ))
                } catch {
                    let ms = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
                    teardownLocked(clearRemoteLocation: false)
                    let desc = error.localizedDescription
                    cont.resume(returning: TunnelDiagnosticResult(
                        connected: false,
                        protocolLabel: "",
                        latencyMs: ms,
                        message: desc,
                        hint: Self.diagnosticHint(for: desc, host: cleanHost)
                    ))
                }
            }
        }
    }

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

        // 1. Fast non-blocking TCP reachability pre-check (fails in <= 1.5s if LocalDevVPN / StosVPN is off)
        try Self.probeLockdownPort(host: cleanHost, port: 62078, timeoutSeconds: 1.8)

        // 2. Load pairing file via idevice FFI
        var pairingPtr: OpaquePointer?
        if let err = consumeError(
            pairingPath.withCString { idevice_pairing_file_read($0, &pairingPtr) },
            stage: "读取配对文件"
        ) {
            throw err
        }
        guard let validPairing = pairingPtr else {
            throw LocationInjectorError.tunnelNotReady("配对文件解析失败，请重新用电脑端 idevice_pair / SideStore 生成")
        }

        // 3. Build sockaddr_in for LocalDevVPN / StosVPN host (default 10.7.0.1:62078)
        var sockAddr = try Self.makeSockAddrIn(host: cleanHost, port: 62078)

        var providerPtr: OpaquePointer?
        let providerErr = withUnsafePointer(to: &sockAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                "Levior".withCString { labelPtr in
                    idevice_tcp_provider_new(saPtr, validPairing, labelPtr, &providerPtr)
                }
            }
        }
        if let err = consumeError(providerErr, stage: "初始化隧道提供器") {
            idevice_pairing_file_free(validPairing)
            throw err
        }
        guard let validProvider = providerPtr else {
            throw LocationInjectorError.tunnelNotReady("无法创建 idevice TCP Provider")
        }
        // validPairing is now owned by validProvider; never free validPairing directly.
        self.providerHandle = validProvider
        self.activeHost = cleanHost
        self.activePairingPath = pairingPath

        // 4. Try modern iOS 17.0 ~ 26.x path: CoreDeviceProxy -> Software TCP Adapter -> RSD -> DVT RemoteServer -> LocationSimulation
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

        // 5. Fallback for legacy iOS <= 16: lockdown_location_simulation_connect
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
            var pairingPtr: OpaquePointer?
            if let err = pairingPath.withCString({ idevice_pairing_file_read($0, &pairingPtr) }) {
                idevice_error_free(err)
                return
            }
            guard let validPairing = pairingPtr,
                  var sockAddr = try? Self.makeSockAddrIn(host: host, port: 62078) else {
                if let p = pairingPtr { idevice_pairing_file_free(p) }
                return
            }
            var hbProvider: OpaquePointer?
            let pErr = withUnsafePointer(to: &sockAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    "LeviorHB".withCString { idevice_tcp_provider_new(saPtr, validPairing, $0, &hbProvider) }
                }
            }
            if let pErr {
                idevice_error_free(pErr)
                idevice_pairing_file_free(validPairing)
                return
            }
            guard let validHbProvider = hbProvider else { return }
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

    // MARK: - POSIX TCP Probe & Error Translation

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
        if errorMessage.contains("尚未导入配对文件") {
            return "请先点击上方「导入配对文件」，导入电脑端 idevice_pair / SideStore 生成的 .mobiledevicepairing 文件。"
        }
        if errorMessage.contains("VPN") || errorMessage.contains("超时") || errorMessage.contains("不可达") {
            return "请先在 App Store 安装并开启 LocalDevVPN（或 StosVPN），确保 VPN 图标出现在状态栏且目标地址为 \(host)。"
        }
        if errorMessage.contains("配对文件不匹配") {
            return "请在电脑端重新信任本机并导出新的配对文件（每台设备专属，重置或换机后需重新导出）。"
        }
        if errorMessage.contains("开发者") || errorMessage.contains("DeveloperDiskImage") {
            return "请在系统「设置 → 隐私与安全性 → 开发者模式」打开开关重启；若仍提示未挂载 DDI，请先用电脑或 SideStore/StikDebug 挂载一次开发者镜像。"
        }
        return "请确认：① 配对文件属于本机；② LocalDevVPN / StosVPN 已连接；③ 系统已开启开发者模式。"
    }
}
