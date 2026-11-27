import Foundation

public final class ImuRingBuffer {
    public let capacity: Int
    private var storage: [ImuSample] = []

    public init(capacity: Int = 1500) {
        self.capacity = capacity
        self.storage.reserveCapacity(capacity)
    }

    public var count: Int { storage.count }

    public func push(_ sample: ImuSample) {
        if storage.count >= capacity {
            storage.removeFirst()
        }
        storage.append(sample)
    }

    public func clear() {
        storage.removeAll(keepingCapacity: true)
    }

    public func snapshotLast(_ n: Int = 250) -> [ImuSample] {
        guard n < storage.count else { return storage }
        return Array(storage.suffix(n))
    }

    public func windowSamples(aroundMs centerMs: Int64, halfWindowMs: Int64 = 2500) -> [ImuSample] {
        let lo = centerMs - halfWindowMs
        let hi = centerMs + halfWindowMs
        return storage.filter { $0.timestampMs >= lo && $0.timestampMs <= hi }
    }
}

/// Maps CoreMotion gravity + userAcceleration into a vehicle coordinate frame (Longitudinal / Lateral / Vertical)
/// anchored to GNSS course when moving, then applies either Single-Pole or Adaptive Dual-Pole filtering.
public final class CoordinateFrameMapper {
    public static let gravityMs2: Float = 9.80665

    private var lockedCourseDeg: Float = 0
    private var hasLockedCourse: Bool = false
    private var s1Long: Float = 0
    private var s1Lat: Float = 0
    private var s1Vert: Float = 0
    private var s2Long: Float = 0
    private var s2Lat: Float = 0
    private var s2Vert: Float = 0

    public init() {}

    public func reset() {
        lockedCourseDeg = 0
        hasLockedCourse = false
        s1Long = 0; s1Lat = 0; s1Vert = 0
        s2Long = 0; s2Lat = 0; s2Vert = 0
    }

    /// Maps phone-frame linear acceleration using a 3x3 row-major rotation matrix (world ENU <- phone) and GPS bearing.
    public func map(
        linearPhone: (x: Float, y: Float, z: Float),
        rawPhone: (x: Float, y: Float, z: Float),
        rotMatrix9: [Float],
        gpsBearingDeg: Float?,
        gpsSpeedMps: Float,
        alpha: Float,
        engineMode: FilterEngineMode
    ) -> FrameMappingResult {
        var res = FrameMappingResult()
        res.phoneLinearX = linearPhone.x
        res.phoneLinearY = linearPhone.y
        res.phoneLinearZ = linearPhone.z

        let g = Self.gravityMs2
        let rawMag = sqrtf(rawPhone.x * rawPhone.x + rawPhone.y * rawPhone.y + rawPhone.z * rawPhone.z) / g
        res.rawTotalG = rawMag

        guard rotMatrix9.count == 9 else { return res }

        // World East, North, Up in m/s^2 -> G
        let eG = (rotMatrix9[0] * linearPhone.x + rotMatrix9[1] * linearPhone.y + rotMatrix9[2] * linearPhone.z) / g
        let nG = (rotMatrix9[3] * linearPhone.x + rotMatrix9[4] * linearPhone.y + rotMatrix9[5] * linearPhone.z) / g
        let uG = (rotMatrix9[6] * linearPhone.x + rotMatrix9[7] * linearPhone.y + rotMatrix9[8] * linearPhone.z) / g

        if let b = gpsBearingDeg, gpsSpeedMps >= 1.5 {
            lockedCourseDeg = b
            hasLockedCourse = true
        }
        let courseDeg = hasLockedCourse ? lockedCourseDeg : (gpsBearingDeg ?? 0)
        let theta = courseDeg * .pi / 180.0
        let sinT = sinf(theta)
        let cosT = cosf(theta)

        // Forward (Longitudinal) along heading, Lateral (+right), Vertical (+up)
        let rawLong = nG * cosT + eG * sinT
        let rawLat = eG * cosT - nG * sinT
        let rawVert = uG

        res.rawLongG = rawLong
        res.rawLatG = rawLat
        res.rawVertG = rawVert
        res.headingDeg = courseDeg
        res.headingLocked = hasLockedCourse

        let clampedAlpha = max(0.05, min(1.0, alpha))
        s1Long += clampedAlpha * (rawLong - s1Long)
        s1Lat += clampedAlpha * (rawLat - s1Lat)
        s1Vert += clampedAlpha * (rawVert - s1Vert)

        if engineMode == .adaptiveDualPole {
            let a2 = clampedAlpha * 0.72
            s2Long += a2 * (s1Long - s2Long)
            s2Lat += a2 * (s1Lat - s2Lat)
            s2Vert += a2 * (s1Vert - s2Vert)
            res.filteredLongG = s2Long
            res.filteredLatG = s2Lat
            res.filteredVertG = s2Vert
        } else {
            res.filteredLongG = s1Long
            res.filteredLatG = s1Lat
            res.filteredVertG = s1Vert
        }
        return res
    }
}
