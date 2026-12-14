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

/// Queries native Android `SensorManager` and `BatteryManager` via a
/// lightweight MethodChannel.
class HardwareSensorChannel {
  static const MethodChannel _channel =
      MethodChannel('com.pvkarthikk.myride/hardware_sensors');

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
}
