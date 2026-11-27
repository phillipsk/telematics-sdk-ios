import SwiftUI
import UniformTypeIdentifiers
import TelematicsEngine

private struct TripExportDocument: Transferable {
    enum Format {
        case csv
        case gpx
        case json

        var ext: String {
            switch self {
            case .csv: return "csv"
            case .gpx: return "gpx"
            case .json: return "json"
            }
        }
    }

    let trip: TripRecord
    let format: Format

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { doc in
            let content: String
            switch doc.format {
            case .csv: content = TripExporter.serializeCsv(doc.trip)
            case .gpx: content = TripExporter.serializeGpx(doc.trip)
            case .json: content = TripExporter.serializePrettyJson(doc.trip)
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("trip_\(doc.trip.id).\(doc.format.ext)")
            try content.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

private enum FullscreenChartKind: String, Identifiable {
    case map
    case speed
    case accel
    case gg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .map: return "Route Map"
        case .speed: return "Speed Profile"
        case .accel: return "Vehicle Long & Lat G"
        case .gg: return "G-G Friction Circle"
        }
    }
}

struct TripDetailView: View {
    let trip: TripRecord
    let thresholdG: Float
    let onUpdateMeta: (String, SeatRole, TransportMode) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var labelDraft: String
    @State private var seatDraft: SeatRole
    @State private var modeDraft: TransportMode
    @State private var expandedEventId: String?
    @State private var showFsm = false

    // Synchronized inspection & chart zoom state
    @State private var inspectedIndex: Int?
    @State private var timelineZoom: CGFloat = 1.0
    @State private var timelinePanFrac: CGFloat = 0.5
    @State private var ggZoom: CGFloat = 1.0
    @State private var fullscreenChart: FullscreenChartKind?

    init(
        trip: TripRecord,
        thresholdG: Float,
        onUpdateMeta: @escaping (String, SeatRole, TransportMode) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.trip = trip
        self.thresholdG = thresholdG
        self.onUpdateMeta = onUpdateMeta
        self.onDelete = onDelete
        _labelDraft = State(initialValue: trip.tripLabel)
        _seatDraft = State(initialValue: trip.seatRole)
        _modeDraft = State(initialValue: trip.transportMode)
        _expandedEventId = State(initialValue: trip.events.first?.id)
    }

    private var inspectedPoint: TrackPoint? {
        guard let idx = inspectedIndex, idx >= 0, idx < trip.track.count else { return nil }
        return trip.track[idx]
    }

    private func inspectNearestElapsedSec(_ elapsed: Float) {
        guard let idx = nearestTrackIndex(in: trip.track, toElapsedSec: elapsed) else { return }
        inspectedIndex = idx
        if let first = trip.track.first, let last = trip.track.last, last.es > first.es {
            timelinePanFrac = CGFloat((elapsed - first.es) / (last.es - first.es))
        }
    }

