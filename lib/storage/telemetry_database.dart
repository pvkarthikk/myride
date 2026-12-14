import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/offline_map_region.dart';
import '../models/ride_event.dart';
import '../models/ride_session.dart';
import '../models/sensor_sample.dart';

class StorageStats {
  const StorageStats({
    required this.schemaVersion,
    required this.databasePath,
    required this.databaseBytes,
    required this.sessionCount,
    required this.totalSamples,
    required this.totalEvents,
  });

  final int schemaVersion;
  final String databasePath;
  final int databaseBytes;
  final int sessionCount;
  final int totalSamples;
  final int totalEvents;
}

/// Scalable SQLite telemetry database for ride sessions, high-frequency IMU/GPS
/// sensor samples, road-anomaly events, and offline OpenStreetMap regions.
///
/// Scalability principles:
/// 1. Polymorphic `sensor_samples` table keyed by `sensor_type TEXT` with 4 fast
///    indexed REAL columns (`v0..v3`), `accuracy`, and overflow `extra_json`.
///    Adding new sensor types (e.g. `battery`) requires ZERO schema migrations.
/// 2. `ride_sessions` carries `device_info_json`, `osm_metadata_json` (for
///    Phase 2 OpenStreetMap matching & bounds), and `extra_json`.
/// 3. `ride_events` decouples manual/auto pothole detections and future OSM
///    road annotations from raw high-frequency streams.
/// 4. `offline_map_regions` (v2) tracks downloaded OpenStreetMap offline tiles.
/// 5. WAL mode + transactional batch writes sustain 50–100+ Hz multi-sensor
///    capture with minimal UI jank and crash safety.
class TelemetryDatabase {
  TelemetryDatabase({
    this.databaseFactoryOverride,
    this.databasePathOverride,
  });

  static const int schemaVersion = 2;
  static const String databaseFileName = 'myride_telemetry.db';

  final DatabaseFactory? databaseFactoryOverride;
  final String? databasePathOverride;

