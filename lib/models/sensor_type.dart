/// Built-in telemetry sensor channels collected during a ride.
///
/// The database stores [storageKey] as a `TEXT` column rather than a rigid
/// numeric enum so new sensors (e.g. rotation vector, light, microphone dB,
/// OBD-II / CAN bus, camera frames) can be added without breaking existing
/// rows or requiring a schema migration.
enum SensorKind {
  accelerometer(
    storageKey: 'accel',
    hardwareKey: 'accelerometer',
    label: 'Accelerometer',
    shortLabel: 'Accel',
    description: 'Raw 3-axis acceleration including gravity (pothole vertical impact)',
    unit: 'm/s²',
    category: SensorCategory.imu,
  ),
  userAccelerometer(
    storageKey: 'user_accel',
    hardwareKey: 'user_accelerometer',
    label: 'Linear Acceleration',
    shortLabel: 'LinAcc',
    description: 'Gravity-compensated 3-axis shock & vibration force',
    unit: 'm/s²',
    category: SensorCategory.imu,
  ),
  gyroscope(
    storageKey: 'gyro',
    hardwareKey: 'gyroscope',
    label: 'Gyroscope',
    shortLabel: 'Gyro',
    description: '3-axis pitch, roll & yaw angular velocity over bumps',
    unit: 'rad/s',
    category: SensorCategory.imu,
  ),
  magnetometer(
    storageKey: 'mag',
    hardwareKey: 'magnetometer',
    label: 'Magnetometer',
    shortLabel: 'Mag',
    description: '3-axis magnetic field for heading & orientation fusion',
    unit: 'µT',
    category: SensorCategory.imu,
  ),
  barometer(
    storageKey: 'baro',
    hardwareKey: 'barometer',
    label: 'Barometer',
    shortLabel: 'Baro',
    description: 'Atmospheric pressure for relative elevation & road grade',
    unit: 'hPa',
    category: SensorCategory.environment,
  ),
  gps(
    storageKey: 'gps',
    hardwareKey: 'gps',
    label: 'GPS & Speed',
    shortLabel: 'GPS',
    description: 'Latitude, longitude, altitude, speed, heading & accuracy',
    unit: 'deg / m/s',
    category: SensorCategory.location,
  ),
  battery(
    storageKey: 'battery',
    hardwareKey: 'battery',
    label: 'Battery & Thermal',
    shortLabel: 'Battery',
    description: 'Battery percentage, charging state, voltage & phone thermal telemetry',
    unit: '% / °C',
    category: SensorCategory.device,
  );

  const SensorKind({
    required this.storageKey,
    required this.hardwareKey,
    required this.label,
    required this.shortLabel,
    required this.description,
    required this.unit,
    required this.category,
  });

  final String storageKey;
  final String hardwareKey;
  final String label;
  final String shortLabel;
  final String description;
  final String unit;
  final SensorCategory category;

  static Set<SensorKind> get allEnabledByDefault => SensorKind.values.toSet();

  static SensorKind? fromStorageKey(String key) {
    for (final kind in SensorKind.values) {
      if (kind.storageKey == key) return kind;
    }
    return null;
  }
}

enum SensorCategory {
  imu('IMU & Motion'),
  location('Location & Speed'),
  environment('Environment'),
  device('Device Health');

  const SensorCategory(this.label);
  final String label;
}
