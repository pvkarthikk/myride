# MyRide — Pothole Mapping Telemetry Collector & Offline OSM Map (Flutter Android)

MyRide is a Flutter Android telemetry and road-mapping app built with **Material 3 Expressive** design principles for collecting high-frequency IMU, GPS, battery, and environmental sensor data while riding, and visualizing routes and potholes on **OpenStreetMap** — online or completely offline.

## Features

- **Custom Material 3 Expressive Android App Icon**: Adaptive foreground/background launcher icon (`mipmap-anydpi-v26` + all legacy mipmap densities) featuring a teal speedometer arc, winding road, and coral-amber pothole pin.
- **Start / Stop Ride Recording**: Shape-morphing Material 3 Expressive Start/Stop control with live elapsed timer, wakelock support, and one-tap **Flag Pothole** tagging while riding.
- **Live Radial Speedometer, Multi-Sensor Speed Engine & Battery Pill**: Animated radial speedometer (`km/h` or `mph`) powered by [`SpeedEstimator`](lib/services/speed_estimator.dart) supporting **GPS + IMU Fused** (tunnel-bridging complementary fusion), **IMU Only** (dead-reckoning with linear accelerometer + gyroscope ZUPT stillness reset), **GPS Only**, and **GPS Position Δ** (3D Haversine + barometer elevation), plus live GPS vs IMU vs Fused side-by-side speed comparison and **Battery %** status indicator.
- **Configurable Sensor Capture (All Enabled by Default)**:
  - Accelerometer (`accel`, raw 3-axis `m/s²`)
  - Linear / User Acceleration (`user_accel`, gravity-removed shock & auto-bump detection)
  - Gyroscope (`gyro`, 3-axis `rad/s`)
  - Magnetometer (`mag`, 3-axis `µT`)
  - Barometer (`baro`, atmospheric pressure `hPa`)
  - GPS & Speed (`gps`, latitude, longitude, altitude, speed, heading, accuracy)
  - **Battery & Thermal (`battery`)**: Native Android `BatteryManager` telemetry tracking percentage, charging state, voltage, temperature (`°C`), and per-ride battery drain (`start % → end %`).
- **Phase 2 — OpenStreetMap Integration & Offline Mode**:
  - Dedicated **Map** tab powered by `flutter_map` + OpenStreetMap showing live rider location, recorded ride route polylines, and tappable pothole / auto-bump markers.
  - **Download Offline Maps**: Pan/zoom to any riding region, choose a zoom detail level (`Z11–14` through `Z14–17`), preview exact tile count & storage size, and download tiles locally onto the phone.
  - **Offline Mode**: One-tap toggle (on the Map bar or in Settings) that switches `OfflineCapableTileProvider` to strictly read locally downloaded/cached tiles with zero mobile data usage.
  - Manage saved offline regions (jump to region, view cache size, delete regions while preserving overlapping tiles, or clear cache) and jump directly from any History ride via **View on Map**.
- **Scalable SQLite Storage Schema (v2, WAL Mode)**:
  - `ride_sessions`, polymorphic `sensor_samples`, `ride_events`, and `offline_map_regions`.
  - Exports rides to **JSONL** (full telemetry stream) and **OSM GeoJSON** (`LineString` + pothole `Point`s).
- **Automated Android APK Builds**: GitHub Actions workflow (`.github/workflows/build-apk.yml`) runs `flutter analyze`, `flutter test`, builds universal & split-per-ABI release APKs, uploads artifacts, and publishes GitHub Releases on `v*` tags.

## Local Development

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
