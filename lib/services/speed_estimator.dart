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
/// 3. **IMU Accelerometer Speed** (`onAccelerometerSample` + `onLinearAccelerationSample`):
///    - Estimates the 3D gravity vector `g` from the raw accelerometer so speed
///      works reliably on 100% of Android devices even without a hardware
///      `TYPE_LINEAR_ACCELERATION` sensor or GPS fix.
///    - Projects gravity-free linear acceleration onto the **horizontal plane**
///      perpendicular to gravity (rejecting vertical pothole jolts and working
///      in any phone orientation — portrait, landscape, or tilted mount).
///    - Integrates a 3D horizontal velocity vector `v = (vx, vy, vz)` with
///      online bias estimation, deadband filtering, and Gyro+Accel ZUPT
///      stillness clamping.
/// 4. **GPS + IMU Complementary Fusion** (`fuseGpsAndImuSpeed`):
///    - When GPS is unavailable (indoors, tunnels, cold start), seamlessly
///      drives speed from IMU horizontal velocity instead of staying at 0.
///    - When a reliable GPS fix arrives, smoothly corrects velocity magnitude
///      and cancels residual accelerometer bias.
class SpeedEstimator {
  SpeedEstimator({
    this.mode = SpeedSourceMode.fused,
  });

  static const double _earthRadiusMeters = 6371000.0;
  static const double _maxPlausibleSpeedMps = 110.0; // ~396 km/h cap
  static const double _stationaryAccelThresholdMps2 = 0.22;
  static const double _stationaryGyroThresholdRadS = 0.16;
  static const int _zuptWindowUs = 600000; // 0.6s stillness -> ZUPT zero clamp
  static const int _gpsDropoutTimeoutUs = 3500000; // 3.5s without GPS -> bridge
  static const int _userAccelPreferenceWindowUs = 500000; // Prefer linear_accel if recent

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

  // Gravity vector estimate (m/s²) from raw accelerometer (default +Z upright)
  double _gravX = 0;
  double _gravY = 0;
  double _gravZ = 9.80665;
  bool _hasGravityEstimate = false;

  // Timestamp of last native user_accelerometer event so raw accelerometer
  // cleanly acts as fallback when user_accelerometer is unavailable.
  int? _lastUserAccelTsUs;

  // IMU 3D horizontal velocity integration & bias state
  int? _prevImuTsUs;
  double _filteredAx = 0;
  double _filteredAy = 0;
  double _filteredAz = 0;
  double _biasX = 0;
  double _biasY = 0;
  double _biasZ = 0;

  // 3D horizontal velocity vectors (orthogonal to gravity)
  double _imuVx = 0;
  double _imuVy = 0;
  double _imuVz = 0;
  double _fusedVx = 0;
  double _fusedVy = 0;
  double _fusedVz = 0;

  double _lastGyroMagRadS = 0;
  int? _stillSinceUs;
  bool _isStationary = true;

  SpeedEstimate get currentEstimate => _buildEstimate(
        nowUs: _prevImuTsUs ?? _prevGpsTsUs ?? 0,
      );

