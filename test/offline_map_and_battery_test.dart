import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myride/models/sensor_type.dart';
import 'package:myride/services/hardware_sensor_channel.dart';
import 'package:myride/services/offline_tile_manager.dart';
import 'package:myride/services/ride_recorder_controller.dart';
import 'package:myride/storage/telemetry_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  final samplePng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  late TelemetryDatabase db;
  late Directory tempCacheDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = TelemetryDatabase(
      databaseFactoryOverride: databaseFactoryFfi,
      databasePathOverride: inMemoryDatabasePath,
    );
    await db.database;
    tempCacheDir = await Directory.systemTemp.createTemp('myride_tiles_test_');
  });

  tearDown(() async {
    await db.close();
    if (await tempCacheDir.exists()) {
      await tempCacheDir.delete(recursive: true);
    }
  });

  test('Slippy map tile math estimates and enumerates tiles accurately', () {
    final coord = OfflineTileManager.latLngToTile(12.9716, 77.5946, 14);
    expect(coord.z, 14);
    expect(coord.x, 11723);
    expect(coord.y, 7596);

    final count = OfflineTileManager.estimateTileCount(
      minLat: 12.96,
      maxLat: 12.98,
      minLng: 77.58,
      maxLng: 77.60,
      minZoom: 13,
      maxZoom: 14,
    );
    final tiles = OfflineTileManager.enumerateTiles(
      minLat: 12.96,
      maxLat: 12.98,
      minLng: 77.58,
      maxLng: 77.60,
      minZoom: 13,
      maxZoom: 14,
    );
    expect(count, equals(tiles.length));
    expect(count, greaterThan(0));
  });

  test('OfflineTileManager downloads region, persists to SQLite v2, serves from disk, and cleans up on delete', () async {
    var networkHits = 0;
    final mockClient = MockClient((request) async {
      networkHits++;
      expect(request.headers['User-Agent'], contains('MyRide'));
      return http.Response.bytes(samplePng, 200);
    });

    final manager = OfflineTileManager(
      database: db,
      cacheDirectoryOverride: tempCacheDir,
      httpClient: mockClient,
    );

    final region = await manager.downloadRegion(
      name: 'Bengaluru Center',
      minLat: 12.970,
      maxLat: 12.975,
      minLng: 77.590,
      maxLng: 77.595,
      minZoom: 13,
      maxZoom: 14,
    );

    expect(region, isNotNull);
    expect(region!.name, 'Bengaluru Center');
    expect(region.tileCount, greaterThan(0));
    expect(networkHits, equals(region.tileCount));
    expect(manager.regions.length, 1);
    expect(manager.cacheStats.tileCount, equals(region.tileCount));

    // Verify local cached tile is readable offline
    final sampleCoord = OfflineTileManager.latLngToTile(12.9716, 77.5946, 14);
    final cachedBytes = await manager.readCachedTile(
      sampleCoord.z,
      sampleCoord.x,
      sampleCoord.y,
    );
    expect(cachedBytes, isNotNull);
    expect(cachedBytes!.length, equals(samplePng.length));

    // Delete region and verify tiles & DB row are cleaned up
    await manager.deleteRegion(region);
    expect(manager.regions, isEmpty);
    expect(manager.cacheStats.tileCount, 0);

    manager.dispose();
  });

  test('RideRecorderController records battery telemetry samples and drain summary', () async {
    final tileManager = OfflineTileManager(
      database: db,
      cacheDirectoryOverride: tempCacheDir,
    );
    final controller = RideRecorderController(
      database: db,
      tileManager: tileManager,
      enablePlatformStreams: false,
    );

    await controller.initialize();
    expect(controller.settings.isSensorEnabled(SensorKind.battery), isTrue);

    controller.recordBatterySnapshotForTest(
      const BatteryStatus(
        percentage: 86,
        isCharging: false,
        status: 'discharging',
        temperatureC: 32.4,
        voltageMv: 4120,
      ),
    );

    final started = await controller.startRide();
    expect(started, isTrue);

    controller.recordBatterySnapshotForTest(
      const BatteryStatus(
        percentage: 81,
        isCharging: false,
        status: 'discharging',
        temperatureC: 35.1,
        voltageMv: 4050,
      ),
    );

    final completed = await controller.stopRide();
    expect(completed, isNotNull);
    expect(completed!.extra['battery_start_pct'], 86);
    expect(completed.extra['battery_end_pct'], 81);
    expect(completed.extra['battery_drain_pct'], 5);
    expect(completed.extra['battery_max_temp_c'], 35.1);

    final batterySamples = await db.getSamplesForSession(
      completed.id,
      sensorType: SensorKind.battery.storageKey,
    );
    expect(batterySamples.length, 2);
    expect(batterySamples.first.v0, 86.0);
    expect(batterySamples.last.v0, 81.0);

    controller.dispose();
    tileManager.dispose();
  });
}
