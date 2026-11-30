import Foundation
import CoreMotion
import UIKit
import TelematicsEngine

struct ImuRawPacket: Sendable {
    let nowMs: Int64
    let linear: (Float, Float, Float)
    let raw: (Float, Float, Float)
    let rot9: [Float]
    let gyro: (Float, Float, Float)
    let pitchDeg: Float
    let rollDeg: Float
    let azimuthDeg: Float
    let gyroMag: Float
    let handheld: Bool
}

private final class ImuBatchAccumulator: @unchecked Sendable {
    private var buffer: [ImuRawPacket] = []
    private let batchSize: Int

    init(batchSize: Int = 5) {
        self.batchSize = batchSize
        self.buffer.reserveCapacity(batchSize)
    }

    func push(_ packet: ImuRawPacket) -> [ImuRawPacket]? {
        buffer.append(packet)
        if buffer.count >= batchSize {
            let out = buffer
            buffer.removeAll(keepingCapacity: true)
            return out
        }
        return nil
    }

    func clear() {
        buffer.removeAll(keepingCapacity: true)
    }
}

/// Owns 50 Hz CoreMotion CMDeviceMotion (gravity + userAcceleration + attitude rotationMatrix + 3-axis gyro),
/// low-power CMMotionActivityManager transitions, and real lock-state observation.
@MainActor
final class IOSMotionPipeline {

    private let motionManager = CMMotionManager()
    private let activityManager = CMMotionActivityManager()
    private let imuQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.telematicslab.imu"
        q.maxConcurrentOperationCount = 1
        return q
    }()
    private let batcher = ImuBatchAccumulator(batchSize: 5)

    var onImuSample: ((_ nowMs: Int64, _ linearPhone: (Float, Float, Float), _ rawPhone: (Float, Float, Float), _ rot9: [Float], _ gyro: (Float, Float, Float), _ pitchDeg: Float, _ rollDeg: Float, _ azimuthDeg: Float, _ gyroMagRadS: Float, _ measuredHz: Float, _ handheld: Bool) -> Void)?
    var onDetectedMode: ((TransportMode, Bool) -> Void)? // (mode, isEnter)

    private(set) var motionAuthorized = false
    private(set) var activityUpdatesActive = false
    private(set) var isDeviceUnlocked = true
    private var windowStartMs: Int64 = 0
    private var windowCount = 0
    private var measuredHz: Float = 0

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshAuthorization()
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isDeviceUnlocked = false }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isDeviceUnlocked = true }
        }
    }

    func refreshAuthorization() {
        motionAuthorized = CMMotionActivityManager.authorizationStatus() == .authorized
    }

    func startImu50Hz() {
        guard motionManager.isDeviceMotionAvailable else { return }
        if motionManager.isDeviceMotionActive { return }
        batcher.clear()
        motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
        let acc = batcher
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: imuQueue) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            let g = Double(CoordinateFrameMapper.gravityMs2)
            let lin = (Float(m.userAcceleration.x * g), Float(m.userAcceleration.y * g), Float(m.userAcceleration.z * g))
            let raw = (
                Float((m.userAcceleration.x + m.gravity.x) * g),
                Float((m.userAcceleration.y + m.gravity.y) * g),
                Float((m.userAcceleration.z + m.gravity.z) * g)
            )
            let r = m.attitude.rotationMatrix
            let rot9: [Float] = [
                Float(r.m11), Float(r.m12), Float(r.m13),
                Float(r.m21), Float(r.m22), Float(r.m23),
                Float(r.m31), Float(r.m32), Float(r.m33)
            ]
            let gx = Float(m.rotationRate.x)
            let gy = Float(m.rotationRate.y)
            let gz = Float(m.rotationRate.z)
            let gyroMag = sqrt(gx * gx + gy * gy + gz * gz)
            let handheld = gyroMag > 0.32
            let pitchDeg = Float(m.attitude.pitch * 180.0 / .pi)
            let rollDeg = Float(m.attitude.roll * 180.0 / .pi)
            let rawYawDeg = Float(-m.attitude.yaw * 180.0 / .pi)
            let azimuthDeg = ((rawYawDeg.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

            let packet = ImuRawPacket(
                nowMs: nowMs,
                linear: lin,
                raw: raw,
                rot9: rot9,
                gyro: (gx, gy, gz),
                pitchDeg: pitchDeg,
                rollDeg: rollDeg,
                azimuthDeg: azimuthDeg,
                gyroMag: gyroMag,
                handheld: handheld
            )
            // Batch 5 samples (~100 ms) per @MainActor hop to cut CPU wakeups 5x
            guard let batch = acc.push(packet) else { return }
            Task { @MainActor in
                for p in batch {
                    if self.windowStartMs == 0 { self.windowStartMs = p.nowMs }
                    self.windowCount += 1
                    let dt = p.nowMs - self.windowStartMs
                    if dt >= 1000 {
                        self.measuredHz = Float(self.windowCount * 1000) / Float(dt)
                        self.windowStartMs = p.nowMs
                        self.windowCount = 0
                    }
                    self.onImuSample?(p.nowMs, p.linear, p.raw, p.rot9, p.gyro, p.pitchDeg, p.rollDeg, p.azimuthDeg, p.gyroMag, self.measuredHz, p.handheld)
                }
            }
        }
    }

    func stopImu() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        batcher.clear()
    }

    func startActivityMonitoring() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        activityManager.startActivityUpdates(to: .main) { [weak self] act in
            guard let self, let act else { return }
            self.motionAuthorized = true
            self.activityUpdatesActive = true
            if act.automotive && act.confidence != .low {
                self.onDetectedMode?(.car, true)
            } else if act.cycling && act.confidence != .low {
                self.onDetectedMode?(.bicycle, true)
            } else if act.stationary || act.walking {
                self.onDetectedMode?(.car, false)
            }
        }
    }

    func stopActivityMonitoring() {
        activityManager.stopActivityUpdates()
        activityUpdatesActive = false
    }

    var batteryPercent: Int {
        let lvl = UIDevice.current.batteryLevel
        return lvl < 0 ? 100 : Int(round(lvl * 100))
    }

    var lowPowerModeEnabled: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}