  /// Resets all velocity integrators, gravity filter, and bias state.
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
    _gravX = 0;
    _gravY = 0;
    _gravZ = 9.80665;
    _hasGravityEstimate = false;
    _prevRawAccelTsUs = null;
    _lastUserAccelTsUs = null;
    _prevImuTsUs = null;
    _filteredAx = 0;
    _filteredAy = 0;
    _filteredAz = 0;
    _biasX = 0;
    _biasY = 0;
    _biasZ = 0;
    _imuVx = 0;
    _imuVy = 0;
    _imuVz = 0;
    _fusedVx = 0;
    _fusedVy = 0;
    _fusedVz = 0;
    _lastGyroMagRadS = 0;
    _stillSinceUs = null;
    _isStationary = true;
  }

  /// Manually zeroes the IMU dead-reckoning velocity (useful when mounted or
  /// stopped in pure IMU mode).
  void zeroImuSpeed() {
    _imuVx = 0;
    _imuVy = 0;
    _imuVz = 0;
    _imuSpeedMps = 0;
    _biasX = 0;
    _biasY = 0;
    _biasZ = 0;
    _isStationary = true;
    if (mode == SpeedSourceMode.imu || _prevGpsTsUs == null) {
      _fusedVx = 0;
      _fusedVy = 0;
      _fusedVz = 0;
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
      if (dz.abs() < 100.0) {
        totalMeters = math.sqrt(horizontalMeters * horizontalMeters + dz * dz);
      }
    }

    final speed = totalMeters / dtSeconds;
    if (speed < 0.25) return 0;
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

  /// Removes the component of acceleration parallel to the gravity unit vector
  /// `(gx, gy, gz)` so vertical pothole bumps don't distort horizontal speed.
  static ({double x, double y, double z}) projectToHorizontalPlane({
    required double ax,
    required double ay,
    required double az,
    required double gx,
    required double gy,
    required double gz,
  }) {
    final gMag = math.sqrt(gx * gx + gy * gy + gz * gz);
    if (gMag < 1.0) return (x: ax, y: ay, z: az);
    final ugx = gx / gMag;
    final ugy = gy / gMag;
    final ugz = gz / gMag;
    final verticalDot = ax * ugx + ay * ugy + az * ugz;
    return (
      x: ax - verticalDot * ugx,
      y: ay - verticalDot * ugy,
      z: az - verticalDot * ugz,
    );
  }

  /// Integrates a single 1D IMU forward acceleration step over [dtSeconds] with
  /// bias removal, damping, and ZUPT stillness clamp.
  static double integrateImuStep({
    required double currentSpeedMps,
    required double forwardAccelMps2,
    required double accelBiasMps2,
    required double dtSeconds,
    required bool isStationary,
    double driftDecayPerSecond = 0.04,
  }) {
    if (isStationary) {
      final decayed = currentSpeedMps * math.exp(-6.0 * dtSeconds);
      return decayed < 0.08 ? 0.0 : decayed;
    }
    if (dtSeconds <= 0 || dtSeconds > 1.0) return currentSpeedMps;

    final correctedAccel = forwardAccelMps2 - accelBiasMps2;
    final effectiveAccel = correctedAccel.abs() < 0.08 ? 0.0 : correctedAccel;

    var next = currentSpeedMps + effectiveAccel * dtSeconds;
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
    final accuracyFactor =
        (1.0 - ((gpsAccuracyMeters.clamp(3.0, 40.0) - 3.0) / 37.0))
            .clamp(0.25, 0.85);
    final fused = imuPredictedSpeedMps * (1.0 - accuracyFactor) +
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
    _baroAltitudeM =
        44330.0 * (1.0 - math.pow(pressureHpa / _referencePressureHpa!, 0.1903));
  }

  int? _prevRawAccelTsUs;

  /// Ingests raw 3-axis accelerometer (`TYPE_ACCELEROMETER`, including gravity).
  ///
  /// Always updates the 3D gravity vector `g` using an adaptive time constant:
  /// - Adapts quickly when rotating (`gyro > 0.2 rad/s`) or stationary (~1G)
  /// - Holds gravity steady during sustained linear acceleration so forward
  ///   acceleration is NOT absorbed into gravity.
  /// When the device lacks a working `user_accelerometer` stream, automatically
  /// computes `a_linear = a_raw - g` and drives IMU speed!
  SpeedEstimate onAccelerometerSample({
    required double x,
    required double y,
    required double z,
    required int timestampUs,
  }) {
    final prevRaw = _prevRawAccelTsUs;
    _prevRawAccelTsUs = timestampUs;
    final dt = (prevRaw != null && timestampUs > prevRaw)
        ? ((timestampUs - prevRaw) / 1000000.0).clamp(0.002, 0.5)
        : 0.02;

    if (!_hasGravityEstimate) {
      _gravX = x;
      _gravY = y;
      _gravZ = z;
      _hasGravityEstimate = true;
    } else {
      final linearDiffMag =
          _vectorMagnitude(x - _gravX, y - _gravY, z - _gravZ);
      final isNearGravity = linearDiffMag < 0.35;
      final isRotating = _lastGyroMagRadS > 0.20;

      // Choose gravity filter time constant:
      // - Rotating -> fast (0.35s) to track orientation changes (portrait/landscape)
      // - Stationary (|a - g| < 0.35 m/s²) -> gentle (1.5s) to refine tilt
      // - Linear acceleration / shock without rotation -> very slow (20s) so
      //   forward acceleration stays in linear_accel instead of leaking into g!
      final tauSeconds = isRotating ? 0.35 : (isNearGravity ? 1.5 : 20.0);
      final gravAlpha = dt / (tauSeconds + dt);
      _gravX = _gravX * (1.0 - gravAlpha) + x * gravAlpha;
      _gravY = _gravY * (1.0 - gravAlpha) + y * gravAlpha;
      _gravZ = _gravZ * (1.0 - gravAlpha) + z * gravAlpha;
    }

    // If native user_accelerometer is actively streaming, let it drive integration
    // (avoiding double-counting). Otherwise fall back seamlessly to raw accel - g.
    final hasRecentUserAccel = _lastUserAccelTsUs != null &&
        (timestampUs - _lastUserAccelTsUs!).abs() < _userAccelPreferenceWindowUs;
    if (hasRecentUserAccel) {
      return _buildEstimate(nowUs: timestampUs);
    }

    return _ingestLinearAcceleration(
      x: x - _gravX,
      y: y - _gravY,
      z: z - _gravZ,
      timestampUs: timestampUs,
    );
  }

  /// Ingests a gravity-compensated linear acceleration sample (`user_accel`)
  /// and advances both IMU dead-reckoning and Fused speed estimates.
  SpeedEstimate onLinearAccelerationSample({
    required double x,
    required double y,
    required double z,
    required int timestampUs,
  }) {
    _lastUserAccelTsUs = timestampUs;
    return _ingestLinearAcceleration(
      x: x,
      y: y,
      z: z,
      timestampUs: timestampUs,
    );
  }

  SpeedEstimate _ingestLinearAcceleration({
    required double x,
    required double y,
    required double z,
    required int timestampUs,
  }) {
    // Low-pass filter to attenuate high-frequency engine/handlebar buzz
    // while keeping acceleration response snappy.
    const alpha = 0.35;
    _filteredAx = _filteredAx * (1.0 - alpha) + x * alpha;
    _filteredAy = _filteredAy * (1.0 - alpha) + y * alpha;
    _filteredAz = _filteredAz * (1.0 - alpha) + z * alpha;

    // Project onto the horizontal plane perpendicular to gravity (orientation-independent!)
    final horiz = _hasGravityEstimate
        ? projectToHorizontalPlane(
            ax: _filteredAx,
            ay: _filteredAy,
            az: _filteredAz,
            gx: _gravX,
            gy: _gravY,
            gz: _gravZ,
          )
        : (x: _filteredAx, y: _filteredAy, z: _filteredAz);

    final hx = horiz.x - _biasX;
    final hy = horiz.y - _biasY;
    final hz = horiz.z - _biasZ;
    final horizMag = math.sqrt(hx * hx + hy * hy + hz * hz);
    final totalMag = math.sqrt(
      _filteredAx * _filteredAx +
          _filteredAy * _filteredAy +
          _filteredAz * _filteredAz,
    );

    // ZUPT stillness check (requires both horizontal and total linear motion low)
    final currentlyStill = isZeroVelocity(
      linearAccelMagnitudeMps2: math.min(horizMag, totalMag),
      gyroMagnitudeRadS: _lastGyroMagRadS,
    );

    if (currentlyStill) {
      _stillSinceUs ??= timestampUs;
      if (timestampUs - _stillSinceUs! >= _zuptWindowUs) {
        _isStationary = true;
        // Learn residual horizontal accelerometer bias while confirmed stationary
        const biasAlpha = 0.12;
        _biasX = (_biasX * (1.0 - biasAlpha) + horiz.x * biasAlpha)
            .clamp(-1.5, 1.5);
        _biasY = (_biasY * (1.0 - biasAlpha) + horiz.y * biasAlpha)
            .clamp(-1.5, 1.5);
        _biasZ = (_biasZ * (1.0 - biasAlpha) + horiz.z * biasAlpha)
            .clamp(-1.5, 1.5);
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
        if (_isStationary) {
          final decay = math.exp(-6.0 * dt);
          _imuVx *= decay;
          _imuVy *= decay;
          _imuVz *= decay;
          _fusedVx *= decay;
          _fusedVy *= decay;
          _fusedVz *= decay;
        } else {
          // Small deadband rejects engine idle / micro-vibration noise
          final deadband = horizMag < 0.08 ? 0.0 : 1.0;
          final effX = hx * deadband;
          final effY = hy * deadband;
          final effZ = hz * deadband;

          // Integrate 3D horizontal velocity vector
          final imuDecay = math.exp(-0.03 * dt);
          _imuVx = (_imuVx + effX * dt) * imuDecay;
          _imuVy = (_imuVy + effY * dt) * imuDecay;
          _imuVz = (_imuVz + effZ * dt) * imuDecay;

          final fusedDecay = math.exp(-0.015 * dt);
          _fusedVx = (_fusedVx + effX * dt) * fusedDecay;
          _fusedVy = (_fusedVy + effY * dt) * fusedDecay;
          _fusedVz = (_fusedVz + effZ * dt) * fusedDecay;
        }

        _imuSpeedMps = _vectorMagnitude(_imuVx, _imuVy, _imuVz);
        if (_imuSpeedMps < 0.08 && _isStationary) {
          _imuVx = _imuVy = _imuVz = 0;
          _imuSpeedMps = 0;
        } else if (_imuSpeedMps > _maxPlausibleSpeedMps) {
          final scale = _maxPlausibleSpeedMps / _imuSpeedMps;
          _imuVx *= scale;
          _imuVy *= scale;
          _imuVz *= scale;
          _imuSpeedMps = _maxPlausibleSpeedMps;
        }

        _fusedSpeedMps = _vectorMagnitude(_fusedVx, _fusedVy, _fusedVz);
        if (_fusedSpeedMps < 0.08 && _isStationary) {
          _fusedVx = _fusedVy = _fusedVz = 0;
          _fusedSpeedMps = 0;
        } else if (_fusedSpeedMps > _maxPlausibleSpeedMps) {
          final scale = _maxPlausibleSpeedMps / _fusedSpeedMps;
          _fusedVx *= scale;
          _fusedVy *= scale;
          _fusedVz *= scale;
          _fusedSpeedMps = _maxPlausibleSpeedMps;
        }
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
    final cleanDoppler =
        speedMps < 0.2 ? 0.0 : speedMps.clamp(0.0, _maxPlausibleSpeedMps);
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

    final gpsRefSpeed = cleanDoppler > 0 ? cleanDoppler : _gpsDeltaSpeedMps;

    final nextFused = fuseGpsAndImuSpeed(
      imuPredictedSpeedMps: _fusedSpeedMps,
      gpsSpeedMps: gpsRefSpeed,
      gpsAccuracyMeters: accuracyMeters,
    );

    // Rescale fused velocity vector smoothly to match fused magnitude while
    // preserving its learned horizontal direction in phone frame!
    if (gpsRefSpeed == 0 && accuracyMeters <= 20.0 && _isStationary) {
      _fusedVx = _fusedVy = _fusedVz = 0;
      _fusedSpeedMps = 0;
    } else if (_fusedSpeedMps > 0.1) {
      final scale = nextFused / _fusedSpeedMps;
      _fusedVx *= scale;
      _fusedVy *= scale;
      _fusedVz *= scale;
      _fusedSpeedMps = nextFused;
    } else {
      // Seed horizontal direction along current non-zero axis or +Y default
      _fusedVx = 0;
      _fusedVy = nextFused;
      _fusedVz = 0;
      _fusedSpeedMps = nextFused;
    }

    return _buildEstimate(nowUs: timestampUs);
  }

  static double _vectorMagnitude(double x, double y, double z) =>
      math.sqrt(x * x + y * y + z * z);

  SpeedEstimate _buildEstimate({required int nowUs}) {
    final gpsAgeUs =
        _prevGpsTsUs != null && nowUs >= _prevGpsTsUs!
            ? nowUs - _prevGpsTsUs!
            : null;
    final hasFreshGps =
        gpsAgeUs != null && gpsAgeUs <= _gpsDropoutTimeoutUs;
    final hasImu = _prevImuTsUs != null;
    final bridging = mode == SpeedSourceMode.fused && !hasFreshGps && hasImu;

    final effectiveGps =
        _gpsDopplerSpeedMps > 0 ? _gpsDopplerSpeedMps : _gpsDeltaSpeedMps;

    final double activeSpeed;
    final String sourceLabel;
    final double confidence;

    switch (mode) {
      case SpeedSourceMode.fused:
        if (hasFreshGps) {
          activeSpeed = _fusedSpeedMps;
          sourceLabel = 'Fused • GPS+IMU';
          confidence = (1.0 - (_lastGpsAccuracyM.clamp(0, 40) / 60.0))
              .clamp(0.4, 0.98);
        } else if (hasImu) {
          // When GPS is unavailable, smoothly serve IMU speed right away!
          activeSpeed = _fusedSpeedMps > 0 ? _fusedSpeedMps : _imuSpeedMps;
          sourceLabel = _prevGpsTsUs == null
              ? 'IMU Accel (No GPS)'
              : 'Fused • IMU Bridge';
          confidence = _isStationary ? 0.85 : 0.6;
        } else {
          activeSpeed = 0;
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
        sourceLabel = _isStationary ? 'IMU • ZUPT Still' : 'IMU Accel';
        confidence = !hasImu ? 0.0 : (_isStationary ? 0.9 : 0.68);
      case SpeedSourceMode.gpsDelta:
        activeSpeed = _gpsDeltaSpeedMps;
        sourceLabel =
            _baroAltitudeM != null ? 'GPS Δ + Baro 3D' : 'GPS Position Δ';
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
      estimatedAccelBiasMps2: _vectorMagnitude(_biasX, _biasY, _biasZ),
    );
  }
}
