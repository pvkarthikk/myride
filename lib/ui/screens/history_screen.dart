import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../models/ride_session.dart';
import '../../models/ride_settings.dart';
import '../../models/sensor_type.dart';
import '../../services/osm_map_service.dart';
import '../../services/ride_recorder_controller.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({
    super.key,
    required this.controller,
    required this.onViewOnMap,
  });

  final RideRecorderController controller;
  final ValueChanged<String> onViewOnMap;

  @override
  Widget build(BuildContext context) {
    final sessions = controller.sessions;
    final stats = controller.storageStats;
    final settings = controller.settings;
    final speedUnit = settings.speedUnit;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return CustomScrollView(
      slivers: [
        if (isLandscape)
          SliverAppBar(
            floating: true,
            title: const Text('Recorded Rides'),
            actions: [
              IconButton(
                tooltip: 'Choose export directory',
                onPressed: () => _pickExportFolder(context),
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: controller.refreshHistoryAndStats,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          )
        else
          SliverAppBar.large(
            title: const Text('Recorded Rides'),
            actions: [
              IconButton(
                tooltip: 'Choose export directory',
                onPressed: () => _pickExportFolder(context),
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: controller.refreshHistoryAndStats,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            isLandscape ? 24 : 16,
            4,
            isLandscape ? 24 : 16,
            28,
          ),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (stats != null) ...[
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _StatBadge(
                          label: 'RIDES',
                          value: '${stats.sessionCount}',
                        ),
                      ),
                      Expanded(
                        child: _StatBadge(
                          label: 'SAMPLES',
                          value: _compactCount(stats.totalSamples),
                        ),
                      ),
                      Expanded(
                        child: _StatBadge(
                          label: 'EVENTS',
                          value: '${stats.totalEvents}',
                        ),
                      ),
                      Expanded(
                        child: _StatBadge(
                          label: 'STORAGE',
                          value: _formatBytes(stats.databaseBytes),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // Export directory selection banner
              Material(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(22),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _pickExportFolder(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.folder_open_rounded,
                          color: scheme.primary,
                          size: 22,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Export Folder (JSONL & OSM GeoJSON)',
                                style: textTheme.labelMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                settings.exportDirectoryLabel ??
                                    'Tap to select a folder on phone',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          settings.exportDirectoryUri != null
                              ? 'Change'
                              : 'Select',
                          style: textTheme.labelLarge?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (sessions.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 42,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.route_rounded,
                        size: 52,
                        color: scheme.primary,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No rides recorded yet',
                        style: textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Tap Start Ride to begin collecting IMU, GPS, battery, and sensor telemetry locally on your phone.',
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              else
                for (final session in sessions) ...[
                  _RideSessionCard(
                    session: session,
                    speedUnit: speedUnit,
                    onInspect: () => _showSessionDetail(context, session),
                    onViewOnMap: () => onViewOnMap(session.id),
                    onExportJsonl: () => _exportSession(
                      context,
                      session,
                      isGeoJson: false,
                    ),
                    onExportGeoJson: () => _exportSession(
                      context,
                      session,
                      isGeoJson: true,
                    ),
                    onDelete: () => _confirmDelete(context, session),
                  ),
                  const SizedBox(height: 12),
                ],
            ]),
          ),
        ),
      ],
    );
  }

  Future<void> _pickExportFolder(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final picked = await controller.pickExportDirectory();
    if (picked != null) {
      messenger.showSnackBar(
        SnackBar(content: Text('Export folder set to: ${picked.displayName}')),
      );
    }
  }

  Future<void> _exportSession(
    BuildContext context,
    RideSession session, {
    required bool isGeoJson,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final formatName = isGeoJson ? 'OSM GeoJSON' : 'JSONL';
    final mimeType =
        isGeoJson ? 'application/geo+json' : 'application/x-ndjson';

    try {
      final file = isGeoJson
          ? await controller.exporter.exportSessionGeoJson(session)
          : await controller.exporter.exportSessionJsonl(session);
      final fileName = p.basename(file.path);

      if (!context.mounted) return;

      // If user already chose an export folder, save straight into it!
      if (controller.settings.exportDirectoryUri != null) {
        final savedUri = await controller.saveFileToSelectedExportDirectory(
          sourceFilePath: file.path,
          fileName: fileName,
          mimeType: mimeType,
        );
        if (savedUri != null) {
          final folderName =
              controller.settings.exportDirectoryLabel ?? 'selected folder';
          messenger.showSnackBar(
            SnackBar(
              content: Text('Saved $fileName to $folderName'),
              action: SnackBarAction(
                label: 'Share',
                onPressed: () {
                  SharePlus.instance.share(
                    ShareParams(
                      files: [XFile(file.path)],
                      subject: 'MyRide $formatName',
                    ),
                  );
                },
              ),
            ),
          );
          return;
        }
      }

      // Otherwise let the user pick a directory right now or share directly!
      if (!context.mounted) return;
      final choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Export $formatName',
                  style: Theme.of(ctx).textTheme.headlineSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  fileName,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: const Icon(Icons.create_new_folder_rounded),
                  title: const Text('Choose Folder & Save'),
                  subtitle: const Text(
                    'Pick a folder on your phone (remembered for future exports)',
                  ),
                  onTap: () => Navigator.of(ctx).pop('pick_folder'),
                ),
                ListTile(
                  leading: const Icon(Icons.share_rounded),
                  title: const Text('Share File'),
                  subtitle: const Text(
                    'Send via Android Share Sheet (Drive, Files, etc.)',
                  ),
                  onTap: () => Navigator.of(ctx).pop('share'),
                ),
                ListTile(
                  leading: const Icon(Icons.save_alt_rounded),
                  title: const Text('Keep in Default App Folder'),
                  subtitle: Text(
                    file.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(ctx).pop('default'),
                ),
              ],
            ),
          ),
        ),
      );

      if (choice == 'pick_folder') {
        final picked = await controller.pickExportDirectory();
        if (picked != null) {
          final savedUri = await controller.saveFileToSelectedExportDirectory(
            sourceFilePath: file.path,
            fileName: fileName,
            mimeType: mimeType,
          );
          if (savedUri != null) {
            messenger.showSnackBar(
              SnackBar(
                content: Text('Saved $fileName to ${picked.displayName}'),
              ),
            );
            return;
          }
        }
      } else if (choice == 'share') {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path)],
            subject: 'MyRide $formatName (${session.id.substring(0, 8)})',
            text: isGeoJson
                ? 'OpenStreetMap-ready GeoJSON route & pothole markers from MyRide.'
                : 'High-frequency IMU & GPS telemetry exported from MyRide.',
          ),
        );
      } else if (choice == 'default') {
        messenger.showSnackBar(
          SnackBar(content: Text('Saved to ${file.path}')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('$formatName export failed: $e')),
      );
    }
  }

  Future<void> _confirmDelete(BuildContext context, RideSession session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete ride data?'),
        content: Text(
          'This permanently deletes ${session.sampleCount} stored sensor samples and ${session.eventCount} road events from this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteSession(session.id);
    }
  }

  Future<void> _showSessionDetail(
    BuildContext context,
    RideSession session,
  ) async {
    final counts =
        await controller.database.getSensorCountsForSession(session.id);
    final events = await controller.database.getEventsForSession(session.id);
    final gpsSamples = await controller.database.getSamplesForSession(
      session.id,
      sensorType: SensorKind.gps.storageKey,
    );
    final bbox = OsmMapService().computeBoundingBox(gpsSamples);

    if (!context.mounted) return;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (ctx, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          children: [
            Text(
              DateFormat.yMMMd().add_jm().format(session.startedAt),
              style: textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Session ${session.id.substring(0, 8)} • ${session.vehicleType} • ${session.mountPosition} • ${session.samplingHz} Hz',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Text('Samples per Sensor', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            if (counts.isEmpty)
              const Text('No samples stored in this session.')
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in counts.entries)
                    Chip(
                      label: Text('${entry.key}: ${entry.value}'),
                    ),
                ],
              ),
            const SizedBox(height: 16),
            Text(
              'Road Events (${events.length})',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (events.isEmpty)
              Text(
                'No manual potholes or auto-detected bumps in this ride.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              for (final event in events.take(20))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    event.eventType == 'pothole_manual'
                        ? Icons.flag_rounded
                        : Icons.vibration_rounded,
                    color: scheme.tertiary,
                  ),
                  title: Text(
                    event.eventType == 'pothole_manual'
                        ? 'Manual Pothole Flag'
                        : 'Auto Bump (${event.severity?.toStringAsFixed(2) ?? '-'} G)',
                  ),
                  subtitle: Text(
                    event.latitude != null && event.longitude != null
                        ? '${event.latitude!.toStringAsFixed(5)}, ${event.longitude!.toStringAsFixed(5)}'
                        : 'No GPS coordinates',
                  ),
                ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'OpenStreetMap Phase 2 Bounds',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    bbox == null
                        ? 'No GPS track points yet for map overlay.'
                        : 'Lat ${bbox.minLat.toStringAsFixed(4)}..${bbox.maxLat.toStringAsFixed(4)}\nLng ${bbox.minLng.toStringAsFixed(4)}..${bbox.maxLng.toStringAsFixed(4)}',
                    style: textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _compactCount(int value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    return '$value';
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _StatBadge extends StatelessWidget {
  const _StatBadge({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Text(
          value,
          style: textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _RideSessionCard extends StatelessWidget {
  const _RideSessionCard({
    required this.session,
    required this.speedUnit,
    required this.onInspect,
    required this.onViewOnMap,
    required this.onExportJsonl,
    required this.onExportGeoJson,
    required this.onDelete,
  });

  final RideSession session;
  final SpeedUnit speedUnit;
  final VoidCallback onInspect;
  final VoidCallback onViewOnMap;
  final VoidCallback onExportJsonl;
  final VoidCallback onExportGeoJson;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final distanceStr = speedUnit == SpeedUnit.kmh
        ? '${(session.distanceMeters / 1000).toStringAsFixed(2)} km'
        : '${(session.distanceMeters / 1609.344).toStringAsFixed(2)} mi';
    final maxSpeedStr =
        '${speedUnit.convertFromMps(session.maxSpeedMps).toStringAsFixed(1)} ${speedUnit.label}';
    final dur = session.duration;
    final durStr =
        '${dur.inMinutes}m ${dur.inSeconds.remainder(60).toString().padLeft(2, '0')}s';

    final startBatt = (session.extra['battery_start_pct'] as num?)?.toInt();
    final endBatt = (session.extra['battery_end_pct'] as num?)?.toInt();
    final battLabel = startBatt != null && endBatt != null
        ? '$startBatt% → $endBatt%'
        : (startBatt != null ? '$startBatt%' : null);

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onInspect,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          DateFormat.yMMMd().add_jm().format(session.startedAt),
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$durStr • $distanceStr • Peak $maxSpeedStr',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Delete session',
                    onPressed: onDelete,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: scheme.error,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    avatar: const Icon(Icons.sensors_rounded, size: 16),
                    label: Text('${session.sampleCount} samples'),
                  ),
                  Chip(
                    avatar: const Icon(Icons.warning_amber_rounded, size: 16),
                    label: Text('${session.eventCount} events'),
                  ),
                  if (battLabel != null)
                    Chip(
                      avatar: const Icon(Icons.battery_std_rounded, size: 16),
                      label: Text(battLabel),
                    ),
                  Chip(
                    label: Text('${session.samplingHz} Hz'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onViewOnMap,
                      icon: const Icon(Icons.map_rounded, size: 18),
                      label: const Text('View on Map'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onExportJsonl,
                      icon: const Icon(Icons.data_object_rounded, size: 18),
                      label: const Text('JSONL'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onExportGeoJson,
                      icon: const Icon(Icons.share_location_rounded, size: 18),
                      label: const Text('OSM GeoJSON'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
