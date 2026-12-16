import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:myride/models/ride_event.dart';
import 'package:myride/models/ride_session.dart';
import 'package:myride/models/ride_settings.dart';
import 'package:myride/services/ride_quality_analyzer.dart';

void main() {
  test('RideQualityAnalyzer scores smooth vs pothole-heavy rides across all sessions', () {
    final sessions = [
      const RideSession(
        id: 's1',
        startedAtMs: 1700000000000,
        status: 'completed',
        vehicleType: 'motorcycle',
        mountPosition: 'handlebar',
        enabledSensors: ['accel', 'gps'],
        samplingHz: 50,
        distanceMeters: 2500,
      ),
      const RideSession(
        id: 's2',
        startedAtMs: 1700003600000,
        status: 'completed',
        vehicleType: 'motorcycle',
        mountPosition: 'handlebar',
        enabledSensors: ['accel', 'gps'],
        samplingHz: 50,
        distanceMeters: 2500,
      ),
    ];

    final smooth = RideQualityAnalyzer.analyzeOverall(
      sessions: sessions,
      events: const [],
    );
    expect(smooth.score, 100);
    expect(smooth.ratingLabel, 'Smooth');
    expect(smooth.rideCount, 2);

    final roughEvents = [
      for (var i = 0; i < 18; i++)
        RideEvent(
          sessionId: 's1',
          timestampUs: 1000 + i * 1000,
          eventType: RideEvent.typePotholeManual,
          severity: 2.8,
          latitude: 12.970 + i * 0.0005,
          longitude: 77.590,
        ),
    ];
    final rough = RideQualityAnalyzer.analyzeOverall(
      sessions: sessions,
      events: roughEvents,
    );
    expect(rough.score, lessThan(smooth.score));
    expect(rough.manualPotholeCount, 18);
  });

  test('RideQualityAnalyzer grades route polyline segments near potholes as rough', () {
    final route = [
      const LatLng(12.9700, 77.5900),
      const LatLng(12.9705, 77.5900),
      const LatLng(12.9710, 77.5900),
      const LatLng(12.9715, 77.5900),
    ];
    final events = [
      const RideEvent(
        sessionId: 's1',
        timestampUs: 2000,
        eventType: RideEvent.typePotholeManual,
        latitude: 12.97075,
        longitude: 77.5900,
      ),
    ];

    final segments = RideQualityAnalyzer.gradeRouteSegments(
      routePoints: route,
      events: events,
    );
    expect(segments.any((s) => s.grade == RoadSegmentGrade.rough), isTrue);
    expect(segments.any((s) => s.grade == RoadSegmentGrade.smooth), isTrue);
  });

  test('RideSettings persists selected export directory URI and label', () {
    final updated = RideSettings.defaults().copyWith(
      exportDirectoryUri: 'content://com.android.externalstorage.documents/tree/primary%3ADownload%2FMyRide',
      exportDirectoryLabel: 'Internal Storage/Download/MyRide',
    );
    final restored = RideSettings.fromJson(updated.toJson());
    expect(restored.exportDirectoryUri, updated.exportDirectoryUri);
    expect(restored.exportDirectoryLabel, 'Internal Storage/Download/MyRide');

    final cleared = restored.copyWith(clearExportDirectory: true);
    expect(cleared.exportDirectoryUri, isNull);
    expect(cleared.exportDirectoryLabel, isNull);
  });
}
