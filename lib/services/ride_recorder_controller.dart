import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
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
import 'offline_tile_manager.dart';
import 'osm_map_service.dart';
import 'speed_estimator.dart';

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
    this.speedEstimate = const SpeedEstimate(),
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
    this.battery,
    this.batteryStartPct,
    this.peakBumpG = 0,
    this.currentBumpG = 0,
    this.sampleCount = 0,
    this.eventCount = 0,
    this.perSensorCounts = const {},
    this.sensorErrors = const {},
    this.liveTrackPoints = const [],
    this.liveEvents = const [],
  });

  final bool isRecording;
  final String? activeSessionId;
  final Duration elapsed;
  final double currentSpeedMps;
  final double maxSpeedMps;
  final double avgSpeedMps;
  final double distanceMeters;
  final SpeedEstimate speedEstimate;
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
  final BatteryStatus? battery;
  final int? batteryStartPct;
  final double peakBumpG;
  final double currentBumpG;
  final int sampleCount;
  final int eventCount;
  final Map<String, int> perSensorCounts;
  final Map<String, String> sensorErrors;
  final List<LatLng> liveTrackPoints;
  final List<RideEvent> liveEvents;

  bool get hasGpsFix => latitude != null && longitude != null;
}

class RideRecorderController extends ChangeNotifier {
  RideRecorderController({
    TelemetryDatabase? database,
    SettingsRepository? settingsRepository,
    HardwareSensorChannel? hardwareChannel,
    OfflineTileManager? tileManager,
    this.enablePlatformStreams = true,
  })  : _database = database ?? TelemetryDatabase(),
        _settingsRepository = settingsRepository ?? SettingsRepository(),
        _hardwareChannel = hardwareChannel ?? HardwareSensorChannel(),
        _ownsTileManager = tileManager == null {
    _tileManager = tileManager ?? OfflineTileManager(database: _database);
    _exporter = TelemetryExporter(_database);
  }

  static const double _gravityMps2 = 9.80665;
  static const int _flushBatchSize = 150;
  static const Duration _flushInterval = Duration(milliseconds: 400);
  static const Duration _uiThrottleInterval = Duration(milliseconds: 100);
  static const Duration _batteryPollInterval = Duration(seconds: 15);
  static const int _speedSampleIntervalUs = 500000; // Log speed_est at 2 Hz
  static const int _autoBumpCooldownUs = 750000; // 750ms debounce

  final TelemetryDatabase _database;
  final SettingsRepository _settingsRepository;
  final HardwareSensorChannel _hardwareChannel;
  final bool _ownsTileManager;
  final bool enablePlatformStreams;
  late final OfflineTileManager _tileManager;
  late final TelemetryExporter _exporter;
  final SpeedEstimator _speedEstimator = SpeedEstimator();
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
  SpeedEstimate _speedEstimate = const SpeedEstimate();
  int _lastSpeedLogUs = 0;
  int? _lastImuDistanceTsUs;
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
  BatteryStatus? _battery;
  int? _batteryStartPct;
  double? _batteryMaxTempC;
  double _currentBumpG = 0;
  double _peakBumpG = 0;
  int _sampleCount = 0;
  int _eventCount = 0;
  int _lastAutoBumpUs = 0;
  final Map<String, int> _perSensorCounts = {};
  final Map<String, String> _sensorErrors = {};
  final List<LatLng> _liveTrackPoints = [];
  final List<RideEvent> _liveEvents = [];

  // Buffers & subscriptions
  final List<SensorSample> _pendingSamples = [];
  bool _isFlushing = false;
  final List<StreamSubscription<dynamic>> _activeSubscriptions = [];
  StreamSubscription<Position>? _previewGpsSubscription;
  final List<StreamSubscription<dynamic>> _previewImuSubscriptions = [];
  Timer? _flushTimer;
  Timer? _clockTimer;
  Timer? _batteryTimer;
  DateTime _lastUiNotify = DateTime.fromMillisecondsSinceEpoch(0);

