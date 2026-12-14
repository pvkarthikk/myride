import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/ride_settings.dart';
import '../../services/hardware_sensor_channel.dart';

/// Material 3 Expressive radial speedometer with spring-smoothed arc progress,
/// tabular speed readout, GPS & battery status pills, and trip stat pills.
class ExpressiveSpeedometer extends StatelessWidget {
  const ExpressiveSpeedometer({
    super.key,
    required this.speedMps,
    required this.maxSpeedMps,
    required this.avgSpeedMps,
    required this.distanceMeters,
    required this.speedUnit,
    required this.isRecording,
    required this.hasGpsFix,
    this.gpsAccuracyMeters,
    this.elapsed = Duration.zero,
    this.battery,
  });

  final double speedMps;
  final double maxSpeedMps;
  final double avgSpeedMps;
  final double distanceMeters;
  final SpeedUnit speedUnit;
  final bool isRecording;
  final bool hasGpsFix;
  final double? gpsAccuracyMeters;
  final Duration elapsed;
  final BatteryStatus? battery;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final currentSpeed = speedUnit.convertFromMps(speedMps);
    final peakSpeed = speedUnit.convertFromMps(maxSpeedMps);
    final avgSpeed = speedUnit.convertFromMps(avgSpeedMps);
    final maxDialSpeed = speedUnit == SpeedUnit.kmh ? 140.0 : 90.0;
    final distanceDisplay = speedUnit == SpeedUnit.kmh
        ? '${(distanceMeters / 1000.0).toStringAsFixed(2)} km'
        : '${(distanceMeters / 1609.344).toStringAsFixed(2)} mi';

    final containerColor = isRecording
        ? scheme.primaryContainer.withValues(alpha: 0.42)
        : scheme.surfaceContainerLow;

    final lowBattery = battery != null && battery!.percentage <= 20;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      decoration: BoxDecoration(
        color: containerColor,
        borderRadius: BorderRadius.circular(34),
        border: Border.all(
          color: isRecording
              ? scheme.primary.withValues(alpha: 0.45)
              : scheme.outlineVariant.withValues(alpha: 0.35),
          width: isRecording ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: _StatusPill(
                  icon: hasGpsFix
                      ? Icons.gps_fixed_rounded
                      : Icons.gps_not_fixed_rounded,
                  label: hasGpsFix
                      ? 'GPS ±${(gpsAccuracyMeters ?? 0).toStringAsFixed(0)}m'
                      : 'No GPS fix',
                  background: hasGpsFix
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainerHighest,
                  foreground: hasGpsFix
                      ? scheme.onSecondaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 6),
              if (battery != null) ...[
                _StatusPill(
                  icon: battery!.isCharging
                      ? Icons.battery_charging_full_rounded
                      : (lowBattery
                          ? Icons.battery_alert_rounded
                          : Icons.battery_std_rounded),
                  label: '${battery!.percentage}%',
                  background: lowBattery
                      ? scheme.errorContainer
                      : scheme.surfaceContainerHighest,
                  foreground: lowBattery
                      ? scheme.onErrorContainer
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
              ],
              _StatusPill(
                icon: isRecording
                    ? Icons.fiber_manual_record_rounded
                    : Icons.timer_outlined,
                label: isRecording ? _formatDuration(elapsed) : 'READY',
                background: isRecording
                    ? scheme.errorContainer
                    : scheme.surfaceContainerHighest,
                foreground: isRecording
                    ? scheme.onErrorContainer
                    : scheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 220,
            width: 240,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(
                end: (currentSpeed / maxDialSpeed).clamp(0.0, 1.0),
              ),
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              builder: (context, progress, child) {
                return CustomPaint(
                  painter: _SpeedometerArcPainter(
                    progress: progress,
                    trackColor: scheme.surfaceContainerHighest,
                    startColor: scheme.primary,
                    midColor: scheme.tertiary,
                    highColor: scheme.error,
                    tickColor: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  ),
                  child: child,
                );
              },
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        currentSpeed.toStringAsFixed(0),
                        style: textTheme.displayLarge?.copyWith(
                          fontSize: 66,
                          height: 1.0,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: ShapeDecoration(
                          color: scheme.surface.withValues(alpha: 0.8),
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          speedUnit.label,
                          style: textTheme.labelLarge?.copyWith(
                            color: scheme.primary,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MetricPill(
                  label: 'PEAK',
                  value: peakSpeed.toStringAsFixed(1),
                  unit: speedUnit.label,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricPill(
                  label: 'AVG',
                  value: avgSpeed.toStringAsFixed(1),
                  unit: speedUnit.label,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricPill(
                  label: 'DISTANCE',
                  value: distanceDisplay,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mins:$secs';
    return '$mins:$secs';
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: ShapeDecoration(
        color: background,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: foreground),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({
    required this.label,
    required this.value,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (unit != null) ...[
                  const SizedBox(width: 2),
                  Text(
                    unit!,
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeedometerArcPainter extends CustomPainter {
  const _SpeedometerArcPainter({
    required this.progress,
    required this.trackColor,
    required this.startColor,
    required this.midColor,
    required this.highColor,
    required this.tickColor,
  });

  final double progress;
  final Color trackColor;
  final Color startColor;
  final Color midColor;
  final Color highColor;
  final Color tickColor;

  static const double _startAngle = 140 * math.pi / 180;
  static const double _sweepAngle = 260 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2 + 10);
    final radius = math.min(size.width, size.height) / 2 - 14;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Expressive tick marks around the inner perimeter
    final tickPaint = Paint()
      ..color = tickColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;

    const totalTicks = 24;
    for (var i = 0; i <= totalTicks; i++) {
      final frac = i / totalTicks;
      final angle = _startAngle + _sweepAngle * frac;
      final isMajor = i % 4 == 0;
      final outer = radius - 16;
      final inner = outer - (isMajor ? 9 : 5);
      final p1 = Offset(
        center.dx + math.cos(angle) * inner,
        center.dy + math.sin(angle) * inner,
      );
      final p2 = Offset(
        center.dx + math.cos(angle) * outer,
        center.dy + math.sin(angle) * outer,
      );
      canvas.drawLine(p1, p2, tickPaint);
    }

    // Thick rounded background arc track
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, _startAngle, _sweepAngle, false, trackPaint);

    // Active expressive gradient arc
    if (progress > 0.002) {
      final activeSweep = _sweepAngle * progress;
      final gradient = SweepGradient(
        startAngle: 0,
        endAngle: _sweepAngle,
        colors: [startColor, midColor, highColor],
        stops: const [0.0, 0.65, 1.0],
        transform: const GradientRotation(_startAngle - 0.1),
      );
      final activePaint = Paint()
        ..shader = gradient.createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(rect, _startAngle, activeSweep, false, activePaint);

      // Glowing indicator dot at arc tip
      final tipAngle = _startAngle + activeSweep;
      final tip = Offset(
        center.dx + math.cos(tipAngle) * radius,
        center.dy + math.sin(tipAngle) * radius,
      );
      canvas.drawCircle(
        tip,
        5,
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedometerArcPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.startColor != startColor;
  }
}
