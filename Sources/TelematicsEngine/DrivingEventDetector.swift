import Foundation

public struct DetectorOutput: Sendable {
    public let newEvents: [DrivingEvent]
    public let newImpacts: [ImpactAnalysis]
}

public final class DrivingEventDetector {
    private var lastBrakeAtMs: Int64 = 0
    private var lastAccelAtMs: Int64 = 0
    private var lastCornerAtMs: Int64 = 0
    private var lastSpeedAtMs: Int64 = 0
    private var lastScreenAtMs: Int64 = 0
    private var lastHandheldAtMs: Int64 = 0

    private var brakeActiveSinceMs: Int64 = 0
    private var brakePeakG: Float = 0
    private var brakeStartSpd: Float = 0

    private var accelActiveSinceMs: Int64 = 0
    private var accelPeakG: Float = 0

    private var cornerActiveSinceMs: Int64 = 0
    private var cornerPeakG: Float = 0
    private var cornerLeft: Bool = true

    private var tripStartMs: Int64 = 0

    public init() {}

    public func reset(nowMs: Int64) {
        tripStartMs = nowMs
        lastBrakeAtMs = 0; lastAccelAtMs = 0; lastCornerAtMs = 0
        lastSpeedAtMs = 0; lastScreenAtMs = 0; lastHandheldAtMs = 0
        brakeActiveSinceMs = 0; brakePeakG = 0
        accelActiveSinceMs = 0; accelPeakG = 0
        cornerActiveSinceMs = 0; cornerPeakG = 0
    }

    public func evaluateSyntheticImpact(
        nowMs: Int64,
        peakG: Float,
        peakGyroRadS: Float,
        preSpeedMph: Float,
        postSpeedMph: Float,
        lat: Double,
        lon: Double
    ) -> DetectorOutput {
        let deltaV = abs(preSpeedMph - postSpeedMph)
        let isCrash = peakG >= 3.5 && (deltaV >= 8.0 || preSpeedMph >= 20) && peakGyroRadS < 6.0
        let verdict: ImpactVerdict = isCrash ? .potentialImpact : .rejectedPhoneDrop
        let reason = isCrash
            ? "Crash confirmed: \(String(format: "%.1f", peakG))g, Δv=\(Int(deltaV)) mph, gyro \(String(format: "%.1f", peakGyroRadS)) rad/s"
            : "Rejected phone drop: \(String(format: "%.1f", peakG))g, gyro \(String(format: "%.1f", peakGyroRadS)) rad/s, Δv=\(Int(deltaV)) mph"

        let impact = ImpactAnalysis(
            timestampMs: nowMs,
            peakG: peakG,
            preSpeedMph: preSpeedMph,
            postSpeedMph: postSpeedMph,
            deltaVMph: deltaV,
            peakGyroRadS: peakGyroRadS,
            verdict: verdict,
            reason: reason
        )
        var events: [DrivingEvent] = []
        if isCrash {
            events.append(
                DrivingEvent(
                    id: UUID().uuidString.prefix(8).lowercased(),
                    type: .potentialImpact,
                    timestampMs: nowMs,
                    elapsedTripSec: max(0, Float(nowMs - tripStartMs) / 1000),
                    peakValue: peakG,
                    unit: "g",
                    durationMs: 120,
                    speedStartMph: preSpeedMph,
                    speedEndMph: postSpeedMph,
                    lat: lat,
                    lon: lon,
                    details: reason
                )
            )
        }
        return DetectorOutput(newEvents: events, newImpacts: [impact])
    }

