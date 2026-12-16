import 'package:flutter_test/flutter_test.dart';
import 'package:myride/services/speed_estimator.dart';

void main() {
  group('SpeedEstimator sensor functions', () {
    test('computeGpsDeltaSpeed calculates accurate 2D and 3D speed', () {
      // ~111.195m north (0.001 deg lat) over 10s -> ~11.12 m/s (~40 km/h)
      final speed2d = SpeedEstimator.computeGpsDeltaSpeed(
        lat1: 12.9700,
        lng1: 77.5900,
        lat2: 12.9710,
        lng2: 77.5900,
        dtSeconds: 10.0,
      );
      expect(speed2d, closeTo(11.12, 0.15));

      // Adding a 30m climb over 10s increases 3D path speed slightly:
      // sqrt(111.2^2 + 30^2) / 10 ~= 11.52 m/s
      final speed3d = SpeedEstimator.computeGpsDeltaSpeed(
        lat1: 12.9700,
        lng1: 77.5900,
        lat2: 12.9710,
        lng2: 77.5900,
        dtSeconds: 10.0,
        alt1Meters: 900.0,
        alt2Meters: 930.0,
      );
      expect(speed3d, greaterThan(speed2d));
      expect(speed3d, closeTo(11.52, 0.2));
    });

    test('isZeroVelocity detects stillness from accel + gyro thresholds', () {
      expect(
        SpeedEstimator.isZeroVelocity(
          linearAccelMagnitudeMps2: 0.05,
          gyroMagnitudeRadS: 0.02,
        ),
        isTrue,
      );
      expect(
        SpeedEstimator.isZeroVelocity(
          linearAccelMagnitudeMps2: 1.4,
          gyroMagnitudeRadS: 0.02,
        ),
        isFalse,
      );
      expect(
        SpeedEstimator.isZeroVelocity(
          linearAccelMagnitudeMps2: 0.05,
          gyroMagnitudeRadS: 0.5,
        ),
        isFalse,
      );
    });

    test('IMU mode integrates acceleration and clamps to zero via ZUPT when stopped', () {
      final estimator = SpeedEstimator(mode: SpeedSourceMode.imu);

      // Simulate accelerating at ~2.0 m/s² along phone +Y axis for 3 seconds (50 Hz)
      var tsUs = 1000000;
      SpeedEstimate est = estimator.currentEstimate;
      for (var i = 0; i < 150; i++) {
        estimator.onGyroscopeSample(x: 0.01, y: 0.01, z: 0.01);
        est = estimator.onLinearAccelerationSample(
          x: 0.0,
          y: 2.0,
          z: 0.0,
          timestampUs: tsUs,
        );
        tsUs += 20000; // 20ms (50 Hz)
      }

      // After ~3s at 2 m/s² (with low-pass filter & light damping), speed should be ~5-6 m/s
      expect(est.imuSpeedMps, greaterThan(4.0));
      expect(est.imuSpeedMps, lessThan(6.5));
      expect(est.activeSpeedMps, equals(est.imuSpeedMps));
      expect(est.isStationary, isFalse);

      // Now simulate coming to a complete stop for 2 seconds -> ZUPT clamps back near 0
      for (var i = 0; i < 100; i++) {
        estimator.onGyroscopeSample(x: 0.0, y: 0.0, z: 0.0);
        est = estimator.onLinearAccelerationSample(
          x: 0.0,
          y: 0.0,
          z: 0.0,
          timestampUs: tsUs,
        );
        tsUs += 20000;
      }

      expect(est.isStationary, isTrue);
      expect(est.imuSpeedMps, lessThan(0.5));
    });

    test('Fused mode corrects IMU with GPS and bridges GPS tunnel dropouts', () {
      final estimator = SpeedEstimator(mode: SpeedSourceMode.fused);

      // GPS reports 12 m/s with strong accuracy (4m)
      var est = estimator.onGpsSample(
        latitude: 12.9700,
        longitude: 77.5900,
        speedMps: 12.0,
        accuracyMeters: 4.0,
        timestampUs: 1000000,
      );
      expect(est.fusedSpeedMps, greaterThan(9.0));
      expect(est.activeSourceLabel, 'Fused • GPS+IMU');
      expect(est.isBridgingGpsDropout, isFalse);

      // Second GPS update stabilizes fused speed near 12 m/s
      est = estimator.onGpsSample(
        latitude: 12.9701,
        longitude: 77.5900,
        speedMps: 12.0,
        accuracyMeters: 4.0,
        timestampUs: 2000000,
      );
      expect(est.fusedSpeedMps, closeTo(11.8, 0.6));

      // Enter tunnel: 5 seconds with no GPS, IMU accelerates at +1.0 m/s²
      var tsUs = 2020000;
      for (var i = 0; i < 250; i++) {
        est = estimator.onLinearAccelerationSample(
          x: 0.0,
          y: 1.0,
          z: 0.0,
          timestampUs: tsUs,
        );
        tsUs += 20000;
      }

      expect(est.isBridgingGpsDropout, isTrue);
      expect(est.activeSourceLabel, 'Fused • IMU Bridge');
      expect(est.fusedSpeedMps, greaterThan(13.0));
    });

    test('GPS Position Delta mode incorporates barometer elevation changes', () {
      final estimator = SpeedEstimator(mode: SpeedSourceMode.gpsDelta);

      estimator.onBarometerSample(pressureHpa: 1013.25);
      estimator.onGpsSample(
        latitude: 12.9700,
        longitude: 77.5900,
        speedMps: 0.0,
        accuracyMeters: 5.0,
        timestampUs: 1000000,
      );

      // Pressure drops slightly (~20m climb) as bike rides 111m in 10s
      estimator.onBarometerSample(pressureHpa: 1010.8);
      final est = estimator.onGpsSample(
        latitude: 12.9710,
        longitude: 77.5900,
        speedMps: 0.0,
        accuracyMeters: 5.0,
        timestampUs: 11000000,
      );

      expect(est.activeSourceLabel, 'GPS Δ + Baro 3D');
      expect(est.gpsDeltaSpeedMps, closeTo(11.3, 0.3));
      expect(est.activeSpeedMps, equals(est.gpsDeltaSpeedMps));
    });

    test('Raw accelerometer fallback computes speed without GPS or user_accelerometer and rejects vertical pothole spikes', () {
      final estimator = SpeedEstimator(mode: SpeedSourceMode.fused);

      // Phone held flat upright: gravity along +Z (~9.81 m/s²).
      // First settle gravity estimate while stationary for 1s (50 Hz).
      var tsUs = 1000000;
      SpeedEstimate est = estimator.currentEstimate;
      for (var i = 0; i < 50; i++) {
        est = estimator.onAccelerometerSample(
          x: 0.0,
          y: 0.0,
          z: 9.81,
          timestampUs: tsUs,
        );
        tsUs += 20000;
      }
      expect(est.activeSpeedMps, closeTo(0.0, 0.1));

      // Vertical pothole shock along Z should NOT create fake horizontal speed
      for (var i = 0; i < 5; i++) {
        est = estimator.onAccelerometerSample(
          x: 0.0,
          y: 0.0,
          z: 18.0,
          timestampUs: tsUs,
        );
        tsUs += 20000;
      }
      expect(est.activeSpeedMps, lessThan(0.5));

      // Now accelerate forward along +Y (horizontal) at 2.2 m/s² with NO GPS fix!
      for (var i = 0; i < 120; i++) {
        est = estimator.onAccelerometerSample(
          x: 0.0,
          y: 2.2,
          z: 9.81,
          timestampUs: tsUs,
        );
        tsUs += 20000;
      }

      expect(est.activeSourceLabel, 'IMU Accel (No GPS)');
      expect(est.activeSpeedMps, greaterThan(2.5));
      expect(est.imuSpeedMps, greaterThan(2.5));
    });
  });
}
