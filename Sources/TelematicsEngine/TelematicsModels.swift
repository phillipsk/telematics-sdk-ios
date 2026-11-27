import Foundation

public enum TripState: String, Codable, CaseIterable, Sendable {
    case idle = "IDLE"
    case verifying = "VERIFYING"
    case recording = "RECORDING"
    case stopPending = "STOP_PENDING"
    case finalizing = "FINALIZING"

    public var label: String {
        switch self {
        case .idle: return "IDLE"
        case .verifying: return "VERIFYING"
        case .recording: return "RECORDING"
        case .stopPending: return "STOP PENDING"
        case .finalizing: return "FINALIZING"
        }
    }

    public var isWakeful: Bool { self != .idle }
}

public enum FilterEngineMode: String, Codable, CaseIterable, Sendable {
    case standardLowPass = "STANDARD_LOW_PASS"
    case adaptiveDualPole = "ADAPTIVE_DUAL_POLE"

    public var label: String {
        switch self {
        case .standardLowPass: return "Standard Low-Pass"
        case .adaptiveDualPole: return "Adaptive Dual-Pole"
        }
    }

    public var description: String {
        switch self {
        case .standardLowPass: return "Single-pole IIR low-pass smoothing (direct α response)"
        case .adaptiveDualPole: return "Cascaded dual-pole smoothing with high-frequency chatter suppression"
        }
    }
}

public enum WaveformMode: String, CaseIterable, Sendable {
    case vehicle = "Vehicle G"
    case rawPhone = "Raw Phone"
    case gyro = "Gyroscope"
    case filterCompare = "Raw vs Filtered"

    public var label: String { rawValue }
}

public enum AutoStopMode: String, Codable, CaseIterable, Sendable {
    case manualOnly = "MANUAL_ONLY"
    case smart5m = "SMART_5M"
    case quick90s = "QUICK_90S"

    public var label: String {
        switch self {
        case .manualOnly: return "Manual Only"
        case .smart5m: return "Smart 5m"
        case .quick90s: return "Quick 90s"
        }
    }

    public var hysteresisSec: Int {
        switch self {
        case .manualOnly: return 0
        case .smart5m: return 300
        case .quick90s: return 90
        }
    }
}

public enum EventType: String, Codable, CaseIterable, Sendable {
    case hardBrake = "HARD_BRAKE"
    case rapidAccel = "RAPID_ACCEL"
    case harshCornerLeft = "HARSH_CORNER_LEFT"
    case harshCornerRight = "HARSH_CORNER_RIGHT"
    case speeding = "SPEEDING"
    case distractionScreen = "DISTRACTION_SCREEN"
    case distractionHandheld = "DISTRACTION_HANDHELD"
    case potentialImpact = "POTENTIAL_IMPACT"

    public var displayName: String {
        switch self {
        case .hardBrake: return "Hard Brake"
        case .rapidAccel: return "Rapid Accel"
        case .harshCornerLeft: return "Harsh Left Turn"
        case .harshCornerRight: return "Harsh Right Turn"
        case .speeding: return "Speeding"
        case .distractionScreen: return "Screen-On Distraction"
        case .distractionHandheld: return "Handheld Phone Use"
        case .potentialImpact: return "Potential Impact"
        }
    }
}

public enum ImpactVerdict: String, Codable, Sendable {
    case potentialImpact = "POTENTIAL_IMPACT"
    case rejectedPhoneDrop = "REJECTED_PHONE_DROP"

    public var label: String {
        switch self {
        case .potentialImpact: return "Potential Vehicle Impact"
        case .rejectedPhoneDrop: return "Rejected (Phone Drop / No Δv)"
        }
    }
}

public enum SeatRole: String, Codable, CaseIterable, Sendable {
    case driver = "DRIVER"
    case frontPassenger = "FRONT_PASSENGER"
    case backseatPassenger = "BACKSEAT_PASSENGER"
    case unassigned = "UNASSIGNED"

