import 'dart:convert';

/// Extensible road/ride event record (manual pothole tags, auto-detected bumps,
/// and Phase 2 OpenStreetMap road-segment annotations).
class RideEvent {
  const RideEvent({
    this.id,
    required this.sessionId,
    required this.timestampUs,
    required this.eventType,
    this.severity,
    this.latitude,
    this.longitude,
    this.speedMps,
    this.payload,
  });

  static const String typePotholeManual = 'pothole_manual';
  static const String typeBumpAuto = 'bump_auto';

  final int? id;
  final String sessionId;
  final int timestampUs;
  final String eventType;
  final double? severity;
  final double? latitude;
  final double? longitude;
  final double? speedMps;
  final Map<String, dynamic>? payload;

  Map<String, Object?> toDbMap() => {
        'session_id': sessionId,
        'timestamp_us': timestampUs,
        'event_type': eventType,
        'severity': severity,
        'lat': latitude,
        'lng': longitude,
        'speed_mps': speedMps,
        'payload_json':
            payload == null || payload!.isEmpty ? null : jsonEncode(payload),
      };

  factory RideEvent.fromDbMap(Map<String, Object?> map) {
    Map<String, dynamic>? decodedPayload;
    final rawPayload = map['payload_json'];
    if (rawPayload is String && rawPayload.isNotEmpty) {
      final parsed = jsonDecode(rawPayload);
      if (parsed is Map) {
        decodedPayload = Map<String, dynamic>.from(parsed);
      }
    }
    return RideEvent(
      id: (map['id'] as num?)?.toInt(),
      sessionId: map['session_id'] as String,
      timestampUs: (map['timestamp_us'] as num).toInt(),
      eventType: map['event_type'] as String,
      severity: (map['severity'] as num?)?.toDouble(),
      latitude: (map['lat'] as num?)?.toDouble(),
      longitude: (map['lng'] as num?)?.toDouble(),
      speedMps: (map['speed_mps'] as num?)?.toDouble(),
      payload: decodedPayload,
    );
  }

  Map<String, dynamic> toExportJson() => {
        'ts_us': timestampUs,
        'event_type': eventType,
        if (severity != null) 'severity': severity,
        if (latitude != null) 'lat': latitude,
        if (longitude != null) 'lng': longitude,
        if (speedMps != null) 'speed_mps': speedMps,
        if (payload != null && payload!.isNotEmpty) 'payload': payload,
      };
}
