import Foundation

public struct DetectorOutput: Sendable {
    public let newEvents: [DrivingEvent]
    public let newImpacts: [ImpactAnalysis]
}

public final class DrivingEventDetector {
    private struct PendingImpact {
        let triggerMs: Int64
        let evaluateAtMs: Int64
        var peakG: Float
        var peakGyroRadS: Float
        let preSpeedMph: Float
        let lat: Double
        let lon: Double
    }

    private var lastBrakeAtMs: Int64 = 0
    private var lastAccelAtMs: Int64 = 0
    private var lastCornerAtMs: Int64 = 0
    private var lastSpeedAtMs: Int64 = 0
    private var lastScreenAtMs: Int64 = 0
    private var lastHandheldAtMs: Int64 = 0
    private var lastImpactTriggerMs: Int64 = 0

    private var brakeActiveSinceMs: Int64 = 0
    private var brakePeakG: Float = 0
    private var brakeStartSpd: Float = 0

    private var accelActiveSinceMs: Int64 = 0
    private var accelPeakG: Float = 0

    private var cornerActiveSinceMs: Int64 = 0
    private var cornerPeakG: Float = 0
    private var cornerLeft: Bool = true

    private var speedingActiveSinceMs: Int64 = 0
    private var speedingPeakMph: Float = 0
    private var screenActiveSinceMs: Int64 = 0
    private var screenStartSpd: Float = 0
    private var handheldActiveSinceMs: Int64 = 0
    private var handheldStartSpd: Float = 0

    private var speedHistory: [(ts: Int64, mph: Float)] = []
    private var pendingImpact: PendingImpact?

    private var tripStartMs: Int64 = 0

    public init() {}