    public var label: String {
        switch self {
        case .driver: return "Driver"
        case .frontPassenger: return "Front Passenger"
        case .backseatPassenger: return "Backseat Passenger"
        case .unassigned: return "Role TBD"
        }
    }

    public var shortLabel: String {
        switch self {
        case .driver: return "Driver"
        case .frontPassenger: return "Front Pass."
        case .backseatPassenger: return "Backseat"
        case .unassigned: return "Role TBD"
        }
    }
}

public enum SyncStatus: String, Codable, Sendable {
    case localOnly = "LOCAL_ONLY"
    case pendingUpload = "PENDING_UPLOAD"
    case synced = "SYNCED"
    case failed = "FAILED"

    public var label: String {
        switch self {
        case .localOnly: return "Local Only"
        case .pendingUpload: return "Sync Pending"
        case .synced: return "Cloud Synced"
        case .failed: return "Sync Retry Needed"
        }
    }
}

public enum TransportMode: String, Codable, CaseIterable, Sendable {
    case car = "CAR"
    case walk = "WALK"
    case bicycle = "BICYCLE"

    public var label: String {
        switch self {
        case .car: return "Car"
        case .walk: return "Walk"
        case .bicycle: return "Bicycle"
        }
    }
}

public struct TripPreset: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let group: String
    public let label: String
    public let mode: TransportMode
    public let seatRole: SeatRole
    public let plannedDate: String?

    public init(id: String, group: String, label: String, mode: TransportMode, seatRole: SeatRole, plannedDate: String? = nil) {
        self.id = id
        self.group = group
        self.label = label
        self.mode = mode
        self.seatRole = seatRole
        self.plannedDate = plannedDate
    }
}

public struct ImuSample: Codable, Equatable, Sendable {
    public let timestampMs: Int64
    public let longG: Float
    public let latG: Float
    public let vertG: Float
    public let rawLongG: Float
    public let rawLatG: Float
    public let rawVertG: Float
    public let rawPhoneX: Float
    public let rawPhoneY: Float
    public let rawPhoneZ: Float
    public let rawTotalG: Float
    public let gyroX: Float
    public let gyroY: Float
    public let gyroZ: Float
    public let speedMph: Float

    private enum CodingKeys: String, CodingKey {
        case timestampMs = "ts"
        case longG = "lg"
        case latG = "lt"
        case vertG = "vt"
        case rawLongG = "rlg"
        case rawLatG = "rlt"
        case rawVertG = "rvt"
        case rawPhoneX = "px"
        case rawPhoneY = "py"
        case rawPhoneZ = "pz"
        case rawTotalG = "rt"
        case gyroX = "gx"
        case gyroY = "gy"
        case gyroZ = "gz"
        case speedMph = "sp"
    }

