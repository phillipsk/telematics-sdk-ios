import Foundation
import CoreLocation
import TelematicsEngine

/// Production CoreLocation wake + active GNSS pipeline:
/// - Dormant state arms Significant Location Changes + Visits + CLCircularRegion Home Geofence
///   so iOS wakes/relaunches the terminated app in the background when departing.
/// - Active/verified state upgrades to kCLLocationAccuracyBestForNavigation (.automotiveNavigation)
///   with allowsBackgroundLocationUpdates = true to keep the app alive screen-off.
@MainActor
final class IOSLocationPipeline: NSObject, CLLocationManagerDelegate {

    private let manager = CLLocationManager()
    private let speedArbitrator = LocationSpeedArbitrator()

    var onLocationUpdate: ((GnssHealth, Bool) -> Void)? // (health, isOutsideRegionEvent)
    var onHomeRegionTransition: ((Bool) -> Void)? // true = exited, false = entered
    var onAuthorizationChanged: ((CLAuthorizationStatus) -> Void)?

    private(set) var authStatus: CLAuthorizationStatus = .notDetermined
    private(set) var isHighAccuracyActive = false
    private(set) var isGeofenceRegistered = false

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        authStatus = manager.authorizationStatus
    }

    func requestWhenInUse() {
        manager.requestWhenInUseAuthorization()
    }

    func requestAlways() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            manager.requestAlwaysAuthorization()
        }
    }

    func startPassiveWakeMonitors() {
        guard authStatus == .authorizedAlways || authStatus == .authorizedWhenInUse else { return }
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }
        manager.startMonitoringVisits()
    }

    func startHighAccuracyUpdates() {
        guard authStatus == .authorizedAlways || authStatus == .authorizedWhenInUse else { return }
        speedArbitrator.reset()
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        isHighAccuracyActive = true
    }

    func dropToLowPowerWakeOnly() {
        manager.stopUpdatingLocation()
        isHighAccuracyActive = false
        startPassiveWakeMonitors()
    }

    func syncHomeGeofence(config: HomeGeofenceConfig) {
        for region in manager.monitoredRegions where region.identifier == "home_departure_geofence" {
            manager.stopMonitoring(for: region)
        }
        guard config.isConfigured,
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self),
              authStatus == .authorizedAlways else {
            isGeofenceRegistered = false
            return
        }
        let center = CLLocationCoordinate2D(latitude: config.lat, longitude: config.lon)
        let region = CLCircularRegion(center: center, radius: CLLocationDistance(config.radiusMeters), identifier: "home_departure_geofence")
        region.notifyOnExit = true
        region.notifyOnEntry = true
        manager.startMonitoring(for: region)
        manager.requestState(for: region)
        isGeofenceRegistered = true
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let st = manager.authorizationStatus
        Task { @MainActor in
            self.authStatus = st
            self.onAuthorizationChanged?(st)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            let nowMs = Int64(loc.timestamp.timeIntervalSince1970 * 1000)
            let acc = Float(max(0, loc.horizontalAccuracy))
            let mph = self.speedArbitrator.resolveSpeedMph(
                nowMs: nowMs,
                lat: loc.coordinate.latitude,
                lon: loc.coordinate.longitude,
                accuracyM: acc,
                reportedSpeedMps: loc.speed
            )
            var health = GnssHealth()
            health.provider = self.isHighAccuracyActive ? "CoreLocation-Nav" : "CoreLocation-Wake"
            health.hasFix = loc.horizontalAccuracy >= 0
            health.accuracyMeters = acc
            health.lat = loc.coordinate.latitude
            health.lon = loc.coordinate.longitude
            health.altitudeM = loc.altitude
            health.speedMph = mph
            health.bearingDeg = loc.course >= 0 ? Float(loc.course) : 0
            health.satellitesUsed = acc < 10 ? 12 : (acc < 30 ? 7 : 3)
            health.satellitesVisible = health.satellitesUsed + 4
            health.avgCn0DbHz = acc < 10 ? 34.0 : 25.0
            health.lastFixTimestampMs = nowMs
            self.onLocationUpdate?(health, false)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == "home_departure_geofence" else { return }
        Task { @MainActor in
            self.onHomeRegionTransition?(true)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard region.identifier == "home_departure_geofence" else { return }
        Task { @MainActor in
            self.onHomeRegionTransition?(false)
        }
    }
}