    public func reset(nowMs: Int64) {
        tripStartMs = nowMs
        lastBrakeAtMs = 0; lastAccelAtMs = 0; lastCornerAtMs = 0
        lastSpeedAtMs = 0; lastScreenAtMs = 0; lastHandheldAtMs = 0
        lastImpactTriggerMs = 0
        brakeActiveSinceMs = 0; brakePeakG = 0
        accelActiveSinceMs = 0; accelPeakG = 0
        cornerActiveSinceMs = 0; cornerPeakG = 0
        speedingActiveSinceMs = 0; speedingPeakMph = 0
        screenActiveSinceMs = 0; screenStartSpd = 0
        handheldActiveSinceMs = 0; handheldStartSpd = 0
        speedHistory.removeAll()
        pendingImpact = nil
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
        gyroX: Float = 0,
        gyroY: Float = 0,
        gyroZ: Float,
        speedMph: Float,
        lat: Double,
        lon: Double,
        screenOn: Bool,
        handheld: Bool,
        config: SdkConfig
    ) -> DetectorOutput {
        if tripStartMs == 0 { tripStartMs = nowMs }
        var events: [DrivingEvent] = []
        var impacts: [ImpactAnalysis] = []
        let elapsed = tripStartMs > 0 ? max(0, Float(nowMs - tripStartMs) / 1000) : 0
        let gyroMag = sqrt(gyroX * gyroX + gyroY * gyroY + gyroZ * gyroZ)

        if let lastHist = speedHistory.last {
            if nowMs - lastHist.ts >= 250 {
                speedHistory.append((ts: nowMs, mph: speedMph))
                if speedHistory.count > 40 { speedHistory.removeFirst(speedHistory.count - 40) }
            }
        } else {
            speedHistory.append((ts: nowMs, mph: speedMph))
        }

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

        // Harsh Cornering (reject loose-phone tumbles with gyroMag > 2.5 rad/s)
        let absLat = abs(latG)
        if absLat >= config.harshCornerG && speedMph >= 10 && gyroMag <= 2.5 {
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

        // Speeding & Distraction with sustained duration gates + cooldown parity with Android
        if speedMph > config.speedingLimitMph {
            if speedingActiveSinceMs == 0 {
                speedingActiveSinceMs = nowMs
                speedingPeakMph = speedMph
            } else {
                speedingPeakMph = max(speedingPeakMph, speedMph)
            }
            let dur = nowMs - speedingActiveSinceMs
            if dur >= 3_000 && nowMs - lastSpeedAtMs >= 30_000 {
                lastSpeedAtMs = nowMs
                let peak = speedingPeakMph
                speedingActiveSinceMs = 0
                speedingPeakMph = 0
                events.append(
                    DrivingEvent(
                        id: UUID().uuidString.prefix(8).lowercased(),
                        type: .speeding,
                        timestampMs: nowMs,
                        elapsedTripSec: elapsed,
                        peakValue: peak,
                        unit: "mph",
                        durationMs: dur,
                        speedStartMph: speedMph,
                        speedEndMph: speedMph,
                        lat: lat,
                        lon: lon,
                        details: "Exceeded \(Int(config.speedingLimitMph)) mph (peak \(Int(peak)) mph)"
                    )
                )
            }
        } else {
            speedingActiveSinceMs = 0
            speedingPeakMph = 0
        }

        if screenOn && speedMph >= 10 {
            if screenActiveSinceMs == 0 {
                screenActiveSinceMs = nowMs
                screenStartSpd = speedMph
            }
            let dur = nowMs - screenActiveSinceMs
            if dur >= 3_000 && nowMs - lastScreenAtMs >= 20_000 {
                lastScreenAtMs = nowMs
                let startSpd = screenStartSpd
                screenActiveSinceMs = 0
                events.append(
                    DrivingEvent(
                        id: UUID().uuidString.prefix(8).lowercased(),
                        type: .distractionScreen,
                        timestampMs: nowMs,
                        elapsedTripSec: elapsed,
                        peakValue: speedMph,
                        unit: "mph",
                        durationMs: dur,
                        speedStartMph: startSpd,
                        speedEndMph: speedMph,
                        lat: lat,
                        lon: lon,
                        details: "Screen active for \(dur / 1000)s while driving"
                    )
                )
            }
        } else {
            screenActiveSinceMs = 0
        }

        if screenOn && handheld && speedMph >= 10 {
            if handheldActiveSinceMs == 0 {
                handheldActiveSinceMs = nowMs
                handheldStartSpd = speedMph
            }
            let dur = nowMs - handheldActiveSinceMs
            if dur >= 2_500 && nowMs - lastHandheldAtMs >= 20_000 {
                lastHandheldAtMs = nowMs
                let startSpd = handheldStartSpd
                handheldActiveSinceMs = 0
                events.append(
                    DrivingEvent(
                        id: UUID().uuidString.prefix(8).lowercased(),
                        type: .distractionHandheld,
                        timestampMs: nowMs,
                        elapsedTripSec: elapsed,
                        peakValue: speedMph,
                        unit: "mph",
                        durationMs: dur,
                        speedStartMph: startSpd,
                        speedEndMph: speedMph,
                        lat: lat,
                        lon: lon,
                        details: String(format: "Handheld motion detected for %.1fs", Float(dur) / 1000.0)
                    )
                )
            }
        } else {
            handheldActiveSinceMs = 0
        }

        // Live 2-Stage Impact vs. Phone-Drop Classifier
        if pendingImpact == nil && rawTotalG >= config.impactThresholdG && nowMs - lastImpactTriggerMs >= 5_000 {
            lastImpactTriggerMs = nowMs
            let preCutoff = nowMs - 1_500
            let preSpd = speedHistory.last(where: { $0.ts <= preCutoff })?.mph ?? speedMph
            pendingImpact = PendingImpact(
                triggerMs: nowMs,
                evaluateAtMs: nowMs + 2_200,
                peakG: rawTotalG,
                peakGyroRadS: gyroMag,
                preSpeedMph: preSpd,
                lat: lat,
                lon: lon
            )
        } else if var active = pendingImpact {
            active.peakG = max(active.peakG, rawTotalG)
            active.peakGyroRadS = max(active.peakGyroRadS, gyroMag)
            if nowMs >= active.evaluateAtMs {
                let deltaV = abs(active.preSpeedMph - speedMph)
                let isCrash = active.peakG >= config.impactThresholdG && deltaV >= 8.0 && active.peakGyroRadS < 6.0
                let verdict: ImpactVerdict = isCrash ? .potentialImpact : .rejectedPhoneDrop
                let reason = isCrash
                    ? String(format: "Crash confirmed: %.1fg, Δv=%d mph, gyro %.1f rad/s", active.peakG, Int(deltaV), active.peakGyroRadS)
                    : String(format: "Rejected: peak %.1fg, gyro %.1f rad/s, pre=%d mph, Δv=%d mph (< 8 mph)", active.peakG, active.peakGyroRadS, Int(active.preSpeedMph), Int(deltaV))
                impacts.append(
                    ImpactAnalysis(
                        timestampMs: active.triggerMs,
                        peakG: active.peakG,
                        preSpeedMph: active.preSpeedMph,
                        postSpeedMph: speedMph,
                        deltaVMph: deltaV,
                        peakGyroRadS: active.peakGyroRadS,
                        verdict: verdict,
                        reason: reason
                    )
                )
                if isCrash {
                    let impElapsed = tripStartMs > 0 ? max(0, Float(active.triggerMs - tripStartMs) / 1000) : 0
                    events.append(
                        DrivingEvent(
                            id: UUID().uuidString.prefix(8).lowercased(),
                            type: .potentialImpact,
                            timestampMs: active.triggerMs,
                            elapsedTripSec: impElapsed,
                            peakValue: active.peakG,
                            unit: "g",
                            durationMs: 2_200,
                            speedStartMph: active.preSpeedMph,
                            speedEndMph: speedMph,
                            lat: active.lat,
                            lon: active.lon,
                            details: reason
                        )
                    )
                }
                pendingImpact = nil
            } else {
                pendingImpact = active
            }
        }

        return DetectorOutput(newEvents: events, newImpacts: impacts)
    }
}
