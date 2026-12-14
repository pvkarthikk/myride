class HardwareSensorDescriptor {
  const HardwareSensorDescriptor({
    required this.name,
    required this.vendor,
    required this.type,
    required this.stringType,
    required this.version,
    required this.maxRange,
    required this.resolution,
    required this.minDelayUs,
    required this.powerMa,
  });

  final String name;
  final String vendor;
  final int type;
  final String stringType;
  final int version;
  final double maxRange;
  final double resolution;
  final int minDelayUs;
  final double powerMa;

  double? get maxFrequencyHz =>
      minDelayUs > 0 ? 1000000.0 / minDelayUs : null;

  factory HardwareSensorDescriptor.fromMap(Map<String, dynamic> map) {
    return HardwareSensorDescriptor(
      name: map['name'] as String? ?? 'Unknown Sensor',
      vendor: map['vendor'] as String? ?? 'Unknown',
      type: (map['type'] as num?)?.toInt() ?? -1,
      stringType: map['stringType'] as String? ?? '',
      version: (map['version'] as num?)?.toInt() ?? 1,
      maxRange: (map['maxRange'] as num?)?.toDouble() ?? 0,
      resolution: (map['resolution'] as num?)?.toDouble() ?? 0,
      minDelayUs: (map['minDelayUs'] as num?)?.toInt() ?? 0,
      powerMa: (map['powerMa'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'vendor': vendor,
        'type': type,
        'stringType': stringType,
        'version': version,
        'maxRange': maxRange,
        'resolution': resolution,
        'minDelayUs': minDelayUs,
        'powerMa': powerMa,
      };
}

class HardwareInventory {
  const HardwareInventory({
    this.device = const {},
    this.availability = const {},
    this.sensors = const [],
  });

  final Map<String, dynamic> device;
  final Map<String, bool> availability;
  final List<HardwareSensorDescriptor> sensors;

  bool? isAvailable(String hardwareKey) => availability[hardwareKey];

  String get deviceSummary {
    final brand = device['brand'] ?? device['manufacturer'];
    final model = device['model'];
    final android = device['androidVersion'];
    if (model == null) return 'Android Device';
    final prefix = brand != null ? '$brand ' : '';
    final suffix = android != null ? ' • Android $android' : '';
    return '$prefix$model$suffix';
  }

  Map<String, dynamic> toDeviceInfoJson() => {
        ...device,
        'sensor_availability': availability,
        'hardware_sensor_count': sensors.length,
      };

  factory HardwareInventory.fromPlatformMap(Map<dynamic, dynamic> raw) {
    final deviceRaw = raw['device'];
    final availRaw = raw['availability'];
    final sensorsRaw = raw['sensors'];

    final device = deviceRaw is Map
        ? Map<String, dynamic>.from(deviceRaw)
        : <String, dynamic>{};

    final availability = <String, bool>{};
    if (availRaw is Map) {
      for (final entry in availRaw.entries) {
        if (entry.key is String && entry.value is bool) {
          availability[entry.key as String] = entry.value as bool;
        }
      }
    }

    final sensors = <HardwareSensorDescriptor>[];
    if (sensorsRaw is List) {
      for (final item in sensorsRaw) {
        if (item is Map) {
          sensors.add(
            HardwareSensorDescriptor.fromMap(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    return HardwareInventory(
      device: device,
      availability: availability,
      sensors: sensors,
    );
  }
}