  TelemetryDatabase get database => _database;
  TelemetryExporter get exporter => _exporter;
  OfflineTileManager get tileManager => _tileManager;
  SpeedEstimator get speedEstimator => _speedEstimator;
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
      speedEstimate: _speedEstimate,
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
      battery: _battery,
      batteryStartPct: _batteryStartPct,
      peakBumpG: _peakBumpG,
      currentBumpG: _currentBumpG,
      sampleCount: _sampleCount,
      eventCount: _eventCount,
      perSensorCounts: Map.unmodifiable(_perSensorCounts),
      sensorErrors: Map.unmodifiable(_sensorErrors),
      liveTrackPoints: List.unmodifiable(_liveTrackPoints),
      liveEvents: List.unmodifiable(_liveEvents),
    );
  }

  DateTime _lastWidgetSync = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> initialize() async {
    if (_initialized) return;
    _settings = await _settingsRepository.load();
    _speedEstimator.mode = _settings.speedSourceMode;
    _speedEstimate = _speedEstimator.currentEstimate;
    if (enablePlatformStreams) {
      _hardwareChannel.setWidgetActionHandler(_handleWidgetAction);
      _hardwareInventory = await _hardwareChannel.fetchInventory();
      await _pollBattery(recordSample: false);
      await _tileManager.initialize();
    } else {
      await _tileManager.refreshRegionsAndStats();
    }
    await refreshHistoryAndStats();
    _initialized = true;
    notifyListeners();

    if (enablePlatformStreams) {
      _batteryTimer = Timer.periodic(_batteryPollInterval, (_) {
        unawaited(_pollBattery(recordSample: _isRecording));
      });
      unawaited(_tryStartPassiveSpeedometer());
      unawaited(_syncHomeWidget(force: true));

      final pending = await _hardwareChannel.consumePendingWidgetAction();
      if (pending != null) {
        _handleWidgetAction(pending);
      }
    }
  }

  void _handleWidgetAction(String action) {
    if (action == 'toggle_ride') {
      if (_isRecording) {
        unawaited(stopRide());
      } else {
        unawaited(startRide());
      }
    } else if (action == 'flag_pothole' && _isRecording) {
      unawaited(flagManualPothole());
    }
  }

  Future<void> _syncHomeWidget({bool force = false}) async {
    if (!enablePlatformStreams) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastWidgetSync).inMilliseconds < 900) {
      return;
    }
    _lastWidgetSync = now;
    final speedVal = _settings.speedUnit.convertFromMps(_currentSpeedMps);
    final hours = _elapsed.inHours;
    final mins = _elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = _elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    final elapsedText = hours > 0 ? '$hours:$mins:$secs' : '$mins:$secs';

    await _hardwareChannel.updateHomeWidget(
      speedText: speedVal.toStringAsFixed(0),
      unitLabel: _settings.speedUnit.label,
      sourceLabel: _speedEstimate.activeSourceLabel,
      isRecording: _isRecording,
      elapsedText: _isRecording ? elapsedText : 'READY',
      eventCount: _eventCount,
      batteryPct: _battery?.percentage,
    );
  }

  Future<void> _pollBattery({required bool recordSample}) async {
    final status = await _hardwareChannel.fetchBatteryStatus();
    if (status == null) return;
    _battery = status;
    if (_isRecording && status.temperatureC != null) {
      if (_batteryMaxTempC == null || status.temperatureC! > _batteryMaxTempC!) {
        _batteryMaxTempC = status.temperatureC;
      }
    }
    if (recordSample &&
        _isRecording &&
        _activeSessionId != null &&
        _settings.isSensorEnabled(SensorKind.battery)) {
      _enqueueSample(
        SensorSample(
          sessionId: _activeSessionId!,
          timestampUs: DateTime.now().microsecondsSinceEpoch,
          sensorType: SensorKind.battery.storageKey,
          v0: status.percentage.toDouble(),
          v1: status.temperatureC,
          v2: status.voltageMv?.toDouble(),
          v3: status.isCharging ? 1.0 : 0.0,
          extra: {'status': status.status},
        ),
      );
    } else {
      notifyListeners();
    }
  }

  /// Exposed for unit/widget testing and simulated battery telemetry injection.
  @visibleForTesting
  void recordBatterySnapshotForTest(BatteryStatus status) {
    _battery = status;
    if (_isRecording &&
        _activeSessionId != null &&
        _settings.isSensorEnabled(SensorKind.battery)) {
      _batteryStartPct ??= status.percentage;
      if (status.temperatureC != null &&
          (_batteryMaxTempC == null ||
              status.temperatureC! > _batteryMaxTempC!)) {
        _batteryMaxTempC = status.temperatureC;
      }
      _enqueueSample(
        SensorSample(
          sessionId: _activeSessionId!,
          timestampUs: DateTime.now().microsecondsSinceEpoch,
          sensorType: SensorKind.battery.storageKey,
          v0: status.percentage.toDouble(),
          v1: status.temperatureC,
          v2: status.voltageMv?.toDouble(),
          v3: status.isCharging ? 1.0 : 0.0,
          extra: {'status': status.status},
        ),
      );
    } else {
      notifyListeners();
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
    final modeChanged = updated.speedSourceMode != _settings.speedSourceMode;
    _settings = updated;
    _speedEstimator.mode = updated.speedSourceMode;
    _speedEstimate = _speedEstimator.currentEstimate;
    _currentSpeedMps = _speedEstimate.activeSpeedMps;
    await _settingsRepository.save(updated);
    notifyListeners();
    if (modeChanged && !_isRecording && enablePlatformStreams) {
      unawaited(_tryStartPassiveSpeedometer());
    }
  }

  Future<void> setSpeedSourceMode(SpeedSourceMode mode) async {
    await updateSettings(_settings.copyWith(speedSourceMode: mode));
  }

  Future<void> cycleSpeedSourceMode() async {
    await setSpeedSourceMode(_settings.speedSourceMode.next);
  }

  void zeroImuSpeed() {
    _speedEstimator.zeroImuSpeed();
    _speedEstimate = _speedEstimator.currentEstimate;
    _currentSpeedMps = _speedEstimate.activeSpeedMps;
    notifyListeners();
  }

  Future<PickedExportDirectory?> pickExportDirectory() async {
    final picked = await _hardwareChannel.pickExportDirectory();
    if (picked == null) return null;
    await updateSettings(
      _settings.copyWith(
        exportDirectoryUri: picked.uri,
        exportDirectoryLabel: picked.displayName,
      ),
    );
    return picked;
  }

  Future<void> clearExportDirectory() async {
    await updateSettings(_settings.copyWith(clearExportDirectory: true));
  }

  /// Writes an exported local file into the user's chosen Android export
  /// directory (SAF URI) if configured, returning the saved document URI or
  /// null if using default local storage.
  Future<String?> saveFileToSelectedExportDirectory({
    required String sourceFilePath,
    required String fileName,
    required String mimeType,
  }) async {
    final treeUri = _settings.exportDirectoryUri;
    if (treeUri == null || treeUri.isEmpty) return null;
    return _hardwareChannel.writeFileToExportDirectory(
      treeUri: treeUri,
      fileName: fileName,
      mimeType: mimeType,
      sourceFilePath: sourceFilePath,
    );
  }

  Future<void> toggleOfflineMapMode(bool enabled) async {
    await updateSettings(_settings.copyWith(offlineMapMode: enabled));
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

  Future<void> _stopPassivePreviewStreams() async {
    await _previewGpsSubscription?.cancel();
    _previewGpsSubscription = null;
    for (final sub in _previewImuSubscriptions) {
      await sub.cancel();
    }
    _previewImuSubscriptions.clear();
  }

  bool _gpsAvailableForSession = true;

  Future<void> _tryStartPassiveSpeedometer() async {
    if (_isRecording) return;
    await _stopPassivePreviewStreams();

    // Lightweight 25 Hz IMU preview when using IMU or Fused speed mode.
    // Always subscribes to raw accelerometer (present on 100% of Android
    // devices) plus user_accelerometer & gyroscope so speedometer works
    // immediately without GPS!
    final needsImu = _settings.speedSourceMode == SpeedSourceMode.imu ||
        _settings.speedSourceMode == SpeedSourceMode.fused;
    if (needsImu) {
      const previewPeriod = Duration(milliseconds: 40);
      if (_settings.isSensorEnabled(SensorKind.accelerometer)) {
        _previewImuSubscriptions.add(
          accelerometerEventStream(samplingPeriod: previewPeriod).listen(
            (event) {
              if (_isRecording) return;
              _accel = Vector3Reading(event.x, event.y, event.z);
              _speedEstimate = _speedEstimator.onAccelerometerSample(
                x: event.x,
                y: event.y,
                z: event.z,
                timestampUs: event.timestamp.microsecondsSinceEpoch,
              );
              _currentSpeedMps = _speedEstimate.activeSpeedMps;
              _notifyThrottled();
            },
            onError: (_) {},
          ),
        );
      }
      if (_settings.isSensorEnabled(SensorKind.userAccelerometer)) {
        _previewImuSubscriptions.add(
          userAccelerometerEventStream(samplingPeriod: previewPeriod).listen(
            (event) {
              if (_isRecording) return;
              _userAccel = Vector3Reading(event.x, event.y, event.z);
              _speedEstimate = _speedEstimator.onLinearAccelerationSample(
                x: event.x,
                y: event.y,
                z: event.z,
                timestampUs: event.timestamp.microsecondsSinceEpoch,
              );
              _currentSpeedMps = _speedEstimate.activeSpeedMps;
              _notifyThrottled();
            },
            onError: (_) {},
          ),
        );
      }
      if (_settings.isSensorEnabled(SensorKind.gyroscope)) {
        _previewImuSubscriptions.add(
          gyroscopeEventStream(samplingPeriod: previewPeriod).listen(
            (event) {
              if (_isRecording) return;
              _gyro = Vector3Reading(event.x, event.y, event.z);
              _speedEstimator.onGyroscopeSample(
                x: event.x,
                y: event.y,
                z: event.z,
              );
            },
            onError: (_) {},
          ),
        );
      }
    }

    if (!_settings.isSensorEnabled(SensorKind.gps)) return;
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }
      _previewGpsSubscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
        ),
      ).listen(
        (pos) {
          if (_isRecording) return;
          _latitude = pos.latitude;
          _longitude = pos.longitude;
          _altitudeMeters = pos.altitude;
          _headingDegrees = pos.heading;
          _gpsAccuracyMeters = pos.accuracy;
          _speedEstimate = _speedEstimator.onGpsSample(
            latitude: pos.latitude,
            longitude: pos.longitude,
            altitudeMeters: pos.altitude,
            speedMps: pos.speed < 0 ? 0.0 : pos.speed,
            accuracyMeters: pos.accuracy,
            timestampUs: pos.timestamp.microsecondsSinceEpoch,
          );
          _currentSpeedMps = _speedEstimate.activeSpeedMps;
          _notifyThrottled();
        },
        onError: (_) {},
      );
    } catch (_) {
      // Passive speedometer preview is best-effort.
    }
  }

  Future<bool> _ensurePermissionsForStart() async {
    _gpsAvailableForSession = false;
    if (!enablePlatformStreams) return true;

    final hasNonGpsSensors = _settings.enabledSensors.any(
      (s) => s != SensorKind.gps,
    );

    if (_settings.isSensorEnabled(SensorKind.gps)) {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (hasNonGpsSensors) {
          _setBanner(
            'GPS is turned off — recording with IMU accelerometer speed.',
          );
          return true;
        }
        _setBanner(
          'Location services (GPS) are turned off. Enable GPS or enable IMU sensors in Settings.',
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
        if (hasNonGpsSensors) {
          _setBanner(
            'GPS permission denied — recording with IMU accelerometer speed.',
          );
          return true;
        }
        _setBanner(
          'Location permission is required when only GPS is enabled.',
          isError: true,
        );
        return false;
      }

      _gpsAvailableForSession = true;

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

      await _stopPassivePreviewStreams();

      if (enablePlatformStreams) {
        await _pollBattery(recordSample: false);
      }

      final sessionId = _uuid.v4();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _batteryStartPct = _battery?.percentage;
      _batteryMaxTempC = _battery?.temperatureC;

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
        osmMetadata: {
          'phase': 2,
          'offline_mode': _settings.offlineMapMode,
          'matched': false,
        },
        extra: {
          'auto_detect_bumps': _settings.autoDetectBumps,
          'bump_threshold_g': _settings.bumpThresholdG,
          'gps_accuracy_preset': _settings.gpsAccuracy.name,
          'speed_source_mode': _settings.speedSourceMode.name,
          'battery_start_pct': ?_batteryStartPct,
        },
      );

      await _database.createSession(session);

      _speedEstimator
        ..reset()
        ..mode = _settings.speedSourceMode;
      _speedEstimate = _speedEstimator.currentEstimate;
      _lastSpeedLogUs = 0;
      _lastImuDistanceTsUs = null;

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
      _liveTrackPoints.clear();
      _liveEvents.clear();
      _isRecording = true;

      // Immediately log initial battery reading if enabled.
      if (_battery != null && _settings.isSensorEnabled(SensorKind.battery)) {
        _enqueueSample(
          SensorSample(
            sessionId: sessionId,
            timestampUs: DateTime.now().microsecondsSinceEpoch,
            sensorType: SensorKind.battery.storageKey,
            v0: _battery!.percentage.toDouble(),
            v1: _battery!.temperatureC,
            v2: _battery!.voltageMv?.toDouble(),
            v3: _battery!.isCharging ? 1.0 : 0.0,
            extra: {'status': _battery!.status},
          ),
        );
      }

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
        unawaited(_syncHomeWidget());
      });

      _isBusy = false;
      notifyListeners();
      unawaited(_syncHomeWidget(force: true));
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
            final tsUs = event.timestamp.microsecondsSinceEpoch;
            final est = _speedEstimator.onAccelerometerSample(
              x: event.x,
              y: event.y,
              z: event.z,
              timestampUs: tsUs,
            );
            _applySpeedEstimate(
              est,
              sessionId: sessionId,
              timestampUs: tsUs,
              fromImu: true,
            );
            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: tsUs,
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
            final est = _speedEstimator.onLinearAccelerationSample(
              x: event.x,
              y: event.y,
              z: event.z,
              timestampUs: tsUs,
            );
            _applySpeedEstimate(
              est,
              sessionId: sessionId,
              timestampUs: tsUs,
              fromImu: true,
            );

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
            _speedEstimator.onGyroscopeSample(
              x: event.x,
              y: event.y,
              z: event.z,
            );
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
            _speedEstimator.onBarometerSample(pressureHpa: event.pressure);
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

    if (_settings.isSensorEnabled(SensorKind.gps) && _gpsAvailableForSession) {
      final accuracy = switch (_settings.gpsAccuracy) {
        GpsAccuracyPreset.bestForNavigation =>
          LocationAccuracy.bestForNavigation,
        GpsAccuracyPreset.high => LocationAccuracy.high,
        GpsAccuracyPreset.balanced => LocationAccuracy.medium,
      };

      final LocationSettings locationSettings =
          defaultTargetPlatform == TargetPlatform.android
              ? AndroidSettings(
                  accuracy: accuracy,
                  distanceFilter: _settings.gpsAccuracy.distanceFilterMeters,
                  intervalDuration: const Duration(milliseconds: 500),
                  foregroundNotificationConfig:
                      const ForegroundNotificationConfig(
                    notificationTitle: 'MyRide is recording telemetry',
                    notificationText:
                        'Capturing GPS, IMU & battery telemetry for road mapping',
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
            final rawSpeedMps = pos.speed < 0 ? 0.0 : pos.speed;
            final tsUs = pos.timestamp.microsecondsSinceEpoch;

            if (_lastRecordedPosition != null) {
              final delta = Geolocator.distanceBetween(
                _lastRecordedPosition!.latitude,
                _lastRecordedPosition!.longitude,
                pos.latitude,
                pos.longitude,
              );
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
            _liveTrackPoints.add(LatLng(pos.latitude, pos.longitude));

            final est = _speedEstimator.onGpsSample(
              latitude: pos.latitude,
              longitude: pos.longitude,
              altitudeMeters: pos.altitude,
              speedMps: rawSpeedMps,
              accuracyMeters: pos.accuracy,
              timestampUs: tsUs,
            );
            _applySpeedEstimate(
              est,
              sessionId: sessionId,
              timestampUs: tsUs,
              fromImu: false,
            );

            _enqueueSample(
              SensorSample(
                sessionId: sessionId,
                timestampUs: tsUs,
                sensorType: SensorKind.gps.storageKey,
                v0: pos.latitude,
                v1: pos.longitude,
                v2: pos.altitude,
                v3: rawSpeedMps,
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

  void _applySpeedEstimate(
    SpeedEstimate est, {
    required String sessionId,
    required int timestampUs,
    required bool fromImu,
  }) {
    _speedEstimate = est;
    _currentSpeedMps = est.activeSpeedMps;
    if (_currentSpeedMps > _maxSpeedMps) {
      _maxSpeedMps = _currentSpeedMps;
    }

    // In pure IMU mode, when GPS is off, or while bridging a GPS dropout,
    // integrate distance from IMU velocity so trip distance keeps working.
    if (fromImu &&
        (_settings.speedSourceMode == SpeedSourceMode.imu ||
            !_gpsAvailableForSession ||
            est.isBridgingGpsDropout)) {
      final prev = _lastImuDistanceTsUs;
      _lastImuDistanceTsUs = timestampUs;
      if (prev != null && timestampUs > prev) {
        final dt = (timestampUs - prev) / 1000000.0;
        if (dt > 0 && dt <= 1.0 && !est.isStationary) {
          _distanceMeters += est.activeSpeedMps * dt;
        }
      }
    }

    // Log fused/IMU/GPS speed comparison sample at ~2 Hz into polymorphic sensor_samples.
    if (_isRecording &&
        timestampUs - _lastSpeedLogUs >= _speedSampleIntervalUs) {
      _lastSpeedLogUs = timestampUs;
      _enqueueSample(
        SensorSample(
          sessionId: sessionId,
          timestampUs: timestampUs,
          sensorType: 'speed_est',
          v0: est.activeSpeedMps,
          v1: est.fusedSpeedMps,
          v2: est.imuSpeedMps,
          v3: est.gpsDopplerSpeedMps > 0
              ? est.gpsDopplerSpeedMps
              : est.gpsDeltaSpeedMps,
          accuracy: est.confidence,
          extra: {
            'mode': est.mode.name,
            'source': est.activeSourceLabel,
            'gps_delta_mps': est.gpsDeltaSpeedMps,
            'stationary': est.isStationary,
          },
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
      unawaited(_syncHomeWidget());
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
    final event = RideEvent(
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
    );
    _eventCount++;
    _liveEvents.add(event);
    await _database.insertEvent(event);
    notifyListeners();
  }

  /// Records a manual pothole / road-hazard tag at the current GPS position
  /// and timestamp while recording.
  Future<void> flagManualPothole({String label = 'pothole'}) async {
    final sessionId = _activeSessionId;
    if (!_isRecording || sessionId == null) return;

    final nowUs = DateTime.now().microsecondsSinceEpoch;
    final event = RideEvent(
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
    );
    _eventCount++;
    _liveEvents.add(event);
    await _database.insertEvent(event);
    notifyListeners();
  }

  Future<RideSession?> stopRide() async {
    if (!_isRecording || _isBusy) return null;
    _isBusy = true;
    notifyListeners();

    final sessionId = _activeSessionId;
    try {
      if (enablePlatformStreams) {
        await _pollBattery(recordSample: true);
      }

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

      while (_isFlushing) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await _flushPendingSamples();

      RideSession? completed;
      if (sessionId != null) {
        final endedAtMs = DateTime.now().millisecondsSinceEpoch;
        final elapsedSec =
            math.max(1.0, (endedAtMs - _sessionStartedAtMs) / 1000.0);

        final gpsSamples = await _database.getSamplesForSession(
          sessionId,
          sensorType: SensorKind.gps.storageKey,
        );
        final bbox = OsmMapService().computeBoundingBox(gpsSamples);
        final endBatteryPct = _battery?.percentage;
        final drainPct = (_batteryStartPct != null && endBatteryPct != null)
            ? (_batteryStartPct! - endBatteryPct)
            : null;

        await _database.updateSessionMetrics(
          sessionId: sessionId,
          distanceMeters: _distanceMeters,
          maxSpeedMps: _maxSpeedMps,
          avgSpeedMps: _distanceMeters / elapsedSec,
          sampleCount: _sampleCount,
          eventCount: _eventCount,
          endedAtMs: endedAtMs,
          status: 'completed',
          osmMetadata: {
            'phase': 2,
            'offline_mode': _settings.offlineMapMode,
            'matched': false,
            if (bbox != null) 'bbox': bbox.toJson(),
          },
          extra: {
            'auto_detect_bumps': _settings.autoDetectBumps,
            'bump_threshold_g': _settings.bumpThresholdG,
            'gps_accuracy_preset': _settings.gpsAccuracy.name,
            'speed_source_mode': _settings.speedSourceMode.name,
            'battery_start_pct': ?_batteryStartPct,
            'battery_end_pct': ?endBatteryPct,
            'battery_drain_pct': ?drainPct,
            'battery_max_temp_c': ?_batteryMaxTempC,
          },
        );
        completed = await _database.getSessionById(sessionId);
      }

      _activeSessionId = null;
      await refreshHistoryAndStats();
      _setBanner(
        'Ride saved locally ($_sampleCount samples, $_eventCount road events).',
      );

      if (enablePlatformStreams) {
        unawaited(_syncHomeWidget(force: true));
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
    if (enablePlatformStreams) {
      _hardwareChannel.setWidgetActionHandler(null);
    }
    _flushTimer?.cancel();
    _clockTimer?.cancel();
    _batteryTimer?.cancel();
    for (final sub in _activeSubscriptions) {
      unawaited(sub.cancel());
    }
    unawaited(_previewGpsSubscription?.cancel());
    for (final sub in _previewImuSubscriptions) {
      unawaited(sub.cancel());
    }
    if (_ownsTileManager) {
      _tileManager.dispose();
    }
    super.dispose();
  }
}
