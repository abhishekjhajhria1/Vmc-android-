import 'dart:async';

import 'package:flutter/widgets.dart';

import '../engine/motion.dart';
import 'breathing.dart';

/// How much motion-sickness dose the ride has built up.
enum DoseLevel {
  low('Low'),
  mild('Mild'),
  building('Building'),
  high('High');

  const DoseLevel(this.label);
  final String label;

  static DoseLevel of(double dose) => switch (dose) {
    < 0.05 => low,
    < 0.15 => mild,
    < 0.3 => building,
    _ => high,
  };
}

/// How provocative the motion of the last few seconds was.
enum RideLevel {
  calm('Calm'),
  moderate('Moderate'),
  rough('Rough');

  const RideLevel(this.label);
  final String label;

  static RideLevel of(double provocation) => switch (provocation) {
    < 0.15 => calm,
    < 0.45 => moderate,
    _ => rough,
  };
}

/// Decides when to suggest a break: once as the dose passes each threshold,
/// and again only after it has recovered well below it. On a winding road
/// the first prompt comes after roughly ten minutes; on calm roads never.
class NudgePlanner {
  NudgePlanner({this.thresholds = const [0.15, 0.3, 0.45]});

  final List<double> thresholds;
  int _passed = 0;

  /// Feed the latest dose; true when a prompt is due.
  bool update(double dose) {
    while (_passed > 0 && dose < thresholds[_passed - 1] * 0.6) {
      _passed--;
    }
    var due = false;
    while (_passed < thresholds.length && dose >= thresholds[_passed]) {
      _passed++;
      due = true;
    }
    return due;
  }
}

/// A short, non-interactive prompt in the cue overlay: when the ride's dose
/// builds up, it suggests looking out at the horizon and shows a breathing
/// pacer for a few breaths. Pausing screen use and an outside view are the
/// most effective non-drug countermeasures; slow breathing helps too.
class ComfortNudge extends StatefulWidget {
  const ComfortNudge({
    super.key,
    required this.source,
    required this.enabled,
    this.checkEvery = const Duration(seconds: 5),
    this.showFor = const Duration(seconds: 30),
  });

  final MotionSource source;
  final bool enabled;
  final Duration checkEvery;
  final Duration showFor;

  @override
  State<ComfortNudge> createState() => _ComfortNudgeState();
}

class _ComfortNudgeState extends State<ComfortNudge> {
  final NudgePlanner _planner = NudgePlanner();
  Timer? _check;
  Timer? _hide;
  DoseLevel? _showing;

  @override
  void initState() {
    super.initState();
    _check = Timer.periodic(widget.checkEvery, (_) => _poll());
  }

  @override
  void dispose() {
    _check?.cancel();
    _hide?.cancel();
    super.dispose();
  }

  void _poll() {
    final frame = widget.source.read();
    // The planner always tracks the dose, so turning prompts on mid-ride
    // does not fire a backlog of them.
    if (_planner.update(frame.dose) && widget.enabled && !frame.simulating && mounted) {
      setState(() => _showing = DoseLevel.of(frame.dose));
      _hide?.cancel();
      _hide = Timer(widget.showFor, () {
        if (mounted) setState(() => _showing = null);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final level = _showing;
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            child: level == null || !widget.enabled
                ? const SizedBox.shrink()
                : _NudgeCard(key: ValueKey(level), level: level),
          ),
        ),
      ),
    );
  }
}

class _NudgeCard extends StatelessWidget {
  const _NudgeCard({super.key, required this.level});

  final DoseLevel level;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFFFFFFFF);
    final title = level == DoseLevel.high
        ? 'Lots of motion. Time for a screen break'
        : 'The ride is getting bumpy';
    return Container(
      key: const ValueKey('comfort-nudge'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 12, 18, 12),
      constraints: const BoxConstraints(maxWidth: 420),
      decoration: BoxDecoration(
        color: const Color(0xE61C1C1E),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BreathingPacer(size: 44, color: Color(0xFF7FB2FF)),
          const SizedBox(width: 12),
          Flexible(
            // A complete style: the overlay window has no app theme to inherit.
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: 'Roboto',
                color: ink,
                fontSize: 13,
                height: 1.3,
                decoration: TextDecoration.none,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  const Text(
                    'Look out at the horizon for a minute, or breathe with the circle: '
                    'in as it grows, out as it shrinks.',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
