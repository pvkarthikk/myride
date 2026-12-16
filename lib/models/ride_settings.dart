import 'dart:convert';

import 'sensor_type.dart';
import 'speed_source_mode.dart';

export 'speed_source_mode.dart';

enum SpeedUnit {
  kmh('km/h', 3.6),
  mph('mph', 2.23693629);

  const SpeedUnit(this.label, this.fromMetersPerSecond);
  final String label;
  final double fromMetersPerSecond;

  double convertFromMps(double mps) => (mps < 0 ? 0.0 : mps) * fromMetersPerSecond;
}

enum VehicleType {
  motorcycle('Motorcycle'),
  scooter('Scooter'),
  bicycle('Bicycle'),
  car('Car'),
  suv('SUV / Truck'),
  other('Other');

  const VehicleType(this.label);
  final String label;
}

enum MountPosition {
  handlebar('Handlebar Mount'),
  tankBag('Tank Bag / Frame'),
  dashboard('Dashboard / Windshield'),
  pocket('Jacket / Pants Pocket'),
  other('Other');

  const MountPosition(this.label);
  final String label;
}

enum GpsAccuracyPreset {
  bestForNavigation('Navigation (Highest)', 0),
  high('High Precision', 0),
  balanced('Balanced Battery', 2);

  const GpsAccuracyPreset(this.label, this.distanceFilterMeters);
  final String label;
  final int distanceFilterMeters;
}

enum AppThemePreference {
  system('System'),
  light('Light'),
  dark('Dark');

  const AppThemePreference(this.label);
  final String label;
}

class RideSettings {
  const RideSettings({
    required this.enabledSensors,
    this.imuSamplingHz = 50,
    this.gpsAccuracy = GpsAccuracyPreset.bestForNavigation,
    this.speedUnit = SpeedUnit.kmh,
    this.speedSourceMode = SpeedSourceMode.fused,
    this.vehicleType = VehicleType.motorcycle,
    this.mountPosition = MountPosition.handlebar,
    this.keepScreenAwake = true,
    this.autoDetectBumps = true,
    this.bumpThresholdG = 1.8,
    this.riderNotes = '',
    this.themePreference = AppThemePreference.system,
    this.offlineMapMode = false,
    this.autoCacheViewedTiles = true,
    this.exportDirectoryUri,
    this.exportDirectoryLabel,
  });

  factory RideSettings.defaults() => RideSettings(
        enabledSensors: SensorKind.allEnabledByDefault,
      );

  /// Sensors enabled for recording. By default ALL sensors are enabled.
  final Set<SensorKind> enabledSensors;

  /// Target IMU sampling rate in Hz (e.g. 20, 50, 100 Hz).
  final int imuSamplingHz;

  /// GPS update precision preset.
  final GpsAccuracyPreset gpsAccuracy;

  /// Display speed unit (raw storage always stores SI m/s).
  final SpeedUnit speedUnit;

  /// Sensor method used to drive speedometer & live speed telemetry.
  final SpeedSourceMode speedSourceMode;

  /// Vehicle context metadata attached to each recorded ride session.
  final VehicleType vehicleType;

  /// Phone mounting position metadata attached to each recorded ride session.
  final MountPosition mountPosition;

  /// Prevents screen timeout while actively recording a ride.
  final bool keepScreenAwake;

  /// Automatically tags high vertical acceleration spikes as bump candidates.
  final bool autoDetectBumps;

  /// Linear acceleration spike threshold (in G) for auto bump tagging.
  final double bumpThresholdG;

  /// Optional rider/setup notes stored in session metadata.
  final String riderNotes;

  /// Light, Dark, or System Material 3 Expressive theme.
  final AppThemePreference themePreference;

  /// When enabled, OpenStreetMap uses ONLY locally downloaded/cached tiles
  /// with zero network traffic.
  final bool offlineMapMode;

  /// Automatically saves online tiles viewed on the map for offline reuse.
  final bool autoCacheViewedTiles;

  /// Optional Android SAF tree URI (`content://...`) chosen by the user for
  /// exporting JSONL and OSM GeoJSON files.
  final String? exportDirectoryUri;

  /// Human-readable label for the selected export directory.
  final String? exportDirectoryLabel;

  Duration get imuSamplingPeriod => Duration(
        microseconds: (1000000 / imuSamplingHz.clamp(5, 200)).round(),
      );

  bool isSensorEnabled(SensorKind kind) => enabledSensors.contains(kind);

  bool get allSensorsEnabled =>
      enabledSensors.length == SensorKind.values.length;

