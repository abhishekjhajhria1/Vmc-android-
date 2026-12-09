import 'package:material_ui/material_ui.dart';

import '../cues/cue_layer.dart';
import '../engine/motion.dart';
import '../settings.dart';

/// A small phone mock-up with placeholder content and live cues on top.
class PreviewCard extends StatelessWidget {
  const PreviewCard({
    super.key,
    required this.settings,
    required this.source,
    required this.status,
    required this.engineAvailable,
    required this.demo,
    required this.onDemoChanged,
  });

  final CueSettings settings;
  final MotionSource source;
  final MotionFrame status;
  final bool engineAvailable;
  final bool demo;
  final ValueChanged<bool> onDemoChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
        child: Column(
          children: [
            Center(
              child: Container(
                key: const ValueKey('preview-phone'),
                width: 200,
                height: 360,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: scheme.onSurface,
                  borderRadius: BorderRadius.circular(34),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const _FakeContent(),
                      CueLayer(settings: settings, source: source, alwaysVisible: true),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _StatusLine(status: status, engineAvailable: engineAvailable),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  key: const ValueKey('demo-chip'),
                  avatar: const Icon(Icons.directions_car_filled_outlined, size: 18),
                  label: const Text('Demo drive'),
                  selected: demo,
                  onSelected: engineAvailable ? onDemoChanged : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.status, required this.engineAvailable});

  final MotionFrame status;
  final bool engineAvailable;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (IconData icon, String text, Color color) = switch (status) {
      _ when !engineAvailable => (Icons.error_outline, 'Motion engine unavailable', scheme.error),
      MotionFrame(simulating: true) => (
        Icons.play_circle_outline,
        'Simulated drive',
        scheme.primary,
      ),
      MotionFrame(sensors: SensorLevel.none, live: false) => (
        Icons.sensors_off_outlined,
        'Waiting for motion sensors…',
        scheme.onSurfaceVariant,
      ),
      MotionFrame(inVehicle: true) => (Icons.directions_car, 'In a moving vehicle', scheme.primary),
      MotionFrame(vehicleConfidence: final c) when c > 0.15 => (
        Icons.radar,
        'Sensing motion… ${(c * 100).round()}%',
        scheme.tertiary,
      ),
      _ => (Icons.do_not_disturb_on_outlined, 'Not in a vehicle', scheme.onSurfaceVariant),
    };
    final sensors = switch (status.sensors) {
      SensorLevel.full => 'Accelerometer + gyroscope',
      SensorLevel.accelerometer => 'Accelerometer only',
      SensorLevel.none => 'No motion sensors yet',
    };
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text,
                style: textTheme.labelLarge?.copyWith(color: color),
                overflow: TextOverflow.ellipsis,
              ),
              Text(sensors, style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Placeholder "article" so the cues have something to sit on.
class _FakeContent extends StatelessWidget {
  const _FakeContent();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget bar(double widthFactor, {double height = 8}) => FractionallySizedBox(
      widthFactor: widthFactor,
      alignment: Alignment.centerLeft,
      child: Container(
        height: height,
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
    return ColoredBox(
      color: scheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(36, 30, 36, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            bar(0.6, height: 12),
            const SizedBox(height: 6),
            Container(
              height: 90,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [scheme.primaryContainer, scheme.tertiaryContainer],
                ),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            for (final w in const [1.0, 0.92, 0.97, 0.7, 1.0, 0.85, 0.95, 0.6, 0.9, 0.8]) bar(w),
          ],
        ),
      ),
    );
  }
}
