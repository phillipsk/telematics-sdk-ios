import SwiftUI
import TelematicsEngine

struct SensorsLabView: View {
    @ObservedObject var store: TelematicsSdkStore
    @ObservedObject var live: LiveTelemetryModel
    @State private var waveMode: WaveformMode = .vehicle

    private var waveLegend: [(String, Color)] {
        switch waveMode {
        case .vehicle: return [("Long G", .cyan), ("Lat G", .orange), ("Vert G", .purple)]
        case .rawPhone: return [("Phone X", .red), ("Phone Y", .green), ("Phone Z", .cyan)]
        case .gyro: return [("Wx", .red), ("Wy", .green), ("Wz", .orange)]
        case .filterCompare: return [("Raw Long G", .gray), ("Filtered", .cyan)]
        }
    }

    private func shortWaveLabel(_ mode: WaveformMode) -> String {
        switch mode {
        case .vehicle: return "Vehicle"
        case .rawPhone: return "Phone"
        case .gyro: return "Gyro"
        case .filterCompare: return "Filter"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // 1. Live IMU Oscilloscope & Filter Engine Bridge
                TelemetryCard {
                    Text("Live IMU Oscilloscope & Filter Engine Bridge").font(.headline)
                    Picker("Waveform Mode", selection: $waveMode) {
                        ForEach(WaveformMode.allCases, id: \.self) { m in
                            Text(shortWaveLabel(m)).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sensors_wave_picker")

                    ChartLegendRow(items: waveLegend)
                    OscilloscopeView(samples: live.liveWaveform, mode: waveMode)
                        .frame(height: 175)

                    Text("Motion Filter Backend (Bridge Pattern)")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Picker("DSP Filter", selection: Binding(
                        get: { store.config.filterEngineMode },
                        set: { m in store.updatePolicy { $0.filterEngineMode = m } }
                    )) {
                        ForEach(FilterEngineMode.allCases, id: \.self) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text("\(store.config.filterEngineMode.description) | α = \(String(format: "%.2f", store.config.lowPassAlpha))")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                    Slider(
                        value: Binding(
                            get: { Double(store.config.lowPassAlpha) },
                            set: { v in store.updatePolicy { $0.lowPassAlpha = Float(v) } }
                        ),
                        in: 0.08...0.80
                    )
                }

                // 2. Coordinate Frame Rotation Inspector
                TelemetryCard {
                    Text("Coordinate Frame Rotation (Phone → ENU → Car)").font(.headline)
                    Text("Tilt or rotate your iPhone: Raw Phone X/Y/Z changes, while rotated Vehicle Long/Lat/Vert stays locked to travel direction.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        StatPill(label: "PITCH", value: "\(Int(live.frame.pitchDeg))°", tint: .cyan)
                        StatPill(label: "ROLL", value: "\(Int(live.frame.rollDeg))°", tint: .teal)
                        StatPill(label: "AZIMUTH", value: "\(Int(live.frame.azimuthDeg))°", tint: .orange)
                    }
                    HStack(spacing: 8) {
                        StatPill(label: "PHONE LIN X", value: String(format: "%+.2f", live.frame.phoneLinearX), tint: .red)
                        StatPill(label: "PHONE LIN Y", value: String(format: "%+.2f", live.frame.phoneLinearY), tint: .green)
                        StatPill(label: "PHONE LIN Z", value: String(format: "%+.2f", live.frame.phoneLinearZ), tint: .cyan)
                    }
                    HStack(spacing: 8) {
                        StatPill(label: "CAR LONG G", value: String(format: "%+.2fg", live.frame.filteredLongG), tint: .cyan)
                        StatPill(label: "CAR LAT G", value: String(format: "%+.2fg", live.frame.filteredLatG), tint: .orange)
                        StatPill(label: "CAR VERT G", value: String(format: "%+.2fg", live.frame.filteredVertG), tint: .purple)
                    }
                }

                // 3. 2-Stage Impact Classifier & Ring Buffer
                TelemetryCard {
                    Text("2-Stage Impact Classifier & Ring Buffer").font(.headline)
                    HStack(spacing: 8) {
                        StatPill(label: "RING BUFFER", value: "\(live.ringBufferFill)/\(live.ringBufferCapacity)", tint: .teal)
                        StatPill(label: "STAGE 1 TRIG", value: String(format: "%.1fg", store.config.impactThresholdG), tint: .orange)
                        StatPill(label: "GYRO MAG", value: String(format: "%.2f r/s", live.gyroMagRadS), tint: .purple)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(store.config.impactThresholdG) },
                            set: { v in store.updatePolicy { $0.impactThresholdG = Float(v) } }
                        ),
                        in: 2.0...4.5
                    )
                    HStack(spacing: 10) {
                        Button("Test Phone Drop") { store.triggerImpactLab(isCrash: false) }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("sensors_drop_btn")
                        Button("Test Crash Δv") { store.triggerImpactLab(isCrash: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("sensors_crash_btn")
                    }
                    ForEach(live.liveImpacts.prefix(4), id: \.timestampMs) { imp in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(imp.verdict.label)
                                .font(.caption.bold())
                                .foregroundStyle(imp.verdict == .potentialImpact ? .red : .green)
                            Text(imp.reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                // 4. Power, Batching & Pocket / Screen-Off Demo
                TelemetryCard {
                    Text("Power, Batching & Screen-Off Gate Policy").font(.headline)
                    Text("Sample Flush Cadence (Cross-Platform Parity)")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Picker("Batch Cadence", selection: Binding(
                        get: { store.config.fifoBatchLatencyMs },
                        set: { ms in store.updatePolicy { $0.fifoBatchLatencyMs = ms } }
                    )) {
                        Text("0ms Live").tag(0)
                        Text("500ms").tag(500)
                        Text("2000ms").tag(2000)
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        StatPill(label: "BATTERY", value: "\(live.batteryPct)%", tint: .green)
                        StatPill(label: "LOW POWER", value: store.permissions.lowPowerModeEnabled ? "ON" : "OFF", tint: store.permissions.lowPowerModeEnabled ? .orange : .cyan)
                        StatPill(label: "BG WAKE", value: store.permissions.locationAlways ? "ALWAYS" : "ASK", tint: store.permissions.locationAlways ? .green : .orange)
                    }

                    Toggle(isOn: Binding(
                        get: { store.config.simulatedScreenOff },
                        set: { v in store.updatePolicy { $0.simulatedScreenOff = v } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Simulate Screen-Off (Pocket / Low-Power Demo)").font(.subheadline)
                            Text("Visualizes batch buffering, wakeups/min & critical burst policy while recording.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if store.config.simulatedScreenOff {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SIMULATED SCREEN-OFF ACTIVE • BATCHING BUFFER")
                                .font(.caption2.bold())
                                .foregroundStyle(.orange)
                            Text("FIFO Buffer Fill: \(live.fifoBufferedSamples)/\(store.fifoBatchCapacity) • Flushes: \(live.fifoBatchFlushes)")
                                .font(.caption2)
                                .foregroundStyle(.cyan)
                            ProgressView(value: Float(live.fifoBufferedSamples), total: Float(max(1, store.fifoBatchCapacity)))
                                .tint(.cyan)
                            HStack(spacing: 8) {
                                StatPill(label: "WAKEUPS/MIN", value: "\(store.estimatedCpuWakeupsPerMin)", tint: .teal)
                                StatPill(label: "POWER RISK", value: store.config.legacyWakeLockEnabled ? "HIGH" : "SAFE", tint: store.config.legacyWakeLockEnabled ? .red : .green)
                                StatPill(label: "SCREEN", value: "SIM-OFF", tint: .orange)
                            }
                            Button("Test Event Power Gate (Brake 0ms vs Impact 15s)") {
                                store.triggerWakeLockGateDemo()
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                        .padding(10)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Toggle(isOn: Binding(
                        get: { store.config.legacyWakeLockEnabled },
                        set: { v in store.updatePolicy { $0.legacyWakeLockEnabled = v } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Remote-Config Legacy Continuous Wake Override").font(.subheadline)
                            Text("Default OFF — background automotive updates run via CoreLocation without continuous high-power wake locks.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ForEach(store.wakeLockDecisionLog.suffix(3), id: \.self) { log in
                        Text("Policy: \(log)")
                            .font(.caption2)
                            .foregroundStyle(.teal)
                    }
                }

                // 5. Event Detection Thresholds
                TelemetryCard {
                    Text("Event Detection Thresholds").font(.headline)
                    ThresholdSlider(title: "Hard Brake", valueText: String(format: "%.2fg", store.config.hardBrakeG), value: Binding(
                        get: { Double(store.config.hardBrakeG) },
                        set: { v in store.updatePolicy { $0.hardBrakeG = Float(v) } }
                    ), range: 0.20...0.65)
                    ThresholdSlider(title: "Rapid Accel", valueText: String(format: "%.2fg", store.config.rapidAccelG), value: Binding(
                        get: { Double(store.config.rapidAccelG) },
                        set: { v in store.updatePolicy { $0.rapidAccelG = Float(v) } }
                    ), range: 0.20...0.60)
                    ThresholdSlider(title: "Harsh Corner", valueText: String(format: "%.2fg", store.config.harshCornerG), value: Binding(
                        get: { Double(store.config.harshCornerG) },
                        set: { v in store.updatePolicy { $0.harshCornerG = Float(v) } }
                    ), range: 0.20...0.65)
                    ThresholdSlider(title: "Speeding Limit", valueText: "\(Int(store.config.speedingLimitMph)) mph", value: Binding(
                        get: { Double(store.config.speedingLimitMph) },
                        set: { v in store.updatePolicy { $0.speedingLimitMph = Float(v) } }
                    ), range: 45...90)
                }

                // 6. SDK Runtime Architecture & FSM Transitions
                TelemetryCard {
                    Text("SDK Runtime Architecture & FSM Log").font(.headline)
                    HStack(spacing: 8) {
                        StatPill(label: "INIT TIME", value: "\(store.startupInitMs) ms", tint: .green)
                        StatPill(label: "UPTIME", value: "\(live.sessionUptimeSec)s", tint: .cyan)
                        StatPill(label: "CONFIG", value: "v\(store.config.remoteConfigVersion) (\(store.remoteConfigSource))", tint: .teal)
                    }
                    if live.fsmLog.isEmpty {
                        Text("IDLE — awaiting ≥ \(Int(store.config.autoStartVerifyMph)) mph sustained motion")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(live.fsmLog.prefix(8), id: \.ts) { t in
                            Text("\(t.from.rawValue) → \(t.to.rawValue): \(t.reason)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(14)
        }
    }
}

private struct ThresholdSlider: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption.bold())
                Spacer()
                Text(valueText).font(.caption.monospaced()).foregroundStyle(.cyan)
            }
            Slider(value: $value, in: range)
        }
    }
}