    public func processSample(
        nowMs: Int64,
        longG: Float,
        latG: Float,
        rawTotalG: Float,
        gyroZ: Float,
        speedMph: Float,
        lat: Double,
        lon: Double,
        screenOn: Bool,
        handheld: Bool,
        config: SdkConfig
    ) -> DetectorOutput {
        var events: [DrivingEvent] = []
        let elapsed = tripStartMs > 0 ? max(0, Float(nowMs - tripStartMs) / 1000) : 0

        // Hard Braking
        if -longG >= config.hardBrakeG && speedMph >= 8 {
            if brakeActiveSinceMs == 0 {
                brakeActiveSinceMs = nowMs
                brakePeakG = -longG
                brakeStartSpd = speedMph
            } else {
                brakePeakG = max(brakePeakG, -longG)
            }
        } else if brakeActiveSinceMs > 0 {
            let dur = nowMs - brakeActiveSinceMs
            if dur >= 280 && nowMs - lastBrakeAtMs >= 4_000 {
                lastBrakeAtMs = nowMs
                events.append(
                    DrivingEvent(
                        id: UUID().uuidString.prefix(8).lowercased(),
                        type: .hardBrake,
                        timestampMs: nowMs,
                        elapsedTripSec: elapsed,
                        peakValue: brakePeakG,
                        unit: "g",
                        durationMs: dur,
                        speedStartMph: brakeStartSpd,
                        speedEndMph: speedMph,
                        lat: lat,
                        lon: lon,
                        details: String(format: "Decelerated %.2fg for %dms", brakePeakG, dur)
                    )
                )
            }
            brakeActiveSinceMs = 0
            brakePeakG = 0
        }

        // Rapid Accel
        if longG >= config.rapidAccelG && speedMph >= 5 {
            if accelActiveSinceMs == 0 {
                accelActiveSinceMs = nowMs
                accelPeakG = longG
            } else {
                accelPeakG = max(accelPeakG, longG)
            }
        } else if accelActiveSinceMs > 0 {
            let dur = nowMs - accelActiveSinceMs
            if dur >= 320 && nowMs - lastAccelAtMs >= 4_000 {
                lastAccelAtMs = nowMs
                events.append(
                    DrivingEvent(
                        id: UUID().uuidString.prefix(8).lowercased(),
                        type: .rapidAccel,
                        timestampMs: nowMs,
                        elapsedTripSec: elapsed,
                        peakValue: accelPeakG,
                        unit: "g",
                        durationMs: dur,
                        speedStartMph: speedMph,
                        speedEndMph: speedMph,
                        lat: lat,
                        lon: lon,
                        details: String(format: "Accelerated +%.2fg for %dms", accelPeakG, dur)
                    )
                )
            }
            accelActiveSinceMs = 0
            accelPeakG = 0
        }

        // Harsh Cornering
        let absLat = abs(latG)
        if absLat >= config.harshCornerG && speedMph >= 10 {
            if cornerActiveSinceMs == 0 {
                cornerActiveSinceMs = nowMs
                cornerPeakG = absLat
                cornerLeft = latG < 0 || gyroZ > 0
            } else {
                cornerPeakG = max(cornerPeakG, absLat)
            }
        } else if cornerActiveSinceMs > 0 {
            let dur = nowMs - cornerActiveSinceMs
            if dur >= 350 && nowMs - lastCornerAtMs >= 4_500 {
                lastCornerAtMs = nowMs
                let evType: EventType = cornerLeft ? .harshCornerLeft : .harshCornerRight
                events.append(
                    DrivingEvent(
                        id: UUID().uuidString.prefix(8).lowercased(),
                        type: evType,
                        timestampMs: nowMs,
                        elapsedTripSec: elapsed,
                        peakValue: cornerPeakG,
                        unit: "g",
                        durationMs: dur,
                        speedStartMph: speedMph,
                        speedEndMph: speedMph,
                        lat: lat,
                        lon: lon,
                        details: String(format: "Corner lateral %.2fg at %d mph", cornerPeakG, Int(speedMph))
                    )
                )
            }
            cornerActiveSinceMs = 0
            cornerPeakG = 0
        }

        // Speeding & Distraction
        if speedMph > config.speedingLimitMph && nowMs - lastSpeedAtMs >= 15_000 {
            lastSpeedAtMs = nowMs
            events.append(
                DrivingEvent(
                    id: UUID().uuidString.prefix(8).lowercased(),
                    type: .speeding,
                    timestampMs: nowMs,
                    elapsedTripSec: elapsed,
                    peakValue: speedMph,
                    unit: "mph",
                    durationMs: 1_000,
                    speedStartMph: speedMph,
                    speedEndMph: speedMph,
                    lat: lat,
                    lon: lon,
                    details: "\(Int(speedMph)) mph (limit \(Int(config.speedingLimitMph)) mph)"
                )
            )
        }

        if screenOn && speedMph >= 12 && nowMs - lastScreenAtMs >= 15_000 {
            lastScreenAtMs = nowMs
            events.append(
                DrivingEvent(
                    id: UUID().uuidString.prefix(8).lowercased(),
                    type: .distractionScreen,
                    timestampMs: nowMs,
                    elapsedTripSec: elapsed,
                    peakValue: speedMph,
                    unit: "mph",
                    durationMs: 1_000,
                    speedStartMph: speedMph,
                    speedEndMph: speedMph,
                    lat: lat,
                    lon: lon,
                    details: "Screen interactive at \(Int(speedMph)) mph"
                )
            )
        }

        if handheld && speedMph >= 12 && nowMs - lastHandheldAtMs >= 15_000 {
            lastHandheldAtMs = nowMs
            events.append(
                DrivingEvent(
                    id: UUID().uuidString.prefix(8).lowercased(),
                    type: .distractionHandheld,
                    timestampMs: nowMs,
                    elapsedTripSec: elapsed,
                    peakValue: speedMph,
                    unit: "mph",
                    durationMs: 1_000,
                    speedStartMph: speedMph,
                    speedEndMph: speedMph,
                    lat: lat,
                    lon: lon,
                    details: "Handheld motion detected at \(Int(speedMph)) mph"
                )
            )
        }

        return DetectorOutput(newEvents: events, newImpacts: [])
    }
}
