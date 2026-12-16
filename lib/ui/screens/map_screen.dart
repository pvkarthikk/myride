import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/offline_map_region.dart';
import '../../models/ride_event.dart';
import '../../models/ride_session.dart';
import '../../models/sensor_type.dart';
import '../../services/offline_tile_manager.dart';
import '../../services/osm_map_service.dart';
import '../../services/ride_quality_analyzer.dart';
import '../../services/ride_recorder_controller.dart';

class _SessionOverlayData {
  const _SessionOverlayData({
    required this.session,
    required this.points,
    required this.events,
    required this.gradedSegments,
  });

  final RideSession session;
  final List<LatLng> points;
  final List<RideEvent> events;
  final List<RoadQualitySegment> gradedSegments;
}

class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.controller,
    this.focusedSessionId,
  });

  final RideRecorderController controller;
  final String? focusedSessionId;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const LatLng _defaultCenter = LatLng(12.9716, 77.5946);

  final MapController _mapController = MapController();
  List<_SessionOverlayData> _overlays = const [];
  OverallRideQuality? _overallQuality;
  String? _selectedSessionId; // null => ALL recorded sessions!
  bool _loadingOverlays = false;
  bool _hasCenteredOnGps = false;
  RideEvent? _selectedEvent;

  @override
  void initState() {
    super.initState();
    _selectedSessionId = widget.focusedSessionId;
    widget.controller.addListener(_onControllerUpdated);
    widget.controller.tileManager.addListener(_onTileManagerUpdated);
    _loadOverlays(centerOnLoaded: _selectedSessionId != null);
  }

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusedSessionId != oldWidget.focusedSessionId) {
      _selectedSessionId = widget.focusedSessionId;
      _loadOverlays(centerOnLoaded: true);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerUpdated);
    widget.controller.tileManager.removeListener(_onTileManagerUpdated);
    _mapController.dispose();
    super.dispose();
  }

  void _onTileManagerUpdated() {
    if (mounted) setState(() {});
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    final t = widget.controller.telemetry;
    if (!_hasCenteredOnGps &&
        t.hasGpsFix &&
        _selectedSessionId == null &&
        _overlays.isEmpty) {
      _hasCenteredOnGps = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          _mapController.move(LatLng(t.latitude!, t.longitude!), 15.0);
        } catch (_) {}
      });
    }
    setState(() {});
  }

  Future<void> _loadOverlays({bool centerOnLoaded = false}) async {
    if (_loadingOverlays) return;
    setState(() => _loadingOverlays = true);

    try {
      // Fetch ALL recorded sessions (up to 1000) so the user can view overall
      // ride quality across every session collected so far!
      final allSessions =
          await widget.controller.database.getSessions(limit: 1000);
      final targetSessions = _selectedSessionId != null
          ? allSessions.where((s) => s.id == _selectedSessionId).toList()
          : allSessions;

      final loaded = <_SessionOverlayData>[];
      final combinedEvents = <RideEvent>[];
      final allPoints = <LatLng>[];

      for (final session in targetSessions) {
        final gpsSamples = await widget.controller.database
            .getSamplesForSession(
          session.id,
          sensorType: SensorKind.gps.storageKey,
        );
        final points = <LatLng>[];
        for (final s in gpsSamples) {
          if (s.v0 != null && s.v1 != null) {
            final pt = LatLng(s.v0!, s.v1!);
            points.add(pt);
            allPoints.add(pt);
          }
        }
        final events =
            await widget.controller.database.getEventsForSession(session.id);
        combinedEvents.addAll(events);
        final gradedSegments = RideQualityAnalyzer.gradeRouteSegments(
          routePoints: points,
          events: events,
        );
        loaded.add(
          _SessionOverlayData(
            session: session,
            points: points,
            events: events,
            gradedSegments: gradedSegments,
          ),
        );
      }

      final quality = RideQualityAnalyzer.analyzeOverall(
        sessions: targetSessions,
        events: combinedEvents,
      );

      if (!mounted) return;
      setState(() {
        _overlays = loaded;
        _overallQuality = quality;
      });

      if (centerOnLoaded && allPoints.isNotEmpty) {
        _fitPoints(allPoints);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingOverlays = false);
      }
    }
  }

  void _fitPoints(List<LatLng> points) {
    if (points.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        if (points.length == 1) {
          _mapController.move(points.first, 16.0);
        } else {
          final bounds = LatLngBounds.fromPoints(points);
          _mapController.fitCamera(
            CameraFit.bounds(
              bounds: bounds,
              padding: const EdgeInsets.all(48),
            ),
          );
        }
      } catch (_) {}
    });
  }

  void _fitAllLoadedRides() {
    final pts = <LatLng>[
      for (final o in _overlays) ...o.points,
      ...widget.controller.telemetry.liveTrackPoints,
    ];
    if (pts.isEmpty) {
      _centerOnCurrentLocation();
    } else {
      _fitPoints(pts);
    }
  }

  void _centerOnCurrentLocation() {
    final t = widget.controller.telemetry;
    if (t.hasGpsFix) {
      _mapController.move(LatLng(t.latitude!, t.longitude!), 16.0);
    } else if (_overlays.isNotEmpty && _overlays.first.points.isNotEmpty) {
      _mapController.move(_overlays.first.points.last, 15.0);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Waiting for GPS fix. Start a ride or enable Location.'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _focusRegion(OfflineMapRegion region) {
    final bounds = LatLngBounds(
      LatLng(region.minLat, region.minLng),
      LatLng(region.maxLat, region.maxLng),
    );
    _mapController.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(36)),
    );
  }

  Future<void> _openRideQualitySheet() async {
    final quality = _overallQuality;
    final allSessions =
        await widget.controller.database.getSessions(limit: 1000);
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        final km = quality != null
            ? (quality.totalDistanceMeters / 1000.0).toStringAsFixed(2)
            : '0.00';

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          maxChildSize: 0.9,
          builder: (ctx, scrollController) => ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _selectedSessionId == null
                              ? 'Overall Ride Quality (All Rides)'
                              : 'Focused Ride Quality',
                          style: textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Road smoothness computed from potholes, auto bumps & distance',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (quality != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: _qualityColor(quality.score, scheme)
                            .withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '${quality.score}',
                            style: textTheme.headlineSmall?.copyWith(
                              color: _qualityColor(quality.score, scheme),
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            quality.ratingLabel,
                            style: textTheme.labelSmall?.copyWith(
                              color: _qualityColor(quality.score, scheme),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (quality != null) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.route_rounded, size: 16),
                      label: Text('${quality.rideCount} rides • $km km'),
                    ),
                    Chip(
                      avatar: const Icon(Icons.warning_rounded, size: 16),
                      label: Text('${quality.manualPotholeCount} potholes'),
                    ),
                    Chip(
                      avatar: const Icon(Icons.vibration_rounded, size: 16),
                      label: Text('${quality.autoBumpCount} auto bumps'),
                    ),
                    if (quality.avgSeverityG > 0)
                      Chip(
                        label: Text(
                          'Avg shock ${quality.avgSeverityG.toStringAsFixed(2)} G',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // Route color legend
                Row(
                  children: [
                    _LegendDot(color: Colors.green.shade600, label: 'Smooth'),
                    const SizedBox(width: 14),
                    _LegendDot(color: Colors.amber.shade700, label: 'Moderate'),
                    const SizedBox(width: 14),
                    _LegendDot(color: Colors.red.shade600, label: 'Pothole / Rough'),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _fitAllLoadedRides();
                      },
                      icon: const Icon(Icons.fit_screen_rounded),
                      label: const Text('Fit Routes on Map'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Filter Sessions on Map', style: textTheme.titleMedium),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.all_inclusive_rounded),
                title: Text('All Recorded Rides (${allSessions.length})'),
                subtitle: const Text('Combine every session for overall map quality'),
                trailing: _selectedSessionId == null
                    ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                    : null,
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() => _selectedSessionId = null);
                  _loadOverlays(centerOnLoaded: true);
                },
              ),
              for (final s in allSessions)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.timeline_rounded),
                  title: Text(DateFormat.yMMMd().add_jm().format(s.startedAt)),
                  subtitle: Text(
                    '${(s.distanceMeters / 1000.0).toStringAsFixed(2)} km • ${s.eventCount} road events',
                  ),
                  trailing: _selectedSessionId == s.id
                      ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    setState(() => _selectedSessionId = s.id);
                    _loadOverlays(centerOnLoaded: true);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openDownloadSheet() async {
    final settings = widget.controller.settings;
    if (settings.offlineMapMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Turn off Offline Mode first to download new map areas.'),
        ),
      );
      return;
    }

    LatLngBounds bounds;
    try {
      bounds = _mapController.camera.visibleBounds;
    } catch (_) {
      final center = widget.controller.telemetry.hasGpsFix
          ? LatLng(
              widget.controller.telemetry.latitude!,
              widget.controller.telemetry.longitude!,
            )
          : _defaultCenter;
      bounds = LatLngBounds(
        LatLng(center.latitude - 0.03, center.longitude - 0.03),
        LatLng(center.latitude + 0.03, center.longitude + 0.03),
      );
    }

    final nameController = TextEditingController(
      text: 'Ride Area ${DateFormat.MMMd().format(DateTime.now())}',
    );
    var selectedMinZoom = 12;
    var selectedMaxZoom = 15;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final tileCount = OfflineTileManager.estimateTileCount(
            minLat: bounds.south,
            maxLat: bounds.north,
            minLng: bounds.west,
            maxLng: bounds.east,
            minZoom: selectedMinZoom,
            maxZoom: selectedMaxZoom,
          );
          final estBytes = tileCount * OfflineTileManager.estimatedBytesPerTile;
          final tooLarge = tileCount > OfflineTileManager.maxTilesPerRegion;
          final scheme = Theme.of(ctx).colorScheme;
          final textTheme = Theme.of(ctx).textTheme;

          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Download Offline Map',
                  style: textTheme.headlineSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  'Saves the currently visible OpenStreetMap area on your phone so you can ride with Offline Mode enabled.',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameController,
                  decoration: InputDecoration(
                    labelText: 'Region Name',
                    hintText: 'e.g. Home to Office Commute',
                    filled: true,
                    fillColor: scheme.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Detail Level (Zoom Range)',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('City Overview (Z11–14)'),
                      selected: selectedMinZoom == 11 && selectedMaxZoom == 14,
                      onSelected: (_) => setSheetState(() {
                        selectedMinZoom = 11;
                        selectedMaxZoom = 14;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Standard Roads (Z12–15)'),
                      selected: selectedMinZoom == 12 && selectedMaxZoom == 15,
                      onSelected: (_) => setSheetState(() {
                        selectedMinZoom = 12;
                        selectedMaxZoom = 15;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Street Detail (Z13–16)'),
                      selected: selectedMinZoom == 13 && selectedMaxZoom == 16,
                      onSelected: (_) => setSheetState(() {
                        selectedMinZoom = 13;
                        selectedMaxZoom = 16;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Pothole Zoom (Z14–17)'),
                      selected: selectedMinZoom == 14 && selectedMaxZoom == 17,
                      onSelected: (_) => setSheetState(() {
                        selectedMinZoom = 14;
                        selectedMaxZoom = 17;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tooLarge
                        ? scheme.errorContainer
                        : scheme.secondaryContainer.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        tooLarge
                            ? Icons.warning_amber_rounded
                            : Icons.download_for_offline_rounded,
                        color: tooLarge
                            ? scheme.onErrorContainer
                            : scheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tooLarge
                              ? '$tileCount tiles exceeds the ${OfflineTileManager.maxTilesPerRegion}-tile per-download cap. Zoom in closer or pick a lower detail preset.'
                              : '$tileCount tiles • ~${_formatBytes(estBytes)} estimated storage',
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: tooLarge
                                ? scheme.onErrorContainer
                                : scheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: tooLarge ? null : () => Navigator.of(ctx).pop(true),
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Download Visible Area'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (result != true || !mounted) return;

    final regionName = nameController.text.trim();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final region = await widget.controller.tileManager.downloadRegion(
        name: regionName,
        minLat: bounds.south,
        maxLat: bounds.north,
        minLng: bounds.west,
        maxLng: bounds.east,
        minZoom: selectedMinZoom,
        maxZoom: selectedMaxZoom,
      );
      if (region != null && mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Downloaded "${region.name}" (${region.tileCount} tiles, ${_formatBytes(region.sizeBytes)})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Map download failed: $e')),
        );
      }
    }
  }

  Future<void> _openOfflineRegionsSheet() async {
    final tileManager = widget.controller.tileManager;
    await tileManager.refreshRegionsAndStats();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => ListenableBuilder(
        listenable: tileManager,
        builder: (ctx, _) {
          final regions = tileManager.regions;
          final stats = tileManager.cacheStats;
          final scheme = Theme.of(ctx).colorScheme;
          final textTheme = Theme.of(ctx).textTheme;

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.58,
            maxChildSize: 0.88,
            builder: (ctx, scrollController) => ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Offline Maps', style: textTheme.headlineSmall),
                          Text(
                            '${stats.tileCount} cached tiles • ${_formatBytes(stats.totalBytes)} on phone',
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (stats.tileCount > 0)
                      TextButton(
                        onPressed: () async {
                          await tileManager.clearAllCachedTiles();
                        },
                        child: const Text('Clear all'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Offline Mode'),
                  subtitle: const Text(
                    'Only load locally downloaded OpenStreetMap tiles (zero mobile data)',
                  ),
                  value: widget.controller.settings.offlineMapMode,
                  onChanged: (value) {
                    widget.controller.toggleOfflineMapMode(value);
                  },
                ),
                const Divider(),
                if (regions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        Icon(
                          Icons.cloud_download_outlined,
                          size: 42,
                          color: scheme.primary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'No offline regions downloaded yet',
                          style: textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Pan/zoom the map to your riding area and tap "Download Map" to save tiles for offline use.',
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  for (final region in regions)
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: scheme.primaryContainer,
                          child: Icon(
                            Icons.map_rounded,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        title: Text(
                          region.name,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          'Z${region.minZoom}–${region.maxZoom} • ${region.tileCount} tiles • ${_formatBytes(region.sizeBytes)}',
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _focusRegion(region);
                        },
                        trailing: IconButton(
                          tooltip: 'Delete offline region',
                          onPressed: () => tileManager.deleteRegion(region),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            color: scheme.error,
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          );
        },
      ),
    );
  }

  static Color _segmentColor(RoadSegmentGrade grade) => switch (grade) {
        RoadSegmentGrade.smooth => Colors.green.shade600,
        RoadSegmentGrade.moderate => Colors.amber.shade700,
        RoadSegmentGrade.rough => Colors.red.shade600,
      };

  static Color _qualityColor(int score, ColorScheme scheme) {
    if (score >= 80) return Colors.green.shade600;
    if (score >= 55) return Colors.amber.shade800;
    return scheme.error;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final settings = widget.controller.settings;
    final telemetry = widget.controller.telemetry;
    final tileManager = widget.controller.tileManager;
    final activeDownload = tileManager.activeDownload;
    final quality = _overallQuality;

    final initialCenter = telemetry.hasGpsFix
        ? LatLng(telemetry.latitude!, telemetry.longitude!)
        : (_overlays.isNotEmpty && _overlays.first.points.isNotEmpty
            ? _overlays.first.points.last
            : _defaultCenter);

    final polylines = <Polyline>[
      for (final overlay in _overlays)
        for (final seg in overlay.gradedSegments)
          Polyline(
            points: seg.points,
            strokeWidth: 4.8,
            color: _segmentColor(seg.grade).withValues(alpha: 0.88),
          ),
      if (telemetry.liveTrackPoints.length >= 2)
        Polyline(
          points: telemetry.liveTrackPoints,
          strokeWidth: 5.5,
          color: scheme.primary,
        ),
    ];

    final allEvents = <RideEvent>[
      for (final overlay in _overlays) ...overlay.events,
      ...telemetry.liveEvents,
    ];

    final markers = <Marker>[
      for (final event in allEvents)
        if (event.latitude != null && event.longitude != null)
          Marker(
            point: LatLng(event.latitude!, event.longitude!),
            width: 34,
            height: 34,
            child: GestureDetector(
              onTap: () => setState(() => _selectedEvent = event),
              child: Container(
                decoration: BoxDecoration(
                  color: event.eventType == RideEvent.typePotholeManual
                      ? scheme.error
                      : scheme.tertiary,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Icon(
                  event.eventType == RideEvent.typePotholeManual
                      ? Icons.warning_rounded
                      : Icons.vibration_rounded,
                  size: 16,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      if (telemetry.hasGpsFix)
        Marker(
          point: LatLng(telemetry.latitude!, telemetry.longitude!),
          width: 28,
          height: 28,
          child: Container(
            decoration: BoxDecoration(
              color: scheme.primary,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: 0.45),
                  blurRadius: 10,
                ),
              ],
            ),
          ),
        ),
    ];

    final regionPolygons = <Polygon>[
      for (final region in tileManager.regions)
        Polygon(
          points: [
            LatLng(region.maxLat, region.minLng),
            LatLng(region.maxLat, region.maxLng),
            LatLng(region.minLat, region.maxLng),
            LatLng(region.minLat, region.minLng),
          ],
          color: scheme.primary.withValues(alpha: 0.08),
          borderColor: scheme.primary.withValues(alpha: 0.55),
          borderStrokeWidth: 1.5,
        ),
    ];

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: initialCenter,
              initialZoom: 14.0,
              minZoom: 3,
              maxZoom: 18,
              onTap: (_, _) {
                if (_selectedEvent != null) {
                  setState(() => _selectedEvent = null);
                }
              },
            ),
            children: [
              TileLayer(
                key: ValueKey(
                  'osm_${settings.offlineMapMode}_${settings.autoCacheViewedTiles}',
                ),
                urlTemplate: OsmMapService.standardTileUrlTemplate,
                userAgentPackageName: 'com.pvkarthikk.myride',
                tileProvider: tileManager.buildTileProvider(
                  offlineMode: settings.offlineMapMode,
                  autoCacheOnlineTiles: settings.autoCacheViewedTiles,
                ),
              ),
              if (regionPolygons.isNotEmpty)
                PolygonLayer(polygons: regionPolygons),
              if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
              if (markers.isNotEmpty) MarkerLayer(markers: markers),
            ],
          ),

          // Top expressive status, offline mode, and ride quality pills
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Material(
                        elevation: 3,
                        color: settings.offlineMapMode
                            ? scheme.tertiaryContainer
                            : scheme.surface.withValues(alpha: 0.94),
                        shape: const StadiumBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => widget.controller
                              .toggleOfflineMapMode(!settings.offlineMapMode),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  settings.offlineMapMode
                                      ? Icons.cloud_off_rounded
                                      : Icons.public_rounded,
                                  size: 18,
                                  color: settings.offlineMapMode
                                      ? scheme.onTertiaryContainer
                                      : scheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  settings.offlineMapMode
                                      ? 'Offline Mode'
                                      : 'Online OSM',
                                  style: textTheme.labelLarge?.copyWith(
                                    color: settings.offlineMapMode
                                        ? scheme.onTertiaryContainer
                                        : scheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Material(
                            elevation: 3,
                            color: scheme.surface.withValues(alpha: 0.94),
                            shape: const StadiumBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _openOfflineRegionsSheet,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.offline_pin_outlined,
                                      size: 18,
                                      color: scheme.primary,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        '${tileManager.regions.length} saved • ${_formatBytes(tileManager.cacheStats.totalBytes)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelMedium?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Overall Ride Quality & All-Sessions Filter Pill
                  Material(
                    elevation: 3,
                    color: scheme.surface.withValues(alpha: 0.94),
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _openRideQualitySheet,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.insights_rounded,
                              size: 18,
                              color: quality != null
                                  ? _qualityColor(quality.score, scheme)
                                  : scheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                quality == null
                                    ? 'All Rides Quality'
                                    : '${_selectedSessionId == null ? 'All Rides (${quality.rideCount})' : '1 Ride'} • Quality ${quality.score}/100 (${quality.ratingLabel})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.expand_more_rounded,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (activeDownload != null) ...[
                    const SizedBox(height: 10),
                    Material(
                      elevation: 4,
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(22),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Downloading "${activeDownload.regionName}" (${activeDownload.completed}/${activeDownload.total})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelLarge,
                                  ),
                                ),
                                TextButton(
                                  onPressed: tileManager.cancelDownload,
                                  child: const Text('Cancel'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: LinearProgressIndicator(
                                value: activeDownload.fraction,
                                minHeight: 8,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // OpenStreetMap attribution chip
          Positioned(
            left: 12,
            bottom: _selectedEvent != null ? 116 : 16,
            child: Material(
              color: scheme.surface.withValues(alpha: 0.85),
              shape: const StadiumBorder(),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text(
                  OsmMapService.attribution,
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),

          // Selected pothole / bump marker callout card
          if (_selectedEvent != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 16,
              child: Material(
                elevation: 5,
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: _selectedEvent!.eventType ==
                                RideEvent.typePotholeManual
                            ? scheme.errorContainer
                            : scheme.tertiaryContainer,
                        child: Icon(
                          _selectedEvent!.eventType ==
                                  RideEvent.typePotholeManual
                              ? Icons.warning_rounded
                              : Icons.vibration_rounded,
                          color: _selectedEvent!.eventType ==
                                  RideEvent.typePotholeManual
                              ? scheme.onErrorContainer
                              : scheme.onTertiaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _selectedEvent!.eventType ==
                                      RideEvent.typePotholeManual
                                  ? 'Flagged Pothole'
                                  : 'Auto Road Bump (${_selectedEvent!.severity?.toStringAsFixed(2) ?? '-'} G)',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '${_selectedEvent!.latitude?.toStringAsFixed(5)}, ${_selectedEvent!.longitude?.toStringAsFixed(5)}',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => setState(() => _selectedEvent = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Floating action controls
          Positioned(
            right: 14,
            bottom: _selectedEvent != null ? 116 : 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton.small(
                  heroTag: 'map_fit_all',
                  tooltip: 'Fit all recorded rides',
                  onPressed: _fitAllLoadedRides,
                  child: const Icon(Icons.fit_screen_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'map_refresh_rides',
                  tooltip: 'Reload all rides on map',
                  onPressed: () => _loadOverlays(centerOnLoaded: false),
                  child: _loadingOverlays
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.layers_rounded),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'map_center_gps',
                  tooltip: 'Center on my location',
                  onPressed: _centerOnCurrentLocation,
                  child: const Icon(Icons.my_location_rounded),
                ),
                const SizedBox(height: 10),
                FloatingActionButton.extended(
                  heroTag: 'map_download_offline',
                  onPressed:
                      tileManager.isDownloading ? null : _openDownloadSheet,
                  icon: const Icon(Icons.download_for_offline_rounded),
                  label: const Text('Download Map'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
      ],
    );
  }
}
