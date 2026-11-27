import Foundation

public struct CloudTripSummary: Decodable, Equatable, Sendable {
    public let id: String
    public let tripLabel: String?
    public let seatRole: String?
    public let transportMode: String?

    public init(id: String, tripLabel: String? = nil, seatRole: String? = nil, transportMode: String? = nil) {
        self.id = id
        self.tripLabel = tripLabel
        self.seatRole = seatRole
        self.transportMode = transportMode
    }
}

public enum TripCloudCodec {
    private struct WrappedTrips: Decodable {
        let trips: [CloudTripSummary]
    }

    public static func parseTripSummaries(from data: Data) -> [CloudTripSummary] {
        let decoder = JSONDecoder()
        let rawList: [CloudTripSummary]
        if let arr = try? decoder.decode([CloudTripSummary].self, from: data) {
            rawList = arr
        } else if let wrapped = try? decoder.decode(WrappedTrips.self, from: data) {
            rawList = wrapped.trips
        } else {
            return []
        }
        var seen = Set<String>()
        var out: [CloudTripSummary] = []
        for item in rawList {
            let cleanId = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanId.isEmpty, seen.insert(cleanId).inserted else { continue }
            out.append(CloudTripSummary(
                id: cleanId,
                tripLabel: item.tripLabel,
                seatRole: item.seatRole,
                transportMode: item.transportMode
            ))
        }
        return out
    }

    public static func parseTripIds(from data: Data) -> [String] {
        parseTripSummaries(from: data).map(\.id)
    }
}

public enum TripExporter {
    private static func makeIsoFormatter() -> ISO8601DateFormatter {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt
    }

    private static func isoUtc(_ ms: Int64, using fmt: ISO8601DateFormatter) -> String {
        fmt.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    public static func serializePrettyJson(_ trip: TripRecord) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(trip),
              let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    public static func serializeCsv(_ trip: TripRecord) -> String {
        let isoFmt = makeIsoFormatter()
        var lines: [String] = []
        lines.reserveCapacity(trip.track.count + 12)
        let cleanLabel = (trip.tripLabel.isEmpty ? "Trip \(trip.id)" : trip.tripLabel).replacingOccurrences(of: ",", with: " ")
        lines.append("# Trip ID,\(trip.id)")
        lines.append("# Label,\(cleanLabel)")
        lines.append("# Seat Role,\(trip.seatRole.rawValue)")
        lines.append("# Mode,\(trip.transportMode.rawValue)")
        lines.append(String(format: "# Vert RMS G,%.4f", trip.avgVertRmsG))
        lines.append("# Start UTC,\(isoUtc(trip.startTimeMs, using: isoFmt))")
        lines.append("# End UTC,\(isoUtc(trip.endTimeMs, using: isoFmt))")
        lines.append(String(format: "# Overall Score,%d,Distance Mi,%.3f,Duration Sec,%d,Simulated,%@", trip.score.overall, trip.distanceMiles, trip.durationSec, trip.isSimulated ? "true" : "false"))
        lines.append("elapsed_sec,timestamp_ms,iso_utc,lat,lon,speed_mph,bearing_deg,accuracy_m,satellites_used,long_g,lat_g,vert_g,raw_total_g,yaw_rad_s,screen_on,handheld")

        for p in trip.track {
            lines.append(
                String(
                    format: "%.2f,%lld,%@,%.6f,%.6f,%.2f,%.1f,%.1f,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%@,%@",
                    p.es, p.ts, isoUtc(p.ts, using: isoFmt), p.lat, p.lon, p.sp, p.br,
                    p.ac, p.sat, p.lg, p.lt, p.vt, p.rt,
                    p.yw, p.sc ? "true" : "false", p.hh ? "true" : "false"
                )
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func serializeGpx(_ trip: TripRecord) -> String {
        let isoFmt = makeIsoFormatter()
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let title = esc(trip.tripLabel.isEmpty ? "Trip \(trip.id)" : trip.tripLabel)
        var lines: [String] = []
        lines.reserveCapacity(trip.track.count + trip.events.count * 5 + 16)
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(#"<gpx version="1.1" creator="Telematics Lab iOS" xmlns="http://www.topografix.com/GPX/1/1">"#)
        lines.append("  <metadata>")
        lines.append("    <name>\(title) (\(trip.transportMode.label) / \(trip.seatRole.label))</name>")
        lines.append("    <time>\(isoUtc(trip.startTimeMs, using: isoFmt))</time>")
        lines.append("  </metadata>")

        for ev in trip.events where ev.lat != 0 || ev.lon != 0 {
            lines.append(String(format: #"  <wpt lat="%.6f" lon="%.6f">"#, ev.lat, ev.lon))
            lines.append("    <time>\(isoUtc(ev.timestampMs, using: isoFmt))</time>")
            lines.append("    <name>\(esc(ev.type.rawValue))</name>")
            lines.append("    <desc>\(esc(ev.details))</desc>")
            lines.append("  </wpt>")
        }

        lines.append("  <trk>")
        lines.append("    <name>\(title)</name>")
        lines.append("    <trkseg>")
        for p in trip.track where p.lat != 0 || p.lon != 0 {
            lines.append(
                String(
                    format: #"      <trkpt lat="%.6f" lon="%.6f"><ele>%.1f</ele><time>%@</time></trkpt>"#,
                    p.lat, p.lon, p.alt, isoUtc(p.ts, using: isoFmt)
                )
            )
        }
        lines.append("    </trkseg>")
        lines.append("  </trk>")
        lines.append("</gpx>")
        return lines.joined(separator: "\n") + "\n"
    }
}
