import Foundation

public enum TripScorer {
    public static func score(events: [DrivingEvent], distanceMiles: Float) -> TripScoreBreakdown {
        let scale = max(1.0, Double(max(distanceMiles, 1.0)) / 5.0)
        func calcPillar(_ count: Int, weight: Double) -> Int {
            let penalty = (Double(count) * weight) / sqrt(scale)
            return max(0, min(100, Int(round(100.0 - penalty))))
        }
        let brakes = events.filter { $0.type == .hardBrake }.count
        let accels = events.filter { $0.type == .rapidAccel }.count
        let corners = events.filter { $0.type == .harshCornerLeft || $0.type == .harshCornerRight }.count
        let speeds = events.filter { $0.type == .speeding }.count
        let focus = events.filter { $0.type == .distractionScreen || $0.type == .distractionHandheld }.count

        let b = calcPillar(brakes, weight: 8)
        let a = calcPillar(accels, weight: 6)
        let c = calcPillar(corners, weight: 7)
        let s = calcPillar(speeds, weight: 9)
        let d = calcPillar(focus, weight: 6)
        let overall = Int(round(Double(b) * 0.25 + Double(a) * 0.15 + Double(c) * 0.20 + Double(s) * 0.20 + Double(d) * 0.20))
        let smooth = max(0, min(100, (b + a + c) / 3))
        return TripScoreBreakdown(overall: overall, braking: b, acceleration: a, cornering: c, speeding: s, distraction: d, smoothness: smooth)
    }
}

public final class LocationSpeedArbitrator {
    private static let mpsToMph: Float = 2.2369363
    private var lastValidLat: Double = 0
    private var lastValidLon: Double = 0
    private var lastValidMs: Int64 = 0
    private var hasLast = false

    public init() {}

    public func reset() {
        lastValidMs = 0
        hasLast = false
    }

    public func resolveSpeedMph(
        nowMs: Int64,
        lat: Double,
        lon: Double,
        accuracyM: Float,
        reportedSpeedMps: Double
    ) -> Float {
        var mph: Float = reportedSpeedMps >= 0 ? Float(reportedSpeedMps) * Self.mpsToMph : 0
        if reportedSpeedMps < 0 && hasLast && accuracyM >= 0.1 && accuracyM <= 35 {
            let dtSec = Float(nowMs - lastValidMs) / 1000.0
            if dtSec >= 0.8 && dtSec <= 10.0 {
                let meters = HomeDepartureEvaluator.distanceMeters(lat1: lastValidLat, lon1: lastValidLon, lat2: lat, lon2: lon)
                let minDisp = max(12.0, accuracyM * 1.5)
                if meters > minDisp && meters < 450 {
                    let derived = (meters / dtSec) * Self.mpsToMph
                    if derived <= 95 { mph = derived }
                }
            }
        }
        if accuracyM >= 0.1 && accuracyM <= 55 {
            lastValidLat = lat; lastValidLon = lon; lastValidMs = nowMs; hasLast = true
        }
        return max(0, min(130, mph))
    }
}

public struct RemoteConfigPayload: Codable, Sendable {
    public let version: Int
    public let autoDetectEnabled: Bool?
    public let motionPromptsEnabled: Bool?
    public let autoStartVerifyMph: Float?
    public let autoStopMode: String?
    public let stopHysteresisSec: Int?
    public let autoStopNonCar: Bool?
    public let filterEngineMode: String?
    public let lowPassAlpha: Float?
    public let hardBrakeG: Float?
    public let rapidAccelG: Float?
    public let harshCornerG: Float?
    public let speedingLimitMph: Float?
    public let impactThresholdG: Float?
    public let fifoBatchLatencyMs: Int?
    public let legacyWakeLockEnabled: Bool?
}