  RideSettings copyWith({
    Set<SensorKind>? enabledSensors,
    int? imuSamplingHz,
    GpsAccuracyPreset? gpsAccuracy,
    SpeedUnit? speedUnit,
    SpeedSourceMode? speedSourceMode,
    VehicleType? vehicleType,
    MountPosition? mountPosition,
    bool? keepScreenAwake,
    bool? autoDetectBumps,
    double? bumpThresholdG,
    String? riderNotes,
    AppThemePreference? themePreference,
    bool? offlineMapMode,
    bool? autoCacheViewedTiles,
    String? exportDirectoryUri,
    String? exportDirectoryLabel,
    bool clearExportDirectory = false,
  }) {
    return RideSettings(
      enabledSensors: enabledSensors ?? this.enabledSensors,
      imuSamplingHz: imuSamplingHz ?? this.imuSamplingHz,
      gpsAccuracy: gpsAccuracy ?? this.gpsAccuracy,
      speedUnit: speedUnit ?? this.speedUnit,
      speedSourceMode: speedSourceMode ?? this.speedSourceMode,
      vehicleType: vehicleType ?? this.vehicleType,
      mountPosition: mountPosition ?? this.mountPosition,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
      autoDetectBumps: autoDetectBumps ?? this.autoDetectBumps,
      bumpThresholdG: bumpThresholdG ?? this.bumpThresholdG,
      riderNotes: riderNotes ?? this.riderNotes,
      themePreference: themePreference ?? this.themePreference,
      offlineMapMode: offlineMapMode ?? this.offlineMapMode,
      autoCacheViewedTiles: autoCacheViewedTiles ?? this.autoCacheViewedTiles,
      exportDirectoryUri: clearExportDirectory
          ? null
          : (exportDirectoryUri ?? this.exportDirectoryUri),
      exportDirectoryLabel: clearExportDirectory
          ? null
          : (exportDirectoryLabel ?? this.exportDirectoryLabel),
    );
  }

  Map<String, dynamic> toJson() => {
        'settingsSchemaVersion': 4,
        'enabledSensors': enabledSensors.map((s) => s.storageKey).toList(),
        'imuSamplingHz': imuSamplingHz,
        'gpsAccuracy': gpsAccuracy.name,
        'speedUnit': speedUnit.name,
        'speedSourceMode': speedSourceMode.name,
        'vehicleType': vehicleType.name,
        'mountPosition': mountPosition.name,
        'keepScreenAwake': keepScreenAwake,
        'autoDetectBumps': autoDetectBumps,
        'bumpThresholdG': bumpThresholdG,
        'riderNotes': riderNotes,
        'themePreference': themePreference.name,
        'offlineMapMode': offlineMapMode,
        'autoCacheViewedTiles': autoCacheViewedTiles,
        'exportDirectoryUri': ?exportDirectoryUri,
        'exportDirectoryLabel': ?exportDirectoryLabel,
      };

  String toJsonString() => jsonEncode(toJson());

  factory RideSettings.fromJson(Map<String, dynamic> json) {
    final rawSensors = json['enabledSensors'];
    final Set<SensorKind> sensors;
    if (rawSensors is List) {
      sensors = rawSensors
          .whereType<String>()
          .map(SensorKind.fromStorageKey)
          .whereType<SensorKind>()
          .toSet();
      if (json['settingsSchemaVersion'] == null &&
          sensors.length >= SensorKind.values.length - 1) {
        sensors.add(SensorKind.battery);
      }
    } else {
      sensors = SensorKind.allEnabledByDefault;
    }

    return RideSettings(
      enabledSensors: sensors,
      imuSamplingHz: (json['imuSamplingHz'] as num?)?.toInt() ?? 50,
      gpsAccuracy: GpsAccuracyPreset.values.firstWhere(
        (e) => e.name == json['gpsAccuracy'],
        orElse: () => GpsAccuracyPreset.bestForNavigation,
      ),
      speedUnit: SpeedUnit.values.firstWhere(
        (e) => e.name == json['speedUnit'],
        orElse: () => SpeedUnit.kmh,
      ),
      speedSourceMode: SpeedSourceMode.values.firstWhere(
        (e) => e.name == json['speedSourceMode'],
        orElse: () => SpeedSourceMode.fused,
      ),
      vehicleType: VehicleType.values.firstWhere(
        (e) => e.name == json['vehicleType'],
        orElse: () => VehicleType.motorcycle,
      ),
      mountPosition: MountPosition.values.firstWhere(
        (e) => e.name == json['mountPosition'],
        orElse: () => MountPosition.handlebar,
      ),
      keepScreenAwake: json['keepScreenAwake'] as bool? ?? true,
      autoDetectBumps: json['autoDetectBumps'] as bool? ?? true,
      bumpThresholdG: (json['bumpThresholdG'] as num?)?.toDouble() ?? 1.8,
      riderNotes: json['riderNotes'] as String? ?? '',
      themePreference: AppThemePreference.values.firstWhere(
        (e) => e.name == json['themePreference'],
        orElse: () => AppThemePreference.system,
      ),
      offlineMapMode: json['offlineMapMode'] as bool? ?? false,
      autoCacheViewedTiles: json['autoCacheViewedTiles'] as bool? ?? true,
      exportDirectoryUri: json['exportDirectoryUri'] as String?,
      exportDirectoryLabel: json['exportDirectoryLabel'] as String?,
    );
  }
}
