# MyRide — Pothole Mapping Telemetry Collector (Flutter Android)

MyRide is a Flutter Android telemetry app built with **Material 3 Expressive** design principles for collecting high-frequency IMU, GPS, and environmental sensor data while riding to map potholes and road surface anomalies.

## Features (Phase 1 — Data Collection)

- **Start / Stop Ride Recording**: Tactile, shape-morphing Material 3 Expressive Start/Stop control with live elapsed timer, wakelock support, and one-tap **Flag Pothole** event tagging while riding.
- **Live Radial Speedometer**: Animated Material 3 Expressive speedometer gauge displaying current speed (`km/h` or `mph`), peak speed, average speed, trip distance, and GPS accuracy.
- **Configurable Sensor Capture (All Enabled by Default)**:
  - Accelerometer (`accel`, raw 3-axis `m/s²`)
  - Linear / User Acceleration (`user_accel`, gravity-removed shock & auto-bump detection)
  - Gyroscope (`gyro`, 3-axis `rad/s`)
  - Magnetometer (`mag`, 3-axis `µT`)
  - Barometer (`baro`, atmospheric pressure `hPa`)
  - GPS & Speed (`gps`, latitude, longitude, altitude, speed, heading, accuracy)
  - Native Android `SensorManager` hardware inventory inspection in Settings.
- **Scalable SQLite Storage Schema (WAL Mode)**:
  - `ride_sessions`: Session metadata, riding context (vehicle type, phone mount position, notes), device hardware inventory (`device_info_json`), Phase 2 OpenStreetMap metadata (`osm_metadata_json`), and `extra_json`.
  - `sensor_samples`: Polymorphic high-throughput table (`sensor_type TEXT`, `timestamp_us`, `v0..v3`, `accuracy`, `extra_json`) with composite indexes so new sensor modalities can be added with zero migrations.
  - `ride_events`: Manual pothole flags (`pothole_manual`) and auto-detected road impact bumps (`bump_auto`), extensible for future ML labels and OpenStreetMap way snapping.
- **Open Export Formats**:
  - **JSONL (`*.jsonl`)**: Full session metadata + chronological sensor stream for ML/analytics pipelines.
  - **OSM GeoJSON (`*.geojson`)**: OpenStreetMap / GIS compatible route `LineString` + pothole/bump `Point` features.
- **Automated Android APK Builds**: GitHub Actions workflow (`.github/workflows/build-apk.yml`) runs `flutter analyze`, `flutter test`, builds universal & split-per-ABI release APKs, uploads artifacts, and creates GitHub Releases on `v*` tags.

## Roadmap (Phase 2)

- Interactive **OpenStreetMap** route & pothole heatmap visualization (`OsmMapService` contract and GeoJSON exports are already in place).
- On-device / cloud pothole severity classification from recorded IMU signatures.

## Local Development

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
