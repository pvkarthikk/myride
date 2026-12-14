import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Material 3 Expressive shape-morphing Start / Stop ride action bar.
///
/// Morphs between a full pill (`StadiumBorder`) when Idle and a bold
/// rounded-squircle (`22dp` radius) when Recording, paired with a quick
/// one-tap "Flag Pothole" action for riders while logging telemetry.
class MorphingRecordControls extends StatelessWidget {
  const MorphingRecordControls({
    super.key,
    required this.isRecording,
    required this.isBusy,
    required this.onStart,
    required this.onStop,
    required this.onFlagPothole,
    required this.eventCount,
  });

  final bool isRecording;
  final bool isBusy;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onFlagPothole;
  final int eventCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: isRecording ? 6 : 10,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(isRecording ? 22 : 48),
                  onTap: isBusy
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          if (isRecording) {
                            onStop();
                          } else {
                            onStart();
                          }
                        },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 380),
                    curve: Curves.easeOutBack,
                    height: 68,
                    decoration: BoxDecoration(
                      color: isRecording ? scheme.error : scheme.primary,
                      borderRadius:
                          BorderRadius.circular(isRecording ? 22 : 48),
                      boxShadow: [
                        BoxShadow(
                          color: (isRecording ? scheme.error : scheme.primary)
                              .withValues(alpha: 0.28),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Center(
                      child: isBusy
                          ? SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.8,
                                color: isRecording
                                    ? scheme.onError
                                    : scheme.onPrimary,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isRecording
                                      ? Icons.stop_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 32,
                                  color: isRecording
                                      ? scheme.onError
                                      : scheme.onPrimary,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  isRecording ? 'STOP RIDE' : 'START RIDE',
                                  style: textTheme.titleMedium?.copyWith(
                                    color: isRecording
                                        ? scheme.onError
                                        : scheme.onPrimary,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
            if (isRecording) ...[
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(48),
                    onTap: () {
                      HapticFeedback.heavyImpact();
                      onFlagPothole();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      height: 68,
                      decoration: BoxDecoration(
                        color: scheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(48),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  size: 22,
                                  color: scheme.onTertiaryContainer,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'POTHOLE',
                                  style: textTheme.labelLarge?.copyWith(
                                    color: scheme.onTertiaryContainer,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '$eventCount tagged',
                              style: textTheme.labelSmall?.copyWith(
                                color: scheme.onTertiaryContainer
                                    .withValues(alpha: 0.8),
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
          ],
        ),
      ],
    );
  }
}