public enum RemoteConfigParser {
    public static func apply(jsonData: Data, to base: SdkConfig) -> (SdkConfig, Int)? {
        guard let payload = try? JSONDecoder().decode(RemoteConfigPayload.self, from: jsonData) else { return nil }
        var cfg = base
        cfg.remoteConfigVersion = payload.version
        if let v = payload.autoDetectEnabled { cfg.autoDetectEnabled = v }
        if let v = payload.motionPromptsEnabled { cfg.motionPromptsEnabled = v }
        if let v = payload.autoStartVerifyMph { cfg.autoStartVerifyMph = max(5, min(35, v)) }
        if let mStr = payload.autoStopMode, let mode = AutoStopMode(rawValue: mStr) {
            cfg.autoStopMode = mode
        } else if payload.stopHysteresisSec == 0 {
            cfg.autoStopMode = .manualOnly
        }
        let rawHyst = payload.stopHysteresisSec ?? cfg.stopHysteresisSec
        cfg.stopHysteresisSec = cfg.autoStopMode == .manualOnly ? 0 : max(30, min(600, rawHyst))
        if let v = payload.autoStopNonCar { cfg.autoStopNonCar = v }
        if let fStr = payload.filterEngineMode, let fMode = FilterEngineMode(rawValue: fStr) {
            cfg.filterEngineMode = fMode
        }
        if let v = payload.lowPassAlpha { cfg.lowPassAlpha = max(0.08, min(0.80, v)) }
        if let v = payload.hardBrakeG { cfg.hardBrakeG = max(0.15, min(0.80, v)) }
        if let v = payload.rapidAccelG { cfg.rapidAccelG = max(0.15, min(0.80, v)) }
        if let v = payload.harshCornerG { cfg.harshCornerG = max(0.15, min(0.80, v)) }
        if let v = payload.speedingLimitMph { cfg.speedingLimitMph = max(35, min(95, v)) }
        if let v = payload.impactThresholdG { cfg.impactThresholdG = max(2.0, min(5.0, v)) }
        if let v = payload.fifoBatchLatencyMs, [0, 500, 2000].contains(v) { cfg.fifoBatchLatencyMs = v }
        if let v = payload.legacyWakeLockEnabled { cfg.legacyWakeLockEnabled = v }
        return (cfg, payload.version)
    }
}

public struct SimulatedTick: Sendable {
    public let elapsedSec: Float
    public let gnss: GnssHealth
    public let phoneLinear: (x: Float, y: Float, z: Float)
    public let phoneRaw: (x: Float, y: Float, z: Float)
    public let screenOn: Bool
    public let handheld: Bool
}

public enum SimulatedDriveGenerator {
    public static func buildScriptedTicks(startMs: Int64, hz: Int = 25) -> [SimulatedTick] {
        let totalSec = 34
        let total = totalSec * hz
        var ticks: [SimulatedTick] = []
        ticks.reserveCapacity(total)
        let baseLat = 37.7755
        let baseLon = -122.4185

        for i in 0..<total {
            let es = Float(i) / Float(hz)
            let spd: Float
            let longG: Float
            let latG: Float
            if es < 6 {
                spd = 8 + es * 5.0; longG = 0.28; latG = 0
            } else if es < 11 {
                spd = 38; longG = 0.02; latG = 0
            } else if es < 13.5 {
                spd = max(6, 38 - (es - 11) * 12); longG = -0.46; latG = 0
            } else if es < 18 {
                spd = 24; longG = 0.04; latG = -0.44
            } else if es < 26 {
                spd = 48; longG = 0.03; latG = 0.05
            } else {
                spd = max(0, 48 - (es - 26) * 6); longG = -0.22; latG = 0
            }

            let dLat = Double(es) * 0.00011
            let dLon = Double(es) * 0.00008
            var g = GnssHealth()
            g.hasFix = true
            g.accuracyMeters = 4.5
            g.satellitesUsed = 14
            g.satellitesVisible = 19
            g.avgCn0DbHz = 34.2
            g.lat = baseLat + dLat
            g.lon = baseLon + dLon
            g.speedMph = spd
            g.bearingDeg = 35
            g.lastFixTimestampMs = startMs + Int64(es * 1000)

            let chatter = sinf(es * 22) * 0.04 * CoordinateFrameMapper.gravityMs2
            let lx = latG * CoordinateFrameMapper.gravityMs2
            let ly = longG * CoordinateFrameMapper.gravityMs2 + chatter
            let lz: Float = 0.05 * CoordinateFrameMapper.gravityMs2
            ticks.append(
                SimulatedTick(
                    elapsedSec: es,
                    gnss: g,
                    phoneLinear: (lx, ly, lz),
                    phoneRaw: (lx, ly, lz + CoordinateFrameMapper.gravityMs2),
                    screenOn: es > 18 && es < 21,
                    handheld: es > 19 && es < 20.5
                )
            )
        }
        return ticks
    }
}
