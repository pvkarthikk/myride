import 'dart:math' as math;

import '../models/speed_source_mode.dart';
export '../models/speed_source_mode.dart';

class SpeedEstimate {
  const SpeedEstimate({
    this.activeSpeedMps = 0,
    this.fusedSpeedMps = 0,
    this.gpsDopplerSpeedMps = 0,
    this.gpsDeltaSpeedMps = 0,
    this.imuSpeedMps = 0,
    this.mode = SpeedSourceMode.fused,
    this.activeSourceLabel = 'Fused',
    this.isStationary = true,
    this.isBridgingGpsDropout = false,
    this.confidence = 0,
    this.estimatedAccelBiasMps2 = 0,
  });

  final double activeSpeedMps;
  final double fusedSpeedMps;
  final double gpsDopplerSpeedMps;
  final double gpsDeltaSpeedMps;
  final double imuSpeedMps;
  final SpeedSourceMode mode;
  final String activeSourceLabel;
  final bool isStationary;
  final bool isBridgingGpsDropout;
  final double confidence;
  final double estimatedAccelBiasMps2;
}

/// Multi-sensor speed detection engine combining:
/// 1. **GPS Doppler Speed** (`onGpsSample`)
/// 2. **GPS 3D Position Delta Speed** (`computeGpsDeltaSpeed`) — Haversine +
///    altitude/barometer vertical delta over Δt
/// 3. **IMU Dead-Reckoning Speed** (`integrateImuStep`) — gravity-removed
///    linear acceleration with low-pass filtering, forward-axis projection,
///    online bias tracking, and Gyro+Accel Zero-Velocity Update (ZUPT)
/// 4. **GPS + IMU Complementary / Kalman-Weighted Fusion** (`fuseGpsAndImuSpeed`)
///    for smooth high-rate speed that bridges GPS dropouts (tunnels/overpasses)
class SpeedEstimator {
  SpeedEstimator({
    this.mode = SpeedSourceMode.fused,
  });

  static const double _earthRadiusMeters = 6371000.0;
  static const double _maxPlausibleSpeedMps = 110.0; // ~396 km/h cap
  static const double _stationaryAccelThresholdMps2 = 0.28;
  static const double _stationaryGyroThresholdRadS = 0.14;
  static const int _zuptWindowUs = 700000; // 0.7s stillness -> ZUPT zero clamp
  static const int _gpsDropoutTimeoutUs = 3500000; // 3.5s without GPS -> bridge

  SpeedSourceMode mode;

  // Sensor state
  double _gpsDopplerSpeedMps = 0;
  double _gpsDeltaSpeedMps = 0;
  double _imuSpeedMps = 0;
  double _fusedSpeedMps = 0;

  // Previous GPS sample for delta speed calculation
  double? _prevLat;
  double? _prevLng;
  double? _prevAltM;
  int? _prevGpsTsUs;
  double _lastGpsAccuracyM = 999;

  // Optional barometer-derived relative altitude (m)
  double? _referencePressureHpa;
  double? _baroAltitudeM;

  // IMU integration & orientation/forward-axis state
  int? _prevImuTsUs;
  double _filteredAx = 0;
  double _filteredAy = 0;
  double _filteredAz = 0;
  // Unit vector representing estimated forward travel axis in phone frame
  double _fwdX = 0;
  double _fwdY = 1;
  double _fwdZ = 0;
  bool _hasForwardAxis = false;
  double _accelBiasMps2 = 0;
  double _lastGyroMagRadS = 0;
  int? _stillSinceUs;
  bool _isStationary = true;

  SpeedEstimate get currentEstimate => _buildEstimate(
        nowUs: _prevImuTsUs ?? _prevGpsTsUs ?? 0,
      );

  /// Resets all velocity integrators, forward-axis calibration, and bias state.
  void reset() {
    _gpsDopplerSpeedMps = 0;
    _gpsDeltaSpeedMps = 0;
    _imuSpeedMps = 0;
    _fusedSpeedMps = 0;
    _prevLat = null;
    _prevLng = null;
    _prevAltM = null;
    _prevGpsTsUs = null;
    _lastGpsAccuracyM = 999;
    _referencePressureHpa = null;
    _baroAltitudeM = null;
    _prevImuTsUs = null;
    _filteredAx = 0;
    _filteredAy = 0;
    _filteredAz = 0;
    _fwdX = 0;
    _fwdY = 1;
    _fwdZ = 0;
    _hasForwardAxis = false;
    _accelBiasMps2 = 0;
    _lastGyroMagRadS = 0;
    _stillSinceUs = null;
    _isStationary = true;
  }