    private func setTimelineZoom(_ zoom: CGFloat) {
        timelineZoom = max(1.0, min(8.0, zoom))
        if let pt = inspectedPoint, let first = trip.track.first, let last = trip.track.last, last.es > first.es {
            timelinePanFrac = CGFloat((pt.es - first.es) / (last.es - first.es))
        }
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 12) {
                // Metadata & Seat Role Editor
                TelemetryCard {
                    Text("Trip Metadata, Mode & Seat Role").font(.headline)
                    TextField("Trip Label", text: $labelDraft)
                        .textFieldStyle(.roundedBorder)

                    Picker("Transport Mode", selection: $modeDraft) {
                        ForEach(TransportMode.allCases, id: \.self) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: modeDraft) { _, newVal in
                        guard newVal != trip.transportMode else { return }
                        onUpdateMeta(labelDraft, seatDraft, newVal)
                    }

                    Picker("Seat Role", selection: $seatDraft) {
                        Text("Front Pass.").tag(SeatRole.frontPassenger)
                        Text("Backseat").tag(SeatRole.backseatPassenger)
                        Text("Driver").tag(SeatRole.driver)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: seatDraft) { _, newVal in
                        guard newVal != trip.seatRole else { return }
                        onUpdateMeta(labelDraft, newVal, modeDraft)
                    }

                    if labelDraft != trip.tripLabel {
                        Button("Save Label & Sync") {
                            onUpdateMeta(labelDraft, seatDraft, modeDraft)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                // 5-Pillar Safety Score
                TelemetryCard {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("Trip Safety Score").font(.headline)
                                if let tag = TripDeviceLabel.extractDeviceTag(from: trip.tripLabel) {
                                    BadgePill(text: tag, tint: deviceBadgeColor(tag))
                                }
                            }
                            Text(String(format: "%.2f mi • %02d:%02d • Avg %d mph • Max %d mph", trip.distanceMiles, trip.durationSec / 60, trip.durationSec % 60, Int(trip.avgSpeedMph), Int(trip.maxSpeedMph)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(trip.score.overall)")
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                            .foregroundStyle(colorForScore(trip.score.overall))
                    }
                    .accessibilityIdentifier("trip_detail_score")
                    ScoreProgressRow(label: "Braking", value: trip.score.braking)
                    ScoreProgressRow(label: "Acceleration", value: trip.score.acceleration)
                    ScoreProgressRow(label: "Cornering", value: trip.score.cornering)
                    ScoreProgressRow(label: "Speeding", value: trip.score.speeding)
                    ScoreProgressRow(label: "Distraction", value: trip.score.distraction)
                }

                // Synced Interactive Scrubber & Timeline Zoom Hub
                if trip.track.count >= 2 {
                    TelemetryCard {
                        HStack {
                            Text("Synced Chart Inspector & Zoom")
                                .font(.subheadline.bold())
                            Spacer()
                            if inspectedIndex != nil || timelineZoom > 1.0 {
                                Button("Reset") {
                                    inspectedIndex = nil
                                    timelineZoom = 1.0
                                    timelinePanFrac = 0.5
                                    ggZoom = 1.0
                                }
                                .font(.caption2.bold())
                            }
                        }

                        if let pt = inspectedPoint {
                            Text(String(format: "%@ • %.1f mph • Long %+.2fg • Lat %+.2fg • ±%dm", formatMinSec(pt.es), pt.sp, pt.lg, pt.lt, Int(pt.ac)))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.yellow)
                        } else {
                            Text("Drag slider, pinch charts, or tap any map/chart point to inspect synchronously.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Slider(
                            value: Binding(
                                get: { Double(inspectedIndex ?? 0) },
                                set: { v in inspectedIndex = Int(v.rounded()) }
                            ),
                            in: 0...Double(max(1, trip.track.count - 1))
                        )
                        .tint(.cyan)
                        .accessibilityIdentifier("trip_scrubber_slider")

                        HStack(spacing: 6) {
                            Text("Zoom:")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                            ForEach([1.0, 2.0, 4.0, 8.0], id: \.self) { z in
                                let active = abs(timelineZoom - CGFloat(z)) < 0.2
                                Button("\(Int(z))×") {
                                    setTimelineZoom(CGFloat(z))
                                }
                                .font(.caption2.bold())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(active ? Color.cyan.opacity(0.24) : Color(.tertiarySystemGroupedBackground))
                                .foregroundStyle(active ? .cyan : .secondary)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("zoom_\(Int(z))x")
                            }
                        }

                        if timelineZoom > 1.01 {
                            HStack(spacing: 8) {
                                Text("Pan")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Slider(
                                    value: Binding(
                                        get: { Double(timelinePanFrac) },
                                        set: { timelinePanFrac = CGFloat($0) }
                                    ),
                                    in: 0...1
                                )
                                .tint(.teal)
                            }
                        }
                    }
                }

                // 1. Interactive Native Apple Map Route
                TelemetryCard {
                    HStack {
                        Text("1. Route Map (Speed + Event Pins)")
                            .font(.headline)
                        Spacer()
                    }
                    ChartLegendRow(items: [("<20", .cyan), ("20-40", .teal), ("40-60", .orange), ("60+", .red)])
                    InteractiveRouteMapView(
                        track: trip.track,
                        events: trip.events,
                        inspectedPoint: inspectedPoint,
                        allowMapGestures: true,
                        onSelectElapsedSec: { inspectNearestElapsedSec($0) },
                        onExpand: { fullscreenChart = .map }
                    )
                    .frame(height: 240)
                }

                // 2. Interactive Speed Profile
                TelemetryCard {
                    HStack {
                        Text("2. Speed Profile & Event Markers").font(.headline)
                        Spacer()
                        Button {
                            fullscreenChart = .speed
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("expand_speed_btn")
                    }
                    SpeedTimelineChartView(
                        track: trip.track,
                        events: trip.events,
                        zoomLevel: timelineZoom,
                        windowCenterFrac: timelinePanFrac,
                        inspectedPoint: inspectedPoint,
                        onSelectElapsedSec: { inspectNearestElapsedSec($0) },
                        onPinchZoomChange: { setTimelineZoom($0) }
                    )
                    .frame(height: 175)
                }

                // 3. Long & Lat G Timeline (Stacked title & legend prevents horizontal overflow shake)
                TelemetryCard {
                    HStack {
                        Text("3. Vehicle Long & Lat G Timeline").font(.headline)
                        Spacer()
                        Button {
                            fullscreenChart = .accel
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                    }
                    ChartLegendRow(items: [("Long G", .cyan), ("Lat G", .orange), ("Threshold", .red)])
                    AccelTimelineChartView(
                        track: trip.track,
                        thresholdG: thresholdG,
                        zoomLevel: timelineZoom,
                        windowCenterFrac: timelinePanFrac,
                        inspectedPoint: inspectedPoint,
                        onSelectElapsedSec: { inspectNearestElapsedSec($0) },
                        onPinchZoomChange: { setTimelineZoom($0) }
                    )
                    .frame(height: 175)
                }

                // 4. Interactive G-G Friction Circle Scatter
                TelemetryCard {
                    HStack {
                        Text("4. Trip G-G Friction Circle").font(.headline)
                        Spacer()
                        ForEach([1.0, 2.0, 3.0], id: \.self) { z in
                            let active = abs(ggZoom - CGFloat(z)) < 0.2
                            Button("\(Int(z))×") { ggZoom = CGFloat(z) }
                                .font(.caption2.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(active ? Color.cyan.opacity(0.24) : Color(.tertiarySystemGroupedBackground))
                                .foregroundStyle(active ? .cyan : .secondary)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                        }
                        Button {
                            fullscreenChart = .gg
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                    }
                    GGFrictionCircleView(
                        currentLongG: 0,
                        currentLatG: 0,
                        samples: [],
                        thresholdG: thresholdG,
                        scatterPoints: trip.track,
                        zoomScale: ggZoom,
                        inspectedPoint: inspectedPoint,
                        onSelectTrackIndex: { idx in inspectedIndex = idx }
                    )
                    .frame(height: 225)
                }

                // 5. Driving Events & Interactive 5s IMU Waveform Zoom
                TelemetryCard {
                    Text("5. Driving Events & 5s IMU Waveform Zoom (\(trip.events.count))").font(.headline)
                    if trip.events.isEmpty {
                        Text("Clean trip — zero harsh or distraction events detected.")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        ForEach(trip.events) { ev in
                            let isExpanded = expandedEventId == ev.id
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(ev.displayName) (@\(Int(ev.elapsedTripSec))s)")
                                        .font(.caption.bold())
                                        .foregroundStyle(colorForEvent(ev.type))
                                    Spacer()
                                    Text(isExpanded ? "Hide Wave ▲" : "Zoom Wave ▼")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(ev.details)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if isExpanded {
                                    ChartLegendRow(items: [("Long G", .cyan), ("Lat G", .orange)])
                                    EventWaveformZoomChartView(samples: ev.waveformSnippet)
                                        .frame(height: 138)
                                }
                            }
                            .padding(10)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .onTapGesture {
                                expandedEventId = isExpanded ? nil : ev.id
                                inspectNearestElapsedSec(ev.elapsedTripSec)
                            }
                        }
                    }

                    if !trip.impacts.isEmpty {
                        Divider()
                        Text("Stage-2 Impact Classifications (\(trip.impacts.count))")
                            .font(.caption.bold())
                        ForEach(trip.impacts, id: \.timestampMs) { imp in
                            Text("• \(imp.verdict.label): \(imp.reason)")
                                .font(.caption2)
                                .foregroundStyle(imp.verdict == .potentialImpact ? .red : .green)
                        }
                    }
                }

                // Vitals, Offline Codec & Lazy Multi-Format Export
                TelemetryCard {
                    Text("Vitals, Offline Codec & Export").font(.headline)
                    HStack(spacing: 8) {
                        StatPill(label: "BATT DELTA", value: "-\(trip.batteryDeltaPct)%", tint: .green)
                        StatPill(label: "AVG GNSS", value: "±\(Int(trip.avgAccuracyM))m", tint: .cyan)
                        StatPill(label: "VERT RMS", value: String(format: "%.3fg", trip.avgVertRmsG), tint: .purple)
                    }
                    if trip.rawPayloadBytes > 0 {
                        let savedPct = max(0, min(99, 100 - Int(Double(trip.gzipPayloadBytes) * 100.0 / Double(max(1, trip.rawPayloadBytes)))))
                        HStack(spacing: 8) {
                            StatPill(label: "RAW JSON", value: String(format: "%.1f KB", Double(trip.rawPayloadBytes) / 1024.0), tint: .secondary)
                            StatPill(label: "GZIP CODEC", value: String(format: "%.1f KB (-%d%%)", Double(trip.gzipPayloadBytes) / 1024.0, savedPct), tint: .teal)
                            StatPill(label: "CHUNKS", value: "\(trip.idempotentChunkCount) × 16KB", tint: .cyan)
                        }
                    }

                    Button(showFsm ? "Hide FSM Log (\(trip.fsmLog.count))" : "Show FSM Transition Log (\(trip.fsmLog.count))") {
                        showFsm.toggle()
                    }
                    .font(.caption)

                    if showFsm {
                        ForEach(trip.fsmLog, id: \.ts) { tr in
                            Text("\(tr.from.label) → \(tr.to.label): \(tr.reason)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        ShareLink(
                            item: TripExportDocument(trip: trip, format: .csv),
                            preview: SharePreview("trip_\(trip.id).csv")
                        ) {
                            Text("CSV").font(.caption.bold()).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("export_csv_btn")

                        ShareLink(
                            item: TripExportDocument(trip: trip, format: .gpx),
                            preview: SharePreview("trip_\(trip.id).gpx")
                        ) {
                            Text("GPX").font(.caption.bold()).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("export_gpx_btn")

                        ShareLink(
                            item: TripExportDocument(trip: trip, format: .json),
                            preview: SharePreview("trip_\(trip.id).json")
                        ) {
                            Text("JSON").font(.caption.bold()).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("export_json_btn")
                    }
                }
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("trip_detail_scroll")
        .navigationTitle(trip.tripLabel.isEmpty ? "Trip \(trip.id)" : trip.tripLabel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .destructiveAction) {
                Button("Delete", role: .destructive) {
                    onDelete()
                    dismiss()
                }
            }
        }
        .sheet(item: $fullscreenChart) { kind in
            NavigationStack {
                VStack(spacing: 12) {
                    if let pt = inspectedPoint {
                        Text(String(format: "%@ • %.1f mph • Long %+.2fg • Lat %+.2fg", formatMinSec(pt.es), pt.sp, pt.lg, pt.lt))
                            .font(.caption.monospaced())
                            .foregroundStyle(.yellow)
                    }

                    switch kind {
                    case .map:
                        InteractiveRouteMapView(
                            track: trip.track,
                            events: trip.events,
                            inspectedPoint: inspectedPoint,
                            allowMapGestures: true,
                            onSelectElapsedSec: { inspectNearestElapsedSec($0) }
                        )
                    case .speed:
                        SpeedTimelineChartView(
                            track: trip.track,
                            events: trip.events,
                            zoomLevel: timelineZoom,
                            windowCenterFrac: timelinePanFrac,
                            inspectedPoint: inspectedPoint,
                            onSelectElapsedSec: { inspectNearestElapsedSec($0) },
                            onPinchZoomChange: { setTimelineZoom($0) }
                        )
                    case .accel:
                        AccelTimelineChartView(
                            track: trip.track,
                            thresholdG: thresholdG,
                            zoomLevel: timelineZoom,
                            windowCenterFrac: timelinePanFrac,
                            inspectedPoint: inspectedPoint,
                            onSelectElapsedSec: { inspectNearestElapsedSec($0) },
                            onPinchZoomChange: { setTimelineZoom($0) }
                        )
                    case .gg:
                        GGFrictionCircleView(
                            currentLongG: 0,
                            currentLatG: 0,
                            samples: [],
                            thresholdG: thresholdG,
                            scatterPoints: trip.track,
                            zoomScale: ggZoom,
                            inspectedPoint: inspectedPoint,
                            onSelectTrackIndex: { inspectedIndex = $0 }
                        )
                    }

                    if trip.track.count >= 2 {
                        Slider(
                            value: Binding(
                                get: { Double(inspectedIndex ?? 0) },
                                set: { v in inspectedIndex = Int(v.rounded()) }
                            ),
                            in: 0...Double(max(1, trip.track.count - 1))
                        )
                        .tint(.cyan)
                    }

                    if kind == .speed || kind == .accel {
                        HStack(spacing: 8) {
                            ForEach([1.0, 2.0, 4.0, 8.0], id: \.self) { z in
                                Button("\(Int(z))×") { setTimelineZoom(CGFloat(z)) }
                                    .buttonStyle(.bordered)
                                    .tint(abs(timelineZoom - CGFloat(z)) < 0.2 ? .cyan : .secondary)
                            }
                        }
                        if timelineZoom > 1.01 {
                            Slider(
                                value: Binding(
                                    get: { Double(timelinePanFrac) },
                                    set: { timelinePanFrac = CGFloat($0) }
                                ),
                                in: 0...1
                            )
                            .tint(.teal)
                        }
                    } else if kind == .gg {
                        HStack(spacing: 8) {
                            ForEach([1.0, 2.0, 3.0], id: \.self) { z in
                                Button("\(Int(z))×") { ggZoom = CGFloat(z) }
                                    .buttonStyle(.bordered)
                                    .tint(abs(ggZoom - CGFloat(z)) < 0.2 ? .cyan : .secondary)
                            }
                        }
                    }
                }
                .padding()
                .navigationTitle(kind.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { fullscreenChart = nil }
                            .accessibilityIdentifier("fullscreen_done_btn")
                    }
                }
            }
        }
    }
}

private struct ScoreProgressRow: View {
    let label: String
    let value: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text("\(value)").font(.caption.bold()).foregroundStyle(colorForScore(value))
            }
            ProgressView(value: Double(value), total: 100)
                .tint(colorForScore(value))
        }
    }
}
