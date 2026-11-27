import SwiftUI
import MapKit
import CoreLocation
import TelematicsEngine

func colorForEvent(_ type: EventType) -> Color {
    switch type {
    case .hardBrake: return .red
    case .rapidAccel: return .orange
    case .harshCornerLeft, .harshCornerRight: return .cyan
    case .speeding: return .purple
    case .distractionScreen, .distractionHandheld: return .yellow
    case .potentialImpact: return .pink
    }
}

func colorForScore(_ score: Int) -> Color {
    if score >= 85 { return .green }
    if score >= 70 { return .orange }
    return .red
}

func deviceBadgeColor(_ tag: String) -> Color {
    let upper = tag.uppercased()
    if upper.contains("S23") { return .indigo }
    if upper.contains("S20") { return .cyan }
    if upper.contains("IPHONE") || upper.contains("IPAD") { return .mint }
    return .teal
}

func downsampleTrack(_ track: [TrackPoint], maxPoints: Int = 350, harshThresholdG: Float? = nil) -> [TrackPoint] {
    guard track.count > maxPoints, maxPoints > 2 else { return track }
    let step = Double(track.count - 1) / Double(maxPoints - 1)
    var keptIndices = Set<Int>()
    for i in 0..<maxPoints {
        keptIndices.insert(Int((Double(i) * step).rounded()))
    }
    keptIndices.insert(0)
    keptIndices.insert(track.count - 1)
    if let th = harshThresholdG {
        for (idx, pt) in track.enumerated() {
            if sqrt(pt.lt * pt.lt + pt.lg * pt.lg) >= th {
                keptIndices.insert(idx)
            }
        }
    }
    return keptIndices.sorted().map { track[$0] }
}

func windowedTrack(_ track: [TrackPoint], zoom: CGFloat, centerFrac: CGFloat) -> (slice: [TrackPoint], minT: Float, maxT: Float) {
    guard let first = track.first, let last = track.last, track.count >= 2 else {
        return (track, 0, 1)
    }
    let totalSpan = max(1.0, last.es - first.es)
    let clampedZoom = max(1.0, min(8.0, zoom))
    if clampedZoom <= 1.01 {
        return (track, first.es, first.es + totalSpan)
    }
    let visibleSpan = totalSpan / Float(clampedZoom)
    let clampedCenter = Float(max(0.0, min(1.0, centerFrac)))
    var startT = first.es + clampedCenter * totalSpan - visibleSpan * 0.5
    startT = max(first.es, min(first.es + totalSpan - visibleSpan, startT))
    let endT = startT + visibleSpan
    var slice = track.filter { $0.es >= startT && $0.es <= endT }
    if slice.count < 2 {
        slice = track
    }
    return (slice, startT, endT)
}

func nearestTrackIndex(in track: [TrackPoint], toElapsedSec target: Float) -> Int? {
    guard !track.isEmpty else { return nil }
    var bestIdx = 0
    var bestDiff = abs(track[0].es - target)
    for (i, pt) in track.enumerated() {
        let diff = abs(pt.es - target)
        if diff < bestDiff {
            bestDiff = diff
            bestIdx = i
        }
    }
    return bestIdx
}

func formatMinSec(_ sec: Float) -> String {
    let total = max(0, Int(sec.rounded()))
    return String(format: "%02d:%02d", total / 60, total % 60)
}

struct RouteMapSegment: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    let speedBucket: Int
    var color: Color {
        switch speedBucket {
        case 3: return .red
        case 2: return .orange
        case 1: return .teal
        default: return .cyan
        }
    }
}

func buildSpeedColorSegments(track: [TrackPoint]) -> [RouteMapSegment] {
    let valid = downsampleTrack(track.filter { $0.lat != 0 || $0.lon != 0 }, maxPoints: 500)
    guard valid.count >= 2 else { return [] }

    func bucket(_ sp: Float) -> Int {
        if sp >= 60 { return 3 }
        if sp >= 40 { return 2 }
        if sp >= 20 { return 1 }
        return 0
    }

    var segments: [RouteMapSegment] = []
    var currentBucket = bucket(valid[1].sp)
    var coords: [CLLocationCoordinate2D] = [
        CLLocationCoordinate2D(latitude: valid[0].lat, longitude: valid[0].lon)
    ]

    for i in 1..<valid.count {
        let pt = valid[i]
        let coord = CLLocationCoordinate2D(latitude: pt.lat, longitude: pt.lon)
        let b = bucket(pt.sp)
        if b == currentBucket {
            coords.append(coord)
        } else {
            coords.append(coord)
            if coords.count >= 2 {
                segments.append(RouteMapSegment(id: segments.count, coordinates: coords, speedBucket: currentBucket))
            }
            currentBucket = b
            coords = [coord]
        }
    }
    if coords.count >= 2 {
        segments.append(RouteMapSegment(id: segments.count, coordinates: coords, speedBucket: currentBucket))
    }
    return segments
}

