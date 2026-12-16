import 'package:flutter/services.dart';

import '../models/hardware_inventory.dart';

class BatteryStatus {
  const BatteryStatus({
    required this.percentage,
    required this.isCharging,
    required this.status,
    this.temperatureC,
    this.voltageMv,
  });

  final int percentage;
  final bool isCharging;
  final String status;
  final double? temperatureC;
  final int? voltageMv;

  factory BatteryStatus.fromPlatformMap(Map<dynamic, dynamic> raw) {
    return BatteryStatus(
      percentage: (raw['percentage'] as num?)?.toInt().clamp(0, 100) ?? 0,
      isCharging: raw['isCharging'] as bool? ?? false,
      status: raw['status'] as String? ?? 'unknown',
      temperatureC: (raw['temperatureC'] as num?)?.toDouble(),
      voltageMv: (raw['voltageMv'] as num?)?.toInt(),
    );
  }
}

class PickedExportDirectory {
  const PickedExportDirectory({
    required this.uri,
    required this.displayName,
  });

  final String uri;
  final String displayName;
}

/// Native Android bridge for:
/// - `SensorManager` hardware sensor inventory
/// - `BatteryManager` battery percentage & thermal telemetry
/// - Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE`) export directory picker & writer
/// - Android Home Screen App Widget live state sync & Start/Stop triggers
class HardwareSensorChannel {
  static const MethodChannel _channel =
      MethodChannel('com.pvkarthikk.myride/hardware_sensors');

  void setWidgetActionHandler(void Function(String action)? onAction) {
    if (onAction == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWidgetAction') {
        final action = call.arguments as String?;
        if (action != null && action.isNotEmpty) {
          onAction(action);
        }
      }
    });
  }

  Future<HardwareInventory> fetchInventory() async {
    try {
      final result = await _channel.invokeMethod<dynamic>('getHardwareInventory');
      if (result is Map) {
        return HardwareInventory.fromPlatformMap(result);
      }
    } on MissingPluginException {
      // Running in unit tests or non-Android host.
    } on PlatformException {
      // Fallback gracefully if platform sensor query fails.
    }
    return const HardwareInventory();
  }

  Future<BatteryStatus?> fetchBatteryStatus() async {
    try {
      final result = await _channel.invokeMethod<dynamic>('getBatteryStatus');
      if (result is Map && result['percentage'] != null) {
        return BatteryStatus.fromPlatformMap(result);
      }
    } on MissingPluginException {
      // Running in unit tests or non-Android host.
    } on PlatformException {
      // Fallback gracefully if battery info is unavailable.
    }
    return null;
  }

  /// Opens the Android folder picker (Storage Access Framework) and persists
  /// write permission so JSONL & GeoJSON exports save directly there.
  Future<PickedExportDirectory?> pickExportDirectory() async {
    try {
      final result = await _channel.invokeMethod<dynamic>('pickExportDirectory');
      if (result is Map && result['uri'] is String) {
        return PickedExportDirectory(
          uri: result['uri'] as String,
          displayName: (result['displayName'] as String?) ?? 'Selected Folder',
        );
      }
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    return null;
  }

  /// Copies a local exported file into a user-selected Android SAF tree URI.
  Future<String?> writeFileToExportDirectory({
    required String treeUri,
    required String fileName,
    required String mimeType,
    required String sourceFilePath,
  }) async {
    try {
      final result = await _channel.invokeMethod<dynamic>(
        'writeFileToExportDirectory',
        {
          'treeUri': treeUri,
          'fileName': fileName,
          'mimeType': mimeType,
          'sourceFilePath': sourceFilePath,
        },
      );
      if (result is String && result.isNotEmpty) {
        return result;
      }
    } on MissingPluginException {
      return null;
    } on PlatformException {
      rethrow;
    }
    return null;
  }

  /// Pushes live speedometer & recording state to the Android Home Screen widget.
  Future<void> updateHomeWidget({
    required String speedText,
    required String unitLabel,
    required String sourceLabel,
    required bool isRecording,
    required String elapsedText,
    required int eventCount,
    int? batteryPct,
  }) async {
    try {
      await _channel.invokeMethod<void>('updateHomeWidget', {
        'speedText': speedText,
        'unitLabel': unitLabel,
        'sourceLabel': sourceLabel,
        'isRecording': isRecording,
        'elapsedText': elapsedText,
        'eventCount': eventCount,
        'batteryPct': batteryPct ?? -1,
      });
    } on MissingPluginException {
      // Ignore in tests / non-Android hosts.
    } on PlatformException {
      // Ignore transient widget update errors.
    }
  }

  /// Checks if the app was launched from the Home Screen widget Start/Stop button.
  Future<String?> consumePendingWidgetAction() async {
    try {
      final action =
          await _channel.invokeMethod<dynamic>('consumePendingWidgetAction');
      return action is String && action.isNotEmpty ? action : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
