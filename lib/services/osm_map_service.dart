import '../models/sensor_sample.dart';

class GeoBoundingBox {
  const GeoBoundingBox({
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
  });

  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;

  double get centerLat => (minLat + maxLat) / 2;
  double get centerLng => (minLng + maxLng) / 2;

  Map<String, dynamic> toJson() => {
        'min_lat': minLat,
        'max_lat': maxLat,
        'min_lng': minLng,
        'max_lng': maxLng,
      };
}

/// Phase 2 OpenStreetMap integration contract.
///
/// Phase 1 stores GPS coordinates, timestamps, and road-anomaly events in a
/// GeoJSON/OSM-compatible layout (`ride_sessions.osm_metadata_json` +
/// `sensor_samples` + `ride_events`). Phase 2 can plug `flutter_map` + OSM
/// tiles / Overpass road-matching straight into this service.
class OsmMapService {
  static const String standardTileUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  static const String attribution = '© OpenStreetMap contributors';

  /// Computes a geographic bounding box from a ride's GPS samples so Phase 2
  /// can center OSM map views and query Overpass road ways for map-matching.
  GeoBoundingBox? computeBoundingBox(List<SensorSample> gpsSamples) {
    double? minLat, maxLat, minLng, maxLng;
    for (final sample in gpsSamples) {
      final lat = sample.v0;
      final lng = sample.v1;
      if (lat == null || lng == null) continue;
      minLat = minLat == null || lat < minLat ? lat : minLat;
      maxLat = maxLat == null || lat > maxLat ? lat : maxLat;
      minLng = minLng == null || lng < minLng ? lng : minLng;
      maxLng = maxLng == null || lng > maxLng ? lng : maxLng;
    }
    if (minLat == null || maxLat == null || minLng == null || maxLng == null) {
      return null;
    }
    return GeoBoundingBox(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
    );
  }
}
