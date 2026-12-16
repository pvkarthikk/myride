import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/app.dart';
import 'package:myride/models/sensor_type.dart';
import 'package:myride/services/hardware_sensor_channel.dart';
import 'package:myride/services/offline_tile_manager.dart';
import 'package:myride/services/ride_recorder_controller.dart';
import 'package:myride/storage/telemetry_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _waitUntilIdle(
  WidgetTester tester,
  RideRecorderController controller,
) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 25));
    if (!controller.isBusy) break;
  }
  await tester.pump(const Duration(milliseconds: 450));
}

void main() {
  sqfliteFfiInit();

  testWidgets(
    'MyRide renders speedometer with battery, Start/Stop flow, Offline OSM Map tab, History, and Settings',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final tempDir =
          Directory.systemTemp.createTempSync('myride_widget_tiles_');
      final db = TelemetryDatabase(
        databaseFactoryOverride: databaseFactoryFfi,
        databasePathOverride: inMemoryDatabasePath,
      );
      final tileManager = OfflineTileManager(
        database: db,
        cacheDirectoryOverride: tempDir,
      );
      final controller = RideRecorderController(
        database: db,
        tileManager: tileManager,
        enablePlatformStreams: false,
      );

      await tester.runAsync(() => controller.initialize());
      // Start in Offline Mode for widget testing so FlutterMap never makes network calls.
      await tester.runAsync(() => controller.toggleOfflineMapMode(true));
      controller.recordBatterySnapshotForTest(
        const BatteryStatus(
          percentage: 88,
          isCharging: false,
          status: 'discharging',
          temperatureC: 33.2,
          voltageMv: 4100,
        ),
      );

      await tester.pumpWidget(MyRideApp(controller: controller));
      await tester.pumpAndSettle();

      // Main cockpit shows Speedometer, Battery %, multi-sensor speed strip, and Start Ride button
      expect(find.text('km/h'), findsWidgets);
      expect(find.text('88%'), findsOneWidget);
      expect(find.text('Fused • Waiting'), findsOneWidget);
      expect(find.text('IMU '), findsOneWidget);
      expect(find.text('FUSED '), findsOneWidget);
      expect(find.text('START RIDE'), findsOneWidget);
      expect(
        find.text(
          'Active Sensors (${SensorKind.values.length}/${SensorKind.values.length})',
        ),
        findsOneWidget,
      );

      // Tap speed source pill twice: Fused -> GPS -> IMU (revealing Zero button)
      await tester.tap(find.text('Fused • Waiting'));
      await tester.pump();
      await tester.tap(find.text('GPS Δ'));
      await tester.pump();
      expect(find.text('Zero'), findsOneWidget);
      // Cycle back to Fused
      await tester.tap(find.text('IMU • ZUPT Still'));
      await tester.pump();
      await tester.tap(find.text('GPS Position Δ'));
      await tester.pump();

      // Tap START RIDE -> morphs to STOP RIDE + POTHOLE button
      await tester.tap(find.text('START RIDE'));
      await _waitUntilIdle(tester, controller);

      expect(find.text('STOP RIDE'), findsOneWidget);
      expect(find.text('POTHOLE'), findsOneWidget);

      // Flag a manual pothole while recording
      await tester.tap(find.text('POTHOLE'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.text('1 tagged'), findsOneWidget);

      // Stop ride -> persists session to SQLite
      await tester.tap(find.text('STOP RIDE'));
      await tester.pump();
      await _waitUntilIdle(tester, controller);
      expect(controller.isBusy, isFalse);
      expect(controller.telemetry.isRecording, isFalse);
      expect(find.text('START RIDE'), findsOneWidget);

      // Open Map tab and verify Offline Mode pill, All Rides quality pill, & Download Map FAB
      await tester.tap(find.text('Map'));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(find.text('Offline Mode'), findsOneWidget);
      expect(find.textContaining('All Rides'), findsOneWidget);
      expect(find.text('Download Map'), findsOneWidget);

      // Open Settings tab and verify sensor selection switches & Export Folder picker
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Sensors to Collect'), findsOneWidget);
      expect(find.text('Accelerometer'), findsOneWidget);
      expect(find.text('Battery & Thermal'), findsOneWidget);

      // Open History tab and verify Export Folder bar, View on Map, & OSM GeoJSON
      await tester.tap(find.text('History'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }

      expect(find.text('Recorded Rides'), findsWidgets);
      expect(find.text('Export Folder (JSONL & OSM GeoJSON)'), findsOneWidget);
      expect(find.text('View on Map'), findsOneWidget);
      expect(find.text('OSM GeoJSON'), findsOneWidget);

      // Rotate device to Landscape and verify NavigationRail + 2-pane Ride cockpit render cleanly
      tester.view.physicalSize = const Size(2400, 1080);
      await tester.pump();
      await tester.tap(find.text('Ride'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('START RIDE'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      tileManager.dispose();
      await tester.runAsync(() => db.close());
      await tester.runAsync(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
    },
  );
}
