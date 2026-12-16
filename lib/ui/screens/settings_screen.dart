import 'package:material_ui/material_ui.dart';

import '../../models/ride_settings.dart';
import '../../models/sensor_type.dart';
import '../../services/ride_recorder_controller.dart';
import '../../storage/telemetry_database.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
  });

  final RideRecorderController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _notesController;

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(
      text: widget.controller.settings.riderNotes,
    );
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final settings = controller.settings;
    final inventory = controller.hardwareInventory;
    final stats = controller.storageStats;
    final isRecording = controller.telemetry.isRecording;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return CustomScrollView(
      slivers: [
        if (isLandscape)
          const SliverAppBar(
            floating: true,
            title: Text('Settings'),
          )
        else
          const SliverAppBar.large(
            title: Text('Settings'),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            isLandscape ? 24 : 16,
            4,
            isLandscape ? 24 : 16,
            32,
          ),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (isRecording) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: scheme.onTertiaryContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Ride in progress. Sensor & sampling changes take effect on your next ride.',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onTertiaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // 1. Sensor Selection (All enabled by default)
              _SectionHeader(
                title: 'Sensors to Collect',
                subtitle:
                    'All available IMU & GPS sensors are enabled by default for pothole mapping.',
                trailing: TextButton(
                  onPressed: () => controller.setAllSensorsEnabled(
                    !settings.allSensorsEnabled,
                  ),
                  child: Text(
                    settings.allSensorsEnabled ? 'Disable all' : 'Enable all',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _ExpressiveGroupCard(
                children: [
                  for (var i = 0; i < SensorKind.values.length; i++) ...[
                    _SensorToggleTile(
                      kind: SensorKind.values[i],
                      enabled: settings.isSensorEnabled(SensorKind.values[i]),
                      hardwareAvailable: inventory.isAvailable(
                        SensorKind.values[i].hardwareKey,
                      ),
                      onChanged: (value) => controller.toggleSensor(
                        SensorKind.values[i],
                        value,
                      ),
                    ),
                    if (i < SensorKind.values.length - 1)
                      Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: scheme.outlineVariant.withValues(alpha: 0.35),
                      ),
                  ],
                ],
              ),

              const SizedBox(height: 22),

              // 2. Capture & Pothole Detection Parameters
              const _SectionHeader(
                title: 'Capture & Detection',
                subtitle: 'Higher IMU sampling captures sharper pothole signatures.',
              ),
              const SizedBox(height: 8),
              _ExpressiveGroupCard(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'IMU Sampling Rate',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 20, label: Text('20 Hz')),
                        ButtonSegment(value: 50, label: Text('50 Hz')),
                        ButtonSegment(value: 100, label: Text('100 Hz')),
                      ],
                      selected: {settings.imuSamplingHz},
                      onSelectionChanged: (selected) {
                        controller.updateSettings(
                          settings.copyWith(imuSamplingHz: selected.first),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'GPS Accuracy Preset',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in GpsAccuracyPreset.values)
                        ChoiceChip(
                          label: Text(preset.label),
                          selected: settings.gpsAccuracy == preset,
                          onSelected: (_) => controller.updateSettings(
                            settings.copyWith(gpsAccuracy: preset),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-tag road impact bumps'),
                    subtitle: Text(
                      'Logs a road event when linear shock exceeds ${settings.bumpThresholdG.toStringAsFixed(1)} G',
                    ),
                    value: settings.autoDetectBumps,
                    onChanged: (value) => controller.updateSettings(
                      settings.copyWith(autoDetectBumps: value),
                    ),
                  ),
                  if (settings.autoDetectBumps) ...[
                    Slider(
                      min: 1.0,
                      max: 3.5,
                      divisions: 25,
                      label: '${settings.bumpThresholdG.toStringAsFixed(1)} G',
                      value: settings.bumpThresholdG.clamp(1.0, 3.5),
                      onChanged: (value) => controller.updateSettings(
                        settings.copyWith(bumpThresholdG: value),
                      ),
                    ),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Keep screen awake while riding'),
                    subtitle: const Text(
                      'Keeps speedometer & pothole flag button visible',
                    ),
                    value: settings.keepScreenAwake,
                    onChanged: (value) => controller.updateSettings(
                      settings.copyWith(keepScreenAwake: value),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 22),

              // 3. Riding Context & Speedometer Preferences
              const _SectionHeader(
                title: 'Riding Context & Units',
                subtitle:
                    'Saved in each session header so suspension/mount vibrations can be calibrated later.',
              ),
              const SizedBox(height: 8),
              _ExpressiveGroupCard(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Speedometer Unit',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<SpeedUnit>(
                      segments: const [
                        ButtonSegment(
                          value: SpeedUnit.kmh,
                          label: Text('km/h'),
                        ),
                        ButtonSegment(
                          value: SpeedUnit.mph,
                          label: Text('mph'),
                        ),
                      ],
                      selected: {settings.speedUnit},
                      onSelectionChanged: (selected) =>
                          controller.updateSettings(
                        settings.copyWith(speedUnit: selected.first),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Speed Detection Method',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    settings.speedSourceMode.description,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in SpeedSourceMode.values)
                        ChoiceChip(
                          label: Text(mode.label),
                          selected: settings.speedSourceMode == mode,
                          onSelected: (_) =>
                              controller.setSpeedSourceMode(mode),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Vehicle Type',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in VehicleType.values)
                        ChoiceChip(
                          label: Text(v.label),
                          selected: settings.vehicleType == v,
                          onSelected: (_) => controller.updateSettings(
                            settings.copyWith(vehicleType: v),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Phone Mount Position',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in MountPosition.values)
                        ChoiceChip(
                          label: Text(m.label),
                          selected: settings.mountPosition == m,
                          onSelected: (_) => controller.updateSettings(
                            settings.copyWith(mountPosition: m),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _notesController,
                    decoration: InputDecoration(
                      labelText: 'Bike / Road / Setup Notes (optional)',
                      hintText: 'e.g. Tire pressure 32 PSI, damped handlebar mount',
                      filled: true,
                      fillColor: scheme.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (value) => controller.updateSettings(
                      settings.copyWith(riderNotes: value),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 22),

              // 4. OpenStreetMap & Offline Maps
              const _SectionHeader(
                title: 'OpenStreetMap & Offline Mode',
                subtitle:
                    'Download regions on the Map tab and switch to Offline Mode to ride with zero cellular data.',
              ),
              const SizedBox(height: 8),
              _ExpressiveGroupCard(
                padding: const EdgeInsets.all(16),
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Offline Map Mode'),
                    subtitle: const Text(
                      'Render only locally cached OpenStreetMap tiles without network calls',
                    ),
                    value: settings.offlineMapMode,
                    onChanged: (value) =>
                        controller.toggleOfflineMapMode(value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-cache viewed map tiles'),
                    subtitle: const Text(
                      'Automatically keep online map tiles you browse for offline reuse',
                    ),
                    value: settings.autoCacheViewedTiles,
                    onChanged: (value) => controller.updateSettings(
                      settings.copyWith(autoCacheViewedTiles: value),
                    ),
                  ),
                  _InfoRow(
                    label: 'Offline Maps',
                    value:
                        '${controller.tileManager.regions.length} saved regions • ${controller.tileManager.cacheStats.tileCount} tiles (${_formatBytes(controller.tileManager.cacheStats.totalBytes)})',
                  ),
                  if (controller.tileManager.cacheStats.tileCount > 0) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () async {
                          await controller.tileManager.clearAllCachedTiles();
                          if (mounted) setState(() {});
                        },
                        icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                        label: const Text('Clear Offline Tile Cache'),
                      ),
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 22),

              // 5. Theme Preference
              const _SectionHeader(
                title: 'Appearance',
                subtitle: 'Material 3 Expressive dynamic color & typography.',
              ),
              const SizedBox(height: 8),
              _ExpressiveGroupCard(
                padding: const EdgeInsets.all(16),
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<AppThemePreference>(
                      segments: const [
                        ButtonSegment(
                          value: AppThemePreference.system,
                          label: Text('System'),
                        ),
                        ButtonSegment(
                          value: AppThemePreference.light,
                          label: Text('Light'),
                        ),
                        ButtonSegment(
                          value: AppThemePreference.dark,
                          label: Text('Dark'),
                        ),
                      ],
                      selected: {settings.themePreference},
                      onSelectionChanged: (selected) =>
                          controller.updateSettings(
                        settings.copyWith(themePreference: selected.first),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 22),

              // 6. Storage Schema & Device Hardware Inventory
              const _SectionHeader(
                title: 'Storage Schema & Device Hardware',
                subtitle:
                    'Extensible SQLite WAL database built to scale with future sensors and OpenStreetMap overlays.',
              ),
              const SizedBox(height: 8),
              _ExpressiveGroupCard(
                padding: const EdgeInsets.all(16),
                children: [
                  _InfoRow(
                    label: 'Storage Engine',
                    value:
                        'SQLite WAL • Schema v${TelemetryDatabase.schemaVersion}',
                  ),
                  const _InfoRow(
                    label: 'Schema Design',
                    value:
                        'Polymorphic sensor_samples + ride_events + offline_map_regions',
                  ),
                  _InfoRow(
                    label: 'Stored Data',
                    value: stats == null
                        ? 'Loading...'
                        : '${stats.sessionCount} rides • ${stats.totalSamples} samples • ${_formatBytes(stats.databaseBytes)}',
                  ),
                  _InfoRow(
                    label: 'Device',
                    value: inventory.deviceSummary,
                  ),
                  _InfoRow(
                    label: 'Battery',
                    value: controller.telemetry.battery == null
                        ? 'Waiting for battery telemetry'
                        : '${controller.telemetry.battery!.percentage}% (${controller.telemetry.battery!.status})${controller.telemetry.battery!.temperatureC != null ? ' • ${controller.telemetry.battery!.temperatureC!.toStringAsFixed(1)}°C' : ''}',
                  ),
                  _InfoRow(
                    label: 'OpenStreetMap',
                    value: settings.offlineMapMode
                        ? 'Phase 2 Active • Offline Mode'
                        : 'Phase 2 Active • Online + Local Cache',
                  ),
                  _InfoRow(
                    label: 'Export Folder',
                    value: settings.exportDirectoryLabel ??
                        'Default app storage (not set)',
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          final picked =
                              await controller.pickExportDirectory();
                          if (picked != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Export folder set to: ${picked.displayName}',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('Choose Export Folder'),
                      ),
                      if (settings.exportDirectoryUri != null)
                        TextButton(
                          onPressed: controller.clearExportDirectory,
                          child: const Text('Reset to Default'),
                        ),
                    ],
                  ),
                  if (inventory.sensors.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        'Hardware Sensors Detected (${inventory.sensors.length})',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      children: [
                        for (final sensor in inventory.sensors.take(30))
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(sensor.name),
                            subtitle: Text(
                              '${sensor.vendor}${sensor.maxFrequencyHz != null ? ' • up to ${sensor.maxFrequencyHz!.toStringAsFixed(0)} Hz' : ''}',
                            ),
                            trailing: Text(
                              '${sensor.powerMa.toStringAsFixed(2)} mA',
                              style: textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ]),
          ),
        ),
      ],
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _ExpressiveGroupCard extends StatelessWidget {
  const _ExpressiveGroupCard({
    required this.children,
    this.padding = EdgeInsets.zero,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

class _SensorToggleTile extends StatelessWidget {
  const _SensorToggleTile({
    required this.kind,
    required this.enabled,
    required this.hardwareAvailable,
    required this.onChanged,
  });

  final SensorKind kind;
  final bool enabled;
  final bool? hardwareAvailable;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      title: Row(
        children: [
          Flexible(
            child: Text(
              kind.label,
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: ShapeDecoration(
              color: hardwareAvailable == false
                  ? scheme.errorContainer
                  : scheme.secondaryContainer,
              shape: const StadiumBorder(),
            ),
            child: Text(
              hardwareAvailable == false ? 'Not detected' : kind.unit,
              style: textTheme.labelSmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: hardwareAvailable == false
                    ? scheme.onErrorContainer
                    : scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
      subtitle: Text(
        kind.description,
        style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
      value: enabled,
      onChanged: onChanged,
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
