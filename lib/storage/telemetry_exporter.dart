import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/ride_session.dart';
import '../models/sensor_type.dart';
import 'telemetry_database.dart';

/// Exports recorded sessions to open, analysis-ready formats:
/// - JSONL (`*.jsonl`): full schema metadata + events + high-frequency IMU/GPS stream
/// - GeoJSON (`*.geojson`): OpenStreetMap / GIS compatible route + pothole markers
class TelemetryExporter {
  TelemetryExporter(this._database);

  final TelemetryDatabase _database;

  Future<Directory> _resolveExportDir({Directory? overrideDir}) async {
    if (overrideDir != null) return overrideDir;
    final baseDir = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(baseDir.path, 'exports'));
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    return exportDir;
  }

  /// Writes a streaming NDJSON / JSONL file containing session header,
  /// road events, and every recorded sensor sample in chronological order.
  Future<File> exportSessionJsonl(
    RideSession session, {
    Directory? outputDir,
  }) async {
    final dir = await _resolveExportDir(overrideDir: outputDir);
    final shortId = session.id.length > 8 ? session.id.substring(0, 8) : session.id;
    final file = File(
      p.join(dir.path, 'myride_${session.startedAtMs}_$shortId.jsonl'),
    );

    final sink = file.openWrite();
    try {
      sink.writeln(jsonEncode({
        'record_type': 'session_header',
        'schema_version': TelemetryDatabase.schemaVersion,
        'session': session.toExportJson(),
      }));

      final events = await _database.getEventsForSession(session.id);
      for (final event in events) {
        sink.writeln(jsonEncode({
          'record_type': 'ride_event',
          ...event.toExportJson(),
        }));
      }

      const pageSize = 2000;
      var offset = 0;
      while (true) {
        final samples = await _database.getSamplesForSession(
          session.id,
          limit: pageSize,
          offset: offset,
        );
        if (samples.isEmpty) break;
        for (final sample in samples) {
          sink.writeln(jsonEncode({
            'record_type': 'sensor_sample',
            ...sample.toExportJson(),
          }));
        }
        if (samples.length < pageSize) break;
        offset += pageSize;
      }

      await sink.flush();
    } finally {
      await sink.close();
    }
    return file;
  }

  /// Writes an OpenStreetMap-ready GeoJSON FeatureCollection with the ride's
  /// GPS LineString track and Point features for flagged potholes / bumps.
  Future<File> exportSessionGeoJson(
    RideSession session, {
    Directory? outputDir,
  }) async {
    final dir = await _resolveExportDir(overrideDir: outputDir);
    final shortId = session.id.length > 8 ? session.id.substring(0, 8) : session.id;
    final file = File(
      p.join(dir.path, 'myride_${session.startedAtMs}_$shortId.geojson'),
    );

    final gpsSamples = await _database.getSamplesForSession(
      session.id,
      sensorType: SensorKind.gps.storageKey,
    );
    final events = await _database.getEventsForSession(session.id);

    final features = <Map<String, dynamic>>[];

    final coords = <List<double>>[];
    for (final sample in gpsSamples) {
      final lat = sample.v0;
      final lng = sample.v1;
      final alt = sample.v2;
      if (lat == null || lng == null) continue;
      if (alt != null) {
        coords.add([lng, lat, alt]);
      } else {
        coords.add([lng, lat]);
      }
    }

    if (coords.length >= 2) {
      features.add({
        'type': 'Feature',
        'geometry': {
          'type': 'LineString',
          'coordinates': coords,
        },
        'properties': {
          'session_id': session.id,
          'started_at_ms': session.startedAtMs,
          'ended_at_ms': session.endedAtMs,
          'vehicle_type': session.vehicleType,
          'mount_position': session.mountPosition,
          'distance_m': session.distanceMeters,
          'max_speed_mps': session.maxSpeedMps,
        },
      });
    } else if (coords.length == 1) {
      features.add({
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': coords.first,
        },
        'properties': {
          'session_id': session.id,
          'kind': 'ride_point',
        },
      });
    }

    for (final event in events) {
      if (event.latitude == null || event.longitude == null) continue;
      features.add({
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [event.longitude!, event.latitude!],
        },
        'properties': {
          'event_type': event.eventType,
          'timestamp_us': event.timestampUs,
          if (event.severity != null) 'severity': event.severity,
          if (event.speedMps != null) 'speed_mps': event.speedMps,
          if (event.payload != null) ...event.payload!,
        },
      });
    }

    final geoJson = {
      'type': 'FeatureCollection',
      'metadata': {
        'generator': 'MyRide Telemetry Collector',
        'schema_version': TelemetryDatabase.schemaVersion,
        'osm_phase': 'phase_1_export_ready',
      },
      'features': features,
    };

    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(geoJson),
    );
    return file;
  }
}
