import Foundation

public final class TripStateMachine {
    public static let maxAcceptableAccuracyM: Float = 65
    public static let verifyDurationMs: Int64 = 5_000
    public static let verifyAbortMph: Float = 4
    public static let stopEntryMph: Float = 2
    public static let stopResumeMph: Float = 4

    public private(set) var state: TripState = .idle
    private var verifyingSinceMs: Int64 = 0
    private var stopPendingSinceMs: Int64 = 0
    private var transitions: [FsmTransition] = []

    public init() {}

    public func getTransitions() -> [FsmTransition] { transitions }

    public func resetTransitionsForNewTrip() {
        let last = transitions.last
        transitions.removeAll()
        if let last, last.to == .recording {
            transitions.append(last)
        }
    }

    public func stopPendingRemainingSec(nowMs: Int64, stopHysteresisMs: Int64) -> Int {
        guard state == .stopPending, stopPendingSinceMs > 0 else { return 0 }
        let rem = max(0, stopHysteresisMs - max(0, nowMs - stopPendingSinceMs))
        return Int((rem + 999) / 1000)
    }

    @discardableResult
    public func manualStart(nowMs: Int64) -> Bool {
        guard state != .recording && state != .stopPending else { return false }
        transition(nowMs, to: .recording, reason: "Manual trip start")
        stopPendingSinceMs = 0
        verifyingSinceMs = 0
        return true
    }

    @discardableResult
    public func manualStop(nowMs: Int64) -> Bool {
        guard state != .idle else { return false }
        transition(nowMs, to: .finalizing, reason: "Manual trip stop")
        stopPendingSinceMs = 0
        verifyingSinceMs = 0
        return true
    }

    public func markFinalized(nowMs: Int64) {
        if state != .idle {
            transition(nowMs, to: .idle, reason: "Trip persisted & archived")
        }
        stopPendingSinceMs = 0
        verifyingSinceMs = 0
    }

    public func onLocationUpdate(
        nowMs: Int64,
        speedMph: Float,
        accuracyM: Float,
        autoDetectEnabled: Bool,
        stopHysteresisMs: Int64,
        autoStartVerifyMph: Float = 10,
        allowAutoStop: Bool = true
    ) -> TripState? {
        let goodFix = accuracyM >= 0.1 && accuracyM <= Self.maxAcceptableAccuracyM
        let sustainedMph = max(4, autoStartVerifyMph * 0.8)
        let prev = state

        switch state {
        case .idle:
            if autoDetectEnabled && goodFix && speedMph >= autoStartVerifyMph {
                verifyingSinceMs = nowMs
                transition(nowMs, to: .verifying, reason: "Speed \(Int(speedMph)) mph >= \(Int(autoStartVerifyMph)) mph")
            }
        case .verifying:
            if !autoDetectEnabled {
                transition(nowMs, to: .idle, reason: "Auto-detect disabled")
            } else if goodFix && speedMph < Self.verifyAbortMph {
                transition(nowMs, to: .idle, reason: "Verification aborted (< 4 mph)")
            } else if goodFix && speedMph >= sustainedMph && nowMs - verifyingSinceMs >= Self.verifyDurationMs {
                transition(nowMs, to: .recording, reason: "Sustained motion verified (>= 5s)")
            }
        case .recording:
            if autoDetectEnabled && allowAutoStop && goodFix && speedMph < Self.stopEntryMph {
                stopPendingSinceMs = nowMs
                transition(nowMs, to: .stopPending, reason: "Stopped (< 2 mph); starting \(stopHysteresisMs / 1000)s hysteresis")
            }
        case .stopPending:
            if !autoDetectEnabled || !allowAutoStop {
                stopPendingSinceMs = 0
                transition(nowMs, to: .recording, reason: "Auto-stop paused; resuming recording")
            } else if goodFix && speedMph >= Self.stopResumeMph {
                stopPendingSinceMs = 0
                transition(nowMs, to: .recording, reason: "Resumed driving (\(Int(speedMph)) mph); bridged stop")
            } else if nowMs - stopPendingSinceMs >= stopHysteresisMs {
                transition(nowMs, to: .finalizing, reason: "Stop hysteresis elapsed")
            }
        case .finalizing:
            break
        }
        return state != prev ? state : nil
    }

    private func transition(_ nowMs: Int64, to: TripState, reason: String) {
        let from = state
        guard from != to else { return }
        state = to
        if transitions.count >= 100 { transitions.removeFirst() }
        transitions.append(FsmTransition(ts: nowMs, from: from, to: to, reason: reason))
    }
}

