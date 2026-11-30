import Foundation
import Combine
import CoreLocation
import UIKit
import TelematicsEngine

@MainActor
final class LiveTelemetryModel: ObservableObject {
    @Published var stopPendingRemainingSec: Int = 0
    @Published var tripElapsedSec: Int = 0
    @Published var tripDistanceMiles: Float = 0
    @Published var maxSpeedMph: Float = 0
    @Published var liveScore = TripScoreBreakdown()
    @Published var frame = FrameMappingResult()
    @Published var gnss = GnssHealth()
    @Published var imuHz: Float = 0
    @Published var gyroMagRadS: Float = 0
    @Published var isHandheld: Bool = false
    @Published var liveWaveform: [ImuSample] = []
    @Published var liveEvents: [DrivingEvent] = []
    @Published var liveImpacts: [ImpactAnalysis] = []
    @Published var fsmLog: [FsmTransition] = []
    @Published var ringBufferFill: Int = 0
    let ringBufferCapacity: Int = 1500
    @Published var fifoBufferedSamples: Int = 0
    @Published var fifoBatchFlushes: Int = 0
    @Published var batteryPct: Int = 100
    @Published var sessionUptimeSec: Int = 0
}

@MainActor
final class TelematicsSdkStore: ObservableObject {
    let live = LiveTelemetryModel()

    @Published var config: SdkConfig
    @Published var permissions = PermissionState()
    @Published var tripState: TripState = .idle
    @Published var savedTrips: [TripRecord] = []
    @Published var tripPresets: [TripPreset] = []
    @Published var homeGeofence: HomeGeofenceConfig
    @Published var isGeofenceRegistered: Bool = false
    @Published var isSimulatingTrip: Bool = false
    @Published var isSyncingCloud: Bool = false
    @Published var isRefreshingConfig: Bool = false
    @Published var statusMessage: String?

    @Published var fifoBatchCapacity: Int = 100
    @Published var estimatedCpuWakeupsPerMin: Int = 12
    @Published var startupInitMs: Int = 0
    @Published var wakeLockDecisionLog: [String] = []
    @Published var remoteConfigSource: String = "Default"
    @Published var lastMotionSignal: String = "CoreMotion listening"
    @Published var motionPromptsActive: Bool = false

    private let locationPipeline = IOSLocationPipeline()
    private let motionPipeline = IOSMotionPipeline()
    private let notifier = IOSNotificationAndVoice()
    private let storage = TripStorageAndSync()

    private let ringBuffer = ImuRingBuffer(capacity: 1500)
    private let frameMapper = CoordinateFrameMapper()
    private let tripFsm = TripStateMachine()
    private let eventDetector = DrivingEventDetector()
    private let homeEvaluator = HomeDepartureEvaluator()

    private var currentTripId = ""
    private var tripStartTimeMs: Int64 = 0
    private var tripStartBatteryPct = 100
    private var lastTrackLat: Double?
    private var lastTrackLon: Double?
    private var lastDistFixMs: Int64 = 0
    private var lastTrackSampleMs: Int64 = 0
    private var lastCheckpointMs: Int64 = 0
    private var vertGSqSum: Double = 0
    private var vertGSampleCount: Int64 = 0
    private var tripTrack: [TrackPoint] = []
    private var tripEvents: [DrivingEvent] = []
    private var tripImpacts: [ImpactAnalysis] = []

    // Internal high-rate backing values published at ~12.5 Hz to LiveTelemetryModel
    private var rawFrame = FrameMappingResult()
    private var rawGnss = GnssHealth()
    private var rawImuHz: Float = 0
    private var rawGyroMagRadS: Float = 0
    private var rawIsHandheld: Bool = false
    private var rawDistanceMiles: Float = 0
    private var rawMaxSpeedMph: Float = 0
    private var rawFifoBuffered: Int = 0
    private var rawFifoFlushes: Int = 0

    private var simTask: Task<Void, Never>?
    private var uiTickerTask: Task<Void, Never>?
    private var wakeWatchdogTask: Task<Void, Never>?
    private var isAppActive: Bool = true
    private let bootDate = Date()

    init() {
        let initStart = Date()
        storage.bootstrapDefaultsFromBundleIfNeeded()
        let initialCfg = storage.loadBaseConfig()
        self.config = initialCfg
        self.remoteConfigSource = storage.hasCachedRemoteConfig ? "Cached" : "Default"
        self.homeGeofence = storage.loadHomeGeofence()
        _ = storage.recoverCheckpointIfAny()
        self.savedTrips = storage.loadAllTrips()
        self.tripPresets = storage.loadPresets()
        wireCallbacks()
        refreshAllState()
        self.startupInitMs = max(1, Int(Date().timeIntervalSince(initStart) * 1000))
        startUiTicker()
        Task {
            await refreshRemoteConfig(userInitiated: false)
            await syncPendingTripsAsync(userInitiated: false)
        }
    }