    public init(
        timestampMs: Int64, longG: Float, latG: Float, vertG: Float,
        rawLongG: Float, rawLatG: Float, rawVertG: Float,
        rawPhoneX: Float, rawPhoneY: Float, rawPhoneZ: Float,
        rawTotalG: Float, gyroX: Float, gyroY: Float, gyroZ: Float, speedMph: Float
    ) {
        self.timestampMs = timestampMs; self.longG = longG; self.latG = latG; self.vertG = vertG
        self.rawLongG = rawLongG; self.rawLatG = rawLatG; self.rawVertG = rawVertG
        self.rawPhoneX = rawPhoneX; self.rawPhoneY = rawPhoneY; self.rawPhoneZ = rawPhoneZ
        self.rawTotalG = rawTotalG; self.gyroX = gyroX; self.gyroY = gyroY; self.gyroZ = gyroZ
        self.speedMph = speedMph
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.timestampMs = (try? c.decode(Int64.self, forKey: .timestampMs)) ?? 0
        self.longG = (try? c.decode(Float.self, forKey: .longG)) ?? 0
        self.latG = (try? c.decode(Float.self, forKey: .latG)) ?? 0
        self.vertG = (try? c.decode(Float.self, forKey: .vertG)) ?? 0
        self.rawLongG = (try? c.decodeIfPresent(Float.self, forKey: .rawLongG)) ?? 0
        self.rawLatG = (try? c.decodeIfPresent(Float.self, forKey: .rawLatG)) ?? 0
        self.rawVertG = (try? c.decodeIfPresent(Float.self, forKey: .rawVertG)) ?? 0
        self.rawPhoneX = (try? c.decodeIfPresent(Float.self, forKey: .rawPhoneX)) ?? 0
        self.rawPhoneY = (try? c.decodeIfPresent(Float.self, forKey: .rawPhoneY)) ?? 0
        self.rawPhoneZ = (try? c.decodeIfPresent(Float.self, forKey: .rawPhoneZ)) ?? 0
        self.rawTotalG = (try? c.decodeIfPresent(Float.self, forKey: .rawTotalG)) ?? 1
        self.gyroX = (try? c.decodeIfPresent(Float.self, forKey: .gyroX)) ?? 0
        self.gyroY = (try? c.decodeIfPresent(Float.self, forKey: .gyroY)) ?? 0
        self.gyroZ = (try? c.decodeIfPresent(Float.self, forKey: .gyroZ)) ?? 0
        self.speedMph = (try? c.decodeIfPresent(Float.self, forKey: .speedMph)) ?? 0
    }
}

public struct FrameMappingResult: Equatable, Sendable {
    public var phoneLinearX: Float = 0
    public var phoneLinearY: Float = 0
    public var phoneLinearZ: Float = 0
    public var rawLongG: Float = 0
    public var rawLatG: Float = 0
    public var rawVertG: Float = 0
    public var filteredLongG: Float = 0
    public var filteredLatG: Float = 0
    public var filteredVertG: Float = 0
    public var rawTotalG: Float = 1
    public var headingDeg: Float = 0
    public var azimuthDeg: Float = 0
    public var pitchDeg: Float = 0
    public var rollDeg: Float = 0
    public var headingLocked: Bool = false

    public init() {}
}

public struct GnssHealth: Equatable, Sendable {
    public var satellitesVisible: Int = 0
    public var satellitesUsed: Int = 0
    public var avgCn0DbHz: Float = 0
    public var accuracyMeters: Float = 999
    public var provider: String = "CoreLocation"
    public var hasFix: Bool = false
    public var lat: Double = 0
    public var lon: Double = 0
    public var speedMph: Float = 0
    public var bearingDeg: Float = 0
    public var altitudeM: Double = 0
    public var lastFixTimestampMs: Int64 = 0

    public init() {}
}

