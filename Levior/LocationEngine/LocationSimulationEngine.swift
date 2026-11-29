import Foundation
import Combine

@MainActor
final class LocationSimulationEngine: ObservableObject {
    static let shared = LocationSimulationEngine()

    @Published private(set) var sessionState: MockSessionState = .idle
    @Published private(set) var routePlayback: RoutePlaybackState?
    @Published private(set) var isConnectingTunnel: Bool = false
    @Published var joystickVisible: Bool = false
    @Published var joystickMotionMode: MotionMode = .walk

    private let directInjector = DirectCLSimulationInjector()
    private let tunnelInjector = IdeviceTunnelInjector()
    private var activeInjector: LocationInjector?

    private var config: MockConfig = LeviorStore.shared.loadConfig()
    private var joystickVector: JoystickVector = .zero
    private var tickTask: Task<Void, Never>?
    private var lastTickDate: Date = Date()
    private var lastStationaryDriftDate: Date = .distantPast

    var currentBackendStatusSummary: String {
        tunnelInjector.tunnelHost = config.tunnelHost
        return injector(for: config.backendMode).statusSummary
    }

    var isDirectModeEntitlementReady: Bool {
        directInjector.isAvailable
    }

    var isActiveBackendReady: Bool {
        tunnelInjector.tunnelHost = config.tunnelHost
        return injector(for: config.backendMode).isAvailable
    }

    func updateConfig(_ newConfig: MockConfig) {
        self.config = newConfig
        tunnelInjector.tunnelHost = newConfig.tunnelHost
        if sessionState.runningSnapshot != nil {
            if newConfig.silentKeepAliveEnabled {
                BackgroundKeepAliveManager.shared.startIfNeeded()
            } else {
                BackgroundKeepAliveManager.shared.stop()
            }
        }
    }

    func testTunnelConnection() async -> TunnelDiagnosticResult {
        tunnelInjector.tunnelHost = config.tunnelHost
        return await tunnelInjector.testConnection()
    }

    func mountPersonalizedDDI(onProgress: @escaping @Sendable (String) -> Void) async -> TunnelDiagnosticResult {
        tunnelInjector.tunnelHost = config.tunnelHost
        return await tunnelInjector.mountPersonalizedDDI(onProgress: onProgress)
    }

    func setJoystickVector(_ vector: JoystickVector) {
        self.joystickVector = vector
    }

    private func injector(for mode: InjectionBackendMode) -> LocationInjector {
        switch mode {
        case .directCLSimulation: return directInjector
        case .ideviceTunnel: return tunnelInjector
        }
    }

    @discardableResult
    func startPointSimulation(anchor: GeoPoint, name: String) -> Result<Void, Error> {
        stopTickLoopOnly()
        routePlayback = nil

        let wgs = anchor.toWgs84()
        let chosen = injector(for: config.backendMode)
        let sample = SimulatedLocationSample(
            point: wgs,
            altitudeMeters: config.altitudeMeters,
            horizontalAccuracy: config.accuracyMeters,
            courseDegrees: -1,
            speedMps: 0,
            timestamp: Date()
        )
        do {
            try chosen.start(initialSample: sample)
            activeInjector = chosen
            if config.silentKeepAliveEnabled {
                BackgroundKeepAliveManager.shared.startIfNeeded()
            }
            sessionState = .running(
                .init(
                    anchorPoint: wgs,
                    currentPoint: wgs,
                    anchorName: name,
                    bearingDegrees: 0,
                    speedMps: 0,
                    altitudeMeters: config.altitudeMeters,
                    motionMode: joystickMotionMode,
                    isPaused: false,
                    startedAt: Date(),
                    backendMode: chosen.mode
                )
            )
            startTickLoop()
            return .success(())
        } catch {
            sessionState = .error(error.localizedDescription)
            return .failure(error)
        }
    }

