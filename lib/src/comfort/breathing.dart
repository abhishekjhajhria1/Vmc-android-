import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Paced breathing at six breaths a minute: 4 s in, 6 s out.
///
/// Slow diaphragmatic breathing, trained at six breaths a minute, reduced
/// motion sickness and raised heart-rate variability in a randomised trial
/// (Stromberg, Russell & Carlson 2015); controlled breathing also delayed
/// sickness during real motion (Yen Pik Sang et al. 2003). A longer
/// exhale than inhale favours the calming, parasympathetic side.
const Duration breathCycle = Duration(seconds: 10);

/// Part of each cycle spent breathing in.
const double inhaleFraction = 0.4;

/// Whether `phase` (0..1 through a breath) is in the inhale.
bool isInhaling(double phase) => phase % 1.0 < inhaleFraction;

/// How full the lungs are at `phase`, 0..1: eases up while breathing in and
/// down while breathing out.
double breathLevel(double phase) {
  final t = phase % 1.0;
  double ease(double x) => 0.5 - 0.5 * math.cos(math.pi * x.clamp(0.0, 1.0));
  return t < inhaleFraction
      ? ease(t / inhaleFraction)
      : 1 - ease((t - inhaleFraction) / (1 - inhaleFraction));
}

/// A circle that grows as you breathe in and shrinks as you breathe out.
/// Uses only widgets-layer classes, so it also works in the overlay window.
class BreathingPacer extends StatefulWidget {
  const BreathingPacer({
    super.key,
    this.size = 200,
    required this.color,
    this.labelStyle,
    this.onPhaseChanged,
  });

  /// Diameter at full inhale.
  final double size;
  final Color color;

  /// When set, "Breathe in" / "Breathe out" is written inside the circle.
  final TextStyle? labelStyle;

  /// Called with `true` when an inhale starts and `false` when an exhale starts.
  final ValueChanged<bool>? onPhaseChanged;

  @override
  State<BreathingPacer> createState() => _BreathingPacerState();
}

class _BreathingPacerState extends State<BreathingPacer> with SingleTickerProviderStateMixin {
  late final AnimationController _cycle = AnimationController(vsync: this, duration: breathCycle)
    ..addListener(_onTick)
    ..repeat();
  bool _inhaling = true;

  void _onTick() {
    final inhaling = isInhaling(_cycle.value);
    if (inhaling != _inhaling) {
      _inhaling = inhaling;
      widget.onPhaseChanged?.call(inhaling);
    }
  }

  @override
  void dispose() {
    _cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _cycle,
        builder: (context, _) {
          final level = breathLevel(_cycle.value);
          final diameter = widget.size * (0.45 + 0.55 * level);
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: widget.color.withValues(alpha: 0.35), width: 2),
                ),
              ),
              Container(
                width: diameter,
                height: diameter,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: 0.25 + 0.35 * level),
                ),
              ),
              if (widget.labelStyle != null)
                Text(
                  isInhaling(_cycle.value) ? 'Breathe in' : 'Breathe out',
                  style: widget.labelStyle,
                ),
            ],
          );
        },
      ),
    );
  }
}