public struct DrivingEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let type: EventType
    public var displayName: String { type.displayName }
    public let timestampMs: Int64
    public let elapsedTripSec: Float
    public let peakValue: Float
    public let unit: String
    public let durationMs: Int64
    public let speedStartMph: Float
    public let speedEndMph: Float
    public let lat: Double
    public let lon: Double
    public let details: String
    public var waveformSnippet: [ImuSample]

    private enum CodingKeys: String, CodingKey {
        case id, type, timestampMs, elapsedTripSec, peakValue, unit, durationMs
        case speedStartMph, speedEndMph, lat, lon, details, waveformSnippet
    }

    public init(
        id: String, type: EventType, timestampMs: Int64, elapsedTripSec: Float,
        peakValue: Float, unit: String, durationMs: Int64,
        speedStartMph: Float, speedEndMph: Float, lat: Double, lon: Double,
        details: String, waveformSnippet: [ImuSample] = []
    ) {
        self.id = id; self.type = type; self.timestampMs = timestampMs
        self.elapsedTripSec = elapsedTripSec; self.peakValue = peakValue; self.unit = unit
        self.durationMs = durationMs; self.speedStartMph = speedStartMph; self.speedEndMph = speedEndMph
        self.lat = lat; self.lon = lon; self.details = details; self.waveformSnippet = waveformSnippet
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString.prefix(8).lowercased()
        let rawType = (try? c.decode(String.self, forKey: .type)) ?? EventType.hardBrake.rawValue
        self.type = EventType(rawValue: rawType) ?? .hardBrake
        self.timestampMs = (try? c.decodeIfPresent(Int64.self, forKey: .timestampMs)) ?? 0
        self.elapsedTripSec = (try? c.decodeIfPresent(Float.self, forKey: .elapsedTripSec)) ?? 0
        self.peakValue = (try? c.decodeIfPresent(Float.self, forKey: .peakValue)) ?? 0
        self.unit = (try? c.decodeIfPresent(String.self, forKey: .unit)) ?? ""
        self.durationMs = (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0
        self.speedStartMph = (try? c.decodeIfPresent(Float.self, forKey: .speedStartMph)) ?? 0
        self.speedEndMph = (try? c.decodeIfPresent(Float.self, forKey: .speedEndMph)) ?? 0
        self.lat = (try? c.decodeIfPresent(Double.self, forKey: .lat)) ?? 0
        self.lon = (try? c.decodeIfPresent(Double.self, forKey: .lon)) ?? 0
        self.details = (try? c.decodeIfPresent(String.self, forKey: .details)) ?? ""
        self.waveformSnippet = (try? c.decodeIfPresent([ImuSample].self, forKey: .waveformSnippet)) ?? []
    }
}

public struct ImpactAnalysis: Codable, Equatable, Sendable {
    public let timestampMs: Int64
    public let peakG: Float
    public let preSpeedMph: Float
    public let postSpeedMph: Float
    public let deltaVMph: Float
    public let peakGyroRadS: Float
    public let verdict: ImpactVerdict
    public let reason: String

    public init(
        timestampMs: Int64, peakG: Float, preSpeedMph: Float, postSpeedMph: Float,
        deltaVMph: Float, peakGyroRadS: Float, verdict: ImpactVerdict, reason: String
    ) {
        self.timestampMs = timestampMs; self.peakG = peakG
        self.preSpeedMph = preSpeedMph; self.postSpeedMph = postSpeedMph
        self.deltaVMph = deltaVMph; self.peakGyroRadS = peakGyroRadS
        self.verdict = verdict; self.reason = reason
    }
}

public struct TrackPoint: Codable, Equatable, Sendable {
    public let es: Float
    public let ts: Int64
    public let lat: Double
    public let lon: Double
    public let alt: Double
    public let sp: Float
    public let br: Float
    public let ac: Float
    public let sat: Int
    public let lg: Float
    public let lt: Float
    public let vt: Float
    public let rt: Float
    public let yw: Float
    public let sc: Bool
    public let hh: Bool

