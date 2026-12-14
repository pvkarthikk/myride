import 'dart:convert';

/// Represents a single recorded ride telemetry session.
///
/// Includes [osmMetadata] (reserved for Phase 2 OpenStreetMap map-matching,
/// bounding box, and way IDs) and [extra] for future attributes without
/// altering table structure.
class RideSession {
  const RideSession({
    required this.id,
    required this.startedAtMs,
    this.endedAtMs,
    required this.status,
    required this.vehicleType,
    required this.mountPosition,
    this.notes = '',
    required this.enabledSensors,
    required this.samplingHz,
    this.distanceMeters = 0,
    this.maxSpeedMps = 0,
    this.avgSpeedMps = 0,
    this.sampleCount = 0,
    this.eventCount = 0,
    this.deviceInfo = const {},
    this.osmMetadata = const {},
    this.extra = const {},
  });

  final String id;
  final int startedAtMs;
  final int? endedAtMs;
  final String status; // 'recording', 'completed', 'exported'
  final String vehicleType;
  final String mountPosition;
  final String notes;
  final List<String> enabledSensors;
  final int samplingHz;
  final double distanceMeters;
  final double maxSpeedMps;
  final double avgSpeedMps;
  final int sampleCount;
  final int eventCount;
  final Map<String, dynamic> deviceInfo;
  final Map<String, dynamic> osmMetadata;
  final Map<String, dynamic> extra;

  DateTime get startedAt => DateTime.fromMillisecondsSinceEpoch(startedAtMs);
  DateTime? get endedAt =>
      endedAtMs != null ? DateTime.fromMillisecondsSinceEpoch(endedAtMs!) : null;

  Duration get duration {
    final end = endedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    final diff = end - startedAtMs;
    return Duration(milliseconds: diff < 0 ? 0 : diff);
  }

  Map<String, Object?> toDbMap() => {
        'id': id,
        'started_at_ms': startedAtMs,
        'ended_at_ms': endedAtMs,
        'status': status,
        'vehicle_type': vehicleType,
        'mount_position': mountPosition,
        'notes': notes,
        'enabled_sensors_json': jsonEncode(enabledSensors),
        'sampling_hz': samplingHz,
        'distance_m': distanceMeters,
        'max_speed_mps': maxSpeedMps,
        'avg_speed_mps': avgSpeedMps,
        'sample_count': sampleCount,
        'event_count': eventCount,
        'device_info_json': jsonEncode(deviceInfo),
        'osm_metadata_json': jsonEncode(osmMetadata),
        'extra_json': jsonEncode(extra),
      };

  factory RideSession.fromDbMap(Map<String, Object?> map) {
    List<String> decodeStringList(Object? raw) {
      if (raw is! String || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toList();
      return const [];
    }

    Map<String, dynamic> decodeMap(Object? raw) {
      if (raw is! String || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return const {};
    }

    return RideSession(
      id: map['id'] as String,
      startedAtMs: (map['started_at_ms'] as num).toInt(),
      endedAtMs: (map['ended_at_ms'] as num?)?.toInt(),
      status: map['status'] as String? ?? 'completed',
      vehicleType: map['vehicle_type'] as String? ?? 'motorcycle',
      mountPosition: map['mount_position'] as String? ?? 'handlebar',
      notes: map['notes'] as String? ?? '',
      enabledSensors: decodeStringList(map['enabled_sensors_json']),
      samplingHz: (map['sampling_hz'] as num?)?.toInt() ?? 50,
      distanceMeters: (map['distance_m'] as num?)?.toDouble() ?? 0,
      maxSpeedMps: (map['max_speed_mps'] as num?)?.toDouble() ?? 0,
      avgSpeedMps: (map['avg_speed_mps'] as num?)?.toDouble() ?? 0,
      sampleCount: (map['sample_count'] as num?)?.toInt() ?? 0,
      eventCount: (map['event_count'] as num?)?.toInt() ?? 0,
      deviceInfo: decodeMap(map['device_info_json']),
      osmMetadata: decodeMap(map['osm_metadata_json']),
      extra: decodeMap(map['extra_json']),
    );
  }

  Map<String, dynamic> toExportJson() => {
        'id': id,
        'started_at_ms': startedAtMs,
        'ended_at_ms': endedAtMs,
        'status': status,
        'vehicle_type': vehicleType,
        'mount_position': mountPosition,
        'notes': notes,
        'enabled_sensors': enabledSensors,
        'sampling_hz': samplingHz,
        'distance_m': distanceMeters,
        'max_speed_mps': maxSpeedMps,
        'avg_speed_mps': avgSpeedMps,
        'sample_count': sampleCount,
        'event_count': eventCount,
        'device_info': deviceInfo,
        'osm_metadata': osmMetadata,
        'extra': extra,
      };
}
