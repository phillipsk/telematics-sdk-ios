import XCTest
@testable import TelematicsEngine

final class TelematicsEngineTests: XCTestCase {

    func testCoordinateFrameRotationStaysInvariantForFlatMount() {
        let mapper = CoordinateFrameMapper()
        let identityRot: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        // Heading East (90 deg), pure forward accel in East axis (+4.9 m/s^2 = +0.5g)
        let out = mapper.map(
            linearPhone: (x: 4.903325, y: 0, z: 0),
            rawPhone: (x: 4.903325, y: 0, z: 9.80665),
            rotMatrix9: identityRot,
            gpsBearingDeg: 90,
            gpsSpeedMps: 12,
            alpha: 1.0,
            engineMode: .standardLowPass
        )
        XCTAssertTrue(out.headingLocked)
        XCTAssertEqual(out.filteredLongG, 0.5, accuracy: 0.01)
        XCTAssertEqual(out.filteredLatG, 0.0, accuracy: 0.01)
    }

    func testTripStateMachineManualOnlyNeverAutoStops() {
        let fsm = TripStateMachine()
        XCTAssertTrue(fsm.manualStart(nowMs: 1_000))
        XCTAssertEqual(fsm.state, .recording)
        let next = fsm.onLocationUpdate(
            nowMs: 400_000,
            speedMph: 0,
            accuracyM: 5,
            autoDetectEnabled: true,
            stopHysteresisMs: 0,
            allowAutoStop: false
        )
        XCTAssertNil(next)
        XCTAssertEqual(fsm.state, .recording)
    }

    func testStage2ImpactSeparatesPhoneDropFromCrash() {
        let detector = DrivingEventDetector()
        let drop = detector.evaluateSyntheticImpact(nowMs: 1_000, peakG: 4.5, peakGyroRadS: 8.9, preSpeedMph: 0, postSpeedMph: 0, lat: 37.7749, lon: -122.4194)
        XCTAssertEqual(drop.newImpacts.first?.verdict, .rejectedPhoneDrop)
        XCTAssertTrue(drop.newEvents.isEmpty)

        let crash = detector.evaluateSyntheticImpact(nowMs: 2_000, peakG: 4.6, peakGyroRadS: 2.1, preSpeedMph: 36, postSpeedMph: 0, lat: 37.7749, lon: -122.4194)
        XCTAssertEqual(crash.newImpacts.first?.verdict, .potentialImpact)
        XCTAssertEqual(crash.newEvents.count, 1)
    }

    func testHomeDepartureRequiresOver60sAndOver10Mph() {
        let evaluator = HomeDepartureEvaluator()
        let cfg = HomeGeofenceConfig(enabled: true, lat: 37.7749, lon: -122.4194, radiusMeters: 120, minInVehicleSec: 60, minSpeedMph: 10)
        let t0: Int64 = 100_000
        // Inside suppresses early auto-start
        XCTAssertEqual(evaluator.evaluateLocation(nowMs: t0, lat: 37.7749, lon: -122.4194, speedMph: 0, accuracyM: 5, config: cfg, isIdle: true), .suppressEarlyAutoStart)
        evaluator.onVehicleActivityEnter(nowMs: t0 + 1_000)
        // Only 30s -> still suppressed
        XCTAssertEqual(evaluator.evaluateLocation(nowMs: t0 + 30_000, lat: 37.7778, lon: -122.4194, speedMph: 22, accuracyM: 5, config: cfg, isIdle: true), .suppressEarlyAutoStart)
        // > 60s and > 10 mph -> trigger
        XCTAssertEqual(evaluator.evaluateLocation(nowMs: t0 + 65_000, lat: 37.7783, lon: -122.4194, speedMph: 18, accuracyM: 5, config: cfg, isIdle: true), .triggerAutoRecord)
        // Consumed until returning home
        XCTAssertEqual(evaluator.evaluateLocation(nowMs: t0 + 66_000, lat: 37.7788, lon: -122.4194, speedMph: 24, accuracyM: 5, config: cfg, isIdle: true), .none)
    }

    func testLocationSpeedArbitratorDerivesSpeedWhenNegativeCourseSpeed() {
        let arb = LocationSpeedArbitrator()
        let t0: Int64 = 1_000_000
        _ = arb.resolveSpeedMph(nowMs: t0, lat: 37.7749, lon: -122.4194, accuracyM: 8, reportedSpeedMps: -1)
        let spd = arb.resolveSpeedMph(nowMs: t0 + 5_000, lat: 37.7755, lon: -122.4194, accuracyM: 8, reportedSpeedMps: -1)
        XCTAssertGreaterThan(spd, 20)
        XCTAssertLessThan(spd, 45)
    }

