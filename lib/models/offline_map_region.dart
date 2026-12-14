class OfflineMapRegion {
  const OfflineMapRegion({
    required this.id,
    required this.name,
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
    required this.minZoom,
    required this.maxZoom,
    required this.tileCount,
    required this.sizeBytes,
    required this.downloadedAtMs,
  });

  final String id;
  final String name;
  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;
  final int minZoom;
  final int maxZoom;
  final int tileCount;
  final int sizeBytes;
  final int downloadedAtMs;

  double get centerLat => (minLat + maxLat) / 2.0;
  double get centerLng => (minLng + maxLng) / 2.0;
  DateTime get downloadedAt =>
      DateTime.fromMillisecondsSinceEpoch(downloadedAtMs);

  Map<String, Object?> toDbMap() => {
        'id': id,
        'name': name,
        'min_lat': minLat,
        'max_lat': maxLat,
        'min_lng': minLng,
        'max_lng': maxLng,
        'min_zoom': minZoom,
        'max_zoom': maxZoom,
        'tile_count': tileCount,
        'size_bytes': sizeBytes,
        'downloaded_at_ms': downloadedAtMs,
      };

  factory OfflineMapRegion.fromDbMap(Map<String, Object?> map) {
    return OfflineMapRegion(
      id: map['id'] as String,
      name: map['name'] as String,
      minLat: (map['min_lat'] as num).toDouble(),
      maxLat: (map['max_lat'] as num).toDouble(),
      minLng: (map['min_lng'] as num).toDouble(),
      maxLng: (map['max_lng'] as num).toDouble(),
      minZoom: (map['min_zoom'] as num).toInt(),
      maxZoom: (map['max_zoom'] as num).toInt(),
      tileCount: (map['tile_count'] as num).toInt(),
      sizeBytes: (map['size_bytes'] as num).toInt(),
      downloadedAtMs: (map['downloaded_at_ms'] as num).toInt(),
    );
  }
}
