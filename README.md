# Telematics Lab — Native iOS SDK & App

Native SwiftUI + `CoreLocation` + `CoreMotion` + `MapKit` telematics engine and interactive lab app built in pure Swift to demonstrate mobile sensor fusion, background trip detection, crash classification, interactive route/waveform analysis, and cross-platform telemetry sync.

> **Live Cloud Workbench (Temporary Demo Access):**
> - **URL:** https://telematics-sdk-workbench-687901748717.us-central1.run.app
> - **One-Click Unlock:** https://telematics-sdk-workbench-687901748717.us-central1.run.app/?unlock=DriveLab-2026!
> - **Temporary Passcode:** `DriveLab-2026!` *(public demo access to inspect synced multi-device trips & interactive Map/Chart replay; scheduled for removal/rotation next week)*
>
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

## 3-Day Multi-Device Field Validation & Engineering Findings

Over a 72-hour field test across **3 physical phones** (**iPhone 13 Pro**, **Galaxy S23**, and **Galaxy S20+**), both SDKs logged **25 real-world cloud trips** across **12 sessions**, including **8 simultaneous paired iPhone vs. S23 drives** and a triple-device comparison run (`S20+` + `S23` + `iPhone`).

### Cross-Platform Paired Drive Convergence (iPhone 13 Pro vs. Galaxy S23)

| Drive Session | iPhone (Dist / Max Speed) | S23 (Dist / Max Speed) | Δ Distance | Δ Peak Speed | Vert RMS (iPhone vs. S23) |
| :--- | :--- | :--- | :---: | :---: | :---: |
| Urban Loop A | 3.68 mi / 44.2 mph | 3.61 mi / 43.7 mph | 1.8% | 0.5 mph | 0.045g vs. 0.029g |
| Highway Corridor | 12.56 mi / 75.9 mph | 12.64 mi / 75.8 mph | **0.7%** | **0.0 mph** | 0.038g vs. 0.022g |
| Suburban Connector | 4.59 mi / 55.9 mph | 4.57 mi / 56.1 mph | **0.5%** | 0.2 mph | 0.049g vs. 0.023g |
| Arterial Commute | 7.96 mi / 67.9 mph | 7.95 mi / 68.2 mph | **0.2%** | 0.2 mph | 0.051g vs. 0.025g |
| 26.3-mi Highway Return | 26.29 mi / 63.2 mph | 26.27 mi / 63.2 mph | **0.1%** | **0.0 mph** | 0.047g vs. 0.021g |
| Urban Loop B | 3.48 mi / 50.4 mph | 3.10 mi / 49.5 mph | 10.8% | 1.0 mph | 0.047g vs. 0.040g |
| Urban Loop C | 3.27 mi / 44.9 mph | 3.33 mi / 44.8 mph | 1.8% | 0.2 mph | 0.044g vs. 0.032g |
| Short Hop | 0.30 mi / 23.6 mph | 0.40 mi / 23.6 mph | 33.4% | 0.1 mph | 0.063g vs. 0.009g |

### Key Takeaways & Field-Driven Fixes Shipped

- **Sub-1% Highway Distance & Exact Peak Speed Parity:** Independent `CoreLocation` + `CoreMotion` and Android pipelines matched within **1.77% median distance delta** (**0.1%–0.7%** across 55+ highway/suburban miles) and **0.27 mph mean peak-speed delta** (`0.0 mph` difference on the 26.3-mi return). Unmounted vs. dash-mounted placement showed cleanly as a ~2× difference in vertical vibration RMS (`0.038–0.051g` vs. `0.021–0.032g`).
- **iOS Distraction Lock-State & Cooldown Calibration Fix:** Field trips initially logged `100% ScreenOn` on iPhone (triggering 408 Screen + 250 Handheld alerts vs. S23's 53 / 1) because `screenOn` wasn't gated on lock/foreground state and lacked sustained duration accumulators. Fixed via `UIApplication.protectedDataWillBecomeUnavailableNotification` / `protectedDataDidBecomeAvailableNotification` + `ScenePhase` tracking, plus Android-matched sustained gates (`3.0s` screen/speeding, `2.5s` handheld) and `20s`/`30s` cooldowns.
- **Two-Tier Power Optimization (Fixing Always-On Standby Drain):** Measured active consumption reached `12.5%/hr` on iPhone (`6.1%/hr` on S23), with heavy idle drain caused by keeping `kCLLocationAccuracyBestForNavigation`, 50 Hz `CMDeviceMotion` (50×/sec `@MainActor` tasks), and the 12.5 Hz `ObservableObject` ticker running while parked in `.idle`. Wired `@Environment(\.scenePhase)` so background idle immediately drops to `SignificantLocationChanges` + `Visits` + `CLCircularRegion` geofencing, stops 50 Hz IMU & background UI tickers until motion/departure wake (with a 120s verification watchdog), and batches IMU delivery (5 samples per `@MainActor` hop = 5× fewer wakeups).
- **Live 2-Stage Impact Classification & State Hygiene:** Wired live Stage-1 G + Stage-2 GNSS Δv impact detection into `DrivingEventDetector.processSample(...)` (matching Android's 18/18 real-world phone-drop rejection parity), added loose-phone gyro cornering gating (`<= 2.5 rad/s`), protected `0.0 m/s` Doppler speed from indoor Haversine jumps, and reset `TripStateMachine` transition logs per trip.

## Architecture & Software Design Patterns

The pure-Swift `TelematicsEngine` Swift Package (`Sources/TelematicsEngine/`) is cleanly separated from iOS hardware adapters and SwiftUI views (`TelematicsLabApp/`):

- **Split-Observable Performance Pattern (`TelematicsSdkStore` + `LiveTelemetryModel`)** — Separates low-frequency configuration and saved-trip state from high-frequency (12.5 Hz foreground-only) live IMU/GPS updates, keeping complex `MapKit` and `TripDetailView` charts completely free of background re-render lag during active drives.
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
