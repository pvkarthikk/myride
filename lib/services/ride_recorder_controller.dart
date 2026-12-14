import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/hardware_inventory.dart';
import '../models/ride_event.dart';
import '../models/ride_session.dart';
import '../models/ride_settings.dart';
import '../models/sensor_sample.dart';
import '../models/sensor_type.dart';
import '../storage/settings_repository.dart';
import '../storage/telemetry_database.dart';
import '../storage/telemetry_exporter.dart';
import 'hardware_sensor_channel.dart';

class Vector3Reading {
  const Vector3Reading(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  double get magnitude => math.sqrt(x * x + y * y + z * z);
}

class LiveTelemetryState {
  const LiveTelemetryState({
    this.isRecording = false,
    this.activeSessionId,
    this.elapsed = Duration.zero,
    this.currentSpeedMps = 0,
    this.maxSpeedMps = 0,
    this.avgSpeedMps = 0,
    this.distanceMeters = 0,
    this.latitude,
    this.longitude,
    this.altitudeMeters,
    this.headingDegrees,
    this.gpsAccuracyMeters,
    this.accel,
    this.userAccel,
    this.gyro,
    this.mag,
    this.pressureHpa,
    this.peakBumpG = 0,
    this.currentBumpG = 0,
    this.sampleCount = 0,
    this.eventCount = 0,
    this.perSensorCounts = const {},
    this.sensorErrors = const {},
  });

  final bool isRecording;
  final String? activeSessionId;
  final Duration elapsed;
  final double currentSpeedMps;
  final double maxSpeedMps;
  final double avgSpeedMps;
  final double distanceMeters;
  final double? latitude;
  final double? longitude;
  final double? altitudeMeters;
  final double? headingDegrees;
  final double? gpsAccuracyMeters;
  final Vector3Reading? accel;
  final Vector3Reading? userAccel;
  final Vector3Reading? gyro;
  final Vector3Reading? mag;
  final double? pressureHpa;
  final double peakBumpG;
  final double currentBumpG;
  final int sampleCount;
  final int eventCount;
  final Map<String, int> perSensorCounts;
  final Map<String, String> sensorErrors;

  bool get hasGpsFix => latitude != null && longitude != null;
}

class RideRecorderController extends ChangeNotifier {
  RideRecorderController({
    TelemetryDatabase? database,
    SettingsRepository? settingsRepository,
    HardwareSensorChannel? hardwareChannel,
    this.enablePlatformStreams = true,
  })  : _database = database ?? TelemetryDatabase(),
        _settingsRepository = settingsRepository ?? SettingsRepository(),
        _hardwareChannel = hardwareChannel ?? HardwareSensorChannel() {
    _exporter = TelemetryExporter(_database);
  }

  static const double _gravityMps2 = 9.80665;
  static const int _flushBatchSize = 150;
  static const Duration _flushInterval = Duration(milliseconds: 400);
  static const Duration _uiThrottleInterval = Duration(milliseconds: 100);
  static const int _autoBumpCooldownUs = 750000; // 750ms debounce

  final TelemetryDatabase _database;
  final SettingsRepository _settingsRepository;
  final HardwareSensorChannel _hardwareChannel;
  final bool enablePlatformStreams;
  late final TelemetryExporter _exporter;
  final Uuid _uuid = const Uuid();

  RideSettings _settings = RideSettings.defaults();
  HardwareInventory _hardwareInventory = const HardwareInventory();
  StorageStats? _storageStats;
  List<RideSession> _sessions = const [];
  bool _initialized = false;
  bool _isBusy = false;
  String? _bannerMessage;
  bool _bannerIsError = false;

  // Live telemetry state fields
  bool _isRecording = false;
  String? _activeSessionId;
  int _sessionStartedAtMs = 0;
  Duration _elapsed = Duration.zero;
  double _currentSpeedMps = 0;
  double _maxSpeedMps = 0;
  double _distanceMeters = 0;
  double? _latitude;
  double? _longitude;
  double? _altitudeMeters;
  double? _headingDegrees;
  double? _gpsAccuracyMeters;
  Position? _lastRecordedPosition;

