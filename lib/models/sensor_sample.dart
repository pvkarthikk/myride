import 'dart:convert';

/// Polymorphic, high-throughput sensor telemetry sample.
///
/// Channel mapping convention for fast indexed numeric columns:
/// - `accel` / `user_accel` / `gyro` / `mag`: `v0 = x`, `v1 = y`, `v2 = z`, `v3 = magnitude`
/// - `baro`: `v0 = pressure_hpa`
/// - `gps`: `v0 = latitude`, `v1 = longitude`, `v2 = altitude_m`, `v3 = speed_mps`,
///   `accuracy = horizontal_accuracy_m`, `extra = {heading, speed_accuracy, altitude_accuracy, floor}`
/// - Future sensors (`rotation_vec`, `audio_db`, `can_rpm`, etc.) reuse `v0..v3` + `extra`
///   with zero schema changes.
class SensorSample {
  const SensorSample({
    this.id,
    required this.sessionId,
    required this.timestampUs,
    required this.sensorType,
    this.v0,
    this.v1,
    this.v2,
    this.v3,
    this.accuracy,
    this.extra,
  });

  final int? id;
  final String sessionId;
  final int timestampUs;
  final String sensorType;
  final double? v0;
  final double? v1;
  final double? v2;
  final double? v3;
  final double? accuracy;
  final Map<String, dynamic>? extra;

  Map<String, Object?> toDbMap() => {
        'session_id': sessionId,
        'timestamp_us': timestampUs,
        'sensor_type': sensorType,
        'v0': v0,
        'v1': v1,
        'v2': v2,
        'v3': v3,
        'accuracy': accuracy,
        'extra_json': extra == null || extra!.isEmpty ? null : jsonEncode(extra),
      };

  factory SensorSample.fromDbMap(Map<String, Object?> map) {
    Map<String, dynamic>? decodedExtra;
    final rawExtra = map['extra_json'];
    if (rawExtra is String && rawExtra.isNotEmpty) {
      final parsed = jsonDecode(rawExtra);
      if (parsed is Map) {
        decodedExtra = Map<String, dynamic>.from(parsed);
      }
    }
    return SensorSample(
      id: (map['id'] as num?)?.toInt(),
      sessionId: map['session_id'] as String,
      timestampUs: (map['timestamp_us'] as num).toInt(),
      sensorType: map['sensor_type'] as String,
      v0: (map['v0'] as num?)?.toDouble(),
      v1: (map['v1'] as num?)?.toDouble(),
      v2: (map['v2'] as num?)?.toDouble(),
      v3: (map['v3'] as num?)?.toDouble(),
      accuracy: (map['accuracy'] as num?)?.toDouble(),
      extra: decodedExtra,
    );
  }

  Map<String, dynamic> toExportJson() => {
        'ts_us': timestampUs,
        'sensor': sensorType,
        if (v0 != null) 'v0': v0,
        if (v1 != null) 'v1': v1,
        if (v2 != null) 'v2': v2,
        if (v3 != null) 'v3': v3,
        if (accuracy != null) 'accuracy': accuracy,
        if (extra != null && extra!.isNotEmpty) 'extra': extra,
      };
}
