import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/ride_settings.dart';

class SettingsRepository {
  static const String _storageKey = 'myride_settings_v1';

  Future<RideSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      return RideSettings.defaults();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return RideSettings.fromJson(decoded);
      }
    } catch (_) {
      // Fallback safely to defaults with all sensors enabled.
    }
    return RideSettings.defaults();
  }

  Future<void> save(RideSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, settings.toJsonString());
  }
}
