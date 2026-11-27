import SwiftUI
import UIKit
import TelematicsEngine

struct DriveView: View {
    @ObservedObject var store: TelematicsSdkStore
    @ObservedObject var live: LiveTelemetryModel
    @State private var copiedToast = false

    private var isRecording: Bool {
        store.tripState == .recording || store.tripState == .verifying || store.tripState == .stopPending
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let msg = store.statusMessage {
                    TelemetryCard {
                        HStack {
                            Text(msg)
                                .font(.caption.bold())
                                .foregroundStyle(.cyan)
                            Spacer()
                            Button("Dismiss") { store.statusMessage = nil }
                                .font(.caption2)
                        }
                    }
                }

                if !store.permissions.allCarReady {
                    TelemetryCard {
                        Text("Permissions & Background Setup")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        ReadinessRow(
                            label: "Location When In Use",
                            ok: store.permissions.locationWhenInUse,
                            actionTitle: "Grant"
                        ) { store.requestLocationPermissions() }
                        ReadinessRow(
                            label: "Always Location (Geofence & Visits Wake)",
                            ok: store.permissions.locationAlways,
                            actionTitle: "Allow Always"
                        ) { store.requestLocationPermissions() }
                        ReadinessRow(
                            label: "CoreMotion & Fitness Activity",
                            ok: store.permissions.motionActivityAuthorized,
                            actionTitle: "Grant"
                        ) { store.requestLocationPermissions() }
                        ReadinessRow(
                            label: "Notifications (Start / Save Prompts)",
                            ok: store.permissions.notificationsAuthorized,
                            actionTitle: "Allow"
                        ) { store.requestLocationPermissions() }
                    }
                }

                // Hero Speedometer & Trip Controls
                TelemetryCard {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading) {
                            Text("SPEED")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            HStack(alignment: .lastTextBaseline, spacing: 6) {
                                Text("\(Int(live.gnss.speedMph))")
                                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                                Text("MPH")
                                    .font(.headline)
                                    .foregroundStyle(.cyan)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            BadgePill(
                                text: store.tripState == .stopPending
                                    ? "STOP PENDING (\(live.stopPendingRemainingSec)s)"
                                    : (store.isSimulatingTrip ? "SIMULATING DRIVE" : store.tripState.label),
                                tint: store.tripState == .recording ? .green : (store.tripState == .idle ? .secondary : .orange)
                            )
                            Text("Score: \(live.liveScore.overall)")
                                .font(.subheadline.bold())
                                .foregroundStyle(colorForScore(live.liveScore.overall))
                        }
                    }

                    HStack(spacing: 8) {
                        StatPill(label: "DISTANCE", value: String(format: "%.2f mi", live.tripDistanceMiles), tint: .cyan)
                        StatPill(label: "DURATION", value: String(format: "%02d:%02d", live.tripElapsedSec / 60, live.tripElapsedSec % 60), tint: .teal)
                        StatPill(label: "MAX SPD", value: "\(Int(live.maxSpeedMph)) mph", tint: .orange)
                    }

                    Divider()

                    // Active Profile (Matches Android DriveScreen)
                    Text("Active Profile: \(store.config.activeTripLabel) (\(store.config.activeTransportMode.label))")
                        .font(.caption.bold())
                        .foregroundStyle(.teal)

                    Picker("Mode", selection: Binding(
                        get: { store.config.activeTransportMode },
                        set: { m in store.updatePolicy { $0.activeTransportMode = m } }
                    )) {
                        ForEach(TransportMode.allCases, id: \.self) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text("Seat Role (editable before or after trip)")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Picker("Seat Role", selection: Binding(
                        get: { store.config.defaultSeatRole },
                        set: { r in store.updatePolicy { $0.defaultSeatRole = r } }
                    )) {
                        Text("Front Pass.").tag(SeatRole.frontPassenger)
                        Text("Backseat").tag(SeatRole.backseatPassenger)
                        Text("Driver").tag(SeatRole.driver)
                    }
                    .pickerStyle(.segmented)

                    FlowLayout(spacing: 8, lineSpacing: 6) {
                        ForEach(["Outbound Drive", "Return Drive", "Test Drive"], id: \.self) { lbl in
                            Button {
                                store.updatePolicy { $0.activeTripLabel = lbl }
                            } label: {
                                Text(lbl)
                                    .font(.caption2.bold())
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(TripDeviceLabel.stripDeviceTag(from: store.config.activeTripLabel) == lbl ? Color.cyan.opacity(0.22) : Color(.tertiarySystemGroupedBackground))
                                    .foregroundStyle(TripDeviceLabel.stripDeviceTag(from: store.config.activeTripLabel) == lbl ? .cyan : .secondary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            if isRecording { store.stopTripManual() } else { store.startTripManual() }
                        } label: {
                            Text(isRecording ? "Stop Trip" : "Start Trip")
                                .font(.headline)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(isRecording ? .red : .green)
                        .disabled(store.isSimulatingTrip)
                        .accessibilityIdentifier("drive_start_btn")

                        Button {
                            store.runSimulatedDrive()
                        } label: {
                            Text("34s Demo")
                                .font(.headline)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.isSimulatingTrip || isRecording)
                        .accessibilityIdentifier("drive_demo_btn")
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Passive Auto-Detect (CoreLocation Wake)", isOn: Binding(
                            get: { store.config.autoDetectEnabled },
                            set: { val in store.updatePolicy { $0.autoDetectEnabled = val } }
                        ))
                        .font(.subheadline)
                        Text(
                            store.config.autoStopMode == .manualOnly
                                ? "Starts ≥ \(Int(store.config.autoStartVerifyMph)) mph • Manual Stop Only • Config v\(store.config.remoteConfigVersion)"
                                : "Starts ≥ \(Int(store.config.autoStartVerifyMph)) mph • Auto-stops after \(store.config.stopHysteresisSec)s • Config v\(store.config.remoteConfigVersion)"
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    Text("Auto-Stop After Parked")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Picker("Auto-Stop Mode", selection: Binding(
                        get: { store.config.autoStopMode },
                        set: { mode in
                            store.updatePolicy {
                                $0.autoStopMode = mode
                                $0.stopHysteresisSec = mode.hysteresisSec
                            }
                        }
                    )) {
                        ForEach(AutoStopMode.allCases, id: \.self) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle(isOn: Binding(
                        get: { store.config.voiceCuesEnabled },
                        set: { val in store.updatePolicy { $0.voiceCuesEnabled = val } }
                    )) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Voice Cues (Start/Stop Only)").font(.subheadline)
                            Text("Spoken cue on start & save — zero mid-drive alerts").font(.caption2).foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { store.config.motionPromptsEnabled },
                        set: { val in store.updatePolicy { $0.motionPromptsEnabled = val } }
                    )) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Vehicle & Bike Motion Prompts").font(.subheadline)
                            Text(
                                store.motionPromptsActive
                                    ? "Active (CoreMotion) • Last: \(store.lastMotionSignal)"
                                    : "Monitors Automotive & Cycling transitions"
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                // G-G Friction Circle + 4 G Pills
                TelemetryCard {
                    HStack {
                        Text("Live Vehicle G-G Friction Circle").font(.headline)
                        Spacer()
                        Text(live.frame.headingLocked ? "GPS \(Int(live.frame.headingDeg))°" : "Compass \(Int(live.frame.azimuthDeg))°")
                            .font(.caption)
                            .foregroundStyle(live.frame.headingLocked ? .green : .orange)
                    }
                    GGFrictionCircleView(
                        currentLongG: live.frame.filteredLongG,
                        currentLatG: live.frame.filteredLatG,
                        samples: live.liveWaveform,
                        thresholdG: store.config.hardBrakeG
                    )
                    .frame(height: 220)

                    HStack(spacing: 8) {
                        StatPill(label: "LONG G", value: String(format: "%+.2fg", live.frame.filteredLongG), tint: .cyan)
                        StatPill(label: "LAT G", value: String(format: "%+.2fg", live.frame.filteredLatG), tint: .orange)
                        StatPill(label: "VERT G", value: String(format: "%+.2fg", live.frame.filteredVertG), tint: .purple)
                        StatPill(label: "TOTAL", value: String(format: "%.2fg", live.frame.rawTotalG), tint: .teal)
                    }
                }

                // GNSS Lock & Distraction State (Matches Android 6-pill card)
                TelemetryCard {
                    Text("GNSS Lock & Distraction State").font(.headline)
                    HStack(spacing: 8) {
                        StatPill(
                            label: "SATELLITES",
                            value: "\(live.gnss.satellitesUsed)/\(live.gnss.satellitesVisible)",
                            tint: live.gnss.satellitesUsed >= 4 ? .green : .orange
                        )
                        StatPill(
                            label: "ACCURACY",
                            value: live.gnss.hasFix ? "±\(Int(live.gnss.accuracyMeters))m" : "No Fix",
                            tint: (live.gnss.hasFix && live.gnss.accuracyMeters < 15) ? .green : .orange
                        )
                        StatPill(
                            label: "AVG CN0",
                            value: live.gnss.avgCn0DbHz > 0 ? String(format: "%.1f dB", live.gnss.avgCn0DbHz) : "--",
                            tint: .cyan
                        )
                    }
                    HStack(spacing: 8) {
                        StatPill(
                            label: "MOUNT STATE",
                            value: live.isHandheld ? "Handheld" : "Mounted",
                            tint: live.isHandheld ? .purple : .green
                        )
                        StatPill(
                            label: "SCREEN",
                            value: store.config.simulatedScreenOff ? "Sim-Off" : "Interactive",
                            tint: store.config.simulatedScreenOff ? .green : .orange
                        )
                        StatPill(
                            label: "IMU RATE",
                            value: "\(Int(live.imuHz)) Hz",
                            tint: .teal
                        )
                    }
                }

                // Live Detected Events
                TelemetryCard {
                    Text("Live Detected Events (\(live.liveEvents.count))").font(.headline)
                    ChartLegendRow(items: [("Brake", .red), ("Accel", .orange), ("Turn", .cyan)])
                    if live.liveEvents.isEmpty {
                        Text("No harsh events yet. Start a trip or tap Run 34s Demo to see live detection.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(live.liveEvents.prefix(8)) { ev in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(colorForEvent(ev.type))
                                    .frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ev.displayName)
                                        .font(.caption.bold())
                                        .foregroundStyle(colorForEvent(ev.type))
                                    Text(ev.details)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("@\(Int(ev.elapsedTripSec))s")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }

                // One-Click Web Workbench Card (Open / Copy / Share)
                if !store.config.cloudUnlockUrl.isEmpty, let url = URL(string: store.config.cloudUnlockUrl) {
                    TelemetryCard {
                        Text("Web Workbench (One-Click Link)").font(.headline)
                        Text("Open or share your live cloud dashboard with one-click passcode unlock:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(store.config.cloudUnlockUrl)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.cyan)
                            .lineLimit(2)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        HStack(spacing: 8) {
                            Link(destination: url) {
                                Text("Open").font(.caption.bold()).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                UIPasteboard.general.string = store.config.cloudUnlockUrl
                                copiedToast = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedToast = false }
                            } label: {
                                Text(copiedToast ? "Copied" : "Copy").font(.caption).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            ShareLink(item: url) {
                                Text("Share").font(.caption).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(14)
        }
        .refreshable {
            await store.refreshRemoteConfig(userInitiated: true)
            await store.syncPendingTripsAsync(userInitiated: true)
        }
    }
}

private struct ReadinessRow: View {
    let label: String
    let ok: Bool
    let actionTitle: String
    let onAction: () -> Void

    var body: some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(label)
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !ok {
                Button(actionTitle, action: onAction)
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
            }
        }
    }
}
