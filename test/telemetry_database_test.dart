import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/ride_event.dart';
import 'package:myride/models/ride_session.dart';
import 'package:myride/models/ride_settings.dart';
import 'package:myride/models/sensor_sample.dart';
import 'package:myride/models/sensor_type.dart';
import 'package:myride/services/osm_map_service.dart';
import 'package:myride/storage/telemetry_database.dart';
import 'package:myride/storage/telemetry_exporter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late TelemetryDatabase db;

  setUp(() async {
    db = TelemetryDatabase(
      databaseFactoryOverride: databaseFactoryFfi,
      databasePathOverride: inMemoryDatabasePath,
    );
    await db.database;
  });

  tearDown(() async {
    await db.close();
  });

  test('RideSettings enables all sensors by default and round-trips JSON', () {
    final defaults = RideSettings.defaults();
    expect(defaults.allSensorsEnabled, isTrue);
    expect(defaults.enabledSensors.length, SensorKind.values.length);

    final serialized = defaults.toJson();
    final restored = RideSettings.fromJson(serialized);
    expect(restored.enabledSensors, equals(defaults.enabledSensors));
    expect(restored.imuSamplingHz, equals(50));
    expect(restored.speedUnit, equals(SpeedUnit.kmh));
  });

  test('TelemetryDatabase stores polymorphic sensors, custom future types, and exports JSONL + GeoJSON', () async {
    const sessionId = 'session-test-001';
    final session = RideSession(
      id: sessionId,
      startedAtMs: 1700000000000,
      status: 'recording',
      vehicleType: VehicleType.motorcycle.name,
      mountPosition: MountPosition.handlebar.name,
      notes: 'Test pothole run',
      enabledSensors: SensorKind.values.map((s) => s.storageKey).toList(),
      samplingHz: 50,
      deviceInfo: const {'model': 'Pixel Test'},
      osmMetadata: const {'phase': 1, 'matched': false},
    );

    await db.createSession(session);

    await db.insertSamplesBatch([
      const SensorSample(
        sessionId: sessionId,
        timestampUs: 1000,
        sensorType: 'accel',
        v0: 0.1,
        v1: 0.2,
        v2: 9.81,
        v3: 9.81,
      ),
      const SensorSample(
        sessionId: sessionId,
        timestampUs: 2000,
        sensorType: 'gps',
        v0: 12.9716,
        v1: 77.5946,
        v2: 920.0,
        v3: 11.5,
        accuracy: 4.2,
        extra: {'heading': 90.0},
      ),
      const SensorSample(
        sessionId: sessionId,
        timestampUs: 3000,
        sensorType: 'gps',
        v0: 12.9726,
        v1: 77.5956,
        v2: 921.0,
        v3: 12.2,
        accuracy: 3.8,
      ),
      // Verifies schema scalability: arbitrary future sensor without migration.
      const SensorSample(
        sessionId: sessionId,
        timestampUs: 3500,
        sensorType: 'future_lidar_depth',
        v0: 0.14,
        extra: {'confidence': 0.96},
      ),
    ]);

    await db.insertEvent(
      const RideEvent(
        sessionId: sessionId,
        timestampUs: 2500,
        eventType: RideEvent.typePotholeManual,
        severity: 2.3,
        latitude: 12.9721,
        longitude: 77.5951,
        speedMps: 11.8,
        payload: {'label': 'deep_pothole'},
      ),
    );

    await db.updateSessionMetrics(
      sessionId: sessionId,
      distanceMeters: 155.4,
      maxSpeedMps: 12.2,
      avgSpeedMps: 11.8,
      sampleCount: 4,
      eventCount: 1,
      endedAtMs: 1700000015000,
      status: 'completed',
    );

    final loaded = await db.getSessionById(sessionId);
    expect(loaded, isNotNull);
    expect(loaded!.sampleCount, 4);
    expect(loaded.eventCount, 1);
    expect(loaded.status, 'completed');

    final counts = await db.getSensorCountsForSession(sessionId);
    expect(counts['accel'], 1);
    expect(counts['gps'], 2);
    expect(counts['future_lidar_depth'], 1);

    final gpsSamples = await db.getSamplesForSession(sessionId, sensorType: 'gps');
    final bbox = OsmMapService().computeBoundingBox(gpsSamples);
    expect(bbox, isNotNull);
    expect(bbox!.minLat, closeTo(12.9716, 1e-6));
    expect(bbox.maxLng, closeTo(77.5956, 1e-6));

    final tempDir = await Directory.systemTemp.createTemp('myride_export_test_');
    try {
      final exporter = TelemetryExporter(db);
      final jsonlFile =
          await exporter.exportSessionJsonl(loaded, outputDir: tempDir);
      final lines = await jsonlFile.readAsLines();
      expect(lines.length, 6); // 1 header + 1 event + 4 samples
      final header = jsonDecode(lines.first) as Map<String, dynamic>;
      expect(header['record_type'], 'session_header');
      expect(header['schema_version'], TelemetryDatabase.schemaVersion);

      final geoFile =
          await exporter.exportSessionGeoJson(loaded, outputDir: tempDir);
      final geo =
          jsonDecode(await geoFile.readAsString()) as Map<String, dynamic>;
      expect(geo['type'], 'FeatureCollection');
      final features = geo['features'] as List<dynamic>;
      expect(features.length, 2); // 1 LineString track + 1 Pothole Point
    } finally {
      await tempDir.delete(recursive: true);
    }

    await db.deleteSession(sessionId);
    expect(await db.getSessions(), isEmpty);
    expect(await db.getSamplesForSession(sessionId), isEmpty);
  });
}