    public init(
        es: Float, ts: Int64, lat: Double, lon: Double, alt: Double,
        sp: Float, br: Float, ac: Float, sat: Int,
        lg: Float, lt: Float, vt: Float, rt: Float, yw: Float,
        sc: Bool, hh: Bool
    ) {
        self.es = es; self.ts = ts; self.lat = lat; self.lon = lon; self.alt = alt
        self.sp = sp; self.br = br; self.ac = ac; self.sat = sat
        self.lg = lg; self.lt = lt; self.vt = vt; self.rt = rt; self.yw = yw
        self.sc = sc; self.hh = hh
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.es = (try? c.decodeIfPresent(Float.self, forKey: .es)) ?? 0
        self.ts = (try? c.decodeIfPresent(Int64.self, forKey: .ts)) ?? 0
        self.lat = (try? c.decodeIfPresent(Double.self, forKey: .lat)) ?? 0
        self.lon = (try? c.decodeIfPresent(Double.self, forKey: .lon)) ?? 0
        self.alt = (try? c.decodeIfPresent(Double.self, forKey: .alt)) ?? 0
        self.sp = (try? c.decodeIfPresent(Float.self, forKey: .sp)) ?? 0
        self.br = (try? c.decodeIfPresent(Float.self, forKey: .br)) ?? 0
        self.ac = (try? c.decodeIfPresent(Float.self, forKey: .ac)) ?? 0
        self.sat = (try? c.decodeIfPresent(Int.self, forKey: .sat)) ?? 0
        self.lg = (try? c.decodeIfPresent(Float.self, forKey: .lg)) ?? 0
        self.lt = (try? c.decodeIfPresent(Float.self, forKey: .lt)) ?? 0
        self.vt = (try? c.decodeIfPresent(Float.self, forKey: .vt)) ?? 0
        self.rt = (try? c.decodeIfPresent(Float.self, forKey: .rt)) ?? 1
        self.yw = (try? c.decodeIfPresent(Float.self, forKey: .yw)) ?? 0
        self.sc = (try? c.decodeIfPresent(Bool.self, forKey: .sc)) ?? false
        self.hh = (try? c.decodeIfPresent(Bool.self, forKey: .hh)) ?? false
    }
}

public struct FsmTransition: Codable, Equatable, Sendable {
    public let ts: Int64
    public let from: TripState
    public let to: TripState
    public let reason: String

    public init(ts: Int64, from: TripState, to: TripState, reason: String) {
        self.ts = ts; self.from = from; self.to = to; self.reason = reason
    }
}

public struct TripScoreBreakdown: Codable, Equatable, Sendable {
    public var overall: Int = 100
    public var braking: Int = 100
    public var acceleration: Int = 100
    public var cornering: Int = 100
    public var speeding: Int = 100
    public var distraction: Int = 100
    public var smoothness: Int = 100

    public init(overall: Int = 100, braking: Int = 100, acceleration: Int = 100, cornering: Int = 100, speeding: Int = 100, distraction: Int = 100, smoothness: Int = 100) {
        self.overall = overall; self.braking = braking; self.acceleration = acceleration
        self.cornering = cornering; self.speeding = speeding; self.distraction = distraction
        self.smoothness = smoothness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.overall = (try? c.decodeIfPresent(Int.self, forKey: .overall)) ?? 100
        self.braking = (try? c.decodeIfPresent(Int.self, forKey: .braking)) ?? 100
        self.acceleration = (try? c.decodeIfPresent(Int.self, forKey: .acceleration)) ?? 100
        self.cornering = (try? c.decodeIfPresent(Int.self, forKey: .cornering)) ?? 100
        self.speeding = (try? c.decodeIfPresent(Int.self, forKey: .speeding)) ?? 100
        self.distraction = (try? c.decodeIfPresent(Int.self, forKey: .distraction)) ?? 100
        self.smoothness = (try? c.decodeIfPresent(Int.self, forKey: .smoothness)) ?? 100
    }
}