private func routeBoundingRegion(for valid: [TrackPoint]) -> MKCoordinateRegion {
    let lats = valid.map(\.lat)
    let lons = valid.map(\.lon)
    let minLat = lats.min() ?? 37.7755
    let maxLat = lats.max() ?? 37.7755
    let minLon = lons.min() ?? -122.4185
    let maxLon = lons.max() ?? -122.4185
    let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2.0, longitude: (minLon + maxLon) / 2.0)
    let spanLat = max(0.004, (maxLat - minLat) * 1.28)
    let spanLon = max(0.004, (maxLon - minLon) * 1.28)
    return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: spanLat, longitudeDelta: spanLon))
}

struct InteractiveRouteMapView: View {
    let track: [TrackPoint]
    let events: [DrivingEvent]
    var inspectedPoint: TrackPoint? = nil
    var allowMapGestures: Bool = true
    var onSelectElapsedSec: ((Float) -> Void)? = nil
    var onExpand: (() -> Void)? = nil

    @State private var cameraPosition: MapCameraPosition
    @State private var useSatellite = false
    private let segments: [RouteMapSegment]
    private let validPoints: [TrackPoint]
    private let defaultRegion: MKCoordinateRegion

    init(
        track: [TrackPoint],
        events: [DrivingEvent],
        inspectedPoint: TrackPoint? = nil,
        allowMapGestures: Bool = true,
        onSelectElapsedSec: ((Float) -> Void)? = nil,
        onExpand: (() -> Void)? = nil
    ) {
        self.track = track
        self.events = events
        self.inspectedPoint = inspectedPoint
        self.allowMapGestures = allowMapGestures
        self.onSelectElapsedSec = onSelectElapsedSec
        self.onExpand = onExpand
        let valid = track.filter { $0.lat != 0 || $0.lon != 0 }
        self.validPoints = valid
        self.segments = buildSpeedColorSegments(track: valid)
        let region = routeBoundingRegion(for: valid)
        self.defaultRegion = region
        _cameraPosition = State(initialValue: .region(region))
    }

    var body: some View {
        if validPoints.count < 2 {
            RouteMapCanvasView(track: track, events: events)
        } else {
            ZStack(alignment: .topTrailing) {
                Map(
                    position: $cameraPosition,
                    interactionModes: allowMapGestures ? .all : []
                ) {
                    ForEach(segments) { seg in
                        MapPolyline(coordinates: seg.coordinates)
                            .stroke(seg.color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }

                    if let start = validPoints.first {
                        Annotation("Start", coordinate: CLLocationCoordinate2D(latitude: start.lat, longitude: start.lon)) {
                            Circle()
                                .fill(.green)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }

                    if let end = validPoints.last {
                        Annotation("End", coordinate: CLLocationCoordinate2D(latitude: end.lat, longitude: end.lon)) {
                            Circle()
                                .fill(.cyan)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }

                    ForEach(events.filter { $0.lat != 0 || $0.lon != 0 }) { ev in
                        Annotation(ev.displayName, coordinate: CLLocationCoordinate2D(latitude: ev.lat, longitude: ev.lon)) {
                            Button {
                                onSelectElapsedSec?(ev.elapsedTripSec)
                            } label: {
                                Circle()
                                    .fill(colorForEvent(ev.type))
                                    .frame(width: 12, height: 12)
                                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let pt = inspectedPoint, (pt.lat != 0 || pt.lon != 0) {
                        Annotation("\(Int(pt.sp)) mph", coordinate: CLLocationCoordinate2D(latitude: pt.lat, longitude: pt.lon)) {
                            VStack(spacing: 2) {
                                Text("\(Int(pt.sp)) mph")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.ultraThickMaterial)
                                    .clipShape(Capsule())
                                Circle()
                                    .fill(.yellow)
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(.black, lineWidth: 2))
                            }
                        }
                    }
                }
                .mapStyle(useSatellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("trip_route_map")

                HStack(spacing: 6) {
                    Button(useSatellite ? "Map" : "Sat") {
                        useSatellite.toggle()
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())

                    Button("Fit") {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            cameraPosition = .region(defaultRegion)
                        }
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())

                    if let onExpand {
                        Button {
                            onExpand()
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.bold())
                                .padding(6)
                                .background(.ultraThinMaterial)
                                .clipShape(Circle())
                        }
                        .accessibilityIdentifier("expand_map_btn")
                    }
                }
                .padding(8)
            }
        }
    }
}

struct TelemetryCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.gray.opacity(0.22), lineWidth: 1)
        )
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: proposal.width ?? usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

struct StatPill: View {
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.subheadline.bold())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct BadgePill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14))
            .clipShape(Capsule())
    }
}

