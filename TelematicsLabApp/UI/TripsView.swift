import SwiftUI
import UIKit
import TelematicsEngine

struct TripsView: View {
    @ObservedObject var store: TelematicsSdkStore
    let live: LiveTelemetryModel
    @Binding var selectedTab: Int

    @State private var cloudUrlInput = ""
    @State private var passcodeInput = ""
    @State private var homeAddressInput = ""
    @State private var showPresets = true
    @State private var showCloudConfig = false
    @State private var copiedLink = false

    private var completedLabels: Set<String> {
        Set(store.savedTrips.map { TripDeviceLabel.stripDeviceTag(from: $0.tripLabel) })
    }

    private var groupedPresets: [(String, [TripPreset])] {
        let dict = Dictionary(grouping: store.tripPresets, by: \.group)
        return dict.keys.sorted().map { ($0, dict[$0] ?? []) }
    }

    private var allSystemHealthy: Bool {
        store.permissions.allCarReady &&
        store.config.cloudPasscodeConfigured &&
        !store.config.cloudEndpointUrl.isEmpty &&
        store.isGeofenceRegistered
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 12) {
                    // 1. One-Click Planned Trips Hub
                    TelemetryCard {
                        Button {
                            withAnimation { showPresets.toggle() }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("One-Click Planned Trips (\(store.tripPresets.count))")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text("Tap Start to stamp mode, seat role, and begin recording.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: showPresets ? "chevron.up" : "chevron.down")
                                    .foregroundStyle(.cyan)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showPresets {
                            ForEach(groupedPresets, id: \.0) { groupName, items in
                                Text(groupName.uppercased())
                                    .font(.caption2.bold())
                                    .foregroundStyle(.cyan)
                                    .padding(.top, 4)
                                ForEach(items) { preset in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(preset.label)
                                                .font(.subheadline.bold())
                                            FlowLayout(spacing: 6, lineSpacing: 6) {
                                                BadgePill(text: preset.mode.label, tint: .teal)
                                                if let dt = preset.plannedDate {
                                                    BadgePill(text: dt, tint: .orange)
                                                }
                                                if preset.mode == .car {
                                                    BadgePill(text: preset.seatRole.label, tint: .secondary)
                                                }
                                                if completedLabels.contains(TripDeviceLabel.stripDeviceTag(from: preset.label)) {
                                                    BadgePill(text: "CAPTURED", tint: .green)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Button {
                                            store.startTripWithPreset(preset)
                                            withAnimation { selectedTab = 0 }
                                        } label: {
                                            Text("Start")
                                                .font(.caption.bold())
                                                .lineLimit(1)
                                                .frame(minWidth: 54)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(store.tripState != .idle)
                                        .accessibilityIdentifier("preset_start_\(preset.id)")
                                    }
                                    .padding(10)
                                    .background(Color(.tertiarySystemGroupedBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                    }

                    // 2. Recorded & Cloud-Synced Trips
                    TelemetryCard {
                        HStack {
                            Text("Recorded & Cloud Trips (\(store.savedTrips.count))")
                                .font(.headline)
                            Spacer()
                            if store.config.cloudPasscodeConfigured {
                                Button {
                                    store.syncPendingTrips()
                                } label: {
                                    HStack(spacing: 4) {
                                        if store.isSyncingCloud {
                                            ProgressView().scaleEffect(0.75)
                                        }
                                        Text("Sync Cloud")
                                            .font(.caption.bold())
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("trips_sync_btn")
                            }
                        }
                        Text("Trips recorded on iPhone or Android appear here automatically and open full telemetry charts.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if store.savedTrips.isEmpty {
                            Button("Generate 34s Demo Trip Now") {
                                store.runSimulatedDrive()
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            ForEach(store.savedTrips) { trip in
                                NavigationLink(value: trip.id) {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(trip.tripLabel.isEmpty ? "Trip \(trip.id)" : trip.tripLabel)
                                                .font(.subheadline.bold())
                                                .foregroundStyle(.primary)
                                            FlowLayout(spacing: 6, lineSpacing: 6) {
                                                if let tag = TripDeviceLabel.extractDeviceTag(from: trip.tripLabel) {
                                                    BadgePill(text: tag, tint: deviceBadgeColor(tag))
                                                }
                                                BadgePill(text: trip.transportMode.label, tint: .teal)
                                                BadgePill(text: trip.seatRole.label, tint: .cyan)
                                                BadgePill(
                                                    text: trip.syncStatus.label,
                                                    tint: trip.syncStatus == .synced ? .green : (trip.syncStatus == .failed ? .red : .orange)
                                                )
                                                if trip.isSimulated {
                                                    BadgePill(text: "DEMO", tint: .purple)
                                                }
                                            }
                                            Text(String(format: "%.2f mi • %dm %ds • max %.0f mph • %d events", trip.distanceMiles, trip.durationSec / 60, trip.durationSec % 60, trip.maxSpeedMph, trip.events.count))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Text("\(trip.score.overall)")
                                            .font(.headline.bold())
                                            .foregroundStyle(colorForScore(trip.score.overall))
                                            .frame(width: 44, height: 44)
                                            .background(colorForScore(trip.score.overall).opacity(0.16))
                                            .clipShape(Circle())
                                    }
                                    .padding(10)
                                    .background(Color(.tertiarySystemGroupedBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("trip_row_\(trip.id)")
                            }
                        }
                    }

                    // 3. Home Departure Geofence
                    TelemetryCard {
                        Text("Home Departure Geofence (>60s & >10 mph)")
                            .font(.headline)
                        HStack {
                            Image(systemName: store.isGeofenceRegistered ? "checkmark.shield.fill" : "location.circle")
                                .foregroundStyle(store.isGeofenceRegistered ? .green : .orange)
                            Text(store.isGeofenceRegistered
                                 ? "Armed (\(Int(store.homeGeofence.radiusMeters))m • >\(store.homeGeofence.minInVehicleSec)s & >\(Int(store.homeGeofence.minSpeedMph)) mph)"
                                 : "Enter Address or Use Current GPS to Arm")
                            .font(.caption)
                        }
                        TextField("Enter home address to store privately on-device", text: $homeAddressInput)
                            .textContentType(.fullStreetAddress)
                            .textFieldStyle(.roundedBorder)
                        HStack(spacing: 8) {
                            Button("Geocode & Arm") {
                                store.saveHomeAddress(homeAddressInput)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(homeAddressInput.trimmingCharacters(in: .whitespaces).isEmpty)

                            Button("Use Current GPS") {
                                store.setHomeGeofenceToCurrentLocation()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    // 4. Cloud Workbench Archive
                    TelemetryCard {
                        Button {
                            withAnimation { showCloudConfig.toggle() }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Cloud Workbench Archive")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(store.config.cloudPasscodeConfigured ? "Connected: \(store.config.cloudEndpointUrl)" : "Enter Cloud Run URL & Passcode")
                                        .font(.caption2)
                                        .foregroundStyle(store.config.cloudPasscodeConfigured ? .green : .orange)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: showCloudConfig ? "chevron.up" : "chevron.down")
                                    .foregroundStyle(.cyan)
                            }
                        }
                        .buttonStyle(.plain)

                        if !store.config.cloudUnlockUrl.isEmpty, let url = URL(string: store.config.cloudUnlockUrl) {
                            HStack(spacing: 8) {
                                Link(destination: url) {
                                    Text("Open").font(.caption.bold()).frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    UIPasteboard.general.string = store.config.cloudUnlockUrl
                                    copiedLink = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedLink = false }
                                } label: {
                                    Text(copiedLink ? "Copied" : "Copy").font(.caption).frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)

                                ShareLink(item: url) {
                                    Text("Share").font(.caption).frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                        }

                        if showCloudConfig {
                            TextField("Cloud Run URL (https://...)", text: $cloudUrlInput)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textFieldStyle(.roundedBorder)
                            SecureField("Workbench Passcode (leave blank to keep)", text: $passcodeInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Save, Pull Config & Sync Trips") {
                                store.configureCloudSync(endpoint: cloudUrlInput, passcode: passcodeInput)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    // 5. Full System Health & Permissions Card
                    TelemetryCard {
                        HStack {
                            Text("System Health & Permissions")
                                .font(.headline)
                            Spacer()
                            BadgePill(text: allSystemHealthy ? "ALL READY" : "CHECK ITEMS", tint: allSystemHealthy ? .green : .orange)
                        }

                        HealthRow(label: "Location When In Use", detail: store.permissions.locationWhenInUse ? "Granted" : "Required", ok: store.permissions.locationWhenInUse) {
                            store.requestLocationPermissions()
                        }
                        HealthRow(label: "Location Always (Background Wake)", detail: store.permissions.locationAlways ? "Allowed Always" : "Open Settings -> Always", ok: store.permissions.locationAlways) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        HealthRow(label: "CoreMotion & Fitness", detail: store.permissions.motionActivityAuthorized ? "Authorized" : "Required", ok: store.permissions.motionActivityAuthorized) {
                            store.requestLocationPermissions()
                        }
                        HealthRow(label: "Notifications", detail: store.permissions.notificationsAuthorized ? "Allowed" : "Needed for prompts", ok: store.permissions.notificationsAuthorized) {
                            store.requestLocationPermissions()
                        }
                        HealthRow(label: "Low Power Mode", detail: store.permissions.lowPowerModeEnabled ? "Enabled (throttles GPS)" : "Off (full fidelity)", ok: !store.permissions.lowPowerModeEnabled)
                        HealthRow(label: "CoreLocation Automotive Wake", detail: store.config.autoDetectEnabled ? "Active" : "Manual Mode", ok: !store.config.autoDetectEnabled || store.permissions.locationAlways)
                        HealthRow(label: "Home Departure Geofence", detail: store.isGeofenceRegistered ? "Armed (120m)" : "Needs Always Loc / Home", ok: store.isGeofenceRegistered)
                        HealthRow(label: "Cloud Sync Archive", detail: store.config.cloudPasscodeConfigured ? "Bidirectional Ready" : "Needs Config", ok: store.config.cloudPasscodeConfigured)
                        HealthRow(label: "Planned Trip Schedule", detail: "\(store.tripPresets.count) presets", ok: !store.tripPresets.isEmpty)
                        HealthRow(label: "Remote Feature Config", detail: "v\(store.config.remoteConfigVersion) (\(store.remoteConfigSource))", ok: store.config.remoteConfigVersion > 0)
                        LiveSensorHealthRow(live: live)

                        Button("Refresh Health Check") {
                            store.refreshAllState()
                            Task { await store.refreshRemoteConfig(userInitiated: true) }
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await store.syncPendingTripsAsync(userInitiated: true)
        }
        .onAppear {
            if cloudUrlInput.isEmpty { cloudUrlInput = store.config.cloudEndpointUrl }
        }
    }
}

private struct LiveSensorHealthRow: View {
    @ObservedObject var live: LiveTelemetryModel

    var body: some View {
        HealthRow(
            label: "Live Sensors & GNSS",
            detail: "\(Int(live.imuHz)) Hz IMU • \(live.gnss.satellitesUsed) sats",
            ok: live.imuHz > 0
        )
    }
}

private struct HealthRow: View {
    let label: String
    let detail: String
    let ok: Bool
    var onFix: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.subheadline)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if !ok, let onFix {
                Button("Fix", action: onFix)
                    .font(.caption2.bold())
                    .buttonStyle(.bordered)
            } else {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .orange)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
