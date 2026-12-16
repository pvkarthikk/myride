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
    required this.onOpenMap,
  });

  final RideRecorderController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenMap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final telemetry = controller.telemetry;
    final settings = controller.settings;
    final offlineRegionsCount = controller.tileManager.regions.length;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    final speedometer = ExpressiveSpeedometer(
      speedMps: telemetry.currentSpeedMps,
      maxSpeedMps: telemetry.maxSpeedMps,
      avgSpeedMps: telemetry.avgSpeedMps,
      distanceMeters: telemetry.distanceMeters,
      speedUnit: settings.speedUnit,
      isRecording: telemetry.isRecording,
      hasGpsFix: telemetry.hasGpsFix,
      speedEstimate: telemetry.speedEstimate,
      onCycleSpeedSource: controller.cycleSpeedSourceMode,
      onZeroImu: controller.zeroImuSpeed,
      gpsAccuracyMeters: telemetry.gpsAccuracyMeters,
      elapsed: telemetry.elapsed,
      battery: telemetry.battery,
      compact: isLandscape,
    );

    final recordControls = MorphingRecordControls(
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
    );

    final mapQuickCard = Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenMap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: settings.offlineMapMode
                      ? scheme.tertiaryContainer
                      : scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  settings.offlineMapMode
                      ? Icons.cloud_off_rounded
                      : Icons.map_rounded,
                  color: settings.offlineMapMode
                      ? scheme.onTertiaryContainer
                      : scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      settings.offlineMapMode
                          ? 'OpenStreetMap • Offline Mode Active'
                          : 'OpenStreetMap • All Rides & Quality',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      offlineRegionsCount > 0
                          ? '$offlineRegionsCount offline area${offlineRegionsCount == 1 ? '' : 's'} saved. Tap to view overall ride quality.'
                          : 'Tap to view all rides, road quality heatmap & offline map downloads.',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );

    if (isLandscape) {
      return SafeArea(
        left: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Text('MyRide', style: textTheme.titleLarge),
                  const Spacer(),
                  ActionChip(
                    avatar: Icon(
                      Icons.two_wheeler_rounded,
                      size: 16,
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
                ],
              ),
            ),
            if (controller.bannerMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: _BannerCard(
                  message: controller.bannerMessage!,
                  isError: controller.bannerIsError,
                  onDismiss: controller.clearBanner,
                ),
              ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 11,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 8, 16),
                      child: Column(
                        children: [
                          speedometer,
                          const SizedBox(height: 12),
                          recordControls,
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 10,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(8, 4, 16, 16),
                      child: Column(
                        children: [
                          LiveSensorGrid(
                            telemetry: telemetry,
                            enabledSensors: settings.enabledSensors,
                            bumpThresholdG: settings.bumpThresholdG,
                          ),
                          const SizedBox(height: 12),
                          mapQuickCard,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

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
              speedometer,
              const SizedBox(height: 16),
              recordControls,
              const SizedBox(height: 20),
              LiveSensorGrid(
                telemetry: telemetry,
                enabledSensors: settings.enabledSensors,
                bumpThresholdG: settings.bumpThresholdG,
              ),
              const SizedBox(height: 16),
              mapQuickCard,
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
            isError
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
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
