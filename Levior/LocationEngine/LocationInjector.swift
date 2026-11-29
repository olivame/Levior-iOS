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
    func push(_ sample: SimulatedLocationSample) throws
    func stop()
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
            return "未检测到 locationd.simulation 权限（请使用 TrollStore / 巨魔安装）"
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

// MARK: - Mode B: Lockdown / LocalDevVPN Tunnel Injector (iOS 17.4 ~ 26.x Non-Jailbreak, Step 2)

final class IdeviceTunnelInjector: LocationInjector {
    let mode: InjectionBackendMode = .ideviceTunnel

    var hasPairingFile: Bool {
        LeviorStore.shared.pairingFileURL != nil
    }

    var isAvailable: Bool {
        false
    }

    var statusSummary: String {
        if hasPairingFile {
            return "已导入配对文件 · 待第二步接入 idevice 本地隧道握手"
        }
        return "需导入配对文件并开启 LocalDevVPN（第二步接入 idevice 引擎）"
    }

    func start(initialSample: SimulatedLocationSample) throws {
        throw LocationInjectorError.tunnelNotReady(
            "免越狱隧道模式（jkcoxson/idevice + LocalDevVPN）将在第二步接入；当前越狱 / 巨魔设备请切回「模式 A 直通」"
        )
    }

    func push(_ sample: SimulatedLocationSample) throws {
        throw LocationInjectorError.tunnelNotReady("免越狱隧道尚未启动")
    }

    func stop() {}
}
