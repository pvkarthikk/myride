import 'package:flutter/services.dart';

import '../models/hardware_inventory.dart';

/// Queries native Android `SensorManager` for all available hardware sensors
/// and device metadata via a lightweight MethodChannel.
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
}