  Database? _db;
  String? _resolvedPath;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _open();
    return _db!;
  }

  String? get resolvedPath => _resolvedPath;

  Future<Database> _open() async {
    final factory = databaseFactoryOverride ?? databaseFactory;
    final dbPath = databasePathOverride ??
        p.join(await factory.getDatabasesPath(), databaseFileName);
    _resolvedPath = dbPath;

    return factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
          if (dbPath != inMemoryDatabasePath) {
            await db.rawQuery('PRAGMA journal_mode = WAL;');
            await db.execute('PRAGMA synchronous = NORMAL;');
          }
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE schema_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE ride_sessions (
        id TEXT PRIMARY KEY,
        started_at_ms INTEGER NOT NULL,
        ended_at_ms INTEGER,
        status TEXT NOT NULL DEFAULT 'recording',
        vehicle_type TEXT NOT NULL DEFAULT 'motorcycle',
        mount_position TEXT NOT NULL DEFAULT 'handlebar',
        notes TEXT NOT NULL DEFAULT '',
        enabled_sensors_json TEXT NOT NULL DEFAULT '[]',
        sampling_hz INTEGER NOT NULL DEFAULT 50,
        distance_m REAL NOT NULL DEFAULT 0,
        max_speed_mps REAL NOT NULL DEFAULT 0,
        avg_speed_mps REAL NOT NULL DEFAULT 0,
        sample_count INTEGER NOT NULL DEFAULT 0,
        event_count INTEGER NOT NULL DEFAULT 0,
        device_info_json TEXT NOT NULL DEFAULT '{}',
        osm_metadata_json TEXT NOT NULL DEFAULT '{}',
        extra_json TEXT NOT NULL DEFAULT '{}'
      );
    ''');

    await db.execute('''
      CREATE TABLE sensor_samples (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        timestamp_us INTEGER NOT NULL,
        sensor_type TEXT NOT NULL,
        v0 REAL,
        v1 REAL,
        v2 REAL,
        v3 REAL,
        accuracy REAL,
        extra_json TEXT,
        FOREIGN KEY (session_id) REFERENCES ride_sessions (id) ON DELETE CASCADE
      );
    ''');

    await db.execute('''
      CREATE TABLE ride_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        timestamp_us INTEGER NOT NULL,
        event_type TEXT NOT NULL,
        severity REAL,
        lat REAL,
        lng REAL,
        speed_mps REAL,
        payload_json TEXT,
        FOREIGN KEY (session_id) REFERENCES ride_sessions (id) ON DELETE CASCADE
      );
    ''');

    await _createOfflineMapRegionsTable(db);

    await db.execute('''
      CREATE INDEX idx_samples_session_ts
      ON sensor_samples (session_id, timestamp_us);
    ''');

    await db.execute('''
      CREATE INDEX idx_samples_session_type_ts
      ON sensor_samples (session_id, sensor_type, timestamp_us);
    ''');

    await db.execute('''
      CREATE INDEX idx_events_session_ts
      ON ride_events (session_id, timestamp_us);
    ''');

    await db.insert('schema_meta', {
      'key': 'schema_version',
      'value': '$version',
    });
    await db.insert('schema_meta', {
      'key': 'created_at_ms',
      'value': '${DateTime.now().millisecondsSinceEpoch}',
    });
  }

  Future<void> _createOfflineMapRegionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS offline_map_regions (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        min_lat REAL NOT NULL,
        max_lat REAL NOT NULL,
        min_lng REAL NOT NULL,
        max_lng REAL NOT NULL,
        min_zoom INTEGER NOT NULL,
        max_zoom INTEGER NOT NULL,
        tile_count INTEGER NOT NULL DEFAULT 0,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        downloaded_at_ms INTEGER NOT NULL
      );
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createOfflineMapRegionsTable(db);
    }
    await db.insert(
      'schema_meta',
      {'key': 'schema_version', 'value': '$newVersion'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> createSession(RideSession session) async {
    final db = await database;
    await db.insert(
      'ride_sessions',
      session.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateSessionMetrics({
    required String sessionId,
    required double distanceMeters,
    required double maxSpeedMps,
    required double avgSpeedMps,
    required int sampleCount,
    required int eventCount,
    int? endedAtMs,
    String? status,
    Map<String, dynamic>? osmMetadata,
    Map<String, dynamic>? extra,
  }) async {
    final db = await database;
    final values = <String, Object?>{
      'distance_m': distanceMeters,
      'max_speed_mps': maxSpeedMps,
      'avg_speed_mps': avgSpeedMps,
      'sample_count': sampleCount,
      'event_count': eventCount,
      'ended_at_ms': ?endedAtMs,
      'status': ?status,
      if (osmMetadata != null) 'osm_metadata_json': jsonEncode(osmMetadata),
      if (extra != null) 'extra_json': jsonEncode(extra),
    };
    await db.update(
      'ride_sessions',
      values,
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> insertSamplesBatch(List<SensorSample> samples) async {
    if (samples.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final sample in samples) {
      batch.insert('sensor_samples', sample.toDbMap());
    }
    await batch.commit(noResult: true);
  }

  Future<int> insertEvent(RideEvent event) async {
    final db = await database;
    return db.insert('ride_events', event.toDbMap());
  }

  Future<List<RideSession>> getSessions({int limit = 100}) async {
    final db = await database;
    final rows = await db.query(
      'ride_sessions',
      orderBy: 'started_at_ms DESC',
      limit: limit,
    );
    return rows.map(RideSession.fromDbMap).toList();
  }

  Future<RideSession?> getSessionById(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'ride_sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RideSession.fromDbMap(rows.first);
  }

  Future<List<SensorSample>> getSamplesForSession(
    String sessionId, {
    String? sensorType,
    int? limit,
    int? offset,
  }) async {
    final db = await database;
    final where = sensorType != null
        ? 'session_id = ? AND sensor_type = ?'
        : 'session_id = ?';
    final args = sensorType != null ? [sessionId, sensorType] : [sessionId];

    final rows = await db.query(
      'sensor_samples',
      where: where,
      whereArgs: args,
      orderBy: 'timestamp_us ASC',
      limit: limit,
      offset: offset,
    );
    return rows.map(SensorSample.fromDbMap).toList();
  }

  Future<List<RideEvent>> getEventsForSession(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'ride_events',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'timestamp_us ASC',
    );
    return rows.map(RideEvent.fromDbMap).toList();
  }

  Future<Map<String, int>> getSensorCountsForSession(String sessionId) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT sensor_type, COUNT(*) AS cnt
      FROM sensor_samples
      WHERE session_id = ?
      GROUP BY sensor_type
      ''',
      [sessionId],
    );
    return {
      for (final row in rows)
        row['sensor_type'] as String: (row['cnt'] as num).toInt(),
    };
  }

  Future<void> deleteSession(String sessionId) async {
    final db = await database;
    await db.delete(
      'ride_sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<StorageStats> getStorageStats() async {
    final db = await database;
    final sessionCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM ride_sessions'),
        ) ??
        0;
    final sampleCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM sensor_samples'),
        ) ??
        0;
    final eventCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM ride_events'),
        ) ??
        0;

    int bytes = 0;
    final path = _resolvedPath ?? '';
    if (path.isNotEmpty && path != inMemoryDatabasePath) {
      final dbFile = File(path);
      if (await dbFile.exists()) {
        bytes += await dbFile.length();
      }
      final walFile = File('$path-wal');
      if (await walFile.exists()) {
        bytes += await walFile.length();
      }
    }

    return StorageStats(
      schemaVersion: schemaVersion,
      databasePath: path,
      databaseBytes: bytes,
      sessionCount: sessionCount,
      totalSamples: sampleCount,
      totalEvents: eventCount,
    );
  }

  Future<void> saveOfflineMapRegion(OfflineMapRegion region) async {
    final db = await database;
    await db.insert(
      'offline_map_regions',
      region.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<OfflineMapRegion>> getOfflineMapRegions() async {
    final db = await database;
    final rows = await db.query(
      'offline_map_regions',
      orderBy: 'downloaded_at_ms DESC',
    );
    return rows.map(OfflineMapRegion.fromDbMap).toList();
  }

  Future<void> deleteOfflineMapRegion(String regionId) async {
    final db = await database;
    await db.delete(
      'offline_map_regions',
      where: 'id = ?',
      whereArgs: [regionId],
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }
}
