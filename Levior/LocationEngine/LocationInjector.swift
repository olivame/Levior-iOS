import Foundation
import CoreLocation

enum LocationInjectorError: LocalizedError {
    case bridgeFailure(String)
    case tunnelNotReady(String)

    var errorDescription: String? {
        switch self {
        case let .bridgeFailure(msg): return msg
        case let .tunnelNotReady(msg): return msg
        }
    }
}

/// Unified location injection protocol decoupling UI/Route/Joystick simulation from underlying iOS transport.
protocol LocationInjector: AnyObject {
    var mode: InjectionBackendMode { get }
    var isAvailable: Bool { get }
    var statusSummary: String { get }
    func start(initialSample: SimulatedLocationSample) throws
    func startAsync(initialSample: SimulatedLocationSample) async throws
    func push(_ sample: SimulatedLocationSample) throws
    func stop()
}

extension LocationInjector {
    func startAsync(initialSample: SimulatedLocationSample) async throws {
        try start(initialSample: initialSample)
    }
}

// MARK: - Mode A: Direct CLSimulationManager (TrollStore / Jailbreak <= iOS 17.3.1)

final class DirectCLSimulationInjector: LocationInjector {
    let mode: InjectionBackendMode = .directCLSimulation
    private let bridge = CLSimulationBridge.shared

    var isAvailable: Bool {
        bridge.isRuntimeClassPresent && bridge.hasSimulationEntitlement
    }

    var statusSummary: String {
        if !bridge.isRuntimeClassPresent {
            return "当前固件未检测到 CLSimulationManager"
        }
        if !bridge.hasSimulationEntitlement {
            return "当前为标准免越狱沙盒环境，未持有私有定位权限（请使用模式 B 免越狱隧道）"
        }
        return "CLSimulationManager 直通已就绪（无需 VPN 与配对文件）"
    }

    func start(initialSample: SimulatedLocationSample) throws {
        try push(initialSample)
    }

    func push(_ sample: SimulatedLocationSample) throws {
        let wgs = sample.point.toWgs84()
        let clLoc = CLLocation(
            coordinate: wgs.clCoordinate,
            altitude: sample.altitudeMeters,
            horizontalAccuracy: max(1.0, sample.horizontalAccuracy),
            verticalAccuracy: 3.0,
            course: sample.courseDegrees >= 0 ? sample.courseDegrees : -1.0,
            speed: max(0.0, sample.speedMps),
            timestamp: sample.timestamp
        )
        do {
            try bridge.pushSimulatedLocation(clLoc)
        } catch {
            throw LocationInjectorError.bridgeFailure(error.localizedDescription)
        }
    }

    func stop() {
        bridge.stopSimulation()
    }
}

// MARK: - Mode B: jkcoxson/idevice LocalDevVPN / StosVPN Tunnel Injector (iOS 17.4 ~ 26.x Non-Jailbreak)

final class IdeviceTunnelInjector: LocationInjector {
    let mode: InjectionBackendMode = .ideviceTunnel
    private let bridge = IdeviceTunnelBridge.shared

    var tunnelHost: String = "10.7.0.1"

    var hasValidPairingFile: Bool {
        LeviorStore.shared.inspectPairingFile()?.isValid == true
    }

    var isAvailable: Bool {
        bridge.isLibraryLinked && hasValidPairingFile
    }

    var statusSummary: String {
        if !bridge.isLibraryLinked {
            return "未链接 IDevice.xcframework"
        }
        if bridge.isSessionOpen {
            let proto = bridge.activeProtocolLabel.isEmpty ? "CoreDeviceProxy + DVT" : bridge.activeProtocolLabel
            return "本地隧道已连接（\(proto) · \(tunnelHost)）"
        }
        if let info = LeviorStore.shared.inspectPairingFile() {
            if info.isValid {
                let udidPart = info.shortUdid.isEmpty ? "" : " · \(info.shortUdid)"
                return "配对文件已就绪\(udidPart)（开启 LocalDevVPN 后即可模拟）"
            }
            return "配对文件缺少字段：\(info.missingKeys.joined(separator: ", "))"
        }
        return "需导入配对文件并开启 LocalDevVPN / StosVPN（支持 iOS 17.4 ~ 26.x 免越狱）"
    }

    func start(initialSample: SimulatedLocationSample) throws {
        throw LocationInjectorError.tunnelNotReady("请通过异步隧道握手启动模式 B")
    }

    func startAsync(initialSample: SimulatedLocationSample) async throws {
        guard let pairingURL = LeviorStore.shared.pairingFileURL else {
            throw LocationInjectorError.tunnelNotReady("请先在「设置 → 定位注入引擎」导入配对文件（.mobiledevicepairing）")
        }
        let wgs = initialSample.point.toWgs84()
        try await bridge.start(
            host: tunnelHost,
            pairingPath: pairingURL.path,
            initialLat: wgs.latitude,
            initialLon: wgs.longitude
        )
    }

    func push(_ sample: SimulatedLocationSample) throws {
        guard let pairingURL = LeviorStore.shared.pairingFileURL else { return }
        let wgs = sample.point.toWgs84()
        bridge.push(
            host: tunnelHost,
            pairingPath: pairingURL.path,
            lat: wgs.latitude,
            lon: wgs.longitude
        )
    }

    func stop() {
        bridge.stop()
    }

    func testConnection() async -> TunnelDiagnosticResult {
        guard let pairingURL = LeviorStore.shared.pairingFileURL else {
            return TunnelDiagnosticResult(
                connected: false,
                message: "尚未导入配对文件（.mobiledevicepairing / .plist）",
                hint: "请先在步骤 1 点击「导入文件」，导入电脑端 idevice_pair / SideStore 导出的配对文件。"
            )
        }
        return await bridge.testConnection(host: tunnelHost, pairingPath: pairingURL.path)
    }

    func mountPersonalizedDDI(onProgress: @escaping @Sendable (String) -> Void) async -> TunnelDiagnosticResult {
        guard let pairingURL = LeviorStore.shared.pairingFileURL else {
            return TunnelDiagnosticResult(
                connected: false,
                message: "尚未导入配对文件（.mobiledevicepairing / .plist）",
                hint: "请先在步骤 1 点击「导入文件」。"
            )
        }
        return await bridge.mountPersonalizedDDI(
            host: tunnelHost,
            pairingPath: pairingURL.path,
            onProgress: onProgress
        )
    }
}