public struct TripRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var tripLabel: String
    public var seatRole: SeatRole
    public var transportMode: TransportMode
    public var syncStatus: SyncStatus
    public let startTimeMs: Int64
    public let endTimeMs: Int64
    public let durationSec: Int
    public let distanceMiles: Float
    public let maxSpeedMph: Float
    public let avgSpeedMph: Float
    public let avgVertRmsG: Float
    public let batteryDeltaPct: Int
    public let avgAccuracyM: Float
    public let manualWakeLockMs: Int64
    public var rawPayloadBytes: Int
    public var gzipPayloadBytes: Int
    public var idempotentChunkCount: Int
    public let isSimulated: Bool
    public let score: TripScoreBreakdown
    public let events: [DrivingEvent]
    public let impacts: [ImpactAnalysis]
    public let track: [TrackPoint]
    public let fsmLog: [FsmTransition]

    public init(
        id: String, tripLabel: String, seatRole: SeatRole, transportMode: TransportMode,
        syncStatus: SyncStatus, startTimeMs: Int64, endTimeMs: Int64, durationSec: Int,
        distanceMiles: Float, maxSpeedMph: Float, avgSpeedMph: Float, avgVertRmsG: Float,
        batteryDeltaPct: Int, avgAccuracyM: Float, manualWakeLockMs: Int64,
        rawPayloadBytes: Int, gzipPayloadBytes: Int, idempotentChunkCount: Int,
        isSimulated: Bool, score: TripScoreBreakdown, events: [DrivingEvent],
        impacts: [ImpactAnalysis], track: [TrackPoint], fsmLog: [FsmTransition]
    ) {
        self.id = id; self.tripLabel = tripLabel; self.seatRole = seatRole; self.transportMode = transportMode
        self.syncStatus = syncStatus; self.startTimeMs = startTimeMs; self.endTimeMs = endTimeMs
        self.durationSec = durationSec; self.distanceMiles = distanceMiles; self.maxSpeedMph = maxSpeedMph
        self.avgSpeedMph = avgSpeedMph; self.avgVertRmsG = avgVertRmsG; self.batteryDeltaPct = batteryDeltaPct
        self.avgAccuracyM = avgAccuracyM; self.manualWakeLockMs = manualWakeLockMs
        self.rawPayloadBytes = rawPayloadBytes; self.gzipPayloadBytes = gzipPayloadBytes
        self.idempotentChunkCount = idempotentChunkCount; self.isSimulated = isSimulated
        self.score = score; self.events = events; self.impacts = impacts
        self.track = track; self.fsmLog = fsmLog
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.tripLabel = (try? c.decodeIfPresent(String.self, forKey: .tripLabel)) ?? ""
        self.seatRole = SeatRole(rawValue: (try? c.decodeIfPresent(String.self, forKey: .seatRole)) ?? "") ?? .unassigned
        self.transportMode = TransportMode(rawValue: (try? c.decodeIfPresent(String.self, forKey: .transportMode)) ?? "") ?? .car
        self.syncStatus = SyncStatus(rawValue: (try? c.decodeIfPresent(String.self, forKey: .syncStatus)) ?? "") ?? .synced
        self.startTimeMs = (try? c.decodeIfPresent(Int64.self, forKey: .startTimeMs)) ?? 0
        self.endTimeMs = (try? c.decodeIfPresent(Int64.self, forKey: .endTimeMs)) ?? 0
        self.durationSec = (try? c.decodeIfPresent(Int.self, forKey: .durationSec)) ?? 0
        self.distanceMiles = (try? c.decodeIfPresent(Float.self, forKey: .distanceMiles)) ?? 0
        self.maxSpeedMph = (try? c.decodeIfPresent(Float.self, forKey: .maxSpeedMph)) ?? 0
        self.avgSpeedMph = (try? c.decodeIfPresent(Float.self, forKey: .avgSpeedMph)) ?? 0
        self.avgVertRmsG = (try? c.decodeIfPresent(Float.self, forKey: .avgVertRmsG)) ?? 0
        self.batteryDeltaPct = (try? c.decodeIfPresent(Int.self, forKey: .batteryDeltaPct)) ?? 0
        self.avgAccuracyM = (try? c.decodeIfPresent(Float.self, forKey: .avgAccuracyM)) ?? 0
        self.manualWakeLockMs = (try? c.decodeIfPresent(Int64.self, forKey: .manualWakeLockMs)) ?? 0
        self.rawPayloadBytes = (try? c.decodeIfPresent(Int.self, forKey: .rawPayloadBytes)) ?? 0
        self.gzipPayloadBytes = (try? c.decodeIfPresent(Int.self, forKey: .gzipPayloadBytes)) ?? 0
        self.idempotentChunkCount = (try? c.decodeIfPresent(Int.self, forKey: .idempotentChunkCount)) ?? 0
        self.isSimulated = (try? c.decodeIfPresent(Bool.self, forKey: .isSimulated)) ?? false
        self.score = (try? c.decodeIfPresent(TripScoreBreakdown.self, forKey: .score)) ?? TripScoreBreakdown()
        self.events = (try? c.decodeIfPresent([DrivingEvent].self, forKey: .events)) ?? []
        self.impacts = (try? c.decodeIfPresent([ImpactAnalysis].self, forKey: .impacts)) ?? []
        self.track = (try? c.decodeIfPresent([TrackPoint].self, forKey: .track)) ?? []
        self.fsmLog = (try? c.decodeIfPresent([FsmTransition].self, forKey: .fsmLog)) ?? []
    }
}