    @discardableResult
    func startRouteSimulation(
        route: SimulatedRoute,
        mode: MotionMode,
        loopMode: RouteLoopMode,
        speedMultiplier: Double = 1.0
    ) -> Result<Void, Error> {
        guard route.isPlayable, let first = route.waypoints.first?.toWgs84() else {
            let err = LocationInjectorError.bridgeFailure("路线航点不足 2 个")
            return .failure(err)
        }
        stopTickLoopOnly()
        let firstSample = RouteInterpolator.sample(route: route, distanceMeters: 0, reversing: false)
        let startAlt = firstSample.elevationMeters ?? config.altitudeMeters
        let chosen = injector(for: config.backendMode)

        let initial = SimulatedLocationSample(
            point: first,
            altitudeMeters: startAlt,
            horizontalAccuracy: config.accuracyMeters,
            courseDegrees: firstSample.bearingDegrees,
            speedMps: config.speed(for: mode) * speedMultiplier,
            timestamp: Date()
        )
        do {
            try chosen.start(initialSample: initial)
            activeInjector = chosen
            joystickMotionMode = mode
            if config.silentKeepAliveEnabled {
                BackgroundKeepAliveManager.shared.startIfNeeded()
            }
            routePlayback = RoutePlaybackState(
                route: route,
                distanceTraveledMeters: 0,
                speedMultiplier: speedMultiplier,
                loopMode: loopMode,
                isReversing: false,
                isFinished: false
            )
            sessionState = .running(
                .init(
                    anchorPoint: first,
                    currentPoint: first,
                    anchorName: route.name,
                    bearingDegrees: firstSample.bearingDegrees,
                    speedMps: config.speed(for: mode) * speedMultiplier,
                    altitudeMeters: startAlt,
                    motionMode: mode,
                    isPaused: false,
                    startedAt: Date(),
                    backendMode: chosen.mode
                )
            )
            startTickLoop()
            return .success(())
        } catch {
            sessionState = .error(error.localizedDescription)
            return .failure(error)
        }
    }

    func startPointSimulationAsync(anchor: GeoPoint, name: String) async -> Result<Void, Error> {
        stopTickLoopOnly()
        routePlayback = nil

        let wgs = anchor.toWgs84()
        tunnelInjector.tunnelHost = config.tunnelHost
        let chosen = injector(for: config.backendMode)
        let sample = SimulatedLocationSample(
            point: wgs,
            altitudeMeters: config.altitudeMeters,
            horizontalAccuracy: config.accuracyMeters,
            courseDegrees: -1,
            speedMps: 0,
            timestamp: Date()
        )
        isConnectingTunnel = (chosen.mode == .ideviceTunnel)
        defer { isConnectingTunnel = false }
        do {
            try await chosen.startAsync(initialSample: sample)
            activeInjector = chosen
            if config.silentKeepAliveEnabled {
                BackgroundKeepAliveManager.shared.startIfNeeded()
            }
            sessionState = .running(
                .init(
                    anchorPoint: wgs,
                    currentPoint: wgs,
                    anchorName: name,
                    bearingDegrees: 0,
                    speedMps: 0,
                    altitudeMeters: config.altitudeMeters,
                    motionMode: joystickMotionMode,
                    isPaused: false,
                    startedAt: Date(),
                    backendMode: chosen.mode
                )
            )
            startTickLoop()
            return .success(())
        } catch {
            sessionState = .error(error.localizedDescription)
            return .failure(error)
        }
    }

    func startRouteSimulationAsync(
        route: SimulatedRoute,
        mode: MotionMode,
        loopMode: RouteLoopMode,
        speedMultiplier: Double = 1.0
    ) async -> Result<Void, Error> {
        guard route.isPlayable, let first = route.waypoints.first?.toWgs84() else {
            return .failure(LocationInjectorError.bridgeFailure("路线航点不足 2 个"))
        }
        stopTickLoopOnly()
        let firstSample = RouteInterpolator.sample(route: route, distanceMeters: 0, reversing: false)
        let startAlt = firstSample.elevationMeters ?? config.altitudeMeters
        tunnelInjector.tunnelHost = config.tunnelHost
        let chosen = injector(for: config.backendMode)

        let initial = SimulatedLocationSample(
            point: first,
            altitudeMeters: startAlt,
            horizontalAccuracy: config.accuracyMeters,
            courseDegrees: firstSample.bearingDegrees,
            speedMps: config.speed(for: mode) * speedMultiplier,
            timestamp: Date()
        )
        isConnectingTunnel = (chosen.mode == .ideviceTunnel)
        defer { isConnectingTunnel = false }
        do {
            try await chosen.startAsync(initialSample: initial)
            activeInjector = chosen
            joystickMotionMode = mode
            if config.silentKeepAliveEnabled {
                BackgroundKeepAliveManager.shared.startIfNeeded()
            }
            routePlayback = RoutePlaybackState(
                route: route,
                distanceTraveledMeters: 0,
                speedMultiplier: speedMultiplier,
                loopMode: loopMode,
                isReversing: false,
                isFinished: false
            )
            sessionState = .running(
                .init(
                    anchorPoint: first,
                    currentPoint: first,
                    anchorName: route.name,
                    bearingDegrees: firstSample.bearingDegrees,
                    speedMps: config.speed(for: mode) * speedMultiplier,
                    altitudeMeters: startAlt,
                    motionMode: mode,
                    isPaused: false,
                    startedAt: Date(),
                    backendMode: chosen.mode
                )
            )
            startTickLoop()
            return .success(())
        } catch {
            sessionState = .error(error.localizedDescription)
            return .failure(error)
        }
    }

