import SwiftUI
import TelematicsEngine

private struct GuideTopic: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let body: String
    let liveReadout: (TelematicsSdkStore, LiveTelemetryModel) -> String
}

struct GuideView: View {
    @ObservedObject var store: TelematicsSdkStore
    let live: LiveTelemetryModel
    @State private var expandedId: String? = "rotation"

    private let topics: [GuideTopic] = [
        GuideTopic(
            id: "rotation",
            title: "1. Coordinate Frame Transformation",
            subtitle: "Phone Frame (X,Y,Z) -> World ENU -> Vehicle (Long, Lat, Vert)",
            body: "Drivers keep phones in pockets, cupholders, or angled mounts. TelematicsEngine rotates CMDeviceMotion userAcceleration via the attitude rotation matrix into East-North-Up world coordinates, then projects onto the vehicle's GPS course so Forward = Longitudinal G, Right = Lateral G, and Up = Vertical G regardless of phone orientation.",
            liveReadout: { _, l in
                String(format: "Live: Pitch %d°, Roll %d° -> Car Long %+.2fg, Lat %+.2fg", Int(l.frame.pitchDeg), Int(l.frame.rollDeg), l.frame.filteredLongG, l.frame.filteredLatG)
            }
        ),
        GuideTopic(
            id: "fsm",
            title: "2. Trip Detection FSM & Stop Hysteresis",
            subtitle: "IDLE -> VERIFYING -> RECORDING <-> STOP_PENDING -> FINALIZING",
            body: "Continuous GPS drains battery. Dormant state uses CoreLocation Significant Location Changes, Visits, and CLCircularRegion Home Geofence to silently wake the app on departure, verifies sustained speed (>= 10 mph for 5s), and bridges traffic lights via Smart 5m (300s), Quick 90s, or Manual Only.",
            liveReadout: { s, _ in
                "Live State: \(s.tripState.label) | Auto-Detect: \(s.config.autoDetectEnabled ? "ON" : "OFF") | Hysteresis: \(s.config.stopHysteresisSec)s"
            }
        ),
        GuideTopic(
            id: "dsp",
            title: "3. Low-Pass Filtering & G-G Friction Circle",
            subtitle: "Separating true vehicle dynamics from pothole & engine vibration",
            body: "Raw 50 Hz accelerometer samples contain road chatter and mount resonance. Single-pole or Adaptive Dual-Pole filtering plus duration gates (280-350ms) suppresses single-sample bumps while plotting genuine braking, acceleration, and cornering on the 2D G-G Friction Circle.",
            liveReadout: { s, l in
                String(format: "Live: %@ (α=%.2f) | Raw %+.2fg -> Filtered %+.2fg", s.config.filterEngineMode.label, s.config.lowPassAlpha, l.frame.rawLongG, l.frame.filteredLongG)
            }
        ),
        GuideTopic(
            id: "impact",
            title: "4. 2-Stage Crash Detection vs. Phone Drops",
            subtitle: "Circular ring buffer + gyroscope tumble + GNSS Δv confirmation",
            body: "Dropping a phone onto the floor creates a >4g spike just like a crash, plus rapid gyroscope spin. Stage 1 captures high-G triggers into the 1500-sample ring buffer; Stage 2 checks speed change (Δv) and rotational tumble to reject phone drops while flagging true collisions.",
            liveReadout: { s, l in
                String(format: "Live: Ring Buffer %d/%d samples | Trigger >= %.1fg", l.ringBufferFill, l.ringBufferCapacity, s.config.impactThresholdG)
            }
        ),
        GuideTopic(
            id: "power",
            title: "5. CoreLocation Background Wake & Power Policy",
            subtitle: "BestForNavigation only while driving + Visit/Geofence dormant wake",
            body: "When idle, CoreLocation drops continuous GPS and relies on hardware baseband SLC/Visits and CLCircularRegion monitoring. Once in a vehicle outside the Home Geofence (>60s & >10 mph), IOSLocationPipeline upgrades to kCLLocationAccuracyBestForNavigation with allowsBackgroundLocationUpdates.",
            liveReadout: { s, _ in
                "Live: Always Loc \(s.permissions.locationAlways ? "YES" : "NO") | Batch \(s.config.fifoBatchLatencyMs)ms | Wakeups/min ~\(s.estimatedCpuWakeupsPerMin)"
            }
        ),
        GuideTopic(
            id: "gnss",
            title: "6. GNSS Health & Urban Canyons",
            subtitle: "Horizontal accuracy filtering & Haversine speed fallback",
            body: "Multipath reflections between tall buildings cause accuracy spikes. LocationSpeedArbitrator rejects >65m fixes and computes bounded Haversine speed when reported location speed is negative or temporarily unavailable.",
            liveReadout: { _, l in
                "Live: Acc ±\(Int(l.gnss.accuracyMeters))m | Speed \(Int(l.gnss.speedMph)) mph | Course \(Int(l.gnss.bearingDeg))°"
            }
        ),
        GuideTopic(
            id: "distraction",
            title: "7. Screen-On & Handheld Distraction",
            subtitle: "Separating steady dashboard maps from active handheld handling",
            body: "Fusing screen state with CoreMotion gyroscope rotational magnitude (> 0.32 rad/s) while driving >= 12 mph separates dashboard navigation mounts from active phone handling.",
            liveReadout: { s, l in
                String(format: "Live: Screen %@ | Gyro Mag %.2f r/s | %@", s.config.simulatedScreenOff ? "SIM-OFF" : "ON", l.gyroMagRadS, l.isHandheld ? "HANDHELD" : "MOUNTED")
            }
        ),
        GuideTopic(
            id: "sync",
            title: "8. Bidirectional Cloud Archive & Cross-Platform Sync",
            subtitle: "iPhone + Android share unified Cloud Run + GCS trip archive",
            body: "Completed trips upload automatically via PUT /api/trips/<id>. Both iOS and Android also pull missing remote trips and label updates via GET /api/trips and GET /api/trips/<id>, tagging each trip [S20], [S23], or [iPhone].",
            liveReadout: { s, _ in
                let synced = s.savedTrips.filter { $0.syncStatus == .synced }.count
                return "Trips on iPhone: \(s.savedTrips.count) (\(synced) Cloud Synced) | Config v\(s.config.remoteConfigVersion)"
            }
        ),
        GuideTopic(
            id: "export",
            title: "9. Multi-Format Export (JSON, CSV, GPX) & Crash Recovery",
            subtitle: "15s atomic checkpoints + lazy cross-platform Share Sheet",
            body: "Active trips snapshot every 15 seconds to active_checkpoint.json so unexpected terminations recover cleanly on next launch. Any saved trip exports lazily via iOS Share Sheet in JSON, CSV, or GPX 1.1.",
            liveReadout: { s, _ in
                if let latest = s.savedTrips.first, latest.rawPayloadBytes > 0 {
                    return String(format: "Latest Trip: %.1f KB JSON (%d chunks) • %d track pts", Double(latest.rawPayloadBytes) / 1024.0, latest.idempotentChunkCount, latest.track.count)
                }
                return "Pull Cloud Trips or run 34s Demo to inspect JSON/CSV/GPX export metrics"
            }
        ),
        GuideTopic(
            id: "tutorial_drive",
            title: "10. App Tutorial: Drive Tab & Active Profile",
            subtitle: "Mode/Seat tagging + Auto-Stop + Live G-G + One-Click Workbench",
            body: "Set your Active Profile (Car/Walk/Bicycle, Seat Role, and Label), choose Manual Only vs Smart 5m Auto-Stop at traffic lights, and monitor real-time speed, G-forces, GNSS quality, and detected events on one screen.",
            liveReadout: { s, _ in
                "Active Profile: \(s.config.activeTripLabel) | \(s.config.activeTransportMode.label) | \(s.config.defaultSeatRole.label)"
            }
        ),
        GuideTopic(
            id: "tutorial_sensors",
            title: "11. App Tutorial: Sensors Lab & Trips Replay",
            subtitle: "4-mode oscilloscope + Coordinate inspector + 5 interactive trip charts",
            body: "Inspect Phone->ENU->Vehicle coordinate transforms in real time on the Sensors tab, tune DSP alpha and event thresholds, and open any synced Android or iOS trip in the Trips tab for route map, speed profile, G-timeline, G-G scatter, and 5s zoomed event waveforms.",
            liveReadout: { s, l in
                "Live IMU: \(Int(l.imuHz)) Hz | Planned Presets: \(s.tripPresets.count) | Geofence: \(s.isGeofenceRegistered ? "ARMED" : "OFF")"
            }
        )
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                TelemetryCard {
                    Text("Telematics SDK Fundamentals (iOS & Cross-Platform)").font(.headline)
                    Text("Tap any topic below to inspect how CoreLocation, CoreMotion DSP, FSM trip detection, and cross-platform cloud sync work live on your iPhone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(topics) { topic in
                    let isExpanded = expandedId == topic.id
                    TelemetryCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(topic.title)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.cyan)
                                Text(topic.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .foregroundStyle(.cyan)
                        }
                        GuideLiveReadoutView(store: store, live: live, formatter: { topic.liveReadout($0, $1) })
                        if isExpanded {
                            Text(topic.body)
                                .font(.caption)
                                .padding(.top, 4)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        expandedId = isExpanded ? nil : topic.id
                    }
                    .accessibilityIdentifier("guide_topic_\(topic.id)")
                }
            }
            .padding(14)
        }
    }
}

private struct GuideLiveReadoutView: View {
    @ObservedObject var store: TelematicsSdkStore
    @ObservedObject var live: LiveTelemetryModel
    let formatter: (TelematicsSdkStore, LiveTelemetryModel) -> String

    var body: some View {
        Text(formatter(store, live))
            .font(.caption2.monospaced())
            .foregroundStyle(.teal)
    }
}