public struct SdkConfig: Codable, Equatable, Sendable {
    public var autoDetectEnabled: Bool = true
    public var motionPromptsEnabled: Bool = true
    public var autoStartVerifyMph: Float = 10
    public var autoStopMode: AutoStopMode = .smart5m
    public var stopHysteresisSec: Int = 300
    public var autoStopNonCar: Bool = false
    public var voiceCuesEnabled: Bool = false
    public var simulatedScreenOff: Bool = false
    public var fifoBatchLatencyMs: Int = 0
    public var legacyWakeLockEnabled: Bool = false
    public var remoteConfigVersion: Int = 0
    public var filterEngineMode: FilterEngineMode = .standardLowPass
    public var lowPassAlpha: Float = 0.22
    public var hardBrakeG: Float = 0.35
    public var rapidAccelG: Float = 0.30
    public var harshCornerG: Float = 0.35
    public var speedingLimitMph: Float = 70
    public var impactThresholdG: Float = 3.5
    public var defaultSeatRole: SeatRole = .frontPassenger
    public var activeTransportMode: TransportMode = .car
    public var activeTripLabel: String = "Outbound Drive"
    public var cloudSyncEnabled: Bool = true
    public var cloudEndpointUrl: String = ""
    public var cloudPasscodeConfigured: Bool = false
    public var cloudUnlockUrl: String = ""

    public init() {}
}

public struct PermissionState: Equatable, Sendable {
    public var locationWhenInUse: Bool = false
    public var locationAlways: Bool = false
    public var motionActivityAuthorized: Bool = false
    public var notificationsAuthorized: Bool = false
    public var lowPowerModeEnabled: Bool = false

    public var allCarReady: Bool {
        locationWhenInUse && locationAlways && motionActivityAuthorized && notificationsAuthorized
    }

    public init() {}
}

public enum TripDeviceLabel {
    private static let trailingTagPattern = try! NSRegularExpression(pattern: #"\s*\[([A-Za-z0-9 _-]{2,16})\]$"#)

    public static func extractDeviceTag(from label: String) -> String? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = trailingTagPattern.firstMatch(in: trimmed, range: nsRange),
              let tagRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        let raw = trimmed[tagRange].trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.caseInsensitiveCompare("iOS") == .orderedSame {
            return "iPhone"
        }
        return raw.isEmpty ? nil : raw
    }

    public static func stripDeviceTag(from label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = trailingTagPattern.firstMatch(in: trimmed, range: nsRange),
              let fullRange = Range(match.range(at: 0), in: trimmed) else {
            return trimmed
        }
        return String(trimmed[..<fullRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func ensureDeviceTag(label: String, deviceTag: String) -> String {
        let cleanTag = deviceTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = stripDeviceTag(from: label)
        if let existing = extractDeviceTag(from: label) {
            return base.isEmpty ? "[\(existing)]" : "\(base) [\(existing)]"
        }
        guard !cleanTag.isEmpty else {
            return base.isEmpty ? "Trip" : base
        }
        return base.isEmpty ? "Trip [\(cleanTag)]" : "\(base) [\(cleanTag)]"
    }
}
