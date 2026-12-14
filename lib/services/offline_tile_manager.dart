import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/offline_map_region.dart';
import '../storage/telemetry_database.dart';
import 'osm_map_service.dart';

class TileCoord {
  const TileCoord(this.z, this.x, this.y);
  final int z;
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is TileCoord && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);
}

class TileDownloadProgress {
  const TileDownloadProgress({
    required this.regionName,
    required this.completed,
    required this.total,
    required this.downloadedBytes,
    required this.failedCount,
  });

  final String regionName;
  final int completed;
  final int total;
  final int downloadedBytes;
  final int failedCount;

  double get fraction => total <= 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);
}

class OfflineTileCacheStats {
  const OfflineTileCacheStats({
    required this.tileCount,
    required this.totalBytes,
  });

  final int tileCount;
  final int totalBytes;
}

/// Manages local disk storage, OpenStreetMap tile downloads, and offline-first
/// rendering for `flutter_map`.
class OfflineTileManager extends ChangeNotifier {
  OfflineTileManager({
    required this.database,
    this.cacheDirectoryOverride,
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  static const String userAgent =
      'MyRide/0.2.0 (Android Pothole Mapper; https://github.com/pvkarthikk/myride)';
  static const int maxTilesPerRegion = 2000;
  static const int estimatedBytesPerTile = 18 * 1024; // ~18 KB average OSM PNG

  final TelemetryDatabase database;
  final Directory? cacheDirectoryOverride;
  final http.Client _httpClient;
  final Uuid _uuid = const Uuid();

  Directory? _tilesRootDir;
  List<OfflineMapRegion> _regions = const [];
  OfflineTileCacheStats _cacheStats =
      const OfflineTileCacheStats(tileCount: 0, totalBytes: 0);
  TileDownloadProgress? _activeDownload;
  bool _cancelRequested = false;

  List<OfflineMapRegion> get regions => _regions;
  OfflineTileCacheStats get cacheStats => _cacheStats;
  TileDownloadProgress? get activeDownload => _activeDownload;
  bool get isDownloading => _activeDownload != null;

  Future<Directory> resolveTilesRootDir() async {
    if (_tilesRootDir != null) return _tilesRootDir!;
    final base = cacheDirectoryOverride ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'osm_tiles'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _tilesRootDir = dir;
    return dir;
  }

  File tileFileFor(Directory rootDir, int z, int x, int y) {
    return File(p.join(rootDir.path, '$z', '$x', '$y.png'));
  }

  /// Standard Slippy Map Web Mercator lat/lng -> tile X/Y conversion.
  static TileCoord latLngToTile(double lat, double lng, int zoom) {
    final clampedLat = lat.clamp(-85.05112878, 85.05112878);
    final n = 1 << zoom;
    final x = ((lng + 180.0) / 360.0 * n).floor().clamp(0, n - 1);
    final latRad = clampedLat * math.pi / 180.0;
    final y = ((1.0 -
                math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
            2.0 *
            n)
        .floor()
        .clamp(0, n - 1);
    return TileCoord(zoom, x, y);
  }

  /// Estimates the number of OSM tiles covering [minLat..maxLat, minLng..maxLng]
  /// across zoom levels [minZoom..maxZoom].
  static int estimateTileCount({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    required int minZoom,
    required int maxZoom,
  }) {
    var total = 0;
    for (var z = minZoom; z <= maxZoom; z++) {
      final nw = latLngToTile(maxLat, minLng, z);
      final se = latLngToTile(minLat, maxLng, z);
      final minX = math.min(nw.x, se.x);
      final maxX = math.max(nw.x, se.x);
      final minY = math.min(nw.y, se.y);
      final maxY = math.max(nw.y, se.y);
      total += (maxX - minX + 1) * (maxY - minY + 1);
    }
    return total;
  }

  static List<TileCoord> enumerateTiles({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    required int minZoom,
    required int maxZoom,
  }) {
    final tiles = <TileCoord>[];
    for (var z = minZoom; z <= maxZoom; z++) {
      final nw = latLngToTile(maxLat, minLng, z);
      final se = latLngToTile(minLat, maxLng, z);
      final minX = math.min(nw.x, se.x);
      final maxX = math.max(nw.x, se.x);
      final minY = math.min(nw.y, se.y);
      final maxY = math.max(nw.y, se.y);
      for (var x = minX; x <= maxX; x++) {
        for (var y = minY; y <= maxY; y++) {
          tiles.add(TileCoord(z, x, y));
        }
      }
    }
    return tiles;
  }

  Future<void> initialize() async {
    await resolveTilesRootDir();
    await refreshRegionsAndStats();
  }

  Future<void> refreshRegionsAndStats() async {
    _regions = await database.getOfflineMapRegions();
    _cacheStats = await _scanCacheStats();
    notifyListeners();
  }

  Future<OfflineTileCacheStats> _scanCacheStats() async {
    final root = await resolveTilesRootDir();
    if (!await root.exists()) {
      return const OfflineTileCacheStats(tileCount: 0, totalBytes: 0);
    }
    var count = 0;
    var bytes = 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File && entity.path.endsWith('.png')) {
        count++;
        try {
          bytes += await entity.length();
        } catch (_) {}
      }
    }
    return OfflineTileCacheStats(tileCount: count, totalBytes: bytes);
  }

  Future<Uint8List?> readCachedTile(int z, int x, int y) async {
    final root = _tilesRootDir ?? await resolveTilesRootDir();
    final file = tileFileFor(root, z, x, y);
    if (!file.existsSync()) return null;
    try {
      final bytes = file.readAsBytesSync();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedTile(int z, int x, int y, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    final root = await resolveTilesRootDir();
    final file = tileFileFor(root, z, x, y);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsBytes(bytes, flush: false);
  }

  void cancelDownload() {
    _cancelRequested = true;
    notifyListeners();
  }

  /// Downloads all OpenStreetMap tiles for the specified bounding box and zoom
  /// range into local storage and saves the region entry in SQLite.
  Future<OfflineMapRegion?> downloadRegion({
    required String name,
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    required int minZoom,
    required int maxZoom,
    String tileUrlTemplate = OsmMapService.standardTileUrlTemplate,
  }) async {
    if (_activeDownload != null) {
      throw StateError('A map download is already in progress.');
    }

    final tiles = enumerateTiles(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
      minZoom: minZoom,
      maxZoom: maxZoom,
    );

    if (tiles.isEmpty) {
      throw ArgumentError('Selected map area has zero tiles.');
    }
    if (tiles.length > maxTilesPerRegion) {
      throw ArgumentError(
        'Selected area requires ${tiles.length} tiles (max $maxTilesPerRegion). Zoom in slightly or lower max zoom.',
      );
    }

    final root = await resolveTilesRootDir();
    _cancelRequested = false;
    var completed = 0;
    var downloadedBytes = 0;
    var failed = 0;

    _activeDownload = TileDownloadProgress(
      regionName: name,
      completed: 0,
      total: tiles.length,
      downloadedBytes: 0,
      failedCount: 0,
    );
    notifyListeners();

    const concurrency = 4;
    var nextIndex = 0;

    Future<void> worker() async {
      while (!_cancelRequested) {
        final idx = nextIndex++;
        if (idx >= tiles.length) break;
        final coord = tiles[idx];
        final file = tileFileFor(root, coord.z, coord.x, coord.y);
        try {
          if (await file.exists()) {
            downloadedBytes += await file.length();
          } else {
            final url = tileUrlTemplate
                .replaceAll('{z}', '${coord.z}')
                .replaceAll('{x}', '${coord.x}')
                .replaceAll('{y}', '${coord.y}');
            final response = await _httpClient
                .get(
                  Uri.parse(url),
                  headers: const {'User-Agent': userAgent},
                )
                .timeout(const Duration(seconds: 12));
            if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
              await writeCachedTile(
                coord.z,
                coord.x,
                coord.y,
                response.bodyBytes,
              );
              downloadedBytes += response.bodyBytes.length;
            } else {
              failed++;
            }
          }
        } catch (_) {
          failed++;
        } finally {
          completed++;
          _activeDownload = TileDownloadProgress(
            regionName: name,
            completed: completed,
            total: tiles.length,
            downloadedBytes: downloadedBytes,
            failedCount: failed,
          );
          if (completed % 5 == 0 || completed == tiles.length) {
            notifyListeners();
          }
        }
      }
    }

    try {
      await Future.wait(List.generate(concurrency, (_) => worker()));
      if (_cancelRequested) {
        return null;
      }

      final region = OfflineMapRegion(
        id: _uuid.v4(),
        name: name.trim().isEmpty ? 'Offline Map Area' : name.trim(),
        minLat: minLat,
        maxLat: maxLat,
        minLng: minLng,
        maxLng: maxLng,
        minZoom: minZoom,
        maxZoom: maxZoom,
        tileCount: completed - failed,
        sizeBytes: downloadedBytes,
        downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await database.saveOfflineMapRegion(region);
      return region;
    } finally {
      _activeDownload = null;
      _cancelRequested = false;
      await refreshRegionsAndStats();
    }
  }

  Future<void> deleteRegion(OfflineMapRegion region) async {
    await database.deleteOfflineMapRegion(region.id);
    final remaining = await database.getOfflineMapRegions();

    // Keep tiles that are still covered by another saved offline region.
    final protectedTiles = <TileCoord>{};
    for (final other in remaining) {
      protectedTiles.addAll(
        enumerateTiles(
          minLat: other.minLat,
          maxLat: other.maxLat,
          minLng: other.minLng,
          maxLng: other.maxLng,
          minZoom: other.minZoom,
          maxZoom: other.maxZoom,
        ),
      );
    }

    final root = await resolveTilesRootDir();
    final candidateTiles = enumerateTiles(
      minLat: region.minLat,
      maxLat: region.maxLat,
      minLng: region.minLng,
      maxLng: region.maxLng,
      minZoom: region.minZoom,
      maxZoom: region.maxZoom,
    );
    for (final coord in candidateTiles) {
      if (protectedTiles.contains(coord)) continue;
      final file = tileFileFor(root, coord.z, coord.x, coord.y);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
    await refreshRegionsAndStats();
  }

  Future<void> clearAllCachedTiles() async {
    for (final region in _regions) {
      await database.deleteOfflineMapRegion(region.id);
    }
    final root = await resolveTilesRootDir();
    if (await root.exists()) {
      await root.delete(recursive: true);
      await root.create(recursive: true);
    }
    await refreshRegionsAndStats();
  }

  /// Builds a `flutter_map` TileProvider that reads local cached tiles first,
  /// never touches the network when [offlineMode] is true, and optionally
  /// caches online tiles to disk when [autoCacheOnlineTiles] is true.
  TileProvider buildTileProvider({
    required bool offlineMode,
    required bool autoCacheOnlineTiles,
  }) {
    return OfflineCapableTileProvider(
      manager: this,
      offlineMode: offlineMode,
      autoCacheOnlineTiles: autoCacheOnlineTiles,
      httpClient: _httpClient,
    );
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _httpClient.close();
    super.dispose();
  }
}

/// Custom `flutter_map` TileProvider supporting true offline-first OSM tiles.
class OfflineCapableTileProvider extends TileProvider {
  OfflineCapableTileProvider({
    required this.manager,
    required this.offlineMode,
    required this.autoCacheOnlineTiles,
    required this.httpClient,
  }) : super(headers: {'User-Agent': OfflineTileManager.userAgent});

  final OfflineTileManager manager;
  final bool offlineMode;
  final bool autoCacheOnlineTiles;
  final http.Client httpClient;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final url = getTileUrl(coordinates, options);
    return _OfflineOsmTileImageProvider(
      manager: manager,
      z: coordinates.z,
      x: coordinates.x,
      y: coordinates.y,
      url: url,
      offlineMode: offlineMode,
      autoCacheOnlineTiles: autoCacheOnlineTiles,
      httpClient: httpClient,
    );
  }
}

class _OfflineOsmTileImageProvider
    extends ImageProvider<_OfflineOsmTileImageProvider> {
  const _OfflineOsmTileImageProvider({
    required this.manager,
    required this.z,
    required this.x,
    required this.y,
    required this.url,
    required this.offlineMode,
    required this.autoCacheOnlineTiles,
    required this.httpClient,
  });

  // Valid 1x1 transparent PNG used cleanly for uncached tiles in Offline Mode
  // so flutter_map renders smoothly without network errors.
  static final Uint8List _transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  final OfflineTileManager manager;
  final int z;
  final int x;
  final int y;
  final String url;
  final bool offlineMode;
  final bool autoCacheOnlineTiles;
  final http.Client httpClient;

  @override
  Future<_OfflineOsmTileImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<_OfflineOsmTileImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _OfflineOsmTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(decode),
      scale: 1.0,
      debugLabel: 'OfflineOsmTile($z/$x/$y, offline=$offlineMode)',
    );
  }

  Future<ui.Codec> _loadAsync(ImageDecoderCallback decode) async {
    // 1. Always check local disk tile cache first.
    final cached = await manager.readCachedTile(z, x, y);
    if (cached != null) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(cached);
      return decode(buffer);
    }

    // 2. In Offline Mode, NEVER issue a network call.
    if (offlineMode) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(_transparentPng);
      return decode(buffer);
    }

    // 3. Online mode: fetch from OpenStreetMap and optionally save locally.
    try {
      final response = await httpClient
          .get(
            Uri.parse(url),
            headers: const {'User-Agent': OfflineTileManager.userAgent},
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final bytes = response.bodyBytes;
        if (autoCacheOnlineTiles) {
          unawaited(manager.writeCachedTile(z, x, y, bytes));
        }
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        return await decode(buffer);
      }
    } catch (_) {
      // Fall back cleanly if device lost signal while in online mode.
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(_transparentPng);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is _OfflineOsmTileImageProvider &&
      other.z == z &&
      other.x == x &&
      other.y == y &&
      other.offlineMode == offlineMode &&
      other.url == url;

  @override
  int get hashCode => Object.hash(z, x, y, offlineMode, url);
}