    func teleport(to point: GeoPoint, name: String) {
        guard var snap = sessionState.runningSnapshot else { return }
        let wgs = point.toWgs84()
        routePlayback = nil
        snap.anchorPoint = wgs
        snap.currentPoint = wgs
        snap.anchorName = name
        snap.speedMps = 0
        sessionState = .running(snap)
        try? activeInjector?.push(
            SimulatedLocationSample(
                point: wgs,
                altitudeMeters: config.altitudeMeters,
                horizontalAccuracy: config.accuracyMeters,
                courseDegrees: snap.bearingDegrees,
                speedMps: 0,
                timestamp: Date()
            )
        )
    }

    func togglePause() {
        guard var snap = sessionState.runningSnapshot else { return }
        snap.isPaused.toggle()
        if snap.isPaused { snap.speedMps = 0 }
        sessionState = .running(snap)
    }

    func seekRouteProgress(_ progress: Double) {
        guard var pb = routePlayback else { return }
        let clamped = min(1.0, max(0.0, progress))
        pb.distanceTraveledMeters = clamped * pb.route.totalDistanceMeters
        pb.isFinished = false
        routePlayback = pb

        let sampled = RouteInterpolator.sample(route: pb.route, distanceMeters: pb.distanceTraveledMeters, reversing: pb.isReversing)
        if var snap = sessionState.runningSnapshot {
            snap.currentPoint = sampled.point
            snap.bearingDegrees = sampled.bearingDegrees
            if let ele = sampled.elevationMeters, config.autoAltitudeEnabled {
                snap.altitudeMeters = ele
            }
            sessionState = .running(snap)
        }
    }

    func setRouteSpeedMultiplier(_ mult: Double) {
        guard var pb = routePlayback else { return }
        pb.speedMultiplier = mult
        routePlayback = pb
    }

    func setRouteLoopMode(_ mode: RouteLoopMode) {
        guard var pb = routePlayback else { return }
        pb.loopMode = mode
        routePlayback = pb
    }

    func stopRoutePlaybackOnly() {
        routePlayback = nil
        if var snap = sessionState.runningSnapshot {
            snap.anchorPoint = snap.currentPoint
            snap.speedMps = 0
            sessionState = .running(snap)
        }
    }

    func stopSimulation() {
        stopTickLoopOnly()
        routePlayback = nil
        joystickVector = .zero
        joystickVisible = false
        activeInjector?.stop()
        activeInjector = nil
        BackgroundKeepAliveManager.shared.stop()
        sessionState = .idle
    }