  Vector3Reading? _accel;
  Vector3Reading? _userAccel;
  Vector3Reading? _gyro;
  Vector3Reading? _mag;
  double? _pressureHpa;
  double _currentBumpG = 0;
  double _peakBumpG = 0;
  int _sampleCount = 0;
  int _eventCount = 0;
  int _lastAutoBumpUs = 0;
  final Map<String, int> _perSensorCounts = {};
  final Map<String, String> _sensorErrors = {};

  // Buffers & subscriptions
  final List<SensorSample> _pendingSamples = [];
  bool _isFlushing = false;
  final List<StreamSubscription<dynamic>> _activeSubscriptions = [];
  StreamSubscription<Position>? _previewGpsSubscription;
  Timer? _flushTimer;
  Timer? _clockTimer;
  DateTime _lastUiNotify = DateTime.fromMillisecondsSinceEpoch(0);

  TelemetryDatabase get database => _database;
  TelemetryExporter get exporter => _exporter;
  RideSettings get settings => _settings;
  HardwareInventory get hardwareInventory => _hardwareInventory;
  StorageStats? get storageStats => _storageStats;
  List<RideSession> get sessions => _sessions;
  bool get initialized => _initialized;
  bool get isBusy => _isBusy;
  String? get bannerMessage => _bannerMessage;
  bool get bannerIsError => _bannerIsError;

  LiveTelemetryState get telemetry {
    final elapsedSeconds = _elapsed.inMilliseconds / 1000.0;
    final avgSpeedMps =
        elapsedSeconds > 1.0 ? _distanceMeters / elapsedSeconds : 0.0;
    return LiveTelemetryState(
      isRecording: _isRecording,
      activeSessionId: _activeSessionId,
      elapsed: _elapsed,
      currentSpeedMps: _currentSpeedMps,
      maxSpeedMps: _maxSpeedMps,
      avgSpeedMps: avgSpeedMps,
      distanceMeters: _distanceMeters,
      latitude: _latitude,
      longitude: _longitude,
      altitudeMeters: _altitudeMeters,
      headingDegrees: _headingDegrees,
      gpsAccuracyMeters: _gpsAccuracyMeters,
      accel: _accel,
      userAccel: _userAccel,
      gyro: _gyro,
      mag: _mag,
      pressureHpa: _pressureHpa,
      peakBumpG: _peakBumpG,
      currentBumpG: _currentBumpG,
      sampleCount: _sampleCount,
      eventCount: _eventCount,
      perSensorCounts: Map.unmodifiable(_perSensorCounts),
      sensorErrors: Map.unmodifiable(_sensorErrors),
    );
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _settings = await _settingsRepository.load();
    if (enablePlatformStreams) {
      _hardwareInventory = await _hardwareChannel.fetchInventory();
    }
    await refreshHistoryAndStats();
    _initialized = true;
    notifyListeners();

    if (enablePlatformStreams) {
      unawaited(_tryStartPassiveSpeedometer());
    }
  }

  void clearBanner() {
    _bannerMessage = null;
    _bannerIsError = false;
    notifyListeners();
  }

  void _setBanner(String message, {bool isError = false}) {
    _bannerMessage = message;
    _bannerIsError = isError;
    notifyListeners();
  }

  Future<void> updateSettings(RideSettings updated) async {
    _settings = updated;
    await _settingsRepository.save(updated);
    notifyListeners();
  }

  Future<void> toggleSensor(SensorKind kind, bool enabled) async {
    final next = Set<SensorKind>.from(_settings.enabledSensors);
    if (enabled) {
      next.add(kind);
    } else {
      next.remove(kind);
    }
    await updateSettings(_settings.copyWith(enabledSensors: next));
  }

  Future<void> setAllSensorsEnabled(bool enabled) async {
    final next = enabled ? SensorKind.allEnabledByDefault : <SensorKind>{};
    await updateSettings(_settings.copyWith(enabledSensors: next));
  }

