import 'package:material_ui/material_ui.dart';

import '../../services/ride_recorder_controller.dart';
import '../widgets/expressive_speedometer.dart';
import '../widgets/live_sensor_grid.dart';
import '../widgets/morphing_record_button.dart';

class RideScreen extends StatelessWidget {
  const RideScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final RideRecorderController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final telemetry = controller.telemetry;
    final settings = controller.settings;

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          floating: true,
          title: const Text('MyRide'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ActionChip(
                avatar: Icon(
                  Icons.two_wheeler_rounded,
                  size: 18,
                  color: scheme.onSecondaryContainer,
                ),
                label: Text(
                  '${settings.vehicleType.label} • ${settings.imuSamplingHz}Hz',
                  style: textTheme.labelMedium?.copyWith(
                    color: scheme.onSecondaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                backgroundColor: scheme.secondaryContainer,
                onPressed: onOpenSettings,
              ),
            ),
          ],
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (controller.bannerMessage != null) ...[
                _BannerCard(
                  message: controller.bannerMessage!,
                  isError: controller.bannerIsError,
                  onDismiss: controller.clearBanner,
                ),
                const SizedBox(height: 14),
              ],
              ExpressiveSpeedometer(
                speedMps: telemetry.currentSpeedMps,
                maxSpeedMps: telemetry.maxSpeedMps,
                avgSpeedMps: telemetry.avgSpeedMps,
                distanceMeters: telemetry.distanceMeters,
                speedUnit: settings.speedUnit,
                isRecording: telemetry.isRecording,
                hasGpsFix: telemetry.hasGpsFix,
                gpsAccuracyMeters: telemetry.gpsAccuracyMeters,
                elapsed: telemetry.elapsed,
              ),
              const SizedBox(height: 16),
              MorphingRecordControls(
                isRecording: telemetry.isRecording,
                isBusy: controller.isBusy,
                eventCount: telemetry.eventCount,
                onStart: () => controller.startRide(),
                onStop: () => controller.stopRide(),
                onFlagPothole: () {
                  controller.flagManualPothole();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Pothole flagged at current timestamp & GPS'),
                      duration: Duration(milliseconds: 1400),
                    ),
                  );
                },
              ),
              const SizedBox(height: 20),
              LiveSensorGrid(
                telemetry: telemetry,
                enabledSensors: settings.enabledSensors,
                bumpThresholdG: settings.bumpThresholdG,
              ),
              const SizedBox(height: 16),
              // Phase 2 OpenStreetMap Readiness Strip
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.map_outlined,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'OpenStreetMap Overlay • Phase 2 Ready',
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Rides & pothole tags save in GeoJSON/OSM-compatible SQLite schema for future map visualization.',
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = isError ? scheme.errorContainer : scheme.tertiaryContainer;
    final fg = isError ? scheme.onErrorContainer : scheme.onTertiaryContainer;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: fg,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, color: fg, size: 20),
          ),
        ],
      ),
    );
  }
}
