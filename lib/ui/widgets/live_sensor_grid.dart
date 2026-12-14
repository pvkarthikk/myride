import 'package:material_ui/material_ui.dart';

import '../../models/sensor_type.dart';
import '../../services/ride_recorder_controller.dart';

class LiveSensorGrid extends StatelessWidget {
  const LiveSensorGrid({
    super.key,
    required this.telemetry,
    required this.enabledSensors,
    required this.bumpThresholdG,
  });

  final LiveTelemetryState telemetry;
  final Set<SensorKind> enabledSensors;
  final double bumpThresholdG;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Road Impact / Pothole Vibration Meter
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, size: 20, color: scheme.tertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Road Impact Shock',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${telemetry.currentBumpG.toStringAsFixed(2)}G • Max ${telemetry.peakBumpG.toStringAsFixed(2)}G',
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.tertiary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: LinearProgressIndicator(
                  minHeight: 10,
                  value: (telemetry.currentBumpG / (bumpThresholdG * 1.5))
                      .clamp(0.0, 1.0),
                  backgroundColor: scheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    telemetry.currentBumpG >= bumpThresholdG
                        ? scheme.error
                        : scheme.tertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                'Active Sensors (${enabledSensors.length}/${SensorKind.values.length})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${telemetry.sampleCount} samples',
              style: textTheme.labelLarge?.copyWith(
                color: scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: SensorKind.values.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.48,
          ),
          itemBuilder: (context, index) {
            final kind = SensorKind.values[index];
            final enabled = enabledSensors.contains(kind);
            final count = telemetry.perSensorCounts[kind.storageKey] ?? 0;
            final error = telemetry.sensorErrors[kind.storageKey];

            return _SensorCard(
              kind: kind,
              enabled: enabled,
              sampleCount: count,
              error: error,
              readingText: _formatReading(kind),
              isRecording: telemetry.isRecording,
            );
          },
        ),
      ],
    );
  }

  String _formatReading(SensorKind kind) {
    String fmtVec(Vector3Reading? v) {
      if (v == null) return '—';
      return 'X ${v.x.toStringAsFixed(1)}  Y ${v.y.toStringAsFixed(1)}\nZ ${v.z.toStringAsFixed(1)}';
    }

    return switch (kind) {
      SensorKind.accelerometer => fmtVec(telemetry.accel),
      SensorKind.userAccelerometer => fmtVec(telemetry.userAccel),
      SensorKind.gyroscope => fmtVec(telemetry.gyro),
      SensorKind.magnetometer => fmtVec(telemetry.mag),
      SensorKind.barometer => telemetry.pressureHpa != null
          ? '${telemetry.pressureHpa!.toStringAsFixed(1)} hPa'
          : '—',
      SensorKind.gps => telemetry.hasGpsFix
          ? '${telemetry.latitude!.toStringAsFixed(5)},\n${telemetry.longitude!.toStringAsFixed(5)}'
          : 'No fix yet',
      SensorKind.battery => telemetry.battery != null
          ? '${telemetry.battery!.percentage}%${telemetry.battery!.temperatureC != null ? ' • ${telemetry.battery!.temperatureC!.toStringAsFixed(1)}°C' : ''}\n${telemetry.battery!.isCharging ? 'Charging' : 'Discharging'}'
          : 'Reading...',
    };
  }
}

class _SensorCard extends StatelessWidget {
  const _SensorCard({
    required this.kind,
    required this.enabled,
    required this.sampleCount,
    required this.error,
    required this.readingText,
    required this.isRecording,
  });

  final SensorKind kind;
  final bool enabled;
  final int sampleCount;
  final String? error;
  final String readingText;
  final bool isRecording;

  IconData _iconFor(SensorKind kind) => switch (kind) {
        SensorKind.accelerometer => Icons.vibration_rounded,
        SensorKind.userAccelerometer => Icons.bolt_rounded,
        SensorKind.gyroscope => Icons.screen_rotation_alt_rounded,
        SensorKind.magnetometer => Icons.explore_rounded,
        SensorKind.barometer => Icons.speed_rounded,
        SensorKind.gps => Icons.satellite_alt_rounded,
        SensorKind.battery => Icons.battery_std_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final cardColor = !enabled
        ? scheme.surfaceContainerLowest
        : error != null
            ? scheme.errorContainer.withValues(alpha: 0.4)
            : scheme.surfaceContainerLow;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: enabled
              ? scheme.outlineVariant.withValues(alpha: 0.4)
              : scheme.outlineVariant.withValues(alpha: 0.15),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _iconFor(kind),
                size: 18,
                color: enabled ? scheme.primary : scheme.outline,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  kind.shortLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelLarge?.copyWith(
                    color: enabled ? scheme.onSurface : scheme.outline,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: ShapeDecoration(
                  color: !enabled
                      ? scheme.surfaceContainerHighest
                      : isRecording
                          ? scheme.primaryContainer
                          : scheme.secondaryContainer,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  !enabled
                      ? 'OFF'
                      : isRecording
                          ? '$sampleCount'
                          : 'ON',
                  style: textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 10,
                    color: !enabled
                        ? scheme.onSurfaceVariant
                        : isRecording
                            ? scheme.onPrimaryContainer
                            : scheme.onSecondaryContainer,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Text(
            error ?? (enabled ? readingText : 'Disabled in Settings'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: error != null
                  ? scheme.error
                  : enabled
                      ? scheme.onSurfaceVariant
                      : scheme.outline,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