  Future<void> refreshHistoryAndStats() async {
    _sessions = await _database.getSessions();
    _storageStats = await _database.getStorageStats();
    notifyListeners();
  }

  Future<void> _tryStartPassiveSpeedometer() async {
    if (_isRecording || !_settings.isSensorEnabled(SensorKind.gps)) return;
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }
      await _previewGpsSubscription?.cancel();
      _previewGpsSubscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
        ),
      ).listen(
        (pos) {
          if (_isRecording) return;
          _currentSpeedMps = pos.speed < 0 ? 0.0 : pos.speed;
          _latitude = pos.latitude;
          _longitude = pos.longitude;
          _altitudeMeters = pos.altitude;
          _headingDegrees = pos.heading;
          _gpsAccuracyMeters = pos.accuracy;
          _notifyThrottled();
        },
        onError: (_) {},
      );
    } catch (_) {
      // Passive speedometer preview is best-effort.
    }
  }

  Future<bool> _ensurePermissionsForStart() async {
    if (!enablePlatformStreams) return true;

    if (_settings.isSensorEnabled(SensorKind.gps)) {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _setBanner(
          'Location services (GPS) are turned off. Enable GPS to record speed & coordinates.',
          isError: true,
        );
        return false;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _setBanner(
          'Location permission is required for GPS & speedometer. You can grant it in Android settings or disable GPS in Settings.',
          isError: true,
        );
        return false;
      }

      // Request notification permission on Android 13+ for foreground location notification.
      try {
        final notifStatus = await Permission.notification.status;
        if (notifStatus.isDenied) {
          await Permission.notification.request();
        }
      } catch (_) {}
    }

    return true;
  }

  Future<bool> startRide() async {
    if (_isRecording || _isBusy) return false;
    if (_settings.enabledSensors.isEmpty) {
      _setBanner(
        'Select at least one sensor in Settings before starting a ride.',
        isError: true,
      );
      return false;
    }

    _isBusy = true;
    _bannerMessage = null;
    notifyListeners();

    try {
      final permitted = await _ensurePermissionsForStart();
      if (!permitted) {
        _isBusy = false;
        notifyListeners();
        return false;
      }

      await _previewGpsSubscription?.cancel();
      _previewGpsSubscription = null;

      final sessionId = _uuid.v4();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final session = RideSession(
        id: sessionId,
        startedAtMs: nowMs,
        status: 'recording',
        vehicleType: _settings.vehicleType.name,
        mountPosition: _settings.mountPosition.name,
        notes: _settings.riderNotes,
        enabledSensors:
            _settings.enabledSensors.map((s) => s.storageKey).toList()..sort(),
        samplingHz: _settings.imuSamplingHz,
        deviceInfo: _hardwareInventory.toDeviceInfoJson(),
        osmMetadata: const {
          'phase': 1,
          'matched': false,
        },
        extra: {
          'auto_detect_bumps': _settings.autoDetectBumps,
          'bump_threshold_g': _settings.bumpThresholdG,
          'gps_accuracy_preset': _settings.gpsAccuracy.name,
        },
      );

      await _database.createSession(session);

      _activeSessionId = sessionId;
      _sessionStartedAtMs = nowMs;
      _elapsed = Duration.zero;
      _currentSpeedMps = 0;
      _maxSpeedMps = 0;
      _distanceMeters = 0;
      _lastRecordedPosition = null;
      _currentBumpG = 0;
      _peakBumpG = 0;
      _sampleCount = 0;
      _eventCount = 0;
      _lastAutoBumpUs = 0;
      _perSensorCounts.clear();
      _sensorErrors.clear();
      _pendingSamples.clear();
      _isRecording = true;

      if (enablePlatformStreams && _settings.keepScreenAwake) {
        try {
          await WakelockPlus.enable();
        } catch (_) {}
      }

      if (enablePlatformStreams) {
        _subscribeEnabledSensors(sessionId);
      }

      _flushTimer = Timer.periodic(_flushInterval, (_) {
        unawaited(_flushPendingSamples());
      });

      _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_isRecording) return;
        _elapsed = Duration(
          milliseconds:
              DateTime.now().millisecondsSinceEpoch - _sessionStartedAtMs,
        );
        notifyListeners();
      });

      _isBusy = false;
      notifyListeners();
      return true;
    } catch (e) {
      _isBusy = false;
      _isRecording = false;
      _setBanner('Could not start ride recording: $e', isError: true);
      return false;
    }
  }

  void _subscribeEnabledSensors(String sessionId) {
    final samplingPeriod = _settings.imuSamplingPeriod;

    if (_settings.isSensorEnabled(SensorKind.accelerometer)) {
      _activeSubscriptions.add(
        accelerometerEventStream(samplingPeriod: samplingPeriod).listen(
          (event) {
            final reading = Vector3Reading(event.x, event.y, event.z);
            _accel = reading;
            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: event.timestamp.microsecondsSinceEpoch,
                sensorType: SensorKind.accelerometer.storageKey,
                v0: event.x,
                v1: event.y,
                v2: event.z,
                v3: reading.magnitude,
              ),
            );
          },
          onError: (Object err) =>
              _recordSensorError(SensorKind.accelerometer, err),
        ),
      );
    }

    if (_settings.isSensorEnabled(SensorKind.userAccelerometer)) {
      _activeSubscriptions.add(
        userAccelerometerEventStream(samplingPeriod: samplingPeriod).listen(
          (event) {
            final reading = Vector3Reading(event.x, event.y, event.z);
            _userAccel = reading;
            final bumpG = reading.magnitude / _gravityMps2;
            _currentBumpG = bumpG;
            if (bumpG > _peakBumpG) _peakBumpG = bumpG;

            final tsUs = event.timestamp.microsecondsSinceEpoch;
            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: tsUs,
                sensorType: SensorKind.userAccelerometer.storageKey,
                v0: event.x,
                v1: event.y,
                v2: event.z,
                v3: reading.magnitude,
              ),
            );

            if (_settings.autoDetectBumps &&
                bumpG >= _settings.bumpThresholdG &&
                tsUs - _lastAutoBumpUs > _autoBumpCooldownUs) {
              _lastAutoBumpUs = tsUs;
              unawaited(_recordAutoBumpEvent(sessionId, tsUs, bumpG));
            }
          },
          onError: (Object err) =>
              _recordSensorError(SensorKind.userAccelerometer, err),
        ),
      );
    }

    if (_settings.isSensorEnabled(SensorKind.gyroscope)) {
      _activeSubscriptions.add(
        gyroscopeEventStream(samplingPeriod: samplingPeriod).listen(
          (event) {
            final reading = Vector3Reading(event.x, event.y, event.z);
            _gyro = reading;
            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: event.timestamp.microsecondsSinceEpoch,
                sensorType: SensorKind.gyroscope.storageKey,
                v0: event.x,
                v1: event.y,
                v2: event.z,
                v3: reading.magnitude,
              ),
            );
          },
          onError: (Object err) =>
              _recordSensorError(SensorKind.gyroscope, err),
        ),
      );
    }

    if (_settings.isSensorEnabled(SensorKind.magnetometer)) {
      _activeSubscriptions.add(
        magnetometerEventStream(samplingPeriod: samplingPeriod).listen(
          (event) {
            final reading = Vector3Reading(event.x, event.y, event.z);
            _mag = reading;
            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: event.timestamp.microsecondsSinceEpoch,
                sensorType: SensorKind.magnetometer.storageKey,
                v0: event.x,
                v1: event.y,
                v2: event.z,
                v3: reading.magnitude,
              ),
            );
          },
          onError: (Object err) =>
              _recordSensorError(SensorKind.magnetometer, err),
        ),
      );
    }

    if (_settings.isSensorEnabled(SensorKind.barometer)) {
      _activeSubscriptions.add(
        barometerEventStream(samplingPeriod: samplingPeriod).listen(
          (event) {
            _pressureHpa = event.pressure;
            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: event.timestamp.microsecondsSinceEpoch,
                sensorType: SensorKind.barometer.storageKey,
                v0: event.pressure,
              ),
            );
          },
          onError: (Object err) =>
              _recordSensorError(SensorKind.barometer, err),
        ),
      );
    }

    if (_settings.isSensorEnabled(SensorKind.gps)) {
      final accuracy = switch (_settings.gpsAccuracy) {
        GpsAccuracyPreset.bestForNavigation =>
          LocationAccuracy.bestForNavigation,
        GpsAccuracyPreset.high => LocationAccuracy.high,
        GpsAccuracyPreset.balanced => LocationAccuracy.medium,
      };

      final LocationSettings locationSettings = defaultTargetPlatform ==
              TargetPlatform.android
          ? AndroidSettings(
              accuracy: accuracy,
              distanceFilter: _settings.gpsAccuracy.distanceFilterMeters,
              intervalDuration: const Duration(milliseconds: 500),
              foregroundNotificationConfig: const ForegroundNotificationConfig(
                notificationTitle: 'MyRide is recording telemetry',
                notificationText:
                    'Capturing GPS & IMU sensor data for road mapping',
                enableWakeLock: true,
              ),
            )
          : LocationSettings(
              accuracy: accuracy,
              distanceFilter: _settings.gpsAccuracy.distanceFilterMeters,
            );

      _activeSubscriptions.add(
        Geolocator.getPositionStream(locationSettings: locationSettings).listen(
          (pos) {
            final speedMps = pos.speed < 0 ? 0.0 : pos.speed;
            _currentSpeedMps = speedMps;
            if (speedMps > _maxSpeedMps) _maxSpeedMps = speedMps;

            if (_lastRecordedPosition != null) {
              final delta = Geolocator.distanceBetween(
                _lastRecordedPosition!.latitude,
                _lastRecordedPosition!.longitude,
                pos.latitude,
                pos.longitude,
              );
              // Ignore GPS jitter jumps smaller than accuracy noise when stationary
              if (delta >= 0.5 && delta < 500) {
                _distanceMeters += delta;
              }
            }
            _lastRecordedPosition = pos;

            _latitude = pos.latitude;
            _longitude = pos.longitude;
            _altitudeMeters = pos.altitude;
            _headingDegrees = pos.heading;
            _gpsAccuracyMeters = pos.accuracy;

            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: pos.timestamp.microsecondsSinceEpoch,
                sensorType: SensorKind.gps.storageKey,
                v0: pos.latitude,
                v1: pos.longitude,
                v2: pos.altitude,
                v3: speedMps,
                accuracy: pos.accuracy,
                extra: {
                  'heading': pos.heading,
                  'heading_accuracy': pos.headingAccuracy,
                  'speed_accuracy': pos.speedAccuracy,
                  'altitude_accuracy': pos.altitudeAccuracy,
                },
              ),
            );
          },
          onError: (Object err) => _recordSensorError(SensorKind.gps, err),
        ),
      );
    }
  }

  void _recordSensorError(SensorKind kind, Object err) {
    _sensorErrors[kind.storageKey] = 'Unavailable on device';
    notifyListeners();
  }

  void _enqueueSample(SensorSample sample) {
    if (!_isRecording) return;
    _pendingSamples.add(sample);
    _sampleCount++;
    _perSensorCounts[sample.sensorType] =
        (_perSensorCounts[sample.sensorType] ?? 0) + 1;

    if (_pendingSamples.length >= _flushBatchSize) {
      unawaited(_flushPendingSamples());
    }
    _notifyThrottled();
  }

  void _notifyThrottled() {
    final now = DateTime.now();
    if (now.difference(_lastUiNotify) >= _uiThrottleInterval) {
      _lastUiNotify = now;
      notifyListeners();
    }
  }

  Future<void> _flushPendingSamples() async {
    if (_isFlushing || _pendingSamples.isEmpty) return;
    _isFlushing = true;
    try {
      final batch = List<SensorSample>.from(_pendingSamples);
      _pendingSamples.clear();
      await _database.insertSamplesBatch(batch);

      final sessionId = _activeSessionId;
      if (sessionId != null) {
        final elapsedSec = math.max(
          1.0,
          (DateTime.now().millisecondsSinceEpoch - _sessionStartedAtMs) /
              1000.0,
        );
        await _database.updateSessionMetrics(
          sessionId: sessionId,
          distanceMeters: _distanceMeters,
          maxSpeedMps: _maxSpeedMps,
          avgSpeedMps: _distanceMeters / elapsedSec,
          sampleCount: _sampleCount,
          eventCount: _eventCount,
        );
      }
    } finally {
      _isFlushing = false;
    }
  }

  Future<void> _recordAutoBumpEvent(
    String sessionId,
    int timestampUs,
    double bumpG,
  ) async {
    _eventCount++;
    await _database.insertEvent(
      RideEvent(
        sessionId: sessionId,
        timestampUs: timestampUs,
        eventType: RideEvent.typeBumpAuto,
        severity: bumpG,
        latitude: _latitude,
        longitude: _longitude,
        speedMps: _currentSpeedMps,
        payload: {
          'source': 'linear_accel_threshold',
          'threshold_g': _settings.bumpThresholdG,
        },
      ),
    );
    notifyListeners();
  }

  /// Records a manual pothole / road-hazard tag at the current GPS position
  /// and timestamp while recording.
  Future<void> flagManualPothole({String label = 'pothole'}) async {
    final sessionId = _activeSessionId;
    if (!_isRecording || sessionId == null) return;

    _eventCount++;
    final nowUs = DateTime.now().microsecondsSinceEpoch;
    await _database.insertEvent(
      RideEvent(
        sessionId: sessionId,
        timestampUs: nowUs,
        eventType: RideEvent.typePotholeManual,
        severity: _currentBumpG > 0 ? _currentBumpG : null,
        latitude: _latitude,
        longitude: _longitude,
        speedMps: _currentSpeedMps,
        payload: {
          'label': label,
          'source': 'rider_manual_tap',
        },
      ),
    );
    notifyListeners();
  }

  Future<RideSession?> stopRide() async {
    if (!_isRecording || _isBusy) return null;
    _isBusy = true;
    notifyListeners();

    final sessionId = _activeSessionId;
    try {
      _isRecording = false;
      _flushTimer?.cancel();
      _flushTimer = null;
      _clockTimer?.cancel();
      _clockTimer = null;

      for (final sub in _activeSubscriptions) {
        await sub.cancel();
      }
      _activeSubscriptions.clear();

      if (enablePlatformStreams) {
        try {
          await WakelockPlus.disable();
        } catch (_) {}
      }

      // Wait briefly if an async flush is in flight, then drain remaining samples.
      while (_isFlushing) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await _flushPendingSamples();

      RideSession? completed;
      if (sessionId != null) {
        final endedAtMs = DateTime.now().millisecondsSinceEpoch;
        final elapsedSec = math.max(1.0, (endedAtMs - _sessionStartedAtMs) / 1000.0);
        await _database.updateSessionMetrics(
          sessionId: sessionId,
          distanceMeters: _distanceMeters,
          maxSpeedMps: _maxSpeedMps,
          avgSpeedMps: _distanceMeters / elapsedSec,
          sampleCount: _sampleCount,
          eventCount: _eventCount,
          endedAtMs: endedAtMs,
          status: 'completed',
        );
        completed = await _database.getSessionById(sessionId);
      }

      _activeSessionId = null;
      await refreshHistoryAndStats();
      _setBanner(
        'Ride saved locally ($_sampleCount samples, $_eventCount road events).',
      );

      if (enablePlatformStreams) {
        unawaited(_tryStartPassiveSpeedometer());
      }
      return completed;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> deleteSession(String sessionId) async {
    await _database.deleteSession(sessionId);
    await refreshHistoryAndStats();
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _clockTimer?.cancel();
    for (final sub in _activeSubscriptions) {
      unawaited(sub.cancel());
    }
    unawaited(_previewGpsSubscription?.cancel());
    super.dispose();
  }
}
