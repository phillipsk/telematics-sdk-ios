# Telematics Lab — Native iOS SDK & App

Native SwiftUI + `CoreLocation` + `CoreMotion` + `MapKit` telematics engine and interactive lab app built in pure Swift to demonstrate mobile sensor fusion, background trip detection, crash classification, interactive route/waveform analysis, and cross-platform telemetry sync.

> **Companion Android & Web Workbench Repository:** Kotlin SDK, Jetpack Compose app, and Node/HTML5 Workbench maintained in [phillipsk/telematics-sdk-lab](https://github.com/phillipsk/telematics-sdk-lab).

## Live Demo

Animated walkthrough captured on a clean iOS Simulator running the 34-second synthetic San Francisco route (Live Drive & G-G Friction Circle → Sensors Lab Oscilloscope & 2-Stage Impact Classifier → Multi-Modal Trips → Native Apple MapKit Route + Synchronized Scrubber & Zoom Charts → Architecture Guide). **Click the animation to open the full HD MP4 (`ios_demo.mp4`):**

<p align="center">
  <a href="docs/media/ios_demo.mp4">
    <img src="docs/media/ios_demo.gif" alt="iOS Telematics Lab Walkthrough Demo" width="320" />
  </a>
</p>

## App Screenshots

<table>
  <tr>
    <td align="center"><strong>Live Drive &amp; HUD</strong></td>
    <td align="center"><strong>Sensors &amp; DSP Lab</strong></td>
    <td align="center"><strong>Trips &amp; Presets</strong></td>
    <td align="center"><strong>MapKit &amp; Chart Zoom</strong></td>
    <td align="center"><strong>Architecture Guide</strong></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/media/drive.png" alt="iOS Drive Tab" width="175" /></td>
    <td align="center"><img src="docs/media/sensors.png" alt="iOS Sensors Lab Tab" width="175" /></td>
    <td align="center"><img src="docs/media/trips.png" alt="iOS Trips Tab" width="175" /></td>
    <td align="center"><img src="docs/media/trip_detail.png" alt="iOS Trip Detail with Apple MapKit" width="175" /></td>
    <td align="center"><img src="docs/media/guide.png" alt="iOS Architecture Guide Tab" width="175" /></td>
  </tr>
</table>

## Architecture & Software Design Patterns

The pure-Swift `TelematicsEngine` Swift Package (`Sources/TelematicsEngine/`) is cleanly separated from iOS hardware adapters and SwiftUI views (`TelematicsLabApp/`):

- **Split-Observable Performance Pattern (`TelematicsSdkStore` + `LiveTelemetryModel`)** — Separates low-frequency configuration and saved-trip state from high-frequency (12.5 Hz) live IMU/GPS updates, keeping complex `MapKit` and `TripDetailView` charts completely free of background re-render lag during active drives.
- **Facade & Hardware Adapter Separation (`IOSLocationPipeline`, `IOSMotionPipeline`, `TripStorageAndSync`)** — Isolates `CLLocationManager`, `CMMotionManager`, `CMMotionActivityManager`, and persistence behind pure-Swift engine types (`CoordinateFrameMapper`, `LocationSpeedArbitrator`, `TripExporter`).
- **Bridge / Strategy Pattern (`MotionFilterEngine`)** — Switches cleanly between single-pole exponential IIR smoothing and dual-stage cascaded road-chatter suppression without altering downstream detectors.
- **Finite State Machine (`TripStateMachine`)** — Explicit `IDLE → VERIFYING → RECORDING ↔ STOP_PENDING → FINALIZING → IDLE` transitions paired with low-power `Significant Location Changes`, `Visits`, and `CLCircularRegion` geofence wake triggers before upgrading to `kCLLocationAccuracyBestForNavigation`.
- **Zero-Allocation Circular Ring Buffer (`ImuRingBuffer`)** — Fixed 1,500-sample (30s @ 50 Hz) circular buffer supporting Stage-1 high-G capture without dynamic allocations on the sensor callback loop.
- **2-Stage Impact vs. Phone-Drop Classifier (`DrivingEventDetector`)** — Fuses peak G, gyroscope rotational tumble magnitude, and pre/post GNSS Δv confirmation to reject floor drops while flagging potential collisions.
- **Native Apple MapKit & Interactive Chart Suite (`InteractiveRouteMapView`, `TripDetailView`)** — Speed-colored `MKPolyline`, tappable event annotations, `Standard` / `Hybrid` map toggle, synchronized timeline scrubber, `1×–8×` timeline zoom, pan slider, and full-screen modal inspection.
- **Crash-Safe Checkpointing & Multi-Format Exporters (`TripExporter`)** — 15-second atomic checkpoints (`active_checkpoint.json`) plus lazy `Transferable` exports in JSON, CSV, and GPX 1.1 matching the cross-platform wire schema.

## Quickstart, Signing & Testing

### Swift Package Unit Tests (`TelematicsEngine`)

```bash
swift test
```

### Building the iOS App (`TelematicsLab.xcodeproj`)

1. Copy [Config/LocalSigning.xcconfig.example](Config/LocalSigning.xcconfig.example) to `Config/LocalSigning.xcconfig` (gitignored) and set your signing team and bundle identifier:
   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   PRODUCT_BUNDLE_IDENTIFIER = com.yourdomain.telematicslab
   CODE_SIGN_STYLE = Automatic
   ```
2. Open `TelematicsLab.xcodeproj` in Xcode, select the **TelematicsLab** scheme and target Simulator or USB-connected iPhone, and run **Product → Run** (`Cmd+R`).
3. For internal distribution, register the matching App ID in App Store Connect and run **Product → Archive → Distribute App → TestFlight Internal Only**.
