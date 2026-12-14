enum SpeedSourceMode {
  fused(
    'GPS + IMU Fused',
    'Fused',
    'High-rate IMU acceleration fused with GPS drift correction & tunnel bridging',
  ),
  gps(
    'GPS Only',
    'GPS',
    'Uses GNSS Doppler speed with coordinate delta fallback',
  ),
  imu(
    'IMU Only',
    'IMU',
    'Dead-reckoning from linear accelerometer + gyroscope ZUPT stillness reset',
  ),
  gpsDelta(
    'GPS Position Δ',
    'GPS Δ',
    '3D Haversine distance + altitude/barometer change divided by elapsed time',
  );

  const SpeedSourceMode(this.label, this.shortLabel, this.description);
  final String label;
  final String shortLabel;
  final String description;

  SpeedSourceMode get next {
    final idx = (index + 1) % SpeedSourceMode.values.length;
    return SpeedSourceMode.values[idx];
  }
}