struct ChartLegendRow: View {
    let items: [(String, Color)]

    var body: some View {
        FlowLayout(spacing: 10, lineSpacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    Circle()
                        .fill(item.1)
                        .frame(width: 8, height: 8)
                    Text(item.0)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct GGFrictionCircleView: View {
    let currentLongG: Float
    let currentLatG: Float
    let samples: [ImuSample]
    let thresholdG: Float
    var scatterPoints: [TrackPoint] = []
    var maxRangeG: CGFloat = 0.7
    var zoomScale: CGFloat = 1.0
    var inspectedPoint: TrackPoint? = nil
    var onSelectTrackIndex: ((Int) -> Void)? = nil

    private var effectiveRange: CGFloat {
        max(0.15, maxRangeG / max(1.0, zoomScale))
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let minDim = min(size.width, size.height)
                let cx = size.width / 2
                let cy = size.height / 2
                let radius = minDim * 0.41
                let rangeG = effectiveRange

                let ringValues: [Double] = rangeG <= 0.38 ? [0.1, 0.2, 0.3] : [0.2, 0.4, 0.6]
                for gRing in ringValues where CGFloat(gRing) <= rangeG {
                    let r = radius * CGFloat(gRing) / rangeG
                    let circle = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                    ctx.stroke(circle, with: .color(.gray.opacity(0.32)), lineWidth: 1)
                    ctx.draw(
                        Text(String(format: "%.1fg", gRing)).font(.system(size: 9)).foregroundStyle(.secondary),
                        at: CGPoint(x: cx + 14, y: cy - r + 8)
                    )
                }

                let threshR = min(radius, radius * CGFloat(thresholdG) / rangeG)
                let threshCircle = Path(ellipseIn: CGRect(x: cx - threshR, y: cy - threshR, width: threshR * 2, height: threshR * 2))
                ctx.stroke(threshCircle, with: .color(.orange.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))

                var axes = Path()
                axes.move(to: CGPoint(x: cx - radius, y: cy))
                axes.addLine(to: CGPoint(x: cx + radius, y: cy))
                axes.move(to: CGPoint(x: cx, y: cy - radius))
                axes.addLine(to: CGPoint(x: cx, y: cy + radius))
                ctx.stroke(axes, with: .color(.gray.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                ctx.draw(Text("ACCEL").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary), at: CGPoint(x: cx, y: cy - radius - 9))
                ctx.draw(Text("BRAKE").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary), at: CGPoint(x: cx, y: cy + radius + 9))
                ctx.draw(Text("L").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary), at: CGPoint(x: cx - radius - 9, y: cy))
                ctx.draw(Text("R").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary), at: CGPoint(x: cx + radius + 9, y: cy))

                if !scatterPoints.isEmpty {
                    let sampled = downsampleTrack(scatterPoints, maxPoints: 400, harshThresholdG: thresholdG)
                    var normalPath = Path()
                    var harshPath = Path()
                    for pt in sampled {
                        let nx = max(-1, min(1, CGFloat(pt.lt) / rangeG))
                        let ny = max(-1, min(1, CGFloat(pt.lg) / rangeG))
                        let px = cx + nx * radius
                        let py = cy - ny * radius
                        let mag = sqrt(pt.lt * pt.lt + pt.lg * pt.lg)
                        let rect = CGRect(x: px - 2.3, y: py - 2.3, width: 4.6, height: 4.6)
                        if mag >= thresholdG {
                            harshPath.addEllipse(in: rect)
                        } else {
                            normalPath.addEllipse(in: rect)
                        }
                    }
                    ctx.fill(normalPath, with: .color(.cyan.opacity(0.58)))
                    ctx.fill(harshPath, with: .color(.red))

                    if let ins = inspectedPoint {
                        let nx = max(-1, min(1, CGFloat(ins.lt) / rangeG))
                        let ny = max(-1, min(1, CGFloat(ins.lg) / rangeG))
                        let ix = cx + nx * radius
                        let iy = cy - ny * radius
                        var vec = Path()
                        vec.move(to: CGPoint(x: cx, y: cy))
                        vec.addLine(to: CGPoint(x: ix, y: iy))
                        ctx.stroke(vec, with: .color(.yellow), lineWidth: 2)
                        ctx.fill(Path(ellipseIn: CGRect(x: ix - 6, y: iy - 6, width: 12, height: 12)), with: .color(.yellow))
                        ctx.fill(Path(ellipseIn: CGRect(x: ix - 2.5, y: iy - 2.5, width: 5, height: 5)), with: .color(.black))
                    }
                    return
                }

                let tail = samples.suffix(120)
                for (idx, s) in tail.enumerated() {
                    let nx = max(-1, min(1, CGFloat(s.latG) / rangeG))
                    let ny = max(-1, min(1, CGFloat(s.longG) / rangeG))
                    let px = cx + nx * radius
                    let py = cy - ny * radius
                    let alpha = Double(idx + 1) / Double(max(1, tail.count)) * 0.7
                    ctx.fill(Path(ellipseIn: CGRect(x: px - 2.2, y: py - 2.2, width: 4.4, height: 4.4)), with: .color(.teal.opacity(alpha)))
                }

                let curNx = max(-1, min(1, CGFloat(currentLatG) / rangeG))
                let curNy = max(-1, min(1, CGFloat(currentLongG) / rangeG))
                let curX = cx + curNx * radius
                let curY = cy - curNy * radius
                let mag = sqrt(currentLatG * currentLatG + currentLongG * currentLongG)
                let curCol: Color = mag >= thresholdG ? .red : (mag >= thresholdG * 0.65 ? .orange : .green)
                var vec = Path()
                vec.move(to: CGPoint(x: cx, y: cy))
                vec.addLine(to: CGPoint(x: curX, y: curY))
                ctx.stroke(vec, with: .color(curCol), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ctx.fill(Path(ellipseIn: CGRect(x: curX - 6, y: curY - 6, width: 12, height: 12)), with: .color(curCol))
                ctx.fill(Path(ellipseIn: CGRect(x: curX - 2.2, y: curY - 2.2, width: 4.4, height: 4.4)), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let onSelectTrackIndex, !scatterPoints.isEmpty else { return }
                        let size = geo.size
                        let minDim = min(size.width, size.height)
                        let cx = size.width / 2
                        let cy = size.height / 2
                        let radius = max(10, minDim * 0.41)
                        let targetLat = Float((value.location.x - cx) / radius * effectiveRange)
                        let targetLong = Float((cy - value.location.y) / radius * effectiveRange)
                        var bestIdx = 0
                        var bestDist = Float.greatestFiniteMagnitude
                        for (idx, pt) in scatterPoints.enumerated() {
                            let d = pow(pt.lt - targetLat, 2) + pow(pt.lg - targetLong, 2)
                            if d < bestDist {
                                bestDist = d
                                bestIdx = idx
                            }
                        }
                        onSelectTrackIndex(bestIdx)
                    }
            )
        }
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct OscilloscopeView: View {
    let samples: [ImuSample]
    var mode: WaveformMode = .vehicle

    private var yRange: Float {
        switch mode {
        case .vehicle, .filterCompare: return 0.8
        case .rawPhone: return 2.0
        case .gyro: return 4.0
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let padLeft: CGFloat = 38
            let w = max(10, size.width - padLeft - 8)
            let h = size.height
            let cy = h / 2

            for v in [-yRange, -yRange / 2, 0, yRange / 2, yRange] {
                let y = cy - CGFloat(v / yRange) * (h * 0.43)
                var grid = Path()
                grid.move(to: CGPoint(x: padLeft, y: y))
                grid.addLine(to: CGPoint(x: padLeft + w, y: y))
                ctx.stroke(grid, with: .color(.gray.opacity(v == 0 ? 0.5 : 0.25)), lineWidth: v == 0 ? 1.5 : 1)
                ctx.draw(Text(String(format: "%.1f", v)).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: 18, y: y))
            }

            let slice = Array(samples.suffix(160))
            guard slice.count >= 2 else {
                ctx.draw(Text("Waiting for IMU samples...").font(.caption).foregroundStyle(.secondary), at: CGPoint(x: padLeft + 90, y: cy - 10))
                return
            }

            func tracePath(_ val: (ImuSample) -> Float) -> Path {
                var p = Path()
                for (i, s) in slice.enumerated() {
                    let x = padLeft + CGFloat(i) / CGFloat(slice.count - 1) * w
                    let clamped = max(-yRange, min(yRange, val(s)))
                    let y = cy - CGFloat(clamped / yRange) * (h * 0.43)
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                    else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
                return p
            }

            switch mode {
            case .vehicle:
                ctx.stroke(tracePath { $0.longG }, with: .color(.cyan), lineWidth: 2)
                ctx.stroke(tracePath { $0.latG }, with: .color(.orange), lineWidth: 1.7)
                ctx.stroke(tracePath { $0.vertG }, with: .color(.purple), lineWidth: 1.4)
            case .rawPhone:
                ctx.stroke(tracePath { $0.rawPhoneX }, with: .color(.red), lineWidth: 1.8)
                ctx.stroke(tracePath { $0.rawPhoneY }, with: .color(.green), lineWidth: 1.8)
                ctx.stroke(tracePath { $0.rawPhoneZ }, with: .color(.cyan), lineWidth: 1.8)
            case .gyro:
                ctx.stroke(tracePath { $0.gyroX }, with: .color(.red), lineWidth: 1.8)
                ctx.stroke(tracePath { $0.gyroY }, with: .color(.green), lineWidth: 1.8)
                ctx.stroke(tracePath { $0.gyroZ }, with: .color(.orange), lineWidth: 1.8)
            case .filterCompare:
                ctx.stroke(tracePath { $0.rawLongG }, with: .color(.gray.opacity(0.6)), lineWidth: 1.5)
                ctx.stroke(tracePath { $0.longG }, with: .color(.cyan), lineWidth: 2.5)
            }
        }
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct RouteMapCanvasView: View {
    let track: [TrackPoint]
    let events: [DrivingEvent]

    var body: some View {
        Canvas { ctx, size in
            let validRaw = track.filter { $0.lat != 0 || $0.lon != 0 }
            let valid = downsampleTrack(validRaw, maxPoints: 350)
            guard valid.count >= 2 else {
                ctx.draw(Text("Need ≥ 2 GPS points to draw route").font(.caption).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let refLat = valid[0].lat
            let refLon = valid[0].lon
            let cosLat = cos(refLat * .pi / 180.0)

            func toMeters(_ lat: Double, _ lon: Double) -> (CGFloat, CGFloat) {
                let east = CGFloat((lon - refLon) * 111_111.0 * cosLat)
                let north = CGFloat((lat - refLat) * 111_111.0)
                return (east, north)
            }

            let pts = valid.map { (toMeters($0.lat, $0.lon), $0.sp) }
            let minX = pts.map(\.0.0).min() ?? 0
            let maxX = pts.map(\.0.0).max() ?? 0
            let minY = pts.map(\.0.1).min() ?? 0
            let maxY = pts.map(\.0.1).max() ?? 0
            let spanX = max(20, maxX - minX)
            let spanY = max(20, maxY - minY)
            let pad: CGFloat = 18
            let scale = min((size.width - pad * 2) / spanX, (size.height - pad * 2) / spanY)
            let offsetX = (size.width - spanX * scale) / 2
            let offsetY = (size.height - spanY * scale) / 2

            func toScreen(_ east: CGFloat, _ north: CGFloat) -> CGPoint {
                CGPoint(x: offsetX + (east - minX) * scale, y: size.height - offsetY - (north - minY) * scale)
            }

            var cyanPath = Path()
            var tealPath = Path()
            var orangePath = Path()
            var redPath = Path()
            for i in 1..<pts.count {
                let p0 = toScreen(pts[i - 1].0.0, pts[i - 1].0.1)
                let p1 = toScreen(pts[i].0.0, pts[i].0.1)
                let spd = pts[i].1
                if spd >= 60 {
                    redPath.move(to: p0); redPath.addLine(to: p1)
                } else if spd >= 40 {
                    orangePath.move(to: p0); orangePath.addLine(to: p1)
                } else if spd >= 20 {
                    tealPath.move(to: p0); tealPath.addLine(to: p1)
                } else {
                    cyanPath.move(to: p0); cyanPath.addLine(to: p1)
                }
            }
            let routeStroke = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
            ctx.stroke(cyanPath, with: .color(.cyan), style: routeStroke)
            ctx.stroke(tealPath, with: .color(.teal), style: routeStroke)
            ctx.stroke(orangePath, with: .color(.orange), style: routeStroke)
            ctx.stroke(redPath, with: .color(.red), style: routeStroke)

            let startPos = toScreen(pts[0].0.0, pts[0].0.1)
            let endPos = toScreen(pts[pts.count - 1].0.0, pts[pts.count - 1].0.1)
            ctx.fill(Path(ellipseIn: CGRect(x: startPos.x - 5, y: startPos.y - 5, width: 10, height: 10)), with: .color(.green))
            ctx.fill(Path(ellipseIn: CGRect(x: endPos.x - 5.5, y: endPos.y - 5.5, width: 11, height: 11)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: endPos.x - 3, y: endPos.y - 3, width: 6, height: 6)), with: .color(.cyan))

            for ev in events where ev.lat != 0 || ev.lon != 0 {
                let (e, n) = toMeters(ev.lat, ev.lon)
                let pos = toScreen(e, n)
                ctx.fill(Path(ellipseIn: CGRect(x: pos.x - 5, y: pos.y - 5, width: 10, height: 10)), with: .color(colorForEvent(ev.type)))
                ctx.fill(Path(ellipseIn: CGRect(x: pos.x - 2, y: pos.y - 2, width: 4, height: 4)), with: .color(.white))
            }
        }
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SpeedTimelineChartView: View {
    let track: [TrackPoint]
    let events: [DrivingEvent]
    var zoomLevel: CGFloat = 1.0
    var windowCenterFrac: CGFloat = 0.5
    var inspectedPoint: TrackPoint? = nil
    var onSelectElapsedSec: ((Float) -> Void)? = nil
    var onPinchZoomChange: ((CGFloat) -> Void)? = nil

    @State private var pinchStartZoom: CGFloat = 1.0

    var body: some View {
        let win = windowedTrack(track, zoom: zoomLevel, centerFrac: windowCenterFrac)
        let pts = downsampleTrack(win.slice, maxPoints: 350)
        let minT = win.minT
        let maxT = max(minT + 1, win.maxT)

        GeometryReader { geo in
            Canvas { ctx, size in
                guard pts.count >= 2 else {
                    ctx.draw(Text("No GPS track points recorded").font(.caption).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                    return
                }
                let padLeft: CGFloat = 34
                let padBottom: CGFloat = 18
                let w = max(10, size.width - padLeft - 8)
                let h = max(10, size.height - padBottom - 8)
                let maxSpd = max(25, (pts.map(\.sp).max() ?? 25) * 1.15)

                for spd in [0, maxSpd * 0.5, maxSpd] {
                    let y = 8 + h - CGFloat(spd / maxSpd) * h
                    var g = Path()
                    g.move(to: CGPoint(x: padLeft, y: y))
                    g.addLine(to: CGPoint(x: padLeft + w, y: y))
                    ctx.stroke(g, with: .color(.gray.opacity(0.28)), lineWidth: 1)
                    ctx.draw(Text("\(Int(spd))").font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: 16, y: y))
                }

                var line = Path()
                var fill = Path()
                for (idx, pt) in pts.enumerated() {
                    let x = padLeft + CGFloat((pt.es - minT) / (maxT - minT)) * w
                    let y = 8 + h - min(1, max(0, CGFloat(pt.sp / maxSpd))) * h
                    if idx == 0 {
                        line.move(to: CGPoint(x: x, y: y))
                        fill.move(to: CGPoint(x: x, y: 8 + h))
                        fill.addLine(to: CGPoint(x: x, y: y))
                    } else {
                        line.addLine(to: CGPoint(x: x, y: y))
                        fill.addLine(to: CGPoint(x: x, y: y))
                    }
                    if idx == pts.count - 1 {
                        fill.addLine(to: CGPoint(x: x, y: 8 + h))
                        fill.closeSubpath()
                    }
                }
                ctx.fill(fill, with: .color(.cyan.opacity(0.16)))
                ctx.stroke(line, with: .color(.cyan), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

                for ev in events where ev.elapsedTripSec >= minT && ev.elapsedTripSec <= maxT {
                    let frac = min(1, max(0, CGFloat((ev.elapsedTripSec - minT) / (maxT - minT))))
                    let x = padLeft + frac * w
                    var marker = Path()
                    marker.move(to: CGPoint(x: x, y: 8))
                    marker.addLine(to: CGPoint(x: x, y: 8 + h))
                    ctx.stroke(marker, with: .color(colorForEvent(ev.type).opacity(0.5)), lineWidth: 1.5)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: 10, width: 7, height: 7)), with: .color(colorForEvent(ev.type)))
                }

                if let ins = inspectedPoint, ins.es >= minT && ins.es <= maxT {
                    let frac = min(1, max(0, CGFloat((ins.es - minT) / (maxT - minT))))
                    let ix = padLeft + frac * w
                    let iy = 8 + h - min(1, max(0, CGFloat(ins.sp / maxSpd))) * h
                    var cross = Path()
                    cross.move(to: CGPoint(x: ix, y: 8))
                    cross.addLine(to: CGPoint(x: ix, y: 8 + h))
                    ctx.stroke(cross, with: .color(.yellow), lineWidth: 1.6)
                    ctx.fill(Path(ellipseIn: CGRect(x: ix - 5, y: iy - 5, width: 10, height: 10)), with: .color(.yellow))
                    ctx.draw(
                        Text("\(formatMinSec(ins.es)) · \(Int(ins.sp)) mph").font(.system(size: 10, weight: .bold)).foregroundStyle(.yellow),
                        at: CGPoint(x: min(padLeft + w - 46, max(padLeft + 46, ix)), y: 14)
                    )
                }

                ctx.draw(Text(formatMinSec(minT)).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: padLeft + 16, y: size.height - 7))
                ctx.draw(Text(formatMinSec(maxT)).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: padLeft + w - 16, y: size.height - 7))
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let onSelectElapsedSec, pts.count >= 2 else { return }
                        let padLeft: CGFloat = 34
                        let w = max(10, geo.size.width - padLeft - 8)
                        let frac = max(0, min(1, (value.location.x - padLeft) / w))
                        onSelectElapsedSec(minT + Float(frac) * (maxT - minT))
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { val in
                        if pinchStartZoom == 1.0 && zoomLevel != 1.0 {
                            pinchStartZoom = zoomLevel
                        }
                        onPinchZoomChange?(max(1.0, min(8.0, pinchStartZoom * val.magnification)))
                    }
                    .onEnded { _ in
                        pinchStartZoom = zoomLevel
                    }
            )
        }
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct AccelTimelineChartView: View {
    let track: [TrackPoint]
    let thresholdG: Float
    var zoomLevel: CGFloat = 1.0
    var windowCenterFrac: CGFloat = 0.5
    var inspectedPoint: TrackPoint? = nil
    var onSelectElapsedSec: ((Float) -> Void)? = nil
    var onPinchZoomChange: ((CGFloat) -> Void)? = nil

    @State private var pinchStartZoom: CGFloat = 1.0

    var body: some View {
        let win = windowedTrack(track, zoom: zoomLevel, centerFrac: windowCenterFrac)
        let pts = downsampleTrack(win.slice, maxPoints: 350, harshThresholdG: thresholdG)
        let minT = win.minT
        let maxT = max(minT + 1, win.maxT)

        GeometryReader { geo in
            Canvas { ctx, size in
                guard pts.count >= 2 else {
                    ctx.draw(Text("No acceleration track recorded").font(.caption).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                    return
                }
                let padLeft: CGFloat = 38
                let w = max(10, size.width - padLeft - 8)
                let h = size.height
                let cy = h / 2
                let rangeG: Float = 0.7

                var z = Path()
                z.move(to: CGPoint(x: padLeft, y: cy))
                z.addLine(to: CGPoint(x: padLeft + w, y: cy))
                ctx.stroke(z, with: .color(.gray.opacity(0.4)), lineWidth: 1)

                for th in [-thresholdG, thresholdG] {
                    let y = cy - CGFloat(th / rangeG) * (h * 0.43)
                    var d = Path()
                    d.move(to: CGPoint(x: padLeft, y: y))
                    d.addLine(to: CGPoint(x: padLeft + w, y: y))
                    ctx.stroke(d, with: .color(.red.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }

                ctx.draw(Text("+0.7g").font(.system(size: 8)).foregroundStyle(.secondary), at: CGPoint(x: 18, y: 12))
                ctx.draw(Text("0.0g").font(.system(size: 8)).foregroundStyle(.secondary), at: CGPoint(x: 18, y: cy))
                ctx.draw(Text("-0.7g").font(.system(size: 8)).foregroundStyle(.secondary), at: CGPoint(x: 18, y: h - 12))

                var longP = Path()
                var latP = Path()
                for (i, pt) in pts.enumerated() {
                    let x = padLeft + CGFloat((pt.es - minT) / (maxT - minT)) * w
                    let yl = cy - max(-1, min(1, CGFloat(pt.lg / rangeG))) * (h * 0.43)
                    let ylt = cy - max(-1, min(1, CGFloat(pt.lt / rangeG))) * (h * 0.43)
                    if i == 0 {
                        longP.move(to: CGPoint(x: x, y: yl))
                        latP.move(to: CGPoint(x: x, y: ylt))
                    } else {
                        longP.addLine(to: CGPoint(x: x, y: yl))
                        latP.addLine(to: CGPoint(x: x, y: ylt))
                    }
                }
                ctx.stroke(longP, with: .color(.cyan), lineWidth: 2)
                ctx.stroke(latP, with: .color(.orange), lineWidth: 1.8)

                if let ins = inspectedPoint, ins.es >= minT && ins.es <= maxT {
                    let frac = min(1, max(0, CGFloat((ins.es - minT) / (maxT - minT))))
                    let ix = padLeft + frac * w
                    let yl = cy - max(-1, min(1, CGFloat(ins.lg / rangeG))) * (h * 0.43)
                    let ylt = cy - max(-1, min(1, CGFloat(ins.lt / rangeG))) * (h * 0.43)
                    var cross = Path()
                    cross.move(to: CGPoint(x: ix, y: 6))
                    cross.addLine(to: CGPoint(x: ix, y: h - 6))
                    ctx.stroke(cross, with: .color(.yellow), lineWidth: 1.5)
                    ctx.fill(Path(ellipseIn: CGRect(x: ix - 4, y: yl - 4, width: 8, height: 8)), with: .color(.cyan))
                    ctx.fill(Path(ellipseIn: CGRect(x: ix - 4, y: ylt - 4, width: 8, height: 8)), with: .color(.orange))
                    ctx.draw(
                        Text(String(format: "%+.2fg / %+.2fg", ins.lg, ins.lt)).font(.system(size: 10, weight: .bold)).foregroundStyle(.yellow),
                        at: CGPoint(x: min(padLeft + w - 48, max(padLeft + 48, ix)), y: 12)
                    )
                }

                ctx.draw(Text(formatMinSec(minT)).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: padLeft + 16, y: h - 7))
                ctx.draw(Text(formatMinSec(maxT)).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: padLeft + w - 16, y: h - 7))
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let onSelectElapsedSec, pts.count >= 2 else { return }
                        let padLeft: CGFloat = 38
                        let w = max(10, geo.size.width - padLeft - 8)
                        let frac = max(0, min(1, (value.location.x - padLeft) / w))
                        onSelectElapsedSec(minT + Float(frac) * (maxT - minT))
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { val in
                        if pinchStartZoom == 1.0 && zoomLevel != 1.0 {
                            pinchStartZoom = zoomLevel
                        }
                        onPinchZoomChange?(max(1.0, min(8.0, pinchStartZoom * val.magnification)))
                    }
                    .onEnded { _ in
                        pinchStartZoom = zoomLevel
                    }
            )
        }
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct EventWaveformZoomChartView: View {
    let samples: [ImuSample]
    @State private var inspectedSampleIdx: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let idx = inspectedSampleIdx, idx < samples.count {
                let s = samples[idx]
                let dt = Float(s.timestampMs - (samples.first?.timestampMs ?? s.timestampMs)) / 1000.0
                Text(String(format: "Sample +%.2fs • Long %+.2fg • Lat %+.2fg • %d mph", dt, s.longG, s.latG, Int(s.speedMph)))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.yellow)
            }
            GeometryReader { geo in
                Canvas { ctx, size in
                    guard samples.count >= 2 else {
                        ctx.draw(Text("No high-rate snippet captured").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                        return
                    }
                    let padLeft: CGFloat = 34
                    let w = max(10, size.width - padLeft - 6)
                    let h = size.height
                    let cy = h / 2
                    let peak = samples.map { max(abs($0.longG), abs($0.latG)) }.max() ?? 0.6
                    let maxG = max(0.6, peak * 1.15)

                    var axis = Path()
                    axis.move(to: CGPoint(x: padLeft, y: cy))
                    axis.addLine(to: CGPoint(x: padLeft + w, y: cy))
                    ctx.stroke(axis, with: .color(.gray.opacity(0.4)), lineWidth: 1)
                    ctx.draw(Text(String(format: "+%.1fg", maxG)).font(.system(size: 8)).foregroundStyle(.secondary), at: CGPoint(x: 16, y: 10))
                    ctx.draw(Text(String(format: "-%.1fg", maxG)).font(.system(size: 8)).foregroundStyle(.secondary), at: CGPoint(x: 16, y: h - 10))

                    var longP = Path()
                    var latP = Path()
                    for (i, s) in samples.enumerated() {
                        let x = padLeft + CGFloat(i) / CGFloat(samples.count - 1) * w
                        let yl = cy - max(-1, min(1, CGFloat(s.longG / maxG))) * (h * 0.42)
                        let ylt = cy - max(-1, min(1, CGFloat(s.latG / maxG))) * (h * 0.42)
                        if i == 0 {
                            longP.move(to: CGPoint(x: x, y: yl))
                            latP.move(to: CGPoint(x: x, y: ylt))
                        } else {
                            longP.addLine(to: CGPoint(x: x, y: yl))
                            latP.addLine(to: CGPoint(x: x, y: ylt))
                        }
                    }
                    ctx.stroke(longP, with: .color(.cyan), lineWidth: 2)
                    ctx.stroke(latP, with: .color(.orange), lineWidth: 1.7)

                    if let idx = inspectedSampleIdx, idx < samples.count {
                        let x = padLeft + CGFloat(idx) / CGFloat(samples.count - 1) * w
                        var cross = Path()
                        cross.move(to: CGPoint(x: x, y: 4))
                        cross.addLine(to: CGPoint(x: x, y: h - 4))
                        ctx.stroke(cross, with: .color(.yellow), lineWidth: 1.4)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { val in
                            guard samples.count >= 2 else { return }
                            let padLeft: CGFloat = 34
                            let w = max(10, geo.size.width - padLeft - 6)
                            let frac = max(0, min(1, (val.location.x - padLeft) / w))
                            inspectedSampleIdx = Int((frac * CGFloat(samples.count - 1)).rounded())
                        }
                )
            }
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}