    func testRemoteConfigParserHandlesAutoStopMode() throws {
        let json = #"{"version":4,"autoStartVerifyMph":14,"autoStopMode":"MANUAL_ONLY","stopHysteresisSec":300,"filterEngineMode":"ADAPTIVE_DUAL_POLE"}"#
        let data = try XCTUnwrap(json.data(using: .utf8))
        let res = RemoteConfigParser.apply(jsonData: data, to: SdkConfig())
        XCTAssertNotNil(res)
        XCTAssertEqual(res?.1, 4)
        XCTAssertEqual(res?.0.autoStopMode, .manualOnly)
        XCTAssertEqual(res?.0.stopHysteresisSec, 0)
        XCTAssertEqual(res?.0.filterEngineMode, .adaptiveDualPole)
    }

    func testCrossPlatformAndroidTripDecodingAndExporters() throws {
        let androidTripJson = """
        {
          "id": "e478dfbc",
          "tripLabel": "Sample Cross-Platform Drive",
          "seatRole": "FRONT_PASSENGER",
          "transportMode": "CAR",
          "syncStatus": "SYNCED",
          "startTimeMs": 1795716154684,
          "endTimeMs": 1795716254684,
          "durationSec": 100,
          "distanceMiles": 7.66,
          "maxSpeedMph": 63.8,
          "avgSpeedMph": 34.2,
          "avgVertRmsG": 0.042,
          "batteryDeltaPct": 1,
          "avgAccuracyM": 4.2,
          "manualWakeLockMs": 0,
          "isSimulated": false,
          "score": {"overall": 93, "braking": 98, "acceleration": 98, "cornering": 100, "speeding": 100, "distraction": 70, "smoothness": 99},
          "events": [
            {
              "id": "ev1",
              "type": "HARD_BRAKE",
              "timestampMs": 1795716181813,
              "elapsedTripSec": 27.1,
              "peakValue": 0.42,
              "unit": "g",
              "durationMs": 450,
              "speedStartMph": 32.0,
              "speedEndMph": 12.5,
              "lat": 37.7749,
              "lon": -122.4194,
              "details": "Decelerated 0.42g for 450ms",
              "waveformSnippet": [
                {"ts": 1795716181000, "lg": -0.42, "lt": 0.05, "vt": 0.01, "rt": 1.02, "gx": 0.1, "gy": 0.2, "gz": 0.3, "sp": 28.0}
              ]
            }
          ],
          "impacts": [],
          "track": [
            {"es": 0.0, "ts": 1795716154727, "lat": 37.7749, "lon": -122.4194, "alt": 10.0, "sp": 25.0, "br": 90.0, "ac": 4.0, "sat": 14, "lg": 0.1, "lt": 0.0, "vt": 0.0, "rt": 1.0, "yw": 0.0, "sc": false, "hh": false}
          ],
          "fsmLog": [
            {"ts": 1795716154684, "from": "IDLE", "to": "RECORDING", "reason": "Manual trip start"}
          ]
        }
        """
        let data = try XCTUnwrap(androidTripJson.data(using: .utf8))
        let trip = try JSONDecoder().decode(TripRecord.self, from: data)
        XCTAssertEqual(trip.id, "e478dfbc")
        XCTAssertEqual(trip.events.first?.displayName, "Hard Brake")
        XCTAssertEqual(trip.events.first?.waveformSnippet.count, 1)
        XCTAssertEqual(trip.track.count, 1)

        let csv = TripExporter.serializeCsv(trip)
        XCTAssertTrue(csv.contains("# Trip ID,e478dfbc"))
        XCTAssertTrue(csv.contains("37.774900,-122.419400,25.00"))

        let gpx = TripExporter.serializeGpx(trip)
        XCTAssertTrue(gpx.contains("<gpx version=\"1.1\""))
        XCTAssertTrue(gpx.contains("<wpt lat=\"37.774900\" lon=\"-122.419400\">"))

        let idsData = try XCTUnwrap(#"[{"id":"e478dfbc"},{"id":"ios11223"}]"#.data(using: .utf8))
        XCTAssertEqual(TripCloudCodec.parseTripIds(from: idsData), ["e478dfbc", "ios11223"])
    }

    func testDeviceTagExtractStripAndEnsure() {
        XCTAssertEqual(TripDeviceLabel.extractDeviceTag(from: "Outbound Drive [S20]"), "S20")
        XCTAssertEqual(TripDeviceLabel.extractDeviceTag(from: "Outbound Drive [S23]"), "S23")
        XCTAssertEqual(TripDeviceLabel.extractDeviceTag(from: "Outbound Drive [iPhone]"), "iPhone")
        XCTAssertEqual(TripDeviceLabel.extractDeviceTag(from: "Legacy Drive [iOS]"), "iPhone")
        XCTAssertNil(TripDeviceLabel.extractDeviceTag(from: "Untagged Drive"))

        XCTAssertEqual(TripDeviceLabel.stripDeviceTag(from: "Outbound Drive [S20]"), "Outbound Drive")
        XCTAssertEqual(TripDeviceLabel.ensureDeviceTag(label: "Return Drive", deviceTag: "iPhone"), "Return Drive [iPhone]")
        XCTAssertEqual(TripDeviceLabel.ensureDeviceTag(label: "Outbound Drive [S20]", deviceTag: "iPhone"), "Outbound Drive [S20]")
        XCTAssertEqual(TripDeviceLabel.ensureDeviceTag(label: "Legacy [iOS]", deviceTag: "iPhone"), "Legacy [iPhone]")
    }

    func testCloudTripSummariesParsing() throws {
        let json = """
        [
          {"id":"a94032b7","tripLabel":"Return Drive [S20]","seatRole":"FRONT_PASSENGER","transportMode":"CAR"},
          {"id":"9f8f0557","tripLabel":"Outbound Drive [S23]"}
        ]
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let summaries = TripCloudCodec.parseTripSummaries(from: data)
        XCTAssertEqual(summaries.count, 2)
        XCTAssertEqual(summaries[0].tripLabel, "Return Drive [S20]")
        XCTAssertEqual(summaries[0].seatRole, "FRONT_PASSENGER")
        XCTAssertEqual(summaries[1].id, "9f8f0557")
    }

    func testLargeTrackExporterPerformance() {
        let track = (0..<1500).map { idx in
            TrackPoint(
                es: Float(idx), ts: 1_795_716_000_000 + Int64(idx) * 1000,
                lat: 37.7749 + Double(idx) * 0.0001, lon: -122.4194 - Double(idx) * 0.0001, alt: 12.0,
                sp: 35.0, br: 90.0, ac: 5.0, sat: 12,
                lg: 0.05, lt: -0.02, vt: 0.01, rt: 1.0, yw: 0.01, sc: false, hh: false
            )
        }
        let trip = TripRecord(
            id: "perf1500", tripLabel: "Perf Route [iPhone]", seatRole: .frontPassenger, transportMode: .car,
            syncStatus: .synced, startTimeMs: 1_795_716_000_000, endTimeMs: 1_795_717_500_000,
            durationSec: 1500, distanceMiles: 12.5, maxSpeedMph: 65, avgSpeedMph: 35, avgVertRmsG: 0.04,
            batteryDeltaPct: 2, avgAccuracyM: 5, manualWakeLockMs: 0, rawPayloadBytes: 0, gzipPayloadBytes: 0,
            idempotentChunkCount: 0, isSimulated: false, score: TripScoreBreakdown(),
            events: [], impacts: [], track: track, fsmLog: []
        )
        let start = Date()
        let csv = TripExporter.serializeCsv(trip)
        let gpx = TripExporter.serializeGpx(trip)
        let json = TripExporter.serializePrettyJson(trip)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(csv.count, 50_000)
        XCTAssertGreaterThan(gpx.count, 50_000)
        XCTAssertGreaterThan(json.count, 100_000)
        XCTAssertLessThan(elapsed, 0.5, "1500-pt CSV+GPX+JSON export took \(elapsed)s")
    }

    func testLiveStage1AndStage2ImpactInProcessSample() {
        let detector = DrivingEventDetector()
        let cfg = SdkConfig()
        let t0: Int64 = 10_000
        detector.reset(nowMs: t0)

        // Seed moving history at 40 mph for 2s
        for i in 0..<8 {
            _ = detector.processSample(
                nowMs: t0 + Int64(i) * 250, longG: 0, latG: 0, rawTotalG: 1.0,
                gyroX: 0, gyroY: 0, gyroZ: 0, speedMph: 40, lat: 37.7749, lon: -122.4194,
                screenOn: false, handheld: false, config: cfg
            )
        }

        // Phone drop: high G + high gyro + zero delta-v -> rejected
        let dropTrigger = detector.processSample(
            nowMs: t0 + 2_000, longG: 0, latG: 0, rawTotalG: 6.5,
            gyroX: 7.0, gyroY: 4.0, gyroZ: 2.0, speedMph: 40, lat: 37.7749, lon: -122.4194,
            screenOn: false, handheld: false, config: cfg
        )
        XCTAssertTrue(dropTrigger.newImpacts.isEmpty)
        let dropEval = detector.processSample(
            nowMs: t0 + 4_250, longG: 0, latG: 0, rawTotalG: 1.0,
            gyroX: 0, gyroY: 0, gyroZ: 0, speedMph: 40, lat: 37.7749, lon: -122.4194,
            screenOn: false, handheld: false, config: cfg
        )
        XCTAssertEqual(dropEval.newImpacts.first?.verdict, .rejectedPhoneDrop)
        XCTAssertTrue(dropEval.newEvents.isEmpty)

        // Real crash after cooldown: high G + large speed drop (40 -> 0) + low gyro -> potentialImpact
        let crashTime: Int64 = t0 + 10_000
        _ = detector.processSample(
            nowMs: crashTime - 1_600, longG: 0, latG: 0, rawTotalG: 1.0,
            gyroX: 0, gyroY: 0, gyroZ: 0, speedMph: 40, lat: 37.7749, lon: -122.4194,
            screenOn: false, handheld: false, config: cfg
        )
        _ = detector.processSample(
            nowMs: crashTime, longG: -0.5, latG: 0, rawTotalG: 5.0,
            gyroX: 1.0, gyroY: 0.5, gyroZ: 0.5, speedMph: 20, lat: 37.7749, lon: -122.4194,
            screenOn: false, handheld: false, config: cfg
        )
        let crashEval = detector.processSample(
            nowMs: crashTime + 2_300, longG: 0, latG: 0, rawTotalG: 1.0,
            gyroX: 0, gyroY: 0, gyroZ: 0, speedMph: 0, lat: 37.7749, lon: -122.4194,
            screenOn: false, handheld: false, config: cfg
        )
        XCTAssertEqual(crashEval.newImpacts.first?.verdict, .potentialImpact)
        XCTAssertTrue(crashEval.newEvents.contains { $0.type == .potentialImpact })
    }

    func testSustainedDistractionAndSpeedingCooldownParity() {
        let detector = DrivingEventDetector()
        let cfg = SdkConfig()
        let t0: Int64 = 50_000
        detector.reset(nowMs: t0)

        // Brief 1s screen glance should NOT fire screen distraction
        _ = detector.processSample(nowMs: t0, longG: 0, latG: 0, rawTotalG: 1.0, gyroZ: 0, speedMph: 35, lat: 37.7749, lon: -122.4194, screenOn: true, handheld: false, config: cfg)
        let brief = detector.processSample(nowMs: t0 + 1_000, longG: 0, latG: 0, rawTotalG: 1.0, gyroZ: 0, speedMph: 35, lat: 37.7749, lon: -122.4194, screenOn: true, handheld: false, config: cfg)
        XCTAssertTrue(brief.newEvents.isEmpty)

        // Sustained > 3.0s fires once, then cools down for 20s
        let sustained = detector.processSample(nowMs: t0 + 3_100, longG: 0, latG: 0, rawTotalG: 1.0, gyroZ: 0, speedMph: 35, lat: 37.7749, lon: -122.4194, screenOn: true, handheld: false, config: cfg)
        XCTAssertEqual(sustained.newEvents.first?.type, .distractionScreen)

        // Zero Doppler speed is never overwritten by indoor jitter
        let arb = LocationSpeedArbitrator()
        _ = arb.resolveSpeedMph(nowMs: t0, lat: 37.7749, lon: -122.4194, accuracyM: 9.9, reportedSpeedMps: 0.0)
        let indoorZero = arb.resolveSpeedMph(nowMs: t0 + 1_000, lat: 37.77506, lon: -122.4194, accuracyM: 9.9, reportedSpeedMps: 0.0)
        XCTAssertEqual(indoorZero, 0.0, accuracy: 0.01)

        // FSM reset retains only opening recording transition
        let fsm = TripStateMachine()
        XCTAssertTrue(fsm.manualStart(nowMs: t0))
        fsm.manualStop(nowMs: t0 + 5_000)
        fsm.markFinalized(nowMs: t0 + 6_000)
        XCTAssertTrue(fsm.manualStart(nowMs: t0 + 10_000))
        fsm.resetTransitionsForNewTrip()
        XCTAssertEqual(fsm.getTransitions().count, 1)
    }
}