public struct HomeGeofenceConfig: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var label: String = "Home"
    public var lat: Double = 0
    public var lon: Double = 0
    public var radiusMeters: Float = 120
    public var minInVehicleSec: Int = 60
    public var minSpeedMph: Float = 10

    public var isConfigured: Bool {
        enabled && (lat != 0 || lon != 0) && radiusMeters >= 50
    }

    public init(enabled: Bool = false, label: String = "Home", lat: Double = 0, lon: Double = 0, radiusMeters: Float = 120, minInVehicleSec: Int = 60, minSpeedMph: Float = 10) {
        self.enabled = enabled; self.label = label; self.lat = lat; self.lon = lon
        self.radiusMeters = radiusMeters; self.minInVehicleSec = minInVehicleSec; self.minSpeedMph = minSpeedMph
    }
}

public enum HomeDepartureDecision: Equatable, Sendable {
    case none
    case suppressEarlyAutoStart
    case triggerAutoRecord
}

public final class HomeDepartureEvaluator {
    private var isInsideHome = false
    private var exitedGeofenceAtMs: Int64 = 0
    private var inVehicleSinceMs: Int64 = 0
    private var inVehicleConfirmedByActivity = false
    private var departureConsumed = false

    public init() {}

    public func onGeofenceExit(nowMs: Int64) {
        isInsideHome = false
        exitedGeofenceAtMs = nowMs
        departureConsumed = false
    }

    public func onGeofenceEnter() {
        isInsideHome = true
        exitedGeofenceAtMs = 0
        departureConsumed = false
        if !inVehicleConfirmedByActivity { inVehicleSinceMs = 0 }
    }

    public func onVehicleActivityEnter(nowMs: Int64) {
        inVehicleConfirmedByActivity = true
        if inVehicleSinceMs == 0 { inVehicleSinceMs = nowMs }
    }

    public func onVehicleActivityExit() {
        inVehicleConfirmedByActivity = false
        inVehicleSinceMs = 0
    }

    public func onTripStarted() {
        if exitedGeofenceAtMs > 0 { departureConsumed = true }
    }

    public func evaluateLocation(
        nowMs: Int64,
        lat: Double,
        lon: Double,
        speedMph: Float,
        accuracyM: Float,
        config: HomeGeofenceConfig,
        isIdle: Bool
    ) -> HomeDepartureDecision {
        guard config.isConfigured, isIdle, accuracyM > 0, accuracyM <= TripStateMachine.maxAcceptableAccuracyM else {
            return .none
        }

        let distM = Self.distanceMeters(lat1: lat, lon1: lon, lat2: config.lat, lon2: config.lon)
        if distM <= config.radiusMeters {
            isInsideHome = true
            exitedGeofenceAtMs = 0
            departureConsumed = false
            if !inVehicleConfirmedByActivity && speedMph < 4 { inVehicleSinceMs = 0 }
            return .suppressEarlyAutoStart
        }

        if isInsideHome {
            isInsideHome = false
            exitedGeofenceAtMs = nowMs
            departureConsumed = false
        }

        if exitedGeofenceAtMs > 0 && !departureConsumed {
            if nowMs - exitedGeofenceAtMs > 20 * 60_000 {
                exitedGeofenceAtMs = 0
                return .none
            }
            if inVehicleSinceMs == 0 && speedMph > config.minSpeedMph {
                inVehicleSinceMs = nowMs
            }
            if !inVehicleConfirmedByActivity && speedMph < 2 && inVehicleSinceMs > 0 &&
                nowMs - inVehicleSinceMs < Int64(config.minInVehicleSec) * 1000 {
                inVehicleSinceMs = 0
            }
            let inVehMs: Int64 = inVehicleSinceMs > 0 ? max(0, nowMs - inVehicleSinceMs) : 0
            if inVehMs > Int64(config.minInVehicleSec) * 1000 && speedMph > config.minSpeedMph {
                departureConsumed = true
                return .triggerAutoRecord
            }
            if nowMs - exitedGeofenceAtMs <= 10 * 60_000 {
                return .suppressEarlyAutoStart
            }
        }
        return .none
    }

    public static func distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Float {
        let R = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let r1 = lat1 * .pi / 180.0
        let r2 = lat2 * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(r1) * cos(r2) * sin(dLon / 2) * sin(dLon / 2)
        let c = 2.0 * atan2(sqrt(a), sqrt(1.0 - a))
        return Float(R * c)
    }
}