    private func stopTickLoopOnly() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func startTickLoop() {
        lastTickDate = Date()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalMs = max(200, min(2000, self?.config.updateIntervalMs ?? 500))
                try? await Task.sleep(nanoseconds: UInt64(intervalMs) * 1_000_000)
                guard !Task.isCancelled else { break }
                self?.performTick()
            }
        }
    }

    private func performTick() {
        let now = Date()
        let dt = min(2.0, max(0.05, now.timeIntervalSince(lastTickDate)))
        lastTickDate = now

        guard var snap = sessionState.runningSnapshot,
              let injector = activeInjector else { return }

        if snap.isPaused {
            // locationRepeatBehavior = RepeatLastLocation already holds the last fix inside locationd cleanly.
            return
        }

        // Priority 1: Live Joystick Vector overrides movement
        if joystickVector.isActive {
            let baseSpeed = config.speed(for: joystickMotionMode)
            let speed = baseSpeed * joystickVector.magnitude * Double.random(in: 0.94...1.06)
            let nextPt = CoordinateConverter.offsetByMeters(
                from: snap.currentPoint,
                distanceMeters: speed * dt,
                bearingDegrees: joystickVector.angleDegrees
            )
            snap.currentPoint = nextPt
            snap.anchorPoint = nextPt
            snap.bearingDegrees = joystickVector.angleDegrees
            snap.speedMps = speed
            snap.motionMode = joystickMotionMode
            sessionState = .running(snap)
            try? injector.push(
                SimulatedLocationSample(
                    point: nextPt,
                    altitudeMeters: snap.altitudeMeters,
                    horizontalAccuracy: config.accuracyMeters,
                    courseDegrees: joystickVector.angleDegrees,
                    speedMps: speed,
                    timestamp: now
                )
            )
            return
        }

        // Priority 2: Active A->B Route Cruise
        if var pb = routePlayback, !pb.isFinished {
            let baseSpeed = config.speed(for: snap.motionMode)
            let jitter = Double.random(in: 0.93...1.07)
            let actualSpeed = baseSpeed * pb.speedMultiplier * jitter
            let stepDist = actualSpeed * dt
            let total = pb.route.totalDistanceMeters

            if !pb.isReversing {
                pb.distanceTraveledMeters += stepDist
                if pb.distanceTraveledMeters >= total {
                    switch pb.loopMode {
                    case .once:
                        pb.distanceTraveledMeters = total
                        pb.isFinished = true
                    case .loop:
                        pb.distanceTraveledMeters = pb.distanceTraveledMeters.truncatingRemainder(dividingBy: max(1.0, total))
                    case .pingPong:
                        pb.distanceTraveledMeters = total
                        pb.isReversing = true
                    }
                }
            } else {
                pb.distanceTraveledMeters -= stepDist
                if pb.distanceTraveledMeters <= 0 {
                    pb.distanceTraveledMeters = 0
                    pb.isReversing = false
                }
            }

            let sampled = RouteInterpolator.sample(
                route: pb.route,
                distanceMeters: pb.distanceTraveledMeters,
                reversing: pb.isReversing
            )
            routePlayback = pb

            let injectedPoint = config.driftEnabled
                ? applyMicroDrift(to: sampled.point, maxRadius: min(1.5, config.driftRadiusMeters))
                : sampled.point
            let alt = (config.autoAltitudeEnabled ? sampled.elevationMeters : nil) ?? config.altitudeMeters

            snap.currentPoint = sampled.point
            snap.bearingDegrees = sampled.bearingDegrees
            snap.speedMps = pb.isFinished ? 0 : actualSpeed
            snap.altitudeMeters = alt
            sessionState = .running(snap)

            try? injector.push(
                SimulatedLocationSample(
                    point: injectedPoint,
                    altitudeMeters: alt,
                    horizontalAccuracy: config.accuracyMeters,
                    courseDegrees: sampled.bearingDegrees,
                    speedMps: pb.isFinished ? 0 : actualSpeed,
                    timestamp: now
                )
            )
            return
        }

        // Priority 3: Stationary Anchor Hold (+ gentle 2.5s GPS micro-drift; RepeatLastLocation holds steady in between)
        guard config.driftEnabled else { return }
        guard now.timeIntervalSince(lastStationaryDriftDate) >= 2.5 else { return }
        lastStationaryDriftDate = now

        let baseAnchor = snap.currentPoint
        let injected = applyMicroDrift(to: baseAnchor, maxRadius: config.driftRadiusMeters)
        snap.speedMps = 0
        snap.altitudeMeters = config.altitudeMeters
        sessionState = .running(snap)

        try? injector.push(
            SimulatedLocationSample(
                point: injected,
                altitudeMeters: config.altitudeMeters,
                horizontalAccuracy: config.accuracyMeters,
                courseDegrees: -1,
                speedMps: 0,
                timestamp: now
            )
        )
    }

    private func applyMicroDrift(to point: GeoPoint, maxRadius: Double) -> GeoPoint {
        guard maxRadius > 0.05 else { return point }
        let dist = Double.random(in: 0...(maxRadius * 0.75))
        let angle = Double.random(in: 0..<360.0)
        return CoordinateConverter.offsetByMeters(from: point, distanceMeters: dist, bearingDegrees: angle)
    }
}