    private func startUiTicker() {
        guard isAppActive, uiTickerTask == nil else { return }
        uiTickerTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000) // ~12.5 Hz UI publish (foreground only)
                guard let self, self.isAppActive else { break }
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                self.publishLiveSnapshot(nowMs: nowMs, includeSlowFields: (tick % 12 == 0))
                tick &+= 1
            }
        }
    }

    private func stopUiTicker() {
        uiTickerTask?.cancel()
        uiTickerTask = nil
    }

    private func dropToDormantIfIdleAndBackground() {
        guard !isAppActive, tripFsm.state == .idle, !isSimulatingTrip else { return }
        wakeWatchdogTask?.cancel()
        wakeWatchdogTask = nil
        locationPipeline.dropToLowPowerWakeOnly()
        motionPipeline.stopImu()
    }

    private func armWakeWatchdog() {
        wakeWatchdogTask?.cancel()
        wakeWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000) // 120s verification window before returning to dormant
            guard !Task.isCancelled else { return }
            self?.dropToDormantIfIdleAndBackground()
        }
    }

    func onScenePhaseChanged(_ active: Bool) {
        isAppActive = active
        if active {
            wakeWatchdogTask?.cancel()
            wakeWatchdogTask = nil
            motionPipeline.startImu50Hz()
            locationPipeline.startHighAccuracyUpdates()
            startUiTicker()
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            publishLiveSnapshot(nowMs: nowMs, includeSlowFields: true)
        } else {
            stopUiTicker()
            dropToDormantIfIdleAndBackground()
        }
    }

    private func wireCallbacks() {
        locationPipeline.onAuthorizationChanged = { [weak self] _ in
            self?.refreshPermissions()
        }
        locationPipeline.onHomeRegionTransition = { [weak self] exited in
            guard let self else { return }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            if exited {
                self.homeEvaluator.onGeofenceExit(nowMs: nowMs)
                if self.config.autoDetectEnabled && !self.isSimulatingTrip {
                    self.locationPipeline.startHighAccuracyUpdates()
                    self.motionPipeline.startImu50Hz()
                    if !self.isAppActive && self.tripFsm.state == .idle {
                        self.armWakeWatchdog()
                    }
                }
            } else {
                self.homeEvaluator.onGeofenceEnter()
                self.dropToDormantIfIdleAndBackground()
            }
        }
        locationPipeline.onLocationUpdate = { [weak self] health, _ in
            guard let self, !self.isSimulatingTrip else { return }
            self.handleGnssUpdate(health, nowMs: health.lastFixTimestampMs)
        }
        motionPipeline.onImuSample = { [weak self] nowMs, lin, raw, rot9, gyro, pitchDeg, rollDeg, azimuthDeg, gyroMag, hz, handheld in
            guard let self, !self.isSimulatingTrip else { return }
            self.rawImuHz = hz
            self.rawGyroMagRadS = gyroMag
            self.rawIsHandheld = handheld
            self.handleImuSample(
                nowMs: nowMs,
                linear: lin,
                raw: raw,
                rot9: rot9,
                gyro: gyro,
                pitchDeg: pitchDeg,
                rollDeg: rollDeg,
                azimuthDeg: azimuthDeg,
                handheld: handheld
            )
        }
        motionPipeline.onDetectedMode = { [weak self] mode, isEnter in
            guard let self else { return }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            self.motionPromptsActive = self.config.motionPromptsEnabled && self.motionPipeline.activityUpdatesActive
            if mode == .car {
                if isEnter {
                    self.lastMotionSignal = "AUTOMOTIVE ENTER"
                    self.homeEvaluator.onVehicleActivityEnter(nowMs: nowMs)
                    if self.config.autoDetectEnabled && !self.isSimulatingTrip {
                        self.locationPipeline.startHighAccuracyUpdates()
                        self.motionPipeline.startImu50Hz()
                        if !self.isAppActive && self.tripFsm.state == .idle {
                            self.armWakeWatchdog()
                        }
                    }
                } else {
                    self.lastMotionSignal = "STATIONARY / EXIT"
                    self.homeEvaluator.onVehicleActivityExit()
                    self.dropToDormantIfIdleAndBackground()
                }
            } else if mode == .bicycle && isEnter {
                self.lastMotionSignal = "CYCLING ENTER"
                if self.config.autoDetectEnabled && !self.isSimulatingTrip {
                    self.locationPipeline.startHighAccuracyUpdates()
                    self.motionPipeline.startImu50Hz()
                    if !self.isAppActive && self.tripFsm.state == .idle {
                        self.armWakeWatchdog()
                    }
                }
            }
        }
    }

    func refreshAllState() {
        refreshPermissions()
        if config.motionPromptsEnabled {
            motionPipeline.startActivityMonitoring()
        }
        motionPromptsActive = config.motionPromptsEnabled && motionPipeline.motionAuthorized
        if config.autoDetectEnabled {
            locationPipeline.startPassiveWakeMonitors()
        }
        if isAppActive || tripFsm.state != .idle {
            motionPipeline.startImu50Hz()
            locationPipeline.startHighAccuracyUpdates()
        } else {
            locationPipeline.dropToLowPowerWakeOnly()
            motionPipeline.stopImu()
        }
        locationPipeline.syncHomeGeofence(config: homeGeofence)
        isGeofenceRegistered = locationPipeline.isGeofenceRegistered
        live.batteryPct = motionPipeline.batteryPercent
        updateFifoMetrics()
    }

    func refreshPermissions() {
        let st = locationPipeline.authStatus
        motionPipeline.refreshAuthorization()
        permissions.locationWhenInUse = (st == .authorizedWhenInUse || st == .authorizedAlways)
        permissions.locationAlways = (st == .authorizedAlways)
        permissions.motionActivityAuthorized = motionPipeline.motionAuthorized
        permissions.lowPowerModeEnabled = motionPipeline.lowPowerModeEnabled
        motionPromptsActive = config.motionPromptsEnabled && motionPipeline.motionAuthorized
        locationPipeline.syncHomeGeofence(config: homeGeofence)
        isGeofenceRegistered = locationPipeline.isGeofenceRegistered
        Task {
            await notifier.refreshStatus()
            permissions.notificationsAuthorized = notifier.notificationsAuthorized
        }
    }

    func requestLocationPermissions() {
        locationPipeline.requestAlways()
        notifier.requestPermission()
        motionPipeline.startActivityMonitoring()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.refreshPermissions()
        }
    }

    func startTripManual() {
        simTask?.cancel()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard tripFsm.manualStart(nowMs: nowMs) else { return }
        beginTripSession(nowMs: nowMs)
        locationPipeline.startHighAccuracyUpdates()
        motionPipeline.startImu50Hz()
        notifier.notifyRecordingStarted(label: config.activeTripLabel, mode: config.activeTransportMode, seatRole: config.defaultSeatRole)
        notifier.speakCue("Telematics recording started", enabled: config.voiceCuesEnabled)
        publishLiveSnapshot(nowMs: nowMs, includeSlowFields: true)
    }

    func startTripWithPreset(_ preset: TripPreset) {
        updatePolicy {
            $0.activeTripLabel = preset.label
            $0.activeTransportMode = preset.mode
            $0.defaultSeatRole = preset.seatRole
        }
        startTripManual()
        statusMessage = "Started \(preset.label)"
    }

    func stopTripManual() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard tripFsm.manualStop(nowMs: nowMs) else { return }
        let rec = finalizeCurrentTrip(nowMs: nowMs, isSimulated: false)
        tripFsm.markFinalized(nowMs: nowMs)
        persistAndUpload(rec)
        dropToDormantIfIdleAndBackground()
        publishLiveSnapshot(nowMs: nowMs, includeSlowFields: true)
    }

    func updatePolicy(_ transform: (inout SdkConfig) -> Void) {
        transform(&config)
        storage.saveConfig(config)
        if config.autoDetectEnabled {
            locationPipeline.startPassiveWakeMonitors()
            if isAppActive || tripFsm.state != .idle {
                locationPipeline.startHighAccuracyUpdates()
            }
        } else if tripFsm.state == .idle && !isAppActive {
            locationPipeline.dropToLowPowerWakeOnly()
        }
        if config.motionPromptsEnabled {
            motionPipeline.startActivityMonitoring()
        } else {
            motionPipeline.stopActivityMonitoring()
        }
        motionPromptsActive = config.motionPromptsEnabled && motionPipeline.motionAuthorized
        updateFifoMetrics()
    }

    private func updateFifoMetrics() {
        let cap = max(1, config.fifoBatchLatencyMs / 20)
        fifoBatchCapacity = max(1, cap)
        estimatedCpuWakeupsPerMin = switch config.fifoBatchLatencyMs {
        case 2000: 30
        case 500: 120
        default: 600
        }
    }

    func configureCloudSync(endpoint: String, passcode: String) {
        storage.saveCloudSettings(endpointUrl: endpoint, passcode: passcode)
        config.cloudEndpointUrl = storage.cloudEndpointUrl
        config.cloudPasscodeConfigured = !storage.cloudPasscode.isEmpty
        config.cloudUnlockUrl = storage.cloudUnlockUrl
        storage.saveConfig(config)
        statusMessage = "Cloud Sync updated"
        Task {
            await refreshRemoteConfig(userInitiated: true)
            await syncPendingTripsAsync(userInitiated: true)
        }
    }

    func saveHomeAddress(_ address: String) {
        Task {
            do {
                let cfg = try await storage.geocodeHomeAddress(address)
                storage.saveHomeGeofence(cfg)
                self.homeGeofence = cfg
                self.locationPipeline.syncHomeGeofence(config: cfg)
                self.isGeofenceRegistered = self.locationPipeline.isGeofenceRegistered
                self.statusMessage = "Home Departure Geofence armed (120m • >60s & >10 mph)"
            } catch {
                self.statusMessage = "Could not geocode address: \(error.localizedDescription)"
            }
        }
    }

    func setHomeGeofenceToCurrentLocation() {
        guard rawGnss.hasFix && (rawGnss.lat != 0 || rawGnss.lon != 0) else {
            statusMessage = "Waiting for valid GPS fix before setting Home geofence"
            return
        }
        let cfg = HomeGeofenceConfig(
            enabled: true,
            label: "Home (Current GPS)",
            lat: rawGnss.lat,
            lon: rawGnss.lon,
            radiusMeters: 120,
            minInVehicleSec: 60,
            minSpeedMph: 10
        )
        storage.saveHomeGeofence(cfg)
        homeGeofence = cfg
        locationPipeline.syncHomeGeofence(config: cfg)
        isGeofenceRegistered = locationPipeline.isGeofenceRegistered
        statusMessage = "Home Geofence set to current coordinates"
    }

    func refreshRemoteConfig(userInitiated: Bool) async {
        isRefreshingConfig = true
        defer { isRefreshingConfig = false }
        if let (merged, ver) = await storage.fetchRemoteConfig(base: config) {
            config = merged
            remoteConfigSource = "Cloud"
            storage.saveConfig(merged)
            updateFifoMetrics()
            if userInitiated { statusMessage = "Synced Remote Config v\(ver)" }
        } else if userInitiated {
            statusMessage = "Configure Cloud Sync URL & passcode first"
        }
    }

    func triggerImpactLab(isCrash: Bool) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let out = isCrash
            ? eventDetector.evaluateSyntheticImpact(nowMs: nowMs, peakG: 4.6, peakGyroRadS: 2.1, preSpeedMph: 36, postSpeedMph: 0, lat: rawGnss.lat, lon: rawGnss.lon)
            : eventDetector.evaluateSyntheticImpact(nowMs: nowMs, peakG: 4.5, peakGyroRadS: 8.9, preSpeedMph: rawGnss.speedMph, postSpeedMph: rawGnss.speedMph, lat: rawGnss.lat, lon: rawGnss.lon)
        let stampedEvents = attachWaveforms(out.newEvents)
        tripEvents.append(contentsOf: stampedEvents)
        tripImpacts.append(contentsOf: out.newImpacts)
        live.liveEvents = tripEvents.reversed()
        live.liveImpacts = tripImpacts.reversed()
        statusMessage = "Stage 2 Verdict: \(out.newImpacts.first?.verdict.label ?? "Done")"
    }

    func triggerWakeLockGateDemo() {
        wakeLockDecisionLog.append("HARD_BRAKE -> gated (0ms manual lock via allowlist)")
        wakeLockDecisionLog.append("POTENTIAL_IMPACT -> granted bounded 15s burst lock")
        if wakeLockDecisionLog.count > 10 {
            wakeLockDecisionLog.removeFirst(wakeLockDecisionLog.count - 10)
        }
        statusMessage = "WakeLock Gate Demo: Hard Brake=0ms, Impact=15s burst"
    }

    func runSimulatedDrive() {
        simTask?.cancel()
        isSimulatingTrip = true
        statusMessage = "Running 34s simulated drive..."
        let startMs = Int64(Date().timeIntervalSince1970 * 1000)
        _ = tripFsm.manualStart(nowMs: startMs)
        beginTripSession(nowMs: startMs)

        simTask = Task {
            let ticks = SimulatedDriveGenerator.buildScriptedTicks(startMs: startMs, hz: 25)
            let rot: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
            for tick in ticks {
                if Task.isCancelled { break }
                let tMs = startMs + Int64(tick.elapsedSec * 1000)
                self.rawGnss = tick.gnss
                self.rawImuHz = 25
                self.rawGyroMagRadS = tick.handheld ? 0.65 : 0.04
                self.rawIsHandheld = tick.handheld
                self.handleImuSample(
                    nowMs: tMs,
                    linear: tick.phoneLinear,
                    raw: tick.phoneRaw,
                    rot9: rot,
                    gyro: (0, 0, tick.handheld ? 0.55 : 0),
                    pitchDeg: 62,
                    rollDeg: 0,
                    azimuthDeg: 35,
                    handheld: tick.handheld,
                    simulatedScreenOn: tick.screenOn
                )
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            let endMs = startMs + 34_000
            _ = self.tripFsm.manualStop(nowMs: endMs)
            let rec = self.finalizeCurrentTrip(nowMs: endMs, isSimulated: true)
            self.tripFsm.markFinalized(nowMs: endMs)
            self.isSimulatingTrip = false
            self.persistAndUpload(rec)
            self.publishLiveSnapshot(nowMs: endMs, includeSlowFields: true)
        }
    }

    func updateTripMetadata(tripId: String, label: String, seatRole: SeatRole, mode: TransportMode) {
        guard let idx = savedTrips.firstIndex(where: { $0.id == tripId }) else { return }
        var updated = savedTrips[idx]
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.tripLabel = clean
        updated.seatRole = seatRole
        updated.transportMode = mode
        if updated.syncStatus == .synced {
            updated.syncStatus = .pendingUpload
        }
        upsertTripInMemory(updated)
        storage.persistTripAsync(updated)
        statusMessage = "Updated trip metadata"
        Task {
            let ok = await storage.uploadTrip(updated)
            self.setTripSyncStatusInMemory(tripId: tripId, status: ok ? .synced : .failed)
        }
    }

    func deleteTrip(_ id: String) {
        savedTrips.removeAll { $0.id == id }
        storage.deleteTripAsync(tripId: id)
        Task {
            _ = await storage.deleteCloudTrip(id: id)
        }
    }

    func syncPendingTrips() {
        Task {
            await syncPendingTripsAsync(userInitiated: true)
        }
    }

    func syncPendingTripsAsync(userInitiated: Bool) async {
        guard config.cloudSyncEnabled, config.cloudPasscodeConfigured else {
            if userInitiated { statusMessage = "Configure Cloud Sync URL & passcode first" }
            return
        }
        isSyncingCloud = true
        defer { isSyncingCloud = false }

        // 1. Push any local unsynced trips
        var uploadedCount = 0
        let pending = savedTrips.filter { $0.syncStatus != .synced }
        for trip in pending {
            let ok = await storage.uploadTrip(trip)
            if ok { uploadedCount += 1 }
            setTripSyncStatusInMemory(tripId: trip.id, status: ok ? .synced : .failed)
        }

        // 2. Pull missing trips & refresh metadata changes (e.g. [S20] labels) from Cloud summary
        let summaries = await storage.fetchCloudTripSummaries()
        let localById = Dictionary(uniqueKeysWithValues: savedTrips.map { ($0.id, $0) })
        var downloadedCount = 0
        var metadataUpdatedCount = 0

        for summary in summaries {
            if let existing = localById[summary.id] {
                if existing.syncStatus == .synced {
                    let nextLabel = summary.tripLabel ?? existing.tripLabel
                    let nextRole = summary.seatRole.flatMap(SeatRole.init(rawValue:)) ?? existing.seatRole
                    let nextMode = summary.transportMode.flatMap(TransportMode.init(rawValue:)) ?? existing.transportMode
                    if nextLabel != existing.tripLabel || nextRole != existing.seatRole || nextMode != existing.transportMode {
                        var patched = existing
                        patched.tripLabel = nextLabel
                        patched.seatRole = nextRole
                        patched.transportMode = nextMode
                        upsertTripInMemory(patched)
                        storage.persistTripAsync(patched)
                        metadataUpdatedCount += 1
                    }
                }
            } else if let remoteTrip = await storage.fetchCloudTrip(id: summary.id) {
                upsertTripInMemory(remoteTrip)
                storage.persistTripAsync(remoteTrip)
                downloadedCount += 1
            }
        }

        if userInitiated || downloadedCount > 0 || uploadedCount > 0 || metadataUpdatedCount > 0 {
            if downloadedCount > 0 || uploadedCount > 0 || metadataUpdatedCount > 0 {
                statusMessage = "Cloud sync complete: ↑\(uploadedCount) uploaded, ↓\(downloadedCount) pulled, \(metadataUpdatedCount) updated"
            } else {
                statusMessage = "Cloud & iPhone trips up to date (\(savedTrips.count) trips)"
            }
        }
    }

    private func upsertTripInMemory(_ trip: TripRecord) {
        var enriched = trip
        if enriched.rawPayloadBytes == 0, let raw = try? JSONEncoder().encode(enriched) {
            enriched.rawPayloadBytes = raw.count
            enriched.gzipPayloadBytes = max(1, Int(Double(raw.count) * 0.34))
            enriched.idempotentChunkCount = max(1, (raw.count + 16_383) / 16_384)
        }
        if let idx = savedTrips.firstIndex(where: { $0.id == enriched.id }) {
            savedTrips[idx] = enriched
        } else {
            savedTrips.append(enriched)
        }
        savedTrips.sort { $0.startTimeMs > $1.startTimeMs }
    }

    private func setTripSyncStatusInMemory(tripId: String, status: SyncStatus) {
        guard let idx = savedTrips.firstIndex(where: { $0.id == tripId }) else { return }
        var updated = savedTrips[idx]
        updated.syncStatus = status
        savedTrips[idx] = updated
        storage.persistTripAsync(updated)
    }

    private func attachWaveforms(_ events: [DrivingEvent]) -> [DrivingEvent] {
        events.map { ev in
            var copy = ev
            copy.waveformSnippet = ringBuffer.windowSamples(aroundMs: ev.timestampMs, halfWindowMs: 2500)
            return copy
        }
    }

    private func handleImuSample(
        nowMs: Int64,
        linear: (Float, Float, Float),
        raw: (Float, Float, Float),
        rot9: [Float],
        gyro: (Float, Float, Float),
        pitchDeg: Float,
        rollDeg: Float,
        azimuthDeg: Float,
        handheld: Bool,
        simulatedScreenOn: Bool? = nil
    ) {
        var mapped = frameMapper.map(
            linearPhone: linear,
            rawPhone: raw,
            rotMatrix9: rot9,
            gpsBearingDeg: rawGnss.hasFix ? rawGnss.bearingDeg : nil,
            gpsSpeedMps: rawGnss.speedMph * 0.44704,
            alpha: config.lowPassAlpha,
            engineMode: config.filterEngineMode
        )
        mapped.pitchDeg = pitchDeg
        mapped.rollDeg = rollDeg
        mapped.azimuthDeg = azimuthDeg
        rawFrame = mapped

        ringBuffer.push(ImuSample(
            timestampMs: nowMs,
            longG: mapped.filteredLongG,
            latG: mapped.filteredLatG,
            vertG: mapped.filteredVertG,
            rawLongG: mapped.rawLongG,
            rawLatG: mapped.rawLatG,
            rawVertG: mapped.rawVertG,
            rawPhoneX: raw.0 / CoordinateFrameMapper.gravityMs2,
            rawPhoneY: raw.1 / CoordinateFrameMapper.gravityMs2,
            rawPhoneZ: raw.2 / CoordinateFrameMapper.gravityMs2,
            rawTotalG: mapped.rawTotalG,
            gyroX: gyro.0, gyroY: gyro.1, gyroZ: gyro.2,
            speedMph: rawGnss.speedMph
        ))

        if config.fifoBatchLatencyMs > 0 {
            rawFifoBuffered += 1
            if rawFifoBuffered >= fifoBatchCapacity {
                rawFifoBuffered = 0
                rawFifoFlushes += 1
            }
        } else {
            rawFifoBuffered = 0
        }

        if tripFsm.state == .recording || tripFsm.state == .stopPending {
            let effectiveScreenOn = simulatedScreenOn ?? (!config.simulatedScreenOff && motionPipeline.isDeviceUnlocked && isAppActive)
            let out = eventDetector.processSample(
                nowMs: nowMs,
                longG: mapped.filteredLongG,
                latG: mapped.filteredLatG,
                rawTotalG: mapped.rawTotalG,
                gyroX: gyro.0,
                gyroY: gyro.1,
                gyroZ: gyro.2,
                speedMph: rawGnss.speedMph,
                lat: rawGnss.lat,
                lon: rawGnss.lon,
                screenOn: effectiveScreenOn,
                handheld: handheld,
                config: config
            )
            if !out.newEvents.isEmpty {
                tripEvents.append(contentsOf: attachWaveforms(out.newEvents))
            }
            if !out.newImpacts.isEmpty {
                tripImpacts.append(contentsOf: out.newImpacts)
            }
            vertGSqSum += Double(mapped.filteredVertG * mapped.filteredVertG)
            vertGSampleCount += 1

            if rawGnss.hasFix && nowMs - lastTrackSampleMs >= 900 {
                lastTrackSampleMs = nowMs
                let es = Float(max(0, nowMs - tripStartTimeMs)) / 1000.0
                tripTrack.append(TrackPoint(
                    es: es, ts: nowMs, lat: rawGnss.lat, lon: rawGnss.lon, alt: rawGnss.altitudeM,
                    sp: rawGnss.speedMph, br: rawGnss.bearingDeg, ac: rawGnss.accuracyMeters, sat: rawGnss.satellitesUsed,
                    lg: mapped.filteredLongG, lt: mapped.filteredLatG, vt: mapped.filteredVertG, rt: mapped.rawTotalG,
                    yw: gyro.2, sc: effectiveScreenOn, hh: handheld
                ))
            }
            if !isSimulatingTrip && nowMs - lastCheckpointMs >= 15_000 {
                lastCheckpointMs = nowMs
                storage.saveCheckpoint(buildSnapshot(nowMs: nowMs, isSimulated: false))
            }
        }
    }

    private func handleGnssUpdate(_ g: GnssHealth, nowMs: Int64) {
        rawGnss = g
        rawMaxSpeedMph = max(rawMaxSpeedMph, g.speedMph)
        let decision = homeEvaluator.evaluateLocation(
            nowMs: nowMs, lat: g.lat, lon: g.lon, speedMph: g.speedMph,
            accuracyM: g.accuracyMeters, config: homeGeofence, isIdle: tripFsm.state == .idle
        )
        let allowAutoStop = config.autoStopMode != .manualOnly && (config.autoStopNonCar || config.activeTransportMode == .car)
        let effectiveHystSec = config.autoStopMode == .manualOnly ? 0 : max(30, config.stopHysteresisSec)
        let effectiveAutoDetect = config.autoDetectEnabled && decision != .suppressEarlyAutoStart

        var transitioned: TripState?
        if config.autoDetectEnabled && decision == .triggerAutoRecord && tripFsm.manualStart(nowMs: nowMs) {
            transitioned = .recording
        } else {
            transitioned = tripFsm.onLocationUpdate(
                nowMs: nowMs, speedMph: g.speedMph, accuracyM: g.accuracyMeters,
                autoDetectEnabled: effectiveAutoDetect,
                stopHysteresisMs: Int64(effectiveHystSec) * 1000,
                autoStartVerifyMph: config.autoStartVerifyMph,
                allowAutoStop: allowAutoStop
            )
        }

        if transitioned == .recording && tripStartTimeMs == 0 {
            wakeWatchdogTask?.cancel()
            wakeWatchdogTask = nil
            beginTripSession(nowMs: nowMs)
            notifier.notifyRecordingStarted(label: config.activeTripLabel, mode: config.activeTransportMode, seatRole: config.defaultSeatRole)
            notifier.speakCue("Telematics recording started", enabled: config.voiceCuesEnabled)
        } else if transitioned == .finalizing {
            let rec = finalizeCurrentTrip(nowMs: nowMs, isSimulated: false)
            tripFsm.markFinalized(nowMs: nowMs)
            persistAndUpload(rec)
            dropToDormantIfIdleAndBackground()
        }

        let isLowSpeedMode = config.activeTransportMode != .car
        let maxAcc: Float = isLowSpeedMode ? 30 : 55
        let maxJumpM: Float = isLowSpeedMode ? 150 : 500
        let minStepM: Float = (isLowSpeedMode && g.speedMph < 0.7) ? 2.5 : 0.7
        let minDistSpd: Float = isLowSpeedMode ? 0.7 : 1.5
        if (tripFsm.state == .recording || tripFsm.state == .stopPending) && g.hasFix && g.accuracyMeters <= maxAcc {
            if let pLat = lastTrackLat, let pLon = lastTrackLon, g.speedMph >= minDistSpd {
                let m = HomeDepartureEvaluator.distanceMeters(lat1: pLat, lon1: pLon, lat2: g.lat, lon2: g.lon)
                let dtSec = lastDistFixMs > 0 ? Float(nowMs - lastDistFixMs) / 1000.0 : 0
                let plausibleRate = lastDistFixMs == 0 || (dtSec >= 0.4 && m / dtSec <= 45)
                if m >= minStepM && m <= maxJumpM && plausibleRate {
                    rawDistanceMiles += m / 1609.344
                }
            }
            lastTrackLat = g.lat
            lastTrackLon = g.lon
            lastDistFixMs = nowMs
        }
        if isAppActive {
            publishLiveSnapshot(nowMs: nowMs, includeSlowFields: true)
        }
    }

    private func beginTripSession(nowMs: Int64) {
        homeEvaluator.onTripStarted()
        tripFsm.resetTransitionsForNewTrip()
        currentTripId = String(UUID().uuidString.prefix(8)).lowercased()
        tripStartTimeMs = nowMs
        rawDistanceMiles = 0
        rawMaxSpeedMph = rawGnss.speedMph
        lastTrackLat = rawGnss.hasFix ? rawGnss.lat : nil
        lastTrackLon = rawGnss.hasFix ? rawGnss.lon : nil
        lastDistFixMs = 0
        lastTrackSampleMs = 0
        lastCheckpointMs = nowMs
        vertGSqSum = 0
        vertGSampleCount = 0
        tripTrack.removeAll()
        tripEvents.removeAll()
        tripImpacts.removeAll()
        frameMapper.reset()
        eventDetector.reset(nowMs: nowMs)
        tripStartBatteryPct = motionPipeline.batteryPercent
    }

    private func finalizeCurrentTrip(nowMs: Int64, isSimulated: Bool) -> TripRecord {
        let rec = buildSnapshot(nowMs: nowMs, isSimulated: isSimulated)
        tripStartTimeMs = 0
        lastTrackLat = nil
        lastTrackLon = nil
        return rec
    }

    private func currentDeviceTag() -> String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    private func buildSnapshot(nowMs: Int64, isSimulated: Bool) -> TripRecord {
        let durSec = max(1, Int(max(1000, nowMs - tripStartTimeMs) / 1000))
        let score = TripScorer.score(events: tripEvents, distanceMiles: rawDistanceMiles)
        let avgSpd = tripTrack.isEmpty ? 0 : tripTrack.map(\.sp).reduce(0, +) / Float(tripTrack.count)
        let avgAcc = tripTrack.isEmpty ? rawGnss.accuracyMeters : tripTrack.map(\.ac).reduce(0, +) / Float(tripTrack.count)
        let vertRms = vertGSampleCount > 0 ? Float(sqrt(vertGSqSum / Double(vertGSampleCount))) : 0
        let taggedLabel = TripDeviceLabel.ensureDeviceTag(label: config.activeTripLabel, deviceTag: currentDeviceTag())
        return TripRecord(
            id: currentTripId.isEmpty ? String(UUID().uuidString.prefix(8)).lowercased() : currentTripId,
            tripLabel: taggedLabel,
            seatRole: config.defaultSeatRole,
            transportMode: config.activeTransportMode,
            syncStatus: (config.cloudSyncEnabled && config.cloudPasscodeConfigured) ? .pendingUpload : .localOnly,
            startTimeMs: tripStartTimeMs,
            endTimeMs: nowMs,
            durationSec: durSec,
            distanceMiles: rawDistanceMiles,
            maxSpeedMph: rawMaxSpeedMph,
            avgSpeedMph: avgSpd,
            avgVertRmsG: vertRms,
            batteryDeltaPct: max(0, tripStartBatteryPct - motionPipeline.batteryPercent),
            avgAccuracyM: avgAcc,
            manualWakeLockMs: 0,
            rawPayloadBytes: 0,
            gzipPayloadBytes: 0,
            idempotentChunkCount: 0,
            isSimulated: isSimulated,
            score: score,
            events: tripEvents,
            impacts: tripImpacts,
            track: tripTrack,
            fsmLog: tripFsm.getTransitions()
        )
    }

    private func persistAndUpload(_ rec: TripRecord) {
        upsertTripInMemory(rec)
        storage.persistTripAsync(rec, clearCheckpoint: true)
        statusMessage = String(format: "Saved trip (%.2f mi • Score %d)", rec.distanceMiles, rec.score.overall)
        Task {
            let synced = await storage.uploadTrip(rec)
            self.setTripSyncStatusInMemory(tripId: rec.id, status: synced ? .synced : .failed)
            self.notifier.notifyTripCompleted(
                label: rec.tripLabel,
                distanceMi: rec.distanceMiles,
                durationSec: rec.durationSec,
                score: rec.score.overall,
                eventsCount: rec.events.count,
                synced: synced
            )
            self.notifier.speakCue("Trip saved", enabled: self.config.voiceCuesEnabled)
        }
    }

    private func publishLiveSnapshot(nowMs: Int64, includeSlowFields: Bool) {
        let stateNow = tripFsm.state
        if tripState != stateNow {
            tripState = stateNow
        }

        let effHyst = config.autoStopMode == .manualOnly ? 0 : max(30, config.stopHysteresisSec)
        let nextStopPending = tripFsm.stopPendingRemainingSec(nowMs: nowMs, stopHysteresisMs: Int64(effHyst) * 1000)
        if live.stopPendingRemainingSec != nextStopPending {
            live.stopPendingRemainingSec = nextStopPending
        }

        let nextElapsed = (tripStartTimeMs > 0 && stateNow != .idle) ? Int(max(0, nowMs - tripStartTimeMs) / 1000) : 0
        if live.tripElapsedSec != nextElapsed {
            live.tripElapsedSec = nextElapsed
        }

        live.tripDistanceMiles = rawDistanceMiles
        rawMaxSpeedMph = max(rawMaxSpeedMph, rawGnss.speedMph)
        live.maxSpeedMph = rawMaxSpeedMph
        live.frame = rawFrame
        live.gnss = rawGnss
        live.imuHz = rawImuHz
        live.gyroMagRadS = rawGyroMagRadS
        live.isHandheld = rawIsHandheld
        live.ringBufferFill = ringBuffer.count
        live.fifoBufferedSamples = rawFifoBuffered
        live.fifoBatchFlushes = rawFifoFlushes

        if includeSlowFields {
            live.liveScore = stateNow != .idle ? TripScorer.score(events: tripEvents, distanceMiles: rawDistanceMiles) : TripScoreBreakdown()
            live.liveEvents = tripEvents.reversed()
            live.liveImpacts = tripImpacts.reversed()
            live.fsmLog = tripFsm.getTransitions().reversed()
            live.batteryPct = motionPipeline.batteryPercent
            live.sessionUptimeSec = Int(Date().timeIntervalSince(bootDate))
        }

        live.liveWaveform = ringBuffer.snapshotLast(250)
    }
}
