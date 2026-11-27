import Foundation
import CoreMotion
import UIKit
import TelematicsEngine

/// Owns 50 Hz CoreMotion CMDeviceMotion (gravity + userAcceleration + attitude rotationMatrix + 3-axis gyro)
/// plus low-power CMMotionActivityManager transitions (.automotive / .cycling / .stationary).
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

    var onImuSample: ((_ nowMs: Int64, _ linearPhone: (Float, Float, Float), _ rawPhone: (Float, Float, Float), _ rot9: [Float], _ gyro: (Float, Float, Float), _ pitchDeg: Float, _ rollDeg: Float, _ azimuthDeg: Float, _ gyroMagRadS: Float, _ measuredHz: Float, _ handheld: Bool) -> Void)?
    var onDetectedMode: ((TransportMode, Bool) -> Void)? // (mode, isEnter)

    private(set) var motionAuthorized = false
    private(set) var activityUpdatesActive = false
    private var windowStartMs: Int64 = 0
    private var windowCount = 0
    private var measuredHz: Float = 0

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshAuthorization()
    }

    func refreshAuthorization() {
        motionAuthorized = CMMotionActivityManager.authorizationStatus() == .authorized
    }

    func startImu50Hz() {
        guard motionManager.isDeviceMotionAvailable else { return }
        if motionManager.isDeviceMotionActive { motionManager.stopDeviceMotionUpdates() }
        motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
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

            Task { @MainActor in
                if self.windowStartMs == 0 { self.windowStartMs = nowMs }
                self.windowCount += 1
                let dt = nowMs - self.windowStartMs
                if dt >= 1000 {
                    self.measuredHz = Float(self.windowCount * 1000) / Float(dt)
                    self.windowStartMs = nowMs
                    self.windowCount = 0
                }
                self.onImuSample?(nowMs, lin, raw, rot9, (gx, gy, gz), pitchDeg, rollDeg, azimuthDeg, gyroMag, self.measuredHz, handheld)
            }
        }
    }

    func stopImu() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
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
