import Foundation
import CoreLocation
import Compression
import TelematicsEngine

@MainActor
final class TripStorageAndSync {
    private let fm = FileManager.default
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let cloudEndpoint = "telematics.cloud.endpoint"
        static let cloudPasscode = "telematics.cloud.passcode"
        static let homeConfig = "telematics.home.geofence"
        static let sdkPolicyJson = "telematics.policy.configJson"
        static let remoteConfigJson = "telematics.remoteConfig.json"
    }

    private var tripsDir: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("trips", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var checkpointUrl: URL { tripsDir.appendingPathComponent("active_checkpoint.json") }
    private var presetsUrl: URL { tripsDir.appendingPathComponent("trip_presets.json") }

    func saveCheckpoint(_ trip: TripRecord) {
        guard let data = try? JSONEncoder().encode(trip) else { return }
        try? data.write(to: checkpointUrl, options: .atomic)
    }

    func recoverCheckpointIfAny() -> TripRecord? {
        guard let data = try? Data(contentsOf: checkpointUrl),
              var trip = try? JSONDecoder().decode(TripRecord.self, from: data) else {
            try? fm.removeItem(at: checkpointUrl)
            return nil
        }
        try? fm.removeItem(at: checkpointUrl)
        trip.tripLabel = trip.tripLabel.isEmpty ? "Recovered Drive" : "\(trip.tripLabel) (Recovered)"
        _ = saveTrip(trip, clearCheckpoint: true)
        return trip
    }

    @discardableResult
    func saveTrip(_ trip: TripRecord, clearCheckpoint: Bool = true) -> [TripRecord] {
        var copy = trip
        if let raw = try? JSONEncoder().encode(copy) {
            if copy.rawPayloadBytes == 0 {
                copy.rawPayloadBytes = raw.count
                copy.gzipPayloadBytes = max(1, Int(Double(raw.count) * 0.34))
                copy.idempotentChunkCount = max(1, (raw.count + 16_383) / 16_384)
            }
        }
        if let data = try? JSONEncoder().encode(copy) {
            let url = tripsDir.appendingPathComponent("trip_\(copy.id).json")
            try? data.write(to: url, options: .atomic)
        }
        if clearCheckpoint {
            try? fm.removeItem(at: checkpointUrl)
        }
        return loadAllTrips()
    }

    func loadAllTrips() -> [TripRecord] {
        guard let files = try? fm.contentsOfDirectory(at: tripsDir, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.lastPathComponent.hasPrefix("trip_") && $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? JSONDecoder().decode(TripRecord.self, from: $0) }
            .sorted { $0.startTimeMs > $1.startTimeMs }
    }

    func updateSyncStatus(tripId: String, status: SyncStatus) -> [TripRecord] {
        let url = tripsDir.appendingPathComponent("trip_\(tripId).json")
        if let data = try? Data(contentsOf: url),
           var trip = try? JSONDecoder().decode(TripRecord.self, from: data) {
            trip.syncStatus = status
            if let out = try? JSONEncoder().encode(trip) {
                try? out.write(to: url, options: .atomic)
            }
        }
        return loadAllTrips()
    }

    func updateTripMetadata(tripId: String, label: String, seatRole: SeatRole, mode: TransportMode) -> [TripRecord] {
        let url = tripsDir.appendingPathComponent("trip_\(tripId).json")
        if let data = try? Data(contentsOf: url),
           var trip = try? JSONDecoder().decode(TripRecord.self, from: data) {
            trip.tripLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            trip.seatRole = seatRole
            trip.transportMode = mode
            if trip.syncStatus == .synced {
                trip.syncStatus = .pendingUpload
            }
            if let out = try? JSONEncoder().encode(trip) {
                try? out.write(to: url, options: .atomic)
            }
        }
        return loadAllTrips()
    }

    func persistTripAsync(_ trip: TripRecord, clearCheckpoint: Bool = false) {
        let targetDir = tripsDir
        let ckUrl = checkpointUrl
        Task.detached(priority: .utility) {
            var copy = trip
            if copy.rawPayloadBytes == 0, let raw = try? JSONEncoder().encode(copy) {
                copy.rawPayloadBytes = raw.count
                copy.gzipPayloadBytes = max(1, Int(Double(raw.count) * 0.34))
                copy.idempotentChunkCount = max(1, (raw.count + 16_383) / 16_384)
            }
            if let data = try? JSONEncoder().encode(copy) {
                let url = targetDir.appendingPathComponent("trip_\(copy.id).json")
                try? data.write(to: url, options: .atomic)
            }
            if clearCheckpoint {
                try? FileManager.default.removeItem(at: ckUrl)
            }
        }
    }

    func deleteTripAsync(tripId: String) {
        let url = tripsDir.appendingPathComponent("trip_\(tripId).json")
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func deleteTrip(tripId: String) -> [TripRecord] {
        let url = tripsDir.appendingPathComponent("trip_\(tripId).json")
        try? fm.removeItem(at: url)
        return loadAllTrips()
    }

    func loadPresets() -> [TripPreset] {
        if let data = try? Data(contentsOf: presetsUrl),
           let list = try? JSONDecoder().decode([TripPreset].self, from: data), !list.isEmpty {
            return list
        }
        return [
            TripPreset(id: "p1", group: "Planned Routes", label: "Outbound Drive", mode: .car, seatRole: .frontPassenger),
            TripPreset(id: "p2", group: "Planned Routes", label: "Return Drive", mode: .car, seatRole: .frontPassenger),
            TripPreset(id: "p3", group: "Multi-Modal", label: "Neighborhood Walk", mode: .walk, seatRole: .driver),
            TripPreset(id: "p4", group: "Multi-Modal", label: "Bike Loop", mode: .bicycle, seatRole: .driver)
        ]
    }

    func bootstrapDefaultsFromBundleIfNeeded() {
        let info = Bundle.main.infoDictionary ?? [:]
        if cloudEndpointUrl.isEmpty,
           let urlStr = (info["TelematicsDefaultCloudUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !urlStr.isEmpty {
            let passStr = (info["TelematicsDefaultPasscode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            saveCloudSettings(endpointUrl: urlStr, passcode: passStr)
        }
        if !loadHomeGeofence().isConfigured,
           let latStr = info["TelematicsDefaultHomeLat"] as? String,
           let lonStr = info["TelematicsDefaultHomeLon"] as? String,
           let lat = Double(latStr), let lon = Double(lonStr),
           (lat != 0 || lon != 0) {
            saveHomeGeofence(
                HomeGeofenceConfig(
                    enabled: true,
                    label: "Home",
                    lat: lat,
                    lon: lon,
                    radiusMeters: 120,
                    minInVehicleSec: 60,
                    minSpeedMph: 10
                )
            )
        }
    }

    func saveHomeGeofence(_ cfg: HomeGeofenceConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            defaults.set(data, forKey: Keys.homeConfig)
        }
    }

    func loadHomeGeofence() -> HomeGeofenceConfig {
        guard let data = defaults.data(forKey: Keys.homeConfig),
              let cfg = try? JSONDecoder().decode(HomeGeofenceConfig.self, from: data) else {
            return HomeGeofenceConfig()
        }
        return cfg
    }

    func geocodeHomeAddress(_ address: String) async throws -> HomeGeofenceConfig {
        let geocoder = CLGeocoder()
        let placemarks = try await geocoder.geocodeAddressString(address)
        guard let loc = placemarks.first?.location else {
            throw NSError(domain: "TelematicsLab", code: 404, userInfo: [NSLocalizedDescriptionKey: "Address not found"])
        }
        return HomeGeofenceConfig(
            enabled: true,
            label: "Home",
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            radiusMeters: 120,
            minInVehicleSec: 60,
            minSpeedMph: 10
        )
    }

    func saveCloudSettings(endpointUrl: String, passcode: String) {
        defaults.set(endpointUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")), forKey: Keys.cloudEndpoint)
        if !passcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.set(passcode.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.cloudPasscode)
        }
    }

    var cloudEndpointUrl: String { defaults.string(forKey: Keys.cloudEndpoint) ?? "" }
    var cloudPasscode: String { defaults.string(forKey: Keys.cloudPasscode) ?? "" }
    var cloudUnlockUrl: String {
        guard !cloudEndpointUrl.isEmpty, !cloudPasscode.isEmpty else { return "" }
        let encoded = cloudPasscode.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cloudPasscode
        return "\(cloudEndpointUrl)/?unlock=\(encoded)"
    }

    func saveConfig(_ cfg: SdkConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            defaults.set(data, forKey: Keys.sdkPolicyJson)
        }
    }

    func loadBaseConfig() -> SdkConfig {
        var cfg: SdkConfig
        if let policyData = defaults.data(forKey: Keys.sdkPolicyJson),
           let decoded = try? JSONDecoder().decode(SdkConfig.self, from: policyData) {
            cfg = decoded
        } else {
            cfg = SdkConfig()
        }
        cfg.cloudEndpointUrl = cloudEndpointUrl
        cfg.cloudPasscodeConfigured = !cloudPasscode.isEmpty
        cfg.cloudUnlockUrl = cloudUnlockUrl
        if let cached = defaults.data(forKey: Keys.remoteConfigJson),
           let parsed = RemoteConfigParser.apply(jsonData: cached, to: cfg) {
            cfg = parsed.0
        }
        return cfg
    }

    var hasCachedRemoteConfig: Bool {
        defaults.data(forKey: Keys.remoteConfigJson) != nil
    }

    func fetchRemoteConfig(base: SdkConfig) async -> (SdkConfig, Int)? {
        guard !cloudEndpointUrl.isEmpty, !cloudPasscode.isEmpty,
              let url = URL(string: "\(cloudEndpointUrl)/api/config") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(cloudPasscode, forHTTPHeaderField: "X-Workbench-Passcode")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let parsed = RemoteConfigParser.apply(jsonData: data, to: base) else {
            return nil
        }
        defaults.set(data, forKey: Keys.remoteConfigJson)
        return parsed
    }

    func uploadTrip(_ trip: TripRecord) async -> Bool {
        guard !cloudEndpointUrl.isEmpty, !cloudPasscode.isEmpty,
              let url = URL(string: "\(cloudEndpointUrl)/api/trips/\(trip.id)"),
              let body = try? JSONEncoder().encode(trip) else { return false }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "PUT"
        req.httpBody = body
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(cloudPasscode, forHTTPHeaderField: "X-Workbench-Passcode")
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return (200...299).contains(http.statusCode)
    }

    func fetchCloudTripSummaries() async -> [CloudTripSummary] {
        guard !cloudEndpointUrl.isEmpty, !cloudPasscode.isEmpty,
              let url = URL(string: "\(cloudEndpointUrl)/api/trips") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue(cloudPasscode, forHTTPHeaderField: "X-Workbench-Passcode")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return []
        }
        return TripCloudCodec.parseTripSummaries(from: data)
    }

    func fetchCloudTripIds() async -> [String] {
        await fetchCloudTripSummaries().map(\.id)
    }

    func fetchCloudTrip(id: String) async -> TripRecord? {
        guard !cloudEndpointUrl.isEmpty, !cloudPasscode.isEmpty,
              let url = URL(string: "\(cloudEndpointUrl)/api/trips/\(id)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(cloudPasscode, forHTTPHeaderField: "X-Workbench-Passcode")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              var trip = try? JSONDecoder().decode(TripRecord.self, from: data) else {
            return nil
        }
        trip.syncStatus = .synced
        return trip
    }

    func deleteCloudTrip(id: String) async -> Bool {
        guard !cloudEndpointUrl.isEmpty, !cloudPasscode.isEmpty,
              let url = URL(string: "\(cloudEndpointUrl)/api/trips/\(id)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "DELETE"
        req.setValue(cloudPasscode, forHTTPHeaderField: "X-Workbench-Passcode")
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return (200...299).contains(http.statusCode) || http.statusCode == 404
    }
}