  /// Manually zeroes the IMU dead-reckoning velocity (useful when mounted or
  /// stopped in pure IMU mode).
  void zeroImuSpeed() {
    _imuSpeedMps = 0;
    _accelBiasMps2 = 0;
    _isStationary = true;
    if (mode == SpeedSourceMode.imu) {
      _fusedSpeedMps = 0;
    }
  }

  // ---------------------------------------------------------------------------
  // Pure reusable speed-detection functions (sensor-level building blocks)
  // ---------------------------------------------------------------------------

  /// Computes 2D or 3D speed (m/s) from two GPS coordinates and elapsed time
  /// using Haversine great-circle distance plus optional vertical elevation Δh.
  static double computeGpsDeltaSpeed({
    required double lat1,
    required double lng1,
    required double lat2,
    required double lng2,
    required double dtSeconds,
    double? alt1Meters,
    double? alt2Meters,
  }) {
    if (dtSeconds <= 0.05) return 0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1 - a)));
    final horizontalMeters = _earthRadiusMeters * c;

    var totalMeters = horizontalMeters;
    if (alt1Meters != null && alt2Meters != null) {
      final dz = alt2Meters - alt1Meters;
      // Ignore noisy vertical spikes larger than 100m in a single step
      if (dz.abs() < 100.0) {
        totalMeters = math.sqrt(horizontalMeters * horizontalMeters + dz * dz);
      }
    }

    final speed = totalMeters / dtSeconds;
    if (speed < 0.25) return 0; // Suppress stationary GPS jitter
    return speed.clamp(0.0, _maxPlausibleSpeedMps);
  }

  /// Zero-Velocity Update (ZUPT) stillness check using gravity-free linear
  /// acceleration magnitude and gyroscope rotation magnitude.
  static bool isZeroVelocity({
    required double linearAccelMagnitudeMps2,
    required double gyroMagnitudeRadS,
  }) {
    return linearAccelMagnitudeMps2 <= _stationaryAccelThresholdMps2 &&
        gyroMagnitudeRadS <= _stationaryGyroThresholdRadS;
  }

  /// Integrates a single IMU forward acceleration step over [dtSeconds] with
  /// bias removal, gentle aerodynamic/drift damping when uncalibrated, and
  /// ZUPT stillness clamp.
  static double integrateImuStep({
    required double currentSpeedMps,
    required double forwardAccelMps2,
    required double accelBiasMps2,
    required double dtSeconds,
    required bool isStationary,
    double driftDecayPerSecond = 0.04,
  }) {
    if (isStationary) {
      // Smoothly decay residual drift quickly to zero during confirmed stillness
      final decayed = currentSpeedMps * math.exp(-6.0 * dtSeconds);
      return decayed < 0.08 ? 0.0 : decayed;
    }
    if (dtSeconds <= 0 || dtSeconds > 1.0) return currentSpeedMps;

    final correctedAccel = forwardAccelMps2 - accelBiasMps2;
    // Small deadband to reject micro-vibrations/engine idle buzz
    final effectiveAccel = correctedAccel.abs() < 0.12 ? 0.0 : correctedAccel;

    var next = currentSpeedMps + effectiveAccel * dtSeconds;
    // Gentle exponential damping prevents unbounded random walk over long rides
    next *= math.exp(-driftDecayPerSecond * dtSeconds);
    return next.clamp(0.0, _maxPlausibleSpeedMps);
  }

  /// Complementary / Kalman-gain velocity fusion combining IMU-predicted speed
  /// with GPS reference speed weighted by GPS horizontal accuracy (meters).
  static double fuseGpsAndImuSpeed({
    required double imuPredictedSpeedMps,
    required double gpsSpeedMps,
    required double gpsAccuracyMeters,
  }) {
    // High accuracy (<=5m) -> high trust in GPS correction (~0.82);
    // Poor accuracy (30m+) -> lower GPS weight (~0.25) so IMU smooths jumps.
    final accuracyFactor =
        (1.0 - ((gpsAccuracyMeters.clamp(3.0, 40.0) - 3.0) / 37.0))
            .clamp(0.25, 0.85);
    final fused =
        imuPredictedSpeedMps * (1.0 - accuracyFactor) +
            gpsSpeedMps * accuracyFactor;
    return fused.clamp(0.0, _maxPlausibleSpeedMps);
  }

  // ---------------------------------------------------------------------------
  // Live sensor ingestion callbacks
  // ---------------------------------------------------------------------------

  void onGyroscopeSample({
    required double x,
    required double y,
    required double z,
  }) {
    _lastGyroMagRadS = math.sqrt(x * x + y * y + z * z);
  }

  void onBarometerSample({required double pressureHpa}) {
    if (pressureHpa <= 200 || pressureHpa >= 1200) return;
    _referencePressureHpa ??= pressureHpa;
    // Standard barometric hypsometric relative elevation formula (meters)
    _baroAltitudeM =
        44330.0 * (1.0 - math.pow(pressureHpa / _referencePressureHpa!, 0.1903));
  }

  /// Ingests a gravity-compensated linear acceleration sample (`user_accel`)
  /// and advances both IMU dead-reckoning and Fused speed estimates.
  SpeedEstimate onLinearAccelerationSample({
    required double x,
    required double y,
    required double z,
    required int timestampUs,
  }) {
    // Low-pass filter to attenuate high-frequency handlebar/engine buzz
    const alpha = 0.25;
    _filteredAx = _filteredAx * (1 - alpha) + x * alpha;
    _filteredAy = _filteredAy * (1 - alpha) + y * alpha;
    _filteredAz = _filteredAz * (1 - alpha) + z * alpha;

    final mag = math.sqrt(
      _filteredAx * _filteredAx +
          _filteredAy * _filteredAy +
          _filteredAz * _filteredAz,
    );

    // Check ZUPT stillness condition
    final currentlyStill = isZeroVelocity(
      linearAccelMagnitudeMps2: mag,
      gyroMagnitudeRadS: _lastGyroMagRadS,
    );

    if (currentlyStill) {
      _stillSinceUs ??= timestampUs;
      if (timestampUs - _stillSinceUs! >= _zuptWindowUs) {
        _isStationary = true;
        // Learn residual accelerometer bias while stationary
        final proj = _projectForward(_filteredAx, _filteredAy, _filteredAz);
        _accelBiasMps2 = _accelBiasMps2 * 0.85 + proj * 0.15;
      }
    } else {
      _stillSinceUs = null;
      _isStationary = false;
    }

    final prevTs = _prevImuTsUs;
    _prevImuTsUs = timestampUs;

    if (prevTs != null && timestampUs > prevTs) {
      final dt = (timestampUs - prevTs) / 1000000.0;
      if (dt > 0 && dt <= 1.0) {
        // Calibrate forward travel axis automatically during initial sustained
        // acceleration (> 0.6 m/s²) when moving from rest.
        if (!_hasForwardAxis && !_isStationary && mag >= 0.6) {
          _fwdX = _filteredAx / mag;
          _fwdY = _filteredAy / mag;
          _fwdZ = _filteredAz / mag;
          _hasForwardAxis = true;
        }

        final forwardAccel = _hasForwardAxis
            ? _projectForward(_filteredAx, _filteredAy, _filteredAz)
            : mag;

        _imuSpeedMps = integrateImuStep(
          currentSpeedMps: _imuSpeedMps,
          forwardAccelMps2: forwardAccel,
          accelBiasMps2: _accelBiasMps2,
          dtSeconds: dt,
          isStationary: _isStationary,
          driftDecayPerSecond: 0.035,
        );

        _fusedSpeedMps = integrateImuStep(
          currentSpeedMps: _fusedSpeedMps,
          forwardAccelMps2: forwardAccel,
          accelBiasMps2: _accelBiasMps2,
          dtSeconds: dt,
          isStationary: _isStationary,
          driftDecayPerSecond: 0.015,
        );
      }
    }

    return _buildEstimate(nowUs: timestampUs);
  }

  /// Ingests a GPS fix, computes both Doppler and 3D position-delta speeds,
  /// fuses with IMU velocity, and calibrates IMU drift/bias.
  SpeedEstimate onGpsSample({
    required double latitude,
    required double longitude,
    required double speedMps,
    required double accuracyMeters,
    required int timestampUs,
    double? altitudeMeters,
  }) {
    final cleanDoppler = speedMps < 0.2 ? 0.0 : speedMps.clamp(0.0, _maxPlausibleSpeedMps);
    _gpsDopplerSpeedMps = cleanDoppler;
    _lastGpsAccuracyM = accuracyMeters;

    final altForDelta = _baroAltitudeM ?? altitudeMeters;
    if (_prevLat != null && _prevLng != null && _prevGpsTsUs != null) {
      final dt = (timestampUs - _prevGpsTsUs!) / 1000000.0;
      if (dt > 0.1 && dt < 30.0) {
        _gpsDeltaSpeedMps = computeGpsDeltaSpeed(
          lat1: _prevLat!,
          lng1: _prevLng!,
          lat2: latitude,
          lng2: longitude,
          dtSeconds: dt,
          alt1Meters: _prevAltM,
          alt2Meters: altForDelta,
        );
      }
    }

    _prevLat = latitude;
    _prevLng = longitude;
    _prevAltM = altForDelta;
    _prevGpsTsUs = timestampUs;

    // Choose best GPS reference speed (prefer Doppler when >0, else position Δ)
    final gpsRefSpeed =
        cleanDoppler > 0 ? cleanDoppler : _gpsDeltaSpeedMps;

    // Fuse GPS reference into Fused speed estimate
    _fusedSpeedMps = fuseGpsAndImuSpeed(
      imuPredictedSpeedMps: _fusedSpeedMps,
      gpsSpeedMps: gpsRefSpeed,
      gpsAccuracyMeters: accuracyMeters,
    );

    // If GPS says we are clearly stopped & IMU agrees or accuracy is good,
    // prevent lingering drift.
    if (gpsRefSpeed == 0 && accuracyMeters <= 20.0 && _isStationary) {
      _fusedSpeedMps = 0;
    }

    // Gently correct IMU dead-reckoning bias from GPS velocity delta when in
    // fused mode (without overwriting pure IMU mode's independent estimate).
    if (accuracyMeters <= 20.0 && !_isStationary) {
      final error = _imuSpeedMps - gpsRefSpeed;
      _accelBiasMps2 = (_accelBiasMps2 + error * 0.02).clamp(-1.5, 1.5);
    }

    return _buildEstimate(nowUs: timestampUs);
  }

  double _projectForward(double ax, double ay, double az) {
    return ax * _fwdX + ay * _fwdY + az * _fwdZ;
  }

  SpeedEstimate _buildEstimate({required int nowUs}) {
    final gpsAgeUs =
        _prevGpsTsUs != null && nowUs >= _prevGpsTsUs!
            ? nowUs - _prevGpsTsUs!
            : null;
    final hasFreshGps =
        gpsAgeUs != null && gpsAgeUs <= _gpsDropoutTimeoutUs;
    final bridging =
        mode == SpeedSourceMode.fused && !hasFreshGps && _prevImuTsUs != null;

    final effectiveGps =
        _gpsDopplerSpeedMps > 0 ? _gpsDopplerSpeedMps : _gpsDeltaSpeedMps;

    final double activeSpeed;
    final String sourceLabel;
    final double confidence;

    switch (mode) {
      case SpeedSourceMode.fused:
        activeSpeed = _fusedSpeedMps;
        if (hasFreshGps) {
          sourceLabel = 'Fused • GPS+IMU';
          confidence = (1.0 - (_lastGpsAccuracyM.clamp(0, 40) / 60.0))
              .clamp(0.4, 0.98);
        } else if (_prevImuTsUs != null) {
          sourceLabel = 'Fused • IMU Bridge';
          confidence = _isStationary ? 0.85 : 0.55;
        } else {
          sourceLabel = 'Fused • Waiting';
          confidence = 0.0;
        }
      case SpeedSourceMode.gps:
        activeSpeed = effectiveGps;
        sourceLabel = _gpsDopplerSpeedMps > 0 ? 'GPS Doppler' : 'GPS Δ';
        confidence = hasFreshGps
            ? (1.0 - (_lastGpsAccuracyM.clamp(0, 50) / 65.0)).clamp(0.25, 0.95)
            : 0.0;
      case SpeedSourceMode.imu:
        activeSpeed = _imuSpeedMps;
        sourceLabel = _isStationary ? 'IMU • ZUPT Still' : 'IMU Dead-Reckon';
        confidence = _prevImuTsUs == null
            ? 0.0
            : (_isStationary ? 0.9 : (_hasForwardAxis ? 0.65 : 0.45));
      case SpeedSourceMode.gpsDelta:
        activeSpeed = _gpsDeltaSpeedMps;
        sourceLabel = _baroAltitudeM != null ? 'GPS Δ + Baro 3D' : 'GPS Position Δ';
        confidence = hasFreshGps ? 0.75 : 0.0;
    }

    return SpeedEstimate(
      activeSpeedMps: activeSpeed,
      fusedSpeedMps: _fusedSpeedMps,
      gpsDopplerSpeedMps: _gpsDopplerSpeedMps,
      gpsDeltaSpeedMps: _gpsDeltaSpeedMps,
      imuSpeedMps: _imuSpeedMps,
      mode: mode,
      activeSourceLabel: sourceLabel,
      isStationary: _isStationary,
      isBridgingGpsDropout: bridging,
      confidence: confidence,
      estimatedAccelBiasMps2: _accelBiasMps2,
    );
  }
}
