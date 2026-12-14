import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/app.dart';
import 'package:myride/models/sensor_type.dart';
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
    await tester.pump();
    if (!controller.isBusy) break;
  }
  await tester.pump(const Duration(milliseconds: 450));
}

void main() {
  sqfliteFfiInit();

  testWidgets(
    'MyRide renders speedometer, Start/Stop flow, and Settings with all sensors enabled by default',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final db = TelemetryDatabase(
        databaseFactoryOverride: databaseFactoryFfi,
        databasePathOverride: inMemoryDatabasePath,
      );
      final controller = RideRecorderController(
        database: db,
        enablePlatformStreams: false,
      );

      await tester.runAsync(() => controller.initialize());
      await tester.pumpWidget(MyRideApp(controller: controller));
      await tester.pumpAndSettle();

      // Main cockpit shows Speedometer unit & Start Ride button above the fold
      expect(find.text('km/h'), findsWidgets);
      expect(find.text('START RIDE'), findsOneWidget);
      expect(
        find.text(
          'Active Sensors (${SensorKind.values.length}/${SensorKind.values.length})',
        ),
        findsOneWidget,
      );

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

      // Open Settings tab and verify sensor selection switches default ON
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Sensors to Collect'), findsOneWidget);
      expect(find.text('Accelerometer'), findsOneWidget);
      expect(find.text('Gyroscope'), findsOneWidget);
      expect(find.text('GPS & Speed'), findsOneWidget);

      // Open History tab and verify recorded ride appears
      await tester.tap(find.text('History'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('Recorded Rides'), findsWidgets);
      expect(find.text('OSM GeoJSON'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.runAsync(() => db.close());
    },
  );
}
